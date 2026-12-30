import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let shelves = ShelfManager()
    private let wheel = WheelController()
    private let dragMonitor = DragMonitor(preferences: .shared)
    private var hasShownMoreFormatsHint = false
    private var emptyShortcutPresses: [ShortcutAction: RepeatedEmptyPress] = [:]
    private let firstRunWindows = FirstRunWindows(
        startUpdater: { Updater.shared.start() },
        showTour: { TourWindowController.presentIfNeeded() }
    )
    private lazy var wheelService = WheelService { [weak self] urls in self?.openRequestedWheel(for: urls) }
    /// What the drag was over when its wheel opened; nil for a wheel opened
    /// without one, or over nothing to save in.
    private var dropPlace: DropPlace?

    /// Files that arrived before the launch had finished; nil once it has.
    private var filesToOpenAfterLaunch: [URL]? = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Set either way: launched without the bundle's LSUIElement (e.g.
        // `swift run`), the app would be in the Dock.
        NSApp.setActivationPolicy(DockIcon.policy(shown: Preferences.shared.showsDockIcon))

        wheel.onDrop = { [weak self] item, urls, modifiers, sourceShelfID in
            self?.perform(item.command, on: urls, modifiers: modifiers, sourceShelfID: sourceShelfID)
        }
        ConversionRunner.shared.onSaved = { [weak self] urls, sourceShelfID in
            self?.shelves.addConversionResults(urls, sourceShelfID: sourceShelfID)
        }
        ConversionRunner.shared.onJobSaved = { urls in
            WatchedFolders.shared.noteOutputs(urls)
        }
        EditorWindowController.onSaved = { [weak self] urls, sourceShelfID in
            WatchedFolders.shared.noteOutputs(urls)
            self?.shelves.addConversionResults(urls, sourceShelfID: sourceShelfID)
        }
        WatchedFolders.shared.onArrival = { [weak self] urls, folder in
            guard let self else { return }
            let shelf = self.shelves.addArrivals(urls, fromWatchedFolder: folder.id)
            ConversionRunner.shared.unattended {
                folder.action.run(on: urls, sourceShelfID: shelf.id)
            }
        }
        SavedFilesActions.onUndone = { [weak self] urls in self?.shelves.forget(urls) }
        IntentShelves.manager = shelves
        StorageModel.shared.beforeQuitting = { [weak self] in
            self?.shelves.stopSaving()
        }
        wheel.itemsProvider = { [weak self] kind, urls in
            self?.items(for: kind, urls: urls) ?? []
        }
        wheel.onSwitchWheel = { [weak self] kind, urls in
            self?.showWheel(kind, at: NSEvent.mouseLocation, for: urls)
            self?.dragMonitor.wheelDidSwitch(to: kind)
        }
        GlobalHotKeys.shared.onPress = { [weak self] action in
            switch action {
            case .openWheel: self?.openWheelForSelection()
            case .repeatConversion: self?.repeatLastConversion()
            case .addToShelf: self?.addFinderSelectionToShelf()
            case .toggleShelves: self?.shelves.toggleHiddenOrOpenShelf()
            }
        }
        GlobalHotKeys.shared.register(Preferences.shared.shortcuts)
        dragMonitor.onTrigger = { [weak self] kind, location, urls in
            self?.noteDropPlace(at: location)
            self?.showWheel(kind, at: location, for: urls)
        }
        dragMonitor.onDragEnded = { [weak self] in
            self?.wheel.dragDidEnd()
            PromisedFiles.shared.dragDidEnd()
        }
        dragMonitor.onStep = { [weak self] direction in
            self?.wheel.step(direction)
        }
        dragMonitor.onArrowsBlocked = { [weak self] in
            self?.wheel.showHint("Let go of ⌃ or ⌘, then use the arrow keys")
        }
        dragMonitor.onConfirm = { [weak self] urls in
            self?.wheel.confirmHighlighted(with: urls) ?? false
        }
        wheel.prepare()
        // Detecting tools also starts learning ffmpeg's encoders in the
        // background, so the first wheel knows whether to offer WebP.
        _ = ExternalTools.current
        dragMonitor.start()
        if Preferences.shared.restoresShelves {
            shelves.restoreSavedShelves()
        }
        PromisedFiles.shared.start(shelved: shelves.openShelves.flatMap { $0.items.map(\.url) })
        ShareCleaning.sweep()
        WatchedFolders.shared.start()
        TourWindowController.tidyUpPracticeFiles()
        firstRunWindows.launched(
            isOrdinaryLaunch: notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        )
        // Last, once everything is ready: a request that opened OpenShelf can
        // arrive as soon as this is set.
        NSApp.servicesProvider = wheelService
        // macOS otherwise lists a new or updated app's services at the next login.
        NSUpdateDynamicServices()
        let files = filesToOpenAfterLaunch ?? []
        filesToOpenAfterLaunch = nil
        if !files.isEmpty { openRequestedWheel(for: files) }
    }

    /// Files dropped on OpenShelf's icon, in the Dock or in Finder, open a
    /// wheel for them at the pointer. macOS opens OpenShelf when it isn't
    /// running, and then hands them over before the launch has finished.
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = WheelService.existingFiles(in: urls)
        guard !files.isEmpty else { return }
        if filesToOpenAfterLaunch != nil {
            filesToOpenAfterLaunch?.append(contentsOf: files)
        } else {
            openRequestedWheel(for: files)
        }
    }

    /// Opens a wheel for files that Finder or the Dock sent, which may also be
    /// what opened OpenShelf.
    private func openRequestedWheel(for urls: [URL]) {
        firstRunWindows.serviceRequested()
        openKeyboardWheel(for: urls, at: NSEvent.mouseLocation)
    }

    func applicationWillTerminate(_ notification: Notification) {
        shelves.saveNow()
    }

    /// Opening OpenShelf again (from Finder, Spotlight or the Dock) shows
    /// Settings, so it can be reached when the menu bar icon is out of sight:
    /// behind the notch or in the menu bar's overflow.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return false
    }

    /// Opens a keyboard-driven wheel for the selected shelf items or, when no
    /// shelf has focus with a selection, the files selected in Finder.
    func openWheelForSelection() {
        let location = NSEvent.mouseLocation
        guard let selection = selection(for: .openWheel, near: location) else { return }
        openKeyboardWheel(for: selection.urls, at: location, sourceShelfID: selection.shelfID)
    }

    /// Does the last conversion again, to the same selection a wheel would
    /// open for.
    func repeatLastConversion() {
        let location = NSEvent.mouseLocation
        let repeating = RepeatConversion.shared
        guard repeating.last != nil else {
            // No need to ask Finder, or for permission to.
            if case .refuse(let toast) = repeating.plan(for: [], tools: .current) {
                ToastController.shared.show(toast, near: location, for: .seconds(2))
            }
            return
        }
        guard let selection = selection(for: .repeatConversion, near: location) else { return }
        switch repeating.plan(for: selection.urls, tools: .current) {
        case .refuse(let toast):
            ToastController.shared.show(toast, near: location, for: .seconds(2))
        case .convert(let urls, let choice, let skipped):
            // Another video has its own start and end, so ask as the wheel does.
            if GIFTrimView.opens(for: urls, to: choice.format, option: false, asksFirst: Preferences.shared.trimsVideoBeforeGIF) {
                GIFTrimView.present(urls[0], near: location, sourceShelfID: selection.shelfID)
                return
            }
            ConversionRunner.shared.convert(urls, to: choice.format, settings: choice.settings, copies: choice.copies, skipped: skipped, near: location, sourceShelfID: selection.shelfID)
        }
    }

    /// The selected shelf items, with the shelf they're on, or, when no shelf
    /// has focus with a selection, the files selected in Finder; nil after
    /// saying why there are none.
    private func selection(for action: ShortcutAction, near location: NSPoint) -> (urls: [URL], shelfID: Shelf.ID?)? {
        let keySelection = shelves.keyShelfSelection
        let source = WheelSelectionSource.choose(
            keyShelfSelection: keySelection,
            recentShelfSelection: shelves.recentShelfSelection,
            isOpenShelfFrontmost: NSApp.isActive
        )
        guard case .shelf(let urls) = source else {
            return finderSelection(for: action, near: location).map { ($0, nil) }
        }
        emptyShortcutPresses[action]?.reset()
        // Whichever selection `choose` picked names the shelf it came from.
        let sourceShelf = (keySelection == urls) ? shelves.keyShelf : shelves.recentShelf
        return (urls, sourceShelf?.id)
    }

    /// Looks under the pointer before a drag's wheel covers it.
    private func noteDropPlace(at location: NSPoint) {
        switch dragMonitor.place(at: location) {
        case .place(let place): dropPlace = place
        // Another trigger, tapped over the wheel that's already open.
        case .ownWindow where wheel.model.isPresented: break
        case .ownWindow, .elsewhere: dropPlace = nil
        }
    }

    private func openKeyboardWheel(for urls: [URL], at location: NSPoint, sourceShelfID: Shelf.ID? = nil) {
        dropPlace = nil
        if wheel.presentForKeyboard(urls: urls, at: location, sourceShelfID: sourceShelfID) {
            TourProgress.shared.record(.keyboardWheelOpened(urls))
        } else {
            ToastController.shared.show(Toast(systemImage: "nosign", title: "Nothing to do with these files"), near: location)
        }
    }

    /// Adds the files selected in Finder to the most recently used shelf, or
    /// to a new one at the pointer when none is open.
    func addFinderSelectionToShelf() {
        guard let urls = finderSelection(for: .addToShelf, near: NSEvent.mouseLocation) else { return }
        perform(shelves.hasShelves ? .addToShelf : .newShelf, on: urls)
    }

    /// The files selected in Finder, or nil after saying why there are none.
    /// - Parameter action: The shortcut that asked. Pressing it again while
    ///   nothing is selected opens Settings.
    private func finderSelection(for action: ShortcutAction, near location: NSPoint) -> [URL]? {
        let outcome = FinderSelection.resolve(frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) {
            try FinderSelection.fetchFromFinder()
        }
        if outcome != .noSelection && outcome != .finderNotFrontmost {
            emptyShortcutPresses[action]?.reset()
        } else if emptyShortcutPresses[action, default: RepeatedEmptyPress()].record(at: .now) {
            SettingsWindowController.shared.show()
            return nil
        }
        if case .files(let urls) = outcome { return urls }
        if let toast = FinderSelection.toast(for: outcome, shortcut: Preferences.shared.shortcut(for: action)) {
            ToastController.shared.show(toast, near: location, for: .seconds(outcome == .notPermitted ? 5 : 2))
        }
        if outcome == .notPermitted, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    private func showWheel(_ kind: WheelKind, at location: NSPoint, for urls: [URL]) {
        // A drag always gets a fresh wheel under the pointer.
        wheel.endKeyboardMode(hidingWheel: true)
        let tools = ExternalTools.current
        let items = items(for: kind, urls: urls, tools: tools)
        if kind == .convert,
           let tool = MissingToolAdvice.blockingTool(for: urls, formats: ConversionCatalog.formats(in: items), tools: tools) {
            // A lone ZIP wedge would suggest that's all OpenShelf can do with an
            // MKV or a PowerPoint deck; say what's missing instead.
            wheel.dismiss(after: .zero)
            ToastController.shared.show(MissingToolAdvice.toast(for: urls, needing: tool, tools: tools), near: location, for: .seconds(4))
            return
        }
        guard !items.isEmpty else {
            wheel.dismiss(after: .zero)
            if kind == .tools, FileTool.needsConversionForTools(urls) {
                // MKV, WebM, AVI and friends convert fine but can't be edited directly.
                let convertKeys = TriggerKey.describe(Preferences.shared.trigger(for: .convert))
                ToastController.shared.show(
                    FileTool.convertFirstToast(for: urls, convertKeys: convertKeys, tools: tools),
                    near: location,
                    for: .seconds(3)
                )
                return
            }
            let title = kind == .convert ? "No conversions for this file" : "No tools for this file yet"
            ToastController.shared.show(Toast(systemImage: "nosign", title: title), near: location)
            return
        }
        wheel.present(items, at: location, kind: kind, available: availableWheels(besides: kind, for: urls, tools: tools))
        TourProgress.shared.record(.wheelOpened(kind, urls))
        if kind == .convert, !hasShownMoreFormatsHint,
           let hint = MissingToolAdvice.moreFormatsHint(for: urls, tools: tools) {
            // Once per launch: OpenShelf stays open for days, so this is an
            // occasional pointer to Settings, not something seen on every drag.
            hasShownMoreFormatsHint = true
            wheel.showHint(hint)
        }
    }

    /// The wheels the ring can open for `urls`: the one showing, and the others
    /// that have something for these files.
    private func availableWheels(besides current: WheelKind, for urls: [URL], tools: ExternalTools) -> [WheelKind] {
        WheelCycle.available { kind in
            guard kind != current else { return true }
            let items = items(for: kind, urls: urls, tools: tools)
            guard kind == .convert else { return !items.isEmpty }
            // A lone ZIP wedge isn't worth switching to; see `showWheel`.
            let formats = ConversionCatalog.formats(in: items)
            return !items.isEmpty && MissingToolAdvice.blockingTool(for: urls, formats: formats, tools: tools) == nil
        }
    }

    private func items(for kind: WheelKind, urls: [URL], tools: ExternalTools = .current) -> [WheelItem] {
        switch kind {
        case .convert:
            // Without the formats hidden in Settings → Wheels.
            WheelOrdering.formats(
                Preferences.shared.hiddenWheelFormats.filter(ConversionCatalog.formats(for: urls, tools: tools), for: urls),
                for: urls
            ).map(WheelItem.convert)
        case .tools:
            // Without the tools hidden in Settings → Wheels.
            WheelOrdering.tools(Preferences.shared.hiddenWheelTools.filter(FileTool.available(for: urls), for: urls), for: urls).map(WheelItem.tool)
        case .actions:
            FileAction.wheelActions(hasShelves: shelves.hasShelves).map(WheelItem.action)
        }
    }

    /// Runs a wedge. With ⌥ held, a format with output settings opens them
    /// for this conversion first (see `ConvertOptionsView`). One video to
    /// GIF opens its trimmer, which has them too (see `GIFTrimView`).
    /// - Parameter sourceShelfID: The shelf `urls` were dragged or selected
    ///   from, if any; a conversion or tool's results are added back to it.
    private func perform(_ command: WheelCommand, on urls: [URL], modifiers: NSEvent.ModifierFlags, sourceShelfID: Shelf.ID?) {
        // Asked for straight away, in case the window is closed meanwhile.
        var folder: Task<DropPlace.Folder, Never>?
        if case .convert = command, let place = dropPlace { folder = Task { await place.folder() } }
        guard PromisedFiles.arePlaceholders(urls) else {
            run(command, on: urls, modifiers: modifiers, sourceShelfID: sourceShelfID, into: folder)
            return
        }
        // Files promised by Photos, Mail or Safari: wait for them to arrive.
        PromisedFiles.shared.deliver(urls, near: NSEvent.mouseLocation) { [weak self] received in
            var received = received
            if case .action = command {
                // A shelf, the clipboard or AirDrop needs them after the
                // received files are cleaned away.
                received = PromisedFiles.shared.keep(received)
            }
            self?.run(command, on: received, modifiers: modifiers, sourceShelfID: sourceShelfID, into: folder)
        }
    }

    private func run(_ command: WheelCommand, on urls: [URL], modifiers: NSEvent.ModifierFlags, sourceShelfID: Shelf.ID?, into folder: Task<DropPlace.Folder, Never>?) {
        TourProgress.shared.record(.ran(command, urls, option: modifiers.contains(.option)))
        switch command {
        case .action(let action):
            perform(action, on: urls)
        case .convert(let format):
            let option = modifiers.contains(.option)
            if GIFTrimView.opens(for: urls, to: format, option: option, asksFirst: Preferences.shared.trimsVideoBeforeGIF) {
                GIFTrimView.present(urls[0], sourceShelfID: sourceShelfID, into: folder)
                return
            }
            if option, ConvertOptionsView.present(urls, to: format, sourceShelfID: sourceShelfID, into: folder) { return }
            ConversionRunner.shared.convert(urls, to: format, into: folder, sourceShelfID: sourceShelfID)
        case .tool(let tool):
            ToolLauncher.open(tool, with: urls, sourceShelfID: sourceShelfID)
        case .splitImage(let parts):
            ToolLauncher.splitImages(urls, into: parts, sourceShelfID: sourceShelfID)
        }
    }

    private func perform(_ action: FileAction, on urls: [URL]) {
        let toasts = ToastController.shared
        let count = urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) files"
        switch action {
        case .newShelf:
            shelves.newShelf(with: urls)
        case .addToShelf:
            shelves.addToRecentShelf(urls)
            toasts.show(Toast(systemImage: "tray.full", title: "Added to shelf", subtitle: count))
        case .share:
            SharePicker.shared.show(urls)
        case .copy:
            FileActions.copyFiles(urls)
            toasts.show(Toast(systemImage: "doc.on.doc", title: "Copied \(count)", subtitle: "Paste in Finder to make a copy"))
        case .move:
            guard let result = FileActions.moveWithPrompt(urls), result.movedCount > 0 else { return }
            shelves.relocate(result.moves)
            let moved = result.movedCount == 1 ? "1 file" : "\(result.movedCount) files"
            toasts.show(Toast(systemImage: "folder", title: "Moved \(moved)", subtitle: "to \(result.destination.lastPathComponent)"))
        case .copyPath:
            FileActions.copyPaths(urls)
            toasts.show(Toast(systemImage: "link", title: urls.count == 1 ? "Copied path" : "Copied \(urls.count) paths", subtitle: urls.count == 1 ? urls[0].path : nil))
        case .terminal:
            FileActions.openInTerminal(urls)
        }
    }
}
