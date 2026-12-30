import AppKit
import Observation

/// Creates shelves, keeps track of which one was used most recently, and saves
/// them so they come back after a relaunch.
@MainActor
@Observable
final class ShelfManager {
    /// Ordered from least to most recently used.
    private var controllers: [ShelfWindowController] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private let storeURL: URL
    @ObservationIgnored private var isSaving = true
    /// The shelf each watched folder's new files go on, while it's open.
    @ObservationIgnored private var watchedFolderShelves: [WatchedFolder.ID: Shelf.ID] = [:]

    /// Whether Hide Shelves has put every shelf out of sight. They stay open,
    /// with their files and places, until Show Shelves; a relaunch shows them.
    private(set) var areHidden = false

    init(storeURL: URL = ShelfStore.defaultURL) {
        self.storeURL = storeURL
    }

    var hasShelves: Bool { !controllers.isEmpty }

    /// Open shelves, most recently used first, for the menu-bar menu.
    var openShelves: [Shelf] { controllers.reversed().map(\.shelf) }

    /// The selected files of the shelf that has keyboard focus, or nil when none has.
    var keyShelfSelection: [URL]? {
        keyShelf?.selectedItems.map(\.url)
    }

    /// The selected files of the most recently used shelf. None while shelves
    /// are hidden, so the wheel shortcut doesn't act on files out of sight.
    var recentShelfSelection: [URL] {
        guard !areHidden else { return [] }
        return controllers.last?.shelf.selectedItems.map(\.url) ?? []
    }

    /// The shelf with keyboard focus, or nil when none has one (always nil
    /// while shelves are hidden).
    var keyShelf: Shelf? {
        guard !areHidden else { return nil }
        return controllers.first { $0.window?.isKeyWindow == true }?.shelf
    }

    /// The most recently used shelf, or nil when none is open.
    var recentShelf: Shelf? { controllers.last?.shelf }

    /// Puts every shelf out of sight, edge tabs too, keeping each as it is.
    func hideAll() {
        guard hasShelves else { return }
        areHidden = true
        for controller in controllers {
            controller.setUserHidden(true)
        }
    }

    /// Brings hidden shelves back as they were: where they were, and those
    /// tucked behind an edge still tucked there, as their tabs.
    func unhideAll() {
        guard areHidden else { return }
        areHidden = false
        for controller in controllers {
            controller.setUserHidden(false)
        }
    }

    /// The menu's single Hide Shelves / Show Shelves item.
    func toggleHidden() {
        areHidden ? unhideAll() : hideAll()
    }

    /// The Show or Hide Shelves shortcut: the menu's item, or a new, empty
    /// shelf at the pointer when there is none to show.
    func toggleHiddenOrOpenShelf(near location: NSPoint = NSEvent.mouseLocation) {
        if hasShelves {
            toggleHidden()
        } else {
            newShelf(near: location)
        }
    }

    /// Showing one shelf, from the menu, brings the others back too.
    func show(_ shelf: Shelf) {
        unhideAll()
        controllers.first { $0.shelf === shelf }?.bringForward(focus: true)
    }

    /// A new shelf while shelves are hidden brings them all back with it.
    @discardableResult
    func newShelf(with urls: [URL] = [], near location: NSPoint = NSEvent.mouseLocation) -> Shelf {
        unhideAll()
        return makeShelf(with: urls, near: location)
    }

    /// Opens a shelf without changing whether shelves are hidden: while they
    /// are, it joins them out of sight.
    private func makeShelf(with urls: [URL], near location: NSPoint) -> Shelf {
        let shelf = Shelf()
        shelf.add(urls)
        open(ShelfWindowController(shelf: shelf, near: location))
        return shelf
    }

    /// Adding files while shelves are hidden brings them all back, so the
    /// files land somewhere they can be seen.
    func addToRecentShelf(_ urls: [URL]) {
        guard let recent = controllers.last else {
            newShelf(with: urls)
            return
        }
        unhideAll()
        recent.shelf.add(urls)
        recent.present()
    }

