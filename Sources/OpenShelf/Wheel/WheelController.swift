import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// State shared between the wheel's drop handling and its SwiftUI rendering.
@MainActor
@Observable
final class WheelModel {
    /// Every item on the wheel, across all its pages.
    private(set) var items: [WheelItem] = []
    /// The page showing, from 0.
    private(set) var page = 0
    /// What each wedge shows on the current page.
    private(set) var slots: [WheelSlot] = []
    /// Changes when a different set of items is shown, so the new wheel's
    /// petals start afresh instead of morphing out of the previous wheel's.
    private(set) var itemsID = 0
    /// Index in `slots` of the highlighted wedge.
    var highlightedSlot: Int?
    /// Index of the More or Back wedge filling up while the pointer rests on it.
    var dwellingSlot: Int?
    /// What the hub shows while no wedge is hovered, e.g. "1.2 MB" or "3 files".
    var dragSummary = ""
    /// A short instruction that replaces the label for a moment.
    var hint: String?
    /// Which wheel is showing, named in the label when opened from the keyboard.
    var wheelName: String?
    /// The wheel showing, lit up on the ring; nil draws no ring.
    var kind: WheelKind?
    /// The wheels with something for these files, which the ring can open.
    var availableKinds: Set<WheelKind> = []
    /// The ring's section under the pointer.
    var hoveredKind: WheelKind?
    /// Whether ⌘ is held on a keyboard wheel, showing each wedge's number key.
    var showsBadges = false
    var isPresented = false
    /// What has been typed to search the wheel; nil while not searching.
    var search: WheelSearchQuery?
    /// Each search result's label, with the wheels it sits under.
    var searchLabels: [WheelCommand: String] = [:]

    var pageCount: Int { WheelPaging.pageCount(forItemCount: items.count) }

    /// While searching: the highlighted match with the wheels it sits under,
    /// or that nothing matches.
    var searchResultLabel: String? {
        guard search?.isEmpty == false else { return nil }
        guard !items.isEmpty else { return "No tool matches" }
        guard let highlighted else { return nil }
        if let item = highlighted.item { return searchLabels[item.command] ?? item.title }
        return highlighted.label
    }

    var highlighted: WheelSlot? { highlightedSlot.flatMap { slots[safe: $0] } }

    /// The wheel and page a wedge's own wheel (Split's 2, 4, 6, 8) was opened from.
    private var parent: (items: [WheelItem], page: Int)?
    var isInSubwheel: Bool { parent != nil }

    /// Shows `items` from their first page.
    func show(_ items: [WheelItem]) {
        parent = nil
        if items != self.items { itemsID += 1 }
        self.items = items
        showPage(0)
    }

    /// Swaps the wheel for `item`'s own options, with Back in the last wedge.
    func openSubwheel(of item: WheelItem) {
        guard !item.subItems.isEmpty, parent == nil else { return }
        parent = (items, page)
        itemsID += 1
        items = item.subItems
        page = 0
        slots = item.subItems.map(WheelSlot.item) + [.up]
    }

    /// Returns to the wheel and page the options were opened from.
    func closeSubwheel() {
        guard let parent else { return }
        self.parent = nil
        itemsID += 1
        items = parent.items
        showPage(parent.page)
    }

    func showPage(_ page: Int) {
        self.page = page
        slots = WheelPaging.slots(for: items, page: page)
    }
}

/// Owns the overlay panel that shows a wheel under the pointer during a drag,
/// or, in keyboard mode, for files selected in Finder.
@MainActor
final class WheelController {
    /// Called when files are dropped on a wedge (or a wedge runs from the
    /// keyboard), with the modifier keys held for it: ⌥ asks for a
    /// conversion's options. Keys still down from the shortcut that opened a
    /// keyboard wheel don't count. The last value is the shelf these files
    /// were dragged or selected from, if any.
    var onDrop: ((WheelItem, [URL], NSEvent.ModifierFlags, Shelf.ID?) -> Void)?
    /// Supplies each wheel's wedges for the files of a keyboard session.
    var itemsProvider: ((WheelKind, [URL]) -> [WheelItem])?
    /// Called when a drag picks another wheel on the ring, to present it.
    var onSwitchWheel: ((WheelKind, [URL]) -> Void)?

