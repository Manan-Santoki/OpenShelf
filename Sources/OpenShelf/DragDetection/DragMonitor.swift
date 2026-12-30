import AppKit
import Carbon.HIToolbox
import os

/// Watches for system-wide file drags and reports when the user presses a wheel
/// trigger during one. A file drag carries file URLs, or files another app
/// (Photos, Mail, Safari) promises to write once they're dropped; see
/// `PromisedFiles`.
///
/// Needs no Accessibility or Input Monitoring permission. A mouse-down anywhere
/// (mouse events can be monitored without permission) starts following the
/// button, the modifier keys and the drag pasteboard closely until the button
/// comes back up; a drag is in progress while the button is down and the drag
/// pasteboard has changed since before it went down. Between drags nothing runs
/// but a slow fallback check, so the app costs nothing while idle.
///
/// The wheel's keys are read from the global key state, since they're usually
/// typed while another app is frontmost. When OpenShelf itself has keyboard
/// focus (a shelf was clicked last), they also arrive as events; those are
/// taken out of the event stream so Return doesn't also open a shelf's files.
@MainActor
final class DragMonitor {
    /// Called with the wheel to show, the pointer location in screen coordinates
    /// and the files being dragged.
    var onTrigger: ((WheelKind, NSPoint, [URL]) -> Void)?
    /// Called when the primary button is released or Esc is pressed after a trigger.
    var onDragEnded: (() -> Void)?
    /// Called when an arrow key moves the open wheel's highlight.
    var onStep: ((WheelStepDirection) -> Void)?
    /// Called when an arrow is pressed while ⌃ or ⌘ is still held.
    var onArrowsBlocked: (() -> Void)?
    /// Called when Return is pressed with a wheel open, with the dragged files.
    /// Returns whether something ran; if so, the rest of the drag is ignored.
    /// Turning a paged wheel's page doesn't count, so the drag carries on.
    var onConfirm: (([URL]) -> Bool)?

    private let preferences: Preferences
    private let dragPasteboard = NSPasteboard(name: .drag)
    private var eventMonitors: [Any] = []
    private var fallbackTimer: Timer?
    private var followTask: Task<Void, Never>?
    /// Held while following a press, so App Nap can't stretch the polling
    /// interval of an app with no visible windows.
    private var activity: NSObjectProtocol?

    /// The drag pasteboard's change count from before the button went down.
    private var changeCountBeforeDrag = 0
    private var activeWheel: WheelKind?
    /// Where the button went down, and what the drag started over; only
    /// looked up for file drags, with "Save in the folder you drag over" on.
    private var pressLocation = NSPoint.zero
    private var startPlace: DropPlace.Hit?
    private var chord = ModifierChord(settleDelay: DragMonitor.settleDelay)
    private var clockwiseKey = KeyRepeat()
    private var counterClockwiseKey = KeyRepeat()
    private var wasReturnDown = false
    /// Set once Return has run a wedge, so later keys and triggers in the same
    /// drag do nothing.
    private var didConfirm = false
    /// The pasteboard last logged as not a file drag, so each is logged once.
    private var loggedChangeCount: Int?
    /// The files last read from the drag pasteboard, by its change count, so
    /// a drag is read once rather than on every poll.
    private var readFiles: (changeCount: Int, files: [URL])?
    /// Set once a trigger has opened a wheel during this press. From then until
    /// the button comes up, the wheel's keys never reach OpenShelf's own windows,
    /// even after Return or Esc has closed the wheel.
    private var ownsWheelKeys = false
    /// Wheel keys that arrived as events since the last reading, so a press
    /// counts even if it was let go before the next poll looked.
    private var keysPressedSinceLastPoll: Set<Int> = []

    /// Arrows, Return, Enter and Esc: the keys that drive an open wheel.
    private static let wheelKeyCodes: Set<Int> = [
        kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
        kVK_Return, kVK_ANSI_KeypadEnter, kVK_Escape,
    ]