    /// Puts files that just arrived in a watched folder on that folder's
    /// shelf, sliding it out if it's hidden at an edge, or on a new shelf
    /// when the folder doesn't have one open (yet, or any more).
    /// Arrivals don't undo Hide Shelves: while shelves are hidden the files
    /// go on the folder's shelf, or a new one, out of sight with the rest.
    @discardableResult
    func addArrivals(_ urls: [URL], fromWatchedFolder folderID: WatchedFolder.ID) -> Shelf {
        if let shelfID = watchedFolderShelves[folderID],
           let controller = controllers.first(where: { $0.shelf.id == shelfID }) {
            controller.shelf.add(urls)
            controller.present()
            scheduleSave()
            return controller.shelf
        }
        let shelf = makeShelf(with: urls, near: NSEvent.mouseLocation)
        watchedFolderShelves[folderID] = shelf.id
        return shelf
    }

    /// Adds the files a conversion or tool wrote back to the shelf the
    /// operation was started from, when Settings → Shelves allows it and
    /// that shelf is still open. Does nothing otherwise — including when the
    /// shelf was closed or removed while the operation ran, which is never
    /// treated as a reason to reopen it.
    /// - Parameter isEnabled: nil reads Settings → Shelves' toggle; tests
    ///   pass an explicit value instead.
    func addConversionResults(_ urls: [URL], sourceShelfID: Shelf.ID?, isEnabled: Bool? = nil) {
        let isEnabled = isEnabled ?? Preferences.shared.addsConversionResultsToShelf
        guard !urls.isEmpty,
              let shelf = ShelfConversionTarget.resolve(sourceShelfID: sourceShelfID, isEnabled: isEnabled, openShelves: openShelves)
        else { return }
        shelf.add(urls)
        scheduleSave()
    }

    /// Updates every open reference after files move through the Actions wheel.
    func relocate(_ moves: [URL: URL]) {
        guard !moves.isEmpty else { return }
        for controller in controllers { controller.shelf.relocate(moves) }
        scheduleSave()
    }

    /// Takes files that Undo put in the Trash off every shelf they're on.
    func forget(_ urls: [URL]) {
        let gone = Set(urls.map(\.standardizedFileURL))
        for controller in controllers {
            let shelf = controller.shelf
            shelf.remove(Set(shelf.items.filter { gone.contains($0.url.standardizedFileURL) }.map(\.id)))
        }
        scheduleSave()
    }

    func closeAll() {
        for controller in controllers {
            controller.dismiss()
        }
    }

    // MARK: Saving and restoring

    /// Reopens the shelves saved at the end of the last session. Files that no
    /// longer exist are skipped, and shelves left with nothing aren't reopened.
    func restoreSavedShelves() {
        for snapshot in ShelfStore.load(from: storeURL) {
            let urls = snapshot.items.compactMap { ShelfStore.resolve($0) }
            guard !urls.isEmpty else { continue }
            let shelf = Shelf()
            shelf.add(urls)
            shelf.isExpanded = snapshot.isExpanded
            shelf.viewMode = snapshot.viewMode
            shelf.dockedEdge = snapshot.dockedEdge
            open(ShelfWindowController(shelf: shelf, near: NSEvent.mouseLocation, restoringFrame: snapshot.frame))
        }
        scheduleSave()
    }

    /// Writes every open shelf to disk right away, e.g. when quitting.
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard isSaving else { return }
        try? ShelfStore.save(controllers.compactMap(\.snapshot), to: storeURL)
    }

    /// Stops writing shelves to disk, for quitting after Settings → Storage →
    /// Remove All, so the saved shelves it removed don't come back.
    func stopSaving() {
        saveTask?.cancel()
        saveTask = nil
        isSaving = false
    }

    /// Coalesces bursts of changes (resizing, moving, adding files) into one write.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    private func open(_ controller: ShelfWindowController) {
        controller.onClose = { [weak self] closed in
            guard let self else { return }
            controllers.removeAll { $0 === closed }
            // Closing the last hidden shelf (Close All) leaves nothing hidden.
            if controllers.isEmpty { areHidden = false }
            scheduleSave()
        }
        controller.onBecomeKey = { [weak self] active in
            self?.markRecentlyUsed(active)
        }
        controller.onStateChange = { [weak self] in
            self?.scheduleSave()
        }
        controllers.append(controller)
        if areHidden {
            controller.setUserHidden(true)
        } else {
            controller.present()
        }
        scheduleSave()
    }

    private func markRecentlyUsed(_ controller: ShelfWindowController) {
        guard let index = controllers.firstIndex(where: { $0 === controller }) else { return }
        controllers.append(controllers.remove(at: index))
    }
}