    let model = WheelModel()
    /// The optional click as the highlight moves; tests listen in on it.
    var clickSound = WheelClickSound()
    let dropView = WheelDropView()
    private lazy var panel = makePanel()
    private var dismissTask: Task<Void, Never>?
    private var summarizedURLs: [URL] = []
    /// The wedge under the pointer at the last hover update. AppKit repeats
    /// hover updates while the pointer rests, so only a change of wedge moves the
    /// highlight; that keeps a keyboard choice until the pointer actually moves.
    private var lastHoverWedge: Int?
    private var hasHoverReading = false
    /// After Return runs a wedge, the invisible panel stays under the pointer to
    /// catch the drop at mouse-up so it can't land somewhere else.
    private var isAbsorbingDrop = false
    private var followTask: Task<Void, Never>?
    private var hintTask: Task<Void, Never>?
    private var keyboardSession: KeyboardSession?
    private var resignKeyObserver: (any NSObjectProtocol)?
    /// Resting on More or Back turns the page; the task checks back once the
    /// rest has lasted long enough.
    private var pageTurnDwell = PageTurnDwell()
    private var dwellTask: Task<Void, Never>?
    /// Opens the wheel of the ring's section the pointer rests on (readable
    /// for tests, which wait for it).
    private(set) var ringTask: Task<Void, Never>?

    /// A wheel opened by shortcut for Finder's selection, driven by keys and clicks.
    private struct KeyboardSession {
        let urls: [URL]
        let itemsByKind: [WheelKind: [WheelItem]]
        let available: [WheelKind]
        var kind: WheelKind
        var taps: ModifierTapTracker
        /// The shelf `urls` came from, if any.
        var sourceShelfID: Shelf.ID?
        /// Every wedge the wheel leads to, across pages and wheel kinds, for search.
        var searchCandidates: [WheelSearchCandidate] = []
        /// The wheel as it was before the search, to go back to.
        var beforeSearch: (items: [WheelItem], page: Int, highlight: Int?)? = nil
    }

    /// Wedges run lately, newest first, so search can rank them first on ties.
    /// Kept for this launch only.
    private(set) var recentCommands: [WheelCommand] = []

    private func noteUsed(_ item: WheelItem) {
        recentCommands.removeAll { $0 == item.command }
        recentCommands.insert(item.command, at: 0)
        if recentCommands.count > 20 { recentCommands.removeLast() }
    }

    /// The file wheels' wedges for search, each under its wheel's name.
    private static func searchCandidates(_ itemsByKind: [WheelKind: [WheelItem]], available: [WheelKind]) -> [WheelSearchCandidate] {
        available.flatMap { kind in (itemsByKind[kind] ?? []).map { WheelSearchCandidate(item: $0, path: [kind.shortTitle]) } }
    }

    var isInKeyboardMode: Bool { keyboardSession != nil }