    /// How long a held modifier combination must stay steady before it counts,
    /// so that pressing ⇧ on the way to ⇧⌥ does not flash the wrong wheel. A
    /// tap counts as soon as it's released.
    private static let settleDelay: Duration = .milliseconds(70)
    private static let followInterval: Duration = .milliseconds(16)
    /// Catches a press whose mouse-down event never arrived.
    private static let fallbackInterval: TimeInterval = 1

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    func start() {
        guard eventMonitors.isEmpty else { return }
        changeCountBeforeDrag = dragPasteboard.changeCount
        // Presses in other apps, then presses in OpenShelf's own windows (shelves).
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.followPress() }
        }) {
            eventMonitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.followPress() }
            return event
        }) {
            eventMonitors.append(monitor)
        }
        // A press whose mouse-down never reached us (a trackpad drag, say)
        // is picked up on its first movement rather than by the slow fallback.
        // Once following, each event only finds the follow already running.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.followPressIfHeld() }
        }) {
            eventMonitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp], handler: { [weak self] event in
            let isWheelKey = MainActor.assumeIsolated { self?.takeWheelKey(event) ?? false }
            return isWheelKey ? nil : event
        }) {
            eventMonitors.append(monitor)
        }
        let timer = Timer(timeInterval: Self.fallbackInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.fallbackCheck() }
        }
        timer.tolerance = Self.fallbackInterval / 2
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer
    }

    func stop() {
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors = []
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        followTask?.cancel()
        endFollowing()
    }

    /// Starts following if the primary button is down and nothing is yet.
    private func followPressIfHeld() {
        guard followTask == nil, NSEvent.pressedMouseButtons & 1 == 1 else { return }
        followPress()
    }

    /// Catches a press nothing else noticed and, between presses, keeps the
    /// "before" change count current, so a source app that writes to the drag
    /// pasteboard just after the button comes up (instead of during the drag)
    /// doesn't leave the next ordinary click looking like a file drag.
    private func fallbackCheck() {
        guard followTask == nil else { return }
        if NSEvent.pressedMouseButtons & 1 == 1 {
            followPress()
        } else {
            changeCountBeforeDrag = dragPasteboard.changeCount
        }
    }

    /// Polls closely until the primary button is released.
    private func followPress() {
        guard followTask == nil else { return }
        resetDrag()
        pressLocation = NSEvent.mouseLocation
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Following a drag"
        )
        followTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.poll() else { break }
                try? await Task.sleep(for: Self.followInterval)
            }
            self?.endFollowing()
        }
    }

    private func endFollowing() {
        followTask = nil
        resetDrag()
        // Taken after the press, so the next drag is measured from here.
        changeCountBeforeDrag = dragPasteboard.changeCount
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    /// Takes a wheel key event meant for one of OpenShelf's windows while a
    /// drag's wheel owns the keyboard, remembering presses for the next poll.
    /// Returns whether the event was taken.
    private func takeWheelKey(_ event: NSEvent) -> Bool {
        let keyCode = Int(event.keyCode)
        guard ownsWheelKeys, followTask != nil, Self.wheelKeyCodes.contains(keyCode) else { return false }
        if event.type == .keyDown, !event.isARepeat {
            keysPressedSinceLastPoll.insert(keyCode)
        }
        return true
    }

    /// One reading while the button is down. Returns false once it's released.
    private func poll() -> Bool {
        defer { keysPressedSinceLastPoll.removeAll() }
        guard NSEvent.pressedMouseButtons & 1 == 1 else {
            if activeWheel != nil { onDragEnded?() }
            return false
        }
        guard isDraggingFiles else {
            logOtherDrag()
            return true
        }
        // Now, before Finder brings a window the drag rests on to the front.
        if startPlace == nil, preferences.savesInFolderUnderDrag { startPlace = DropPlace.hit(at: pressLocation) }

        if activeWheel != nil, isKeyDown(kVK_Escape) {
            // Keeps the modifier state, so a trigger still held doesn't reopen
            // the wheel; a fresh tap does.
            onDragEnded?()
            activeWheel = nil
            clockwiseKey = KeyRepeat()
            counterClockwiseKey = KeyRepeat()
            return true
        }
        guard !didConfirm else { return true }
        if activeWheel != nil {
            pollWheelKeys()
            guard !didConfirm else { return true }
        }

        // A tap is enough: the wheel stays open after the keys are released.
        // Pressing another trigger mid-drag switches to that wheel.
        if let flags = chord.update(NSEvent.modifierFlags, at: .now),
           let wheel = TriggerMatcher(triggers: preferences.triggers).wheel(for: flags),
           wheel != activeWheel {
            activeWheel = wheel
            ownsWheelKeys = true
            onTrigger?(wheel, NSEvent.mouseLocation, draggedFileURLs)
        }
        return true
    }

    /// What the drag is over at `location`. The window it started in doesn't
    /// count: results go next to the original there, which may be in a folder
    /// further down a list or column view.
    func place(at location: NSPoint) -> DropPlace.Hit {
        guard preferences.savesInFolderUnderDrag else { return .elsewhere }
        let hit = DropPlace.hit(at: location)
        return hit == startPlace && hit != .ownWindow ? .elsewhere : hit
    }

    /// The ring opened another wheel during this drag, so that wheel's keys
    /// do nothing and the previous wheel's switch back.
    func wheelDidSwitch(to kind: WheelKind) {
        guard activeWheel != nil else { return }
        activeWheel = kind
    }

    /// Arrow keys step the highlight (with auto-repeat); Return runs it.
    private func pollWheelKeys() {
        let now = ContinuousClock.now
        var clockwise = isKeyDown(kVK_RightArrow) || isKeyDown(kVK_DownArrow)
        var counterClockwise = isKeyDown(kVK_LeftArrow) || isKeyDown(kVK_UpArrow)
        // ⌃ or ⌘ with an arrow is a system shortcut (⌃→ switches desktops), so
        // arrows only count once those keys are released.
        if !NSEvent.modifierFlags.intersection([.control, .command]).isEmpty {
            if clockwise || counterClockwise { onArrowsBlocked?() }
            clockwise = false
            counterClockwise = false
        }
        if clockwiseKey.update(isDown: clockwise, at: now) {
            onStep?(.clockwise)
        }
        if counterClockwiseKey.update(isDown: counterClockwise, at: now) {
            onStep?(.counterClockwise)
        }
        let isReturnDown = isKeyDown(kVK_Return) || isKeyDown(kVK_ANSI_KeypadEnter)
        if isReturnDown && !wasReturnDown, onConfirm?(draggedFileURLs) == true {
            didConfirm = true
        }
        wasReturnDown = isReturnDown
    }

    private func isKeyDown(_ keyCode: Int) -> Bool {
        keysPressedSinceLastPoll.contains(keyCode)
            || CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(keyCode))
    }

    /// Whether the drag carries at least one file to act on, so a drag whose
    /// promises decode to nothing (or only promise a link) opens no wheel.
    private var isDraggingFiles: Bool {
        dragPasteboard.changeCount != changeCountBeforeDrag && !draggedFileURLs.isEmpty
    }

    /// The dragged files' URLs, or placeholders for promised files.
    private var draggedFileURLs: [URL] {
        let changeCount = dragPasteboard.changeCount
        if let readFiles, readFiles.changeCount == changeCount { return readFiles.files }
        let files = PromisedFiles.draggedFiles(on: dragPasteboard)
        // Nothing yet may be a source still writing; read again next time.
        // (Text and link drags are told apart by their types alone, cheaply.)
        if !files.isEmpty { readFiles = (changeCount, files) }
        return files
    }

    /// Notes, once per drag, what a drag that isn't a file drag carries, to
    /// learn what other apps write (`log stream --level debug --predicate
    /// 'subsystem == "app.openshelf.OpenShelf"'`).
    private func logOtherDrag() {
        let changeCount = dragPasteboard.changeCount
        guard changeCount != changeCountBeforeDrag, changeCount != loggedChangeCount else { return }
        loggedChangeCount = changeCount
        let types = (dragPasteboard.types ?? []).map(\.rawValue).joined(separator: ", ")
        Self.log.debug("Drag without files: \(types, privacy: .public)")
    }

    private static let log = Logger(subsystem: "app.openshelf.OpenShelf", category: "Drag")

    private func resetDrag() {
        activeWheel = nil
        startPlace = nil
        chord = ModifierChord(settleDelay: Self.settleDelay)
        clockwiseKey = KeyRepeat()
        counterClockwiseKey = KeyRepeat()
        wasReturnDown = false
        didConfirm = false
        ownsWheelKeys = false
        keysPressedSinceLastPoll = []
    }
}
