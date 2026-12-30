import AppKit
import os

/// What a drag was over when its wheel opened, for Settings → Output's "Save
/// in the folder you drag over".
///
/// Finder doesn't answer Apple Events while something is being dragged from
/// it, so this only notes which window it was. Its folder is asked for once
/// the files have been dropped (see `folder()`).
enum DropPlace: Equatable, Sendable {
    case desktop
    /// A Finder window, by its number, which is also its AppleScript id.
    case finderWindow(Int)

    /// A window on screen, front to back, with bounds from the top left.
    struct Window: Equatable {
        var number: Int
        var owner: pid_t
        var layer: Int
        var bounds: CGRect
        var isInvisible = false
    }

    /// What's at a point.
    enum Hit: Equatable {
        case place(DropPlace)
        /// One of OpenShelf's own windows, such as a shelf or the wheel.
        case ownWindow
        /// Another app, or nothing.
        case elsewhere
    }

    static func hit(at point: CGPoint, in windows: [Window], finder: pid_t?, own: pid_t) -> Hit {
        for window in windows where !window.isInvisible && window.bounds.contains(point) {
            if window.owner == own { return .ownWindow }
            // The dragged picture, the Dock and the menu bar are above ordinary
            // windows; the wallpaper is below, and so is Finder's desktop.
            if window.layer > 0 { continue }
            if window.owner == finder { return .place(window.layer == 0 ? .finderWindow(window.number) : .desktop) }
            if window.layer == 0 { return .elsewhere }
        }
        return .elsewhere
    }

    /// What's at `location` (in AppKit's screen coordinates) now. Needs no
    /// permission: window titles aren't read.
    @MainActor
    static func hit(at location: NSPoint) -> Hit {
        guard let height = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return .elsewhere }
        let windows = list.compactMap { info -> Window? in
            guard let number = info[kCGWindowNumber as String] as? Int,
                  let owner = info[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })
            else { return nil }
            return Window(number: number, owner: owner, layer: layer, bounds: bounds, isInvisible: info[kCGWindowAlpha as String] as? Double == 0)
        }
        return hit(
            at: CGPoint(x: location.x, y: height - location.y),
            in: windows,
            finder: NSRunningApplication.runningApplications(withBundleIdentifier: FinderSelection.finderBundleID).first?.processIdentifier,
            own: ProcessInfo.processInfo.processIdentifier
        )
    }

    // MARK: Its folder

    enum Folder: Equatable, Sendable {
        case found(URL)
        /// Not a folder (Recents, a search), or the window has gone.
        case none
        /// The user hasn't allowed OpenShelf to control Finder (Automation).
        case notPermitted
    }

    /// The folder this place shows. Finder can take a moment to finish a drag.
    func folder() async -> Folder {
        guard case .finderWindow(let number) = self else { return .found(.desktopDirectory) }
        let output = OSAllocatedUnfairLock(initialState: [String]())
        do {
            try await ProcessRunner.run(
                URL(fileURLWithPath: "/usr/bin/osascript"),
                ["-e", Self.script, String(number)],
                onOutputLine: { line in output.withLock { $0.append(line) } }
            )
        } catch {
            return error.localizedDescription.contains("\(FinderSelection.notPermittedCode)") ? .notPermitted : .none
        }
        let path = output.withLock { $0.joined(separator: "\n") }
        return path.hasPrefix("/") ? .found(URL(fileURLWithPath: path, isDirectory: true)) : .none
    }

    static let script = """
    on run argv
        set windowID to (item 1 of argv) as integer
        with timeout of 5 seconds
            tell application "Finder" to return POSIX path of ((target of (first Finder window whose id is windowID)) as alias)
        end timeout
    end run
    """
}