    /// Builds the panel and draws it once, invisibly, so the first wheel opens
    /// as quickly as later ones.
    func prepare() {
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    /// Shows `items` around `location`, or swaps them in place if the wheel is
    /// already open (e.g. when ⌥ is added to switch from Convert to Tools).
    /// Either way the wheel starts on its first page.
    /// - Parameters:
    ///   - kind: Which wheel this is, for the ring under it; nil shows no ring.
    ///   - available: The wheels the ring can switch to.
    func present(_ items: [WheelItem], at location: NSPoint, kind: WheelKind? = nil, available: [WheelKind] = []) {
        dismissTask?.cancel()
        let isSwitching = panel.isVisible && model.isPresented
        model.show(items)
        model.highlightedSlot = nil
        model.dragSummary = ""
        model.hint = nil
        model.wheelName = nil
        model.kind = kind
        model.availableKinds = Set(available)
        summarizedURLs = []
        hasHoverReading = false
        clickSound.wheelOpened()
        endAbsorbingDrop()
        cancelDwell()
        updateDropTargets()
        guard !isSwitching else { return }

        let side = WheelGeometry.panelSide
        var frame = NSRect(x: location.x - side / 2, y: location.y - side / 2, width: side, height: side)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }) {
            frame = frame.clamped(to: screen.frame)
        }
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
        model.isPresented = true
    }

    /// Hides the wheel. The short default delay lets a drop that coincides with
    /// the mouse-up reach the panel before it disappears.
    func dismiss(after delay: Duration = .milliseconds(200)) {
        endKeyboardMode()
        cancelDwell()
        hoverRing(nil, urls: [])
        // Files promised to a drop on More or Back that nothing ran on.
        PromisedFiles.shared.wheelDidClose()
        guard panel.isVisible else { return }
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            model.isPresented = false
            model.highlightedSlot = nil
            endAbsorbingDrop()
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    /// The drag that summoned the wheel is over (the button came up, or Esc).
    /// Hides the wheel, unless the files were dropped on More or Back, which
    /// leaves it open to finish with a click or the keys.
    func dragDidEnd() {
        guard !isInKeyboardMode else { return }
        dismiss()
    }

    /// Shows a short instruction in the wheel's label for a moment.
    /// `next`, if given, follows it for as long.
    func showHint(_ text: String, then next: String? = nil) {
        guard model.isPresented, model.hint != text else { return }
        model.hint = text
        hintTask?.cancel()
        hintTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.model.hint = next
            guard next != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.model.hint = nil
        }
    }

    /// Moves the highlight one wedge with the keyboard, over More or Back too
    /// but not empty wedges.
    func step(_ direction: WheelStepDirection) {
        guard model.isPresented, !isAbsorbingDrop else { return }
        guard let next = WheelKeyboardNavigator.step(from: model.highlightedSlot, in: model.slots, direction: direction) else { return }
        setHighlight(next)
    }

    /// Runs the highlighted wedge on `urls`, as if they were dropped on it, and
    /// hides the wheel. On More or Back it turns the page instead, keeping the
    /// highlight there so Return again turns back. Returns whether a wedge ran.
    func confirmHighlighted(with urls: [URL]) -> Bool {
        guard model.isPresented, !isAbsorbingDrop, !urls.isEmpty else { return false }
        guard let slot = model.highlightedSlot, let highlighted = model.highlighted else {
            showHint("Choose a wedge with the arrow keys")
            return false
        }
        guard let item = highlighted.item else {
            turnPage(from: slot)
            return false
        }
        absorbNextDrop()
        noteUsed(item)
        onDrop?(item, urls, NSEvent.modifierFlags, Shelf.activeDragSource?.id)
        return true
    }

    // MARK: Pages

    /// Turns to the page that the More or Back wedge at `slot` leads to. The
    /// highlight stays on that wedge, which now shows Back or More.
    private func turnPage(from slot: Int) {
        guard let target = model.slots[safe: slot], target.isDwellTarget else { return }
        // More and Back share a wedge, so a pointer resting there is now on the
        // other one; it has to leave and come back to turn again.
        let isPointerOnSlot = hasHoverReading && lastHoverWedge == slot
        pageTurnDwell.pageDidTurn(isOnPageTurn: isPointerOnSlot, at: ContinuousClock.now)
        dwellTask?.cancel()
        dwellTask = nil
        if model.dwellingSlot != nil { model.dwellingSlot = nil }
        let wedgeCount = model.slots.count
        switch target {
        case .up:
            model.closeSubwheel()
        case .item(let item):
            model.openSubwheel(of: item)
        default:
            if let page = target.targetPage { model.showPage(page) }
        }
        if model.slots.count != wedgeCount {
            // The wedges moved: highlight afresh from the next pointer reading.
            hasHoverReading = false
            model.highlightedSlot = nil
        }
        updateDropTargets()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// Follows the pointer for the dwell on More and Back: resting there fills
    /// the wedge's ring, and the page turns once it's full.
    private func updateDwell(pointerSlot slot: Int?) {
        let isOnPageTurn = slot.flatMap { model.slots[safe: $0]?.isDwellTarget } ?? false
        let wasPending = pageTurnDwell.isPending
        if pageTurnDwell.update(isOnPageTurn: isOnPageTurn, at: ContinuousClock.now), let slot {
            turnPage(from: slot)
            return
        }
        guard pageTurnDwell.isPending, let slot else {
            cancelDwell(resettingState: false)
            return
        }
        // `@Observable` notifies observers on every assignment, even to an
        // equal value, so this would otherwise re-render every petal on each
        // of the dozens of hover readings a second while resting on the wedge.
        if model.dwellingSlot != slot { model.dwellingSlot = slot }
        guard !wasPending else { return }
        // Pointer readings stop while it rests, so check back on a timer.
        dwellTask = Task { [weak self] in
            try? await Task.sleep(for: PageTurnDwell.delay)
            while let self, !Task.isCancelled, self.pageTurnDwell.isPending {
                self.updateDwell(pointerSlot: slot)
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    private func cancelDwell(resettingState: Bool = true) {
        if resettingState { pageTurnDwell = PageTurnDwell() }
        dwellTask?.cancel()
        dwellTask = nil
        // Called on every hover reading where the pointer isn't on More or
        // Back, i.e. most mouse moves over the wheel, so skip the write (and
        // the observation notification it carries) once it's already nil.
        if model.dwellingSlot != nil { model.dwellingSlot = nil }
    }

    // MARK: Ring

    /// Follows the pointer over the ring; resting on a section opens its wheel.
    func hoverRing(_ kind: WheelKind?, urls: [URL]) {
        // Called on every hover reading, so only a change of section counts.
        guard kind != model.hoveredKind else { return }
        model.hoveredKind = kind
        ringTask?.cancel()
        ringTask = nil
        guard let kind, kind != model.kind else { return }
        ringTask = Task { [weak self] in
            try? await Task.sleep(for: WheelRing.delay)
            guard let self, !Task.isCancelled, model.isPresented, !isAbsorbingDrop else { return }
            switchWheel(to: kind, urls: urls)
        }
    }

    /// Opens another wheel in place, for the drag or the keyboard session
    /// (internal, not private, for tests).
    func switchWheel(to kind: WheelKind, urls: [URL]) {
        guard kind != model.kind, model.availableKinds.contains(kind) else { return }
        ringTask?.cancel()
        ringTask = nil
        if isInKeyboardMode {
            endSearch()
            showKeyboardWheel(kind)
        } else {
            onSwitchWheel?(kind, urls)
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// Tells the drop view where the wedges are and which ones take files.
    private func updateDropTargets() {
        dropView.ringKinds = model.availableKinds
        dropView.geometry = WheelGeometry(wedgeCount: model.slots.count)
        dropView.emptySlots = Set(model.slots.indices.filter { model.slots[$0].isEmpty })
    }

    // MARK: Keyboard mode

    /// Opens a wheel for `urls` (e.g. Finder's selection) that is driven by the
    /// keyboard or clicks instead of a drag: arrows choose, Return runs, Tab or
    /// a trigger tap switches wheels, Esc or a click elsewhere closes. Returns
    /// false when no wheel has anything for these files.
    @discardableResult
    func presentForKeyboard(urls: [URL], at location: NSPoint, sourceShelfID: Shelf.ID? = nil) -> Bool {
        guard let itemsProvider, !urls.isEmpty else { return false }
        var itemsByKind: [WheelKind: [WheelItem]] = [:]
        for kind in WheelCycle.order {
            itemsByKind[kind] = itemsProvider(kind, urls)
        }
        let available = WheelCycle.available { !(itemsByKind[$0] ?? []).isEmpty }
        guard let first = available.first else { return false }

        endKeyboardMode(hidingWheel: true)
        // Always the first wheel in Tab order. The shortcut's own modifiers are
        // usually still down; letting go of them isn't a tap that switches wheels.
        keyboardSession = KeyboardSession(
            urls: urls,
            itemsByKind: itemsByKind,
            available: available,
            kind: first,
            taps: ModifierTapTracker(alreadyHeld: NSEvent.modifierFlags),
            sourceShelfID: sourceShelfID,
            searchCandidates: Self.searchCandidates(itemsByKind, available: available)
        )
        showKeyboardWheel(first, at: location)
        takeKeyboard(hint: KeyboardWheelHint.opening(canSwitch: available.count > 1, hasOptions: hasOptions(first)))
        return true
    }

    /// After files were dropped on More or Back, keeps the wheel open on its
    /// new page as a keyboard wheel for those files, so a click or Return can
    /// finish what the drag started.
    private func holdOpenAfterDrop(of urls: [URL]) {
        // A keyboard wheel that had files dropped on it already has its own.
        guard !isInKeyboardMode else { return }
        var itemsByKind: [WheelKind: [WheelItem]] = [:]
        for kind in WheelCycle.order {
            itemsByKind[kind] = itemsProvider?(kind, urls) ?? []
        }
        let available = WheelCycle.available { !(itemsByKind[$0] ?? []).isEmpty }
        // The wheel showing is the one with exactly these items; no two wheels share any.
        guard let kind = available.first(where: { itemsByKind[$0] == model.items }) else {
            dismiss(after: .zero)
            return
        }
        // The drag's end may already have asked for the wheel to go.
        dismissTask?.cancel()
        keyboardSession = KeyboardSession(
            urls: urls,
            itemsByKind: itemsByKind,
            available: available,
            kind: kind,
            taps: ModifierTapTracker(alreadyHeld: NSEvent.modifierFlags),
            // The drag that dropped on More/Back is still in progress here.
            sourceShelfID: Shelf.activeDragSource?.id,
            searchCandidates: Self.searchCandidates(itemsByKind, available: available)
        )
        updateSummary(for: urls)
        model.wheelName = kind.shortTitle
        takeKeyboard(hint: "Click to run · Esc closes")
    }

    /// Lets the open wheel take keys and clicks for the keyboard session.
    private func takeKeyboard(hint: String) {
        dropView.isKeyboardMode = true
        panel.acceptsKeyboard = true
        panel.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }
        panel.makeKeyAndOrderFront(nil)
        if !panel.isKeyWindow {
            NSApp.activate()
            panel.makeKey()
        }
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // Clicking anywhere else closes the wheel.
                guard let self, self.isInKeyboardMode else { return }
                self.dismiss(after: .zero)
            }
        }
        model.showsBadges = NSEvent.modifierFlags.contains(.command)
        showHint(hint, then: KeyboardWheelHint.search)
    }

    /// Leaves keyboard mode. A drag-triggered wheel calls this with
    /// `hidingWheel` so it starts fresh under the pointer.
    func endKeyboardMode(hidingWheel: Bool = false) {
        guard keyboardSession != nil else { return }
        keyboardSession = nil
        model.search = nil
        model.searchLabels = [:]
        model.showsBadges = false
        dropView.isKeyboardMode = false
        panel.acceptsKeyboard = false
        panel.keyHandler = nil
        model.wheelName = nil
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
        }
        resignKeyObserver = nil
        if panel.isKeyWindow {
            panel.resignKey()
        }
        if hidingWheel {
            dismissTask?.cancel()
            cancelDwell()
            model.isPresented = false
            model.highlightedSlot = nil
            panel.orderOut(nil)
        }
    }

    private func showKeyboardWheel(_ kind: WheelKind, at location: NSPoint? = nil) {
        guard var session = keyboardSession, let items = session.itemsByKind[kind] else { return }
        session.kind = kind
        keyboardSession = session
        present(items, at: location ?? NSPoint(x: panel.frame.midX, y: panel.frame.midY), kind: kind, available: session.available)
        updateSummary(for: session.urls)
        model.wheelName = kind.shortTitle
        // Start on the first wedge so Return does something straight away.
        setHighlight(items.isEmpty ? nil : 0, isMove: false)
        // On switching to it with Tab or a tap; the hint the wheel opened
        // with already mentions ⌥Return.
        if location == nil, hasOptions(kind) {
            showHint(KeyboardWheelHint.options)
        }
    }

    /// Whether `kind`'s wheel in this session has a format with options,
    /// which ⌥Return opens.
    private func hasOptions(_ kind: WheelKind) -> Bool {
        guard kind == .convert, let session = keyboardSession, let items = session.itemsByKind[kind] else { return false }
        return ConversionCatalog.formats(in: items).contains { !OutputOptions(format: $0, urls: session.urls).isEmpty }
    }

    /// The keyboard wheel's keys (internal, not private, for tests).
    func handleKey(_ event: NSEvent) -> Bool {
        guard var session = keyboardSession else { return false }
        if event.type == .flagsChanged {
            model.showsBadges = event.modifierFlags.contains(.command)
            let tapped = session.taps.flagsChanged(event.modifierFlags)
            keyboardSession = session
            // While searching, ⇧ is for capitals, not for switching wheels.
            if let tapped, model.search == nil,
               let kind = TriggerMatcher(triggers: Preferences.shared.triggers).wheel(for: tapped),
               session.available.contains(kind), kind != session.kind {
                showKeyboardWheel(kind)
            }
            return true
        }
        session.taps.keyPressed()
        keyboardSession = session
        if event.modifierFlags.contains(.command) {
            // ⌘F before the badges: F is never a badge (they are 0-9).
            if Self.isFind(event) {
                startSearch(selectingAll: true)
                return true
            }
            return runBadge(event.charactersIgnoringModifiers ?? "", modifiers: event.modifierFlags)
        }
        if let handled = handleSearchKey(event) { return handled }
        switch Int(event.keyCode) {
        case kVK_RightArrow, kVK_DownArrow:
            step(.clockwise)
        case kVK_LeftArrow, kVK_UpArrow:
            step(.counterClockwise)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            runHighlighted(modifiers: event.modifierFlags)
        case kVK_Escape:
            dismiss(after: .zero)
        case kVK_Tab:
            if let next = WheelCycle.next(after: session.kind, in: session.available, backwards: event.modifierFlags.contains(.shift)) {
                showKeyboardWheel(next)
            }
        default:
            return false
        }
        return true
    }

    // MARK: Search

    /// ⌘F, by the character it types, so it follows the keyboard layout.
    static func isFind(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "f"
    }

    /// Keys for the search: typing starts or extends it, Backspace and Esc
    /// take it back. Nil lets the wheel handle the key (arrows, Return, Tab).
    private func handleSearchKey(_ event: NSEvent) -> Bool? {
        let typed = event.characters ?? ""
        let isPlain = event.modifierFlags.isDisjoint(with: [.control, .option, .command])
        guard model.search != nil else {
            guard isPlain, WheelSearchQuery.accepts(typed, starting: true) else { return nil }
            startSearch(selectingAll: false)
            typeInSearch(typed)
            return true
        }
        switch Int(event.keyCode) {
        case kVK_Escape:
            endSearch()
            return true
        case kVK_Delete:
            model.search?.deleteBackward()
            if model.search?.isEmpty ?? true { endSearch() } else { applySearch() }
            return true
        case kVK_Tab:
            endSearch()
            return nil
        default:
            guard isPlain, WheelSearchQuery.accepts(typed, starting: false) else { return nil }
            typeInSearch(typed)
            return true
        }
    }

    /// Opens the search bar over the wheel, or with `selectingAll` selects
    /// what it holds, so the next letter replaces it.
    private func startSearch(selectingAll: Bool) {
        guard var session = keyboardSession else { return }
        if model.search == nil {
            session.beforeSearch = (model.items, model.page, model.highlightedSlot)
            keyboardSession = session
            model.search = WheelSearchQuery()
            hintTask?.cancel()
            model.hint = nil
        }
        if selectingAll { model.search?.selectAll() }
        applySearch()
    }

    private func typeInSearch(_ characters: String) {
        model.search?.type(characters)
        applySearch()
    }

    /// Shows the matches as the wedges, best first, the first highlighted.
    /// With nothing typed yet the wheel stays as it was.
    private func applySearch() {
        guard let session = keyboardSession, let query = model.search else { return }
        if query.isEmpty, let before = session.beforeSearch {
            model.show(before.items)
            model.showPage(before.page)
            model.searchLabels = [:]
        } else {
            let results = WheelSearch.results(for: query.text, in: session.searchCandidates, recent: recentCommands)
            model.show(results.map(\.item))
            model.searchLabels = Dictionary(results.map { ($0.item.command, $0.label) }, uniquingKeysWith: { first, _ in first })
        }
        updateDropTargets()
        setHighlight(model.items.isEmpty ? nil : 0, isMove: false)
    }

    /// Closes the search and puts the wheel back as it was.
    private func endSearch() {
        guard var session = keyboardSession, model.search != nil else { return }
        model.search = nil
        model.searchLabels = [:]
        let before = session.beforeSearch
        if let before {
            model.show(before.items)
            model.showPage(before.page)
        }
        session.beforeSearch = nil
        keyboardSession = session
        updateDropTargets()
        setHighlight(before?.highlight ?? (model.items.isEmpty ? nil : 0), isMove: false)
    }

    /// ⌘ and a wedge's number: runs it as Return would, or turns the page for 0.
    private func runBadge(_ key: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard let slot = WheelBadges.slot(forKey: key, in: model.slots) else { return false }
        setHighlight(slot)
        runHighlighted(modifiers: modifiers)
        return true
    }

    /// Runs the highlighted wedge, or turns the page when it's More or Back.
    private func runHighlighted(modifiers: NSEvent.ModifierFlags? = nil) {
        guard let session = keyboardSession, let slot = model.highlightedSlot, let highlighted = model.highlighted else { return }
        guard let item = highlighted.item else {
            turnPage(from: slot)
            return
        }
        let modifiers = session.taps.chosen(modifiers ?? NSEvent.modifierFlags)
        noteUsed(item)
        dismiss(after: .zero)
        onDrop?(item, session.urls, modifiers, session.sourceShelfID)
    }

    /// Hides the wheel but keeps its panel, invisible, centred under the pointer
    /// so the user's mouse-up drops the files here, where nothing happens,
    /// instead of on whatever is underneath. Ends when the drop arrives or the
    /// drag ends (`dismiss`).
    private func absorbNextDrop() {
        dismissTask?.cancel()
        isAbsorbingDrop = true
        cancelDwell()
        model.isPresented = false
        model.highlightedSlot = nil
        dropView.isAbsorbingDrop = true
        // Windows let drags pass through fully transparent pixels, so keep a
        // nearly invisible fill over the whole panel.
        dropView.wantsLayer = true
        dropView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        followTask?.cancel()
        followTask = Task { [weak self] in
            while let self, self.isAbsorbingDrop, !Task.isCancelled {
                let location = NSEvent.mouseLocation
                let side = self.panel.frame.width
                self.panel.setFrameOrigin(NSPoint(x: location.x - side / 2, y: location.y - side / 2))
                try? await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    private func endAbsorbingDrop() {
        guard isAbsorbingDrop else { return }
        isAbsorbingDrop = false
        followTask?.cancel()
        followTask = nil
        dropView.isAbsorbingDrop = false
        dropView.layer?.backgroundColor = nil
    }

    /// Highlights the wedge at `slot`; an empty wedge or nil clears the highlight.
    /// `isMove` is false when the wheel picks the wedge rather than the user, which never clicks.
    private func setHighlight(_ slot: Int?, isMove: Bool = true) {
        let slot = slot.flatMap { model.slots[safe: $0]?.isEmpty == false ? $0 : nil }
        // Two different wedges can both resolve to the same highlight (e.g.
        // two empty placeholders both map to nil), and `@Observable` notifies
        // observers even on an equal assignment, so guard here rather than
        // just on the raw wedge index the callers already compare against.
        guard slot != model.highlightedSlot else { return }
        if slot != nil {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        model.highlightedSlot = slot
        clickSound.highlightMoved(to: slot, isMove: isMove)
    }

    /// Summarises the dragged files for the hub: the size of a single file (or of
    /// several), falling back to a count when folders are involved.
    private func updateSummary(for urls: [URL]) {
        guard !urls.isEmpty, urls != summarizedURLs else { return }
        summarizedURLs = urls
        let count = urls.count == 1 ? "1 item" : "\(urls.count) items"
        // Promised files have no size until they arrive.
        guard !PromisedFiles.arePlaceholders(urls), let bytes = FileActions.totalFileSize(of: urls) else {
            model.dragSummary = count
            return
        }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        model.dragSummary = urls.count == 1 ? size : "\(urls.count) · \(size)"
    }

    private func makePanel() -> WheelPanel {
        let side = WheelGeometry.panelSide
        let panel = WheelPanel(
            contentRect: NSRect(x: 0, y: 0, width: side, height: side),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true

        dropView.onHover = { [weak self] wedge, urls in
            guard let self else { return }
            updateSummary(for: urls)
            updateDwell(pointerSlot: wedge)
            guard !hasHoverReading || wedge != lastHoverWedge else { return }
            // The first reading is where the wheel opened or changed under the pointer.
            let isMove = hasHoverReading
            hasHoverReading = true
            lastHoverWedge = wedge
            setHighlight(wedge, isMove: isMove)
        }
        dropView.onDrop = { [weak self] wedge, urls in
            guard let self, let slot = model.slots[safe: wedge] else { return }
            switch slot {
            case .item(let item):
                noteUsed(item)
                dismiss(after: .zero)
                onDrop?(item, urls, NSEvent.modifierFlags, Shelf.activeDragSource?.id)
            case .more, .back, .up:
                // Nothing runs; the wheel stays open on the other page.
                turnPage(from: wedge)
                setHighlight(wedge)
                holdOpenAfterDrop(of: urls)
            case .empty:
                break
            }
        }
        dropView.onRingHover = { [weak self] kind, urls in
            self?.hoverRing(kind, urls: urls)
        }
        dropView.onRingDrop = { [weak self] kind, urls in
            guard let self else { return }
            // Nothing runs; that wheel stays open to finish with a click.
            switchWheel(to: kind, urls: urls)
            if model.kind == kind { holdOpenAfterDrop(of: urls) }
        }
        dropView.onRingClick = { [weak self] kind in
            guard let self, isInKeyboardMode else { return }
            switchWheel(to: kind, urls: [])
        }
        dropView.onAbsorbedDrop = { [weak self] in
            self?.dismiss(after: .zero)
        }
        dropView.onPointerMoved = { [weak self] wedge in
            guard let self, isInKeyboardMode else { return }
            updateDwell(pointerSlot: wedge)
            guard !hasHoverReading || wedge != lastHoverWedge else { return }
            hasHoverReading = true
            lastHoverWedge = wedge
            if let wedge, model.slots[safe: wedge]?.isEmpty == false { setHighlight(wedge) }
        }
        dropView.onClick = { [weak self] wedge in
            guard let self, isInKeyboardMode else { return }
            guard let wedge, let slot = model.slots[safe: wedge] else {
                dismiss(after: .zero)
                return
            }
            // An empty wedge belongs to the wheel but does nothing.
            guard !slot.isEmpty else { return }
            setHighlight(wedge)
            runHighlighted()
        }

        // Size the container first: autoresizing can't grow a subview from a zero-sized superview.
        dropView.frame = NSRect(x: 0, y: 0, width: side, height: side)
        let hostingView = NSHostingView(rootView: WheelView(model: model).followsTransparencySetting())
        hostingView.sizingOptions = []
        hostingView.frame = dropView.bounds
        hostingView.autoresizingMask = [.width, .height]
        dropView.addSubview(hostingView)
        panel.contentView = dropView
        return panel
    }
}

/// The wheel's window. It only takes keyboard focus in keyboard mode, so a
/// wheel shown mid-drag never takes focus from the app being dragged from.
final class WheelPanel: NSPanel {
    var acceptsKeyboard = false
    /// Return true when the key or modifier event was handled.
    var keyHandler: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { acceptsKeyboard }

    /// ⌘ with a number reaches the wheel before any menu shortcut does.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if acceptsKeyboard, event.modifierFlags.contains(.command), keyHandler?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) != true {
            super.keyDown(with: event)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        if keyHandler?(event) != true {
            super.flagsChanged(with: event)
        }
    }
}

/// Container view that receives the file drag and hit-tests it against the
/// wedges; in keyboard mode it also handles hover and clicks.
final class WheelDropView: NSView {
    var geometry = WheelGeometry(wedgeCount: 0)
    /// Wedges that are only placeholders on a paged wheel; files can't be dropped there.
    var emptySlots: Set<Int> = []
    /// The wheels the ring can switch to; empty while there's no ring.
    var ringKinds: Set<WheelKind> = []
    var onRingHover: ((WheelKind?, [URL]) -> Void)?
    var onRingDrop: ((WheelKind, [URL]) -> Void)?
    var onRingClick: ((WheelKind) -> Void)?
    var onHover: ((Int?, [URL]) -> Void)?
    var onDrop: ((Int, [URL]) -> Void)?
    /// While set, any drop is accepted and discarded (see `absorbNextDrop`).
    var isAbsorbingDrop = false
    var onAbsorbedDrop: (() -> Void)?
    /// Set while the wheel was opened from the keyboard rather than a drag.
    var isKeyboardMode = false
    var onPointerMoved: ((Int?) -> Void)?
    /// Called with the clicked wedge, or nil for a click outside the wedges.
    var onClick: ((Int?) -> Void)?
    /// The dragged files, read once when the drag enters and reused for every
    /// hover update, so a file drag moving over the wheel doesn't hit the
    /// pasteboard on every mouse move (AppKit calls `draggingUpdated` on each
    /// one, and the dragged files don't change while it's hovering).
    private var hoveredFileURLs: [URL] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL] + PromisedFiles.promiseTypes)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        hoveredFileURLs = isAbsorbingDrop ? [] : fileURLs(in: sender)
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !isAbsorbingDrop else { return .copy }
        let wedge = wedge(for: sender)
        let ringKind = ringKind(atWindowPoint: sender.draggingLocation)
        onHover?(wedge, hoveredFileURLs)
        onRingHover?(ringKind, hoveredFileURLs)
        return wedge == nil && ringKind == nil ? [] : .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        guard !isAbsorbingDrop else { return }
        hoveredFileURLs = []
        onHover?(nil, [])
        onRingHover?(nil, [])
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        if isAbsorbingDrop {
            // The wedge already ran from the keyboard; swallow the drop, but
            // take any files it promises, which that wedge is waiting for.
            receivePromisedFiles(fileURLs(in: sender), from: sender)
            onAbsorbedDrop?()
            return true
        }
        let urls = fileURLs(in: sender)
        if let kind = ringKind(atWindowPoint: sender.draggingLocation), !urls.isEmpty {
            receivePromisedFiles(urls, from: sender)
            onRingDrop?(kind, urls)
            return true
        }
        guard let wedge = wedge(for: sender), !urls.isEmpty else { return false }
        receivePromisedFiles(urls, from: sender)
        onDrop?(wedge, urls)
        return true
    }

    /// The drop is the only time the source app writes promised files, so
    /// receiving starts here, before the wedge runs (see `PromisedFiles`).
    private func receivePromisedFiles(_ urls: [URL], from info: any NSDraggingInfo) {
        guard PromisedFiles.arePlaceholders(urls) else { return }
        PromisedFiles.shared.receive(from: info.draggingPasteboard)
    }

    /// The wedge under a drag, if it takes files.
    private func wedge(for info: any NSDraggingInfo) -> Int? {
        wedge(atWindowPoint: info.draggingLocation).flatMap { emptySlots.contains($0) ? nil : $0 }
    }

    private func wedge(atWindowPoint windowPoint: NSPoint) -> Int? {
        let point = convert(windowPoint, from: nil)
        return geometry.wedge(at: point, center: CGPoint(x: bounds.midX, y: bounds.midY))
    }

    /// The ring's section under a point, if its wheel has anything to show.
    private func ringKind(atWindowPoint windowPoint: NSPoint) -> WheelKind? {
        let point = convert(windowPoint, from: nil)
        let kind = WheelRing.kind(at: point, center: CGPoint(x: bounds.midX, y: bounds.midY))
        return kind.flatMap { ringKinds.contains($0) ? $0 : nil }
    }

    // MARK: Keyboard mode pointer handling

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Take clicks before the SwiftUI content; drags are unaffected.
        guard isKeyboardMode else { return super.hitTest(point) }
        return frame.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        guard isKeyboardMode else { return }
        onPointerMoved?(wedge(atWindowPoint: event.locationInWindow))
        onRingHover?(ringKind(atWindowPoint: event.locationInWindow), [])
    }

    override func mouseDown(with event: NSEvent) {
        guard isKeyboardMode else {
            super.mouseDown(with: event)
            return
        }
        if let kind = ringKind(atWindowPoint: event.locationInWindow) {
            onRingClick?(kind)
            return
        }
        onClick?(wedge(atWindowPoint: event.locationInWindow))
    }

    /// The dragged files' URLs, or placeholders for promised files.
    private func fileURLs(in info: any NSDraggingInfo) -> [URL] {
        PromisedFiles.draggedFiles(on: info.draggingPasteboard)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

extension NSRect {
    /// This rect moved (not resized) so that it lies inside `bounds` where possible.
    func clamped(to bounds: NSRect) -> NSRect {
        var rect = self
        rect.origin.x = Swift.min(Swift.max(rect.minX, bounds.minX), bounds.maxX - rect.width)
        rect.origin.y = Swift.min(Swift.max(rect.minY, bounds.minY), bounds.maxY - rect.height)
        return rect
    }
}
