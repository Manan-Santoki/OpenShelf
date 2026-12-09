import AppKit
import Observation
import ServiceManagement

/// Where OpenShelf keeps things on disk, for Settings → General → Storage.
/// Every path is fixed here, from the same places the rest of the app
/// writes to; none comes from a file or from the user. Tests pass
/// temporary folders.
struct StorageLocations: Sendable {
    static let bundleIdentifier = "app.openshelf.OpenShelf"

    /// ~/Library/Application Support/OpenShelf.
    var support: URL
    /// ~/Library.
    var library: URL
    /// Where OpenShelf installs ffmpeg, Pandoc and LibreOffice.
    var install: InstallLocations

    static var standard: StorageLocations {
        let fileManager = FileManager.default
        return StorageLocations(
            support: ManagedTools.directory.deletingLastPathComponent(),
            library: fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first
                ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true),
            install: .standard
        )
    }

    /// Speech models people put there for Transcribe (`ManagedTools.modelsDirectory`).
    var models: URL { support.appendingPathComponent("Models", isDirectory: true) }
    /// The tour's practice files (`PracticeFiles.folder`).
    var practice: URL { support.appendingPathComponent("Practice", isDirectory: true) }
    /// Files Add to Shelf kept from Shortcuts (`IntentFiles.keptFolder`).
    var fromShortcuts: URL { support.appendingPathComponent("From Shortcuts", isDirectory: true) }
    /// `ShelfStore.defaultURL`.
    var shelves: URL { support.appendingPathComponent("shelves.json") }
    /// `WatchedFolderStore.defaultURL`.
    var watchedFolders: URL { support.appendingPathComponent("watched-folders.json") }
    /// Update downloads (Sparkle), the URL cache and system caches.
    var caches: URL { library.appendingPathComponent("Caches/\(Self.bundleIdentifier)", isDirectory: true) }
    /// Cookies and storage of OpenShelf's network requests.
    var httpStorage: [URL] {
        [
            library.appendingPathComponent("HTTPStorages/\(Self.bundleIdentifier)", isDirectory: true),
            library.appendingPathComponent("HTTPStorages/\(Self.bundleIdentifier).binarycookies"),
        ]
    }
    /// The web view that shows release notes in the update window.
    var webKit: URL { library.appendingPathComponent("WebKit/\(Self.bundleIdentifier)", isDirectory: true) }
    /// OpenShelf's settings. In use while it runs, so it's reset rather than trashed.
    var preferences: URL { library.appendingPathComponent("Preferences/\(Self.bundleIdentifier).plist") }

    /// What Remove All moves to the Trash, besides OpenShelf's own
    /// LibreOffice (`ownToolPaths`). The settings file is reset instead.
    var removedWithAllData: [URL] {
        [support, caches] + httpStorage + [webKit]
    }

    /// The files OpenShelf installed for `tool`, per its record, that are
    /// in its own install folders and still there.
    func ownToolPaths(_ tool: ExtraTool, installed: InstalledTools) -> [URL] {
        (installed[tool]?.paths ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { install.contains($0) && Self.exists($0) }
    }

    /// Everything in the Models folder but hidden files, by name.
    func modelFiles() -> [URL] {
        guard Self.isFolder(models) else { return [] }
        let items = (try? FileManager.default.contentsOfDirectory(at: models, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// A model in the Models folder, by the name it's listed under; nil for
    /// anything that isn't directly in that folder.
    func model(named name: String) -> URL? {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/") else { return nil }
        let url = models.appendingPathComponent(name)
        return Self.exists(url) ? url : nil
    }

    /// What there is now, in the order Settings lists it. Quick: sizes are
    /// measured separately.
    func items(installed: InstalledTools) -> [StorageItem] {
        var items: [StorageItem] = ExtraTool.allCases
            .filter { !ownToolPaths($0, installed: installed).isEmpty }
            .map(StorageItem.tool)
        items += modelFiles().map { .model($0.lastPathComponent) }
        if Self.isFolder(practice) { items.append(.practice) }
        if Self.isFolder(fromShortcuts) { items.append(.fromShortcuts) }
        if Self.isFolder(caches) { items.append(.caches) }
        if !urls(of: .settings, installed: installed).isEmpty { items.append(.settings) }
        return items
    }

    /// The files and folders `item` stands for, that are there.
    func urls(of item: StorageItem, installed: InstalledTools) -> [URL] {
        switch item {
        case .tool(let tool): ownToolPaths(tool, installed: installed)
        case .model(let name): model(named: name).map { [$0] } ?? []
        case .practice: Self.isFolder(practice) ? [practice] : []
        case .fromShortcuts: Self.isFolder(fromShortcuts) ? [fromShortcuts] : []
        case .caches: Self.isFolder(caches) ? [caches] : []
        case .settings: ([preferences, shelves, watchedFolders, webKit] + httpStorage).filter(Self.exists)
        }
    }

    /// Bytes in everything Remove All takes.
    func totalSize(installed: InstalledTools) -> Int64 {
        let tools = ExtraTool.allCases.flatMap { ownToolPaths($0, installed: installed) }
            .filter { !Self.isInside($0, support) }
        return StorageSize.of(tools + removedWithAllData + [preferences])
    }

    // MARK: Checks

    /// Whether something is at `url`, a broken link included.
    static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    /// Whether `url` is a real folder, not a link to one.
    static func isFolder(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeDirectory
    }

    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/")
    }
}

/// One row of Settings → General → Storage.
enum StorageItem: Hashable, Sendable, Identifiable {
    /// OpenShelf's own copy of ffmpeg (with ffprobe), LibreOffice or Pandoc.
    case tool(ExtraTool)
    /// A speech model in the Models folder, by file name.
    case model(String)
    case practice
    case fromShortcuts
    case caches
    /// Settings, saved shelves, watched folders and web data: removed only
    /// with everything else, since they're in use while OpenShelf runs.
    case settings

    var id: String {
        switch self {
        case .tool(let tool): "tool \(tool.rawValue)"
        case .model(let name): "model \(name)"
        case .practice: "practice"
        case .fromShortcuts: "fromShortcuts"
        case .caches: "caches"
        case .settings: "settings"
        }
    }

    var title: String {
        switch self {
        case .tool(.ffmpeg): "ffmpeg and ffprobe"
        case .tool(let tool): tool.name
        case .model(let name): name
        case .practice: "Practice files"
        case .fromShortcuts: "Files from Shortcuts"
        case .caches: "Caches"
        case .settings: "Settings and saved shelves"
        }
    }

    var caption: String {
        switch self {
        case .tool(.libreOffice): "Installed by OpenShelf in ~/Applications"
        case .tool: "Installed by OpenShelf"
        case .model: "Speech model you added"
        case .practice: "The tour’s files, and what you made from them"
        case .fromShortcuts: "Kept by Add to Shelf in Shortcuts"
        case .caches: "Update downloads and cached web data"
        case .settings: "Your settings, shelves and watched folders"
        }
    }

    /// The button's title, or nil for what's only removed with everything else.
    var action: String? {
        switch self {
        case .caches: "Clear…"
        case .settings: nil
        default: "Remove…"
        }
    }

    /// What the confirmation asks.
    var confirmationTitle: String {
        switch self {
        case .caches: "Clear OpenShelf’s caches?"
        default: "Remove \(title)?"
        }
    }

    /// What the confirmation says happens.
    var confirmationMessage: String {
        switch self {
        case .tool(.libreOffice): "LibreOffice.app goes to the Trash, and the formats it adds leave the wheel."
        case .tool(let tool): "\(tool.name) goes to the Trash, and the formats it adds leave the wheel until it’s installed again."
        case .model(let name): "“\(name)” goes to the Trash. It’s a model you added; Transcribe needs one in the Models folder."
        case .practice: "The practice files, and anything you made from them, go to the Trash. The tour makes new ones when it opens."
        case .fromShortcuts: "These files go to the Trash, and leave any shelf they’re on."
        case .caches: "Downloaded updates and cached web data go to the Trash. OpenShelf makes them again when it needs them."
        case .settings: ""
        }
    }
}

/// How much room files and folders take.
enum StorageSize {
    /// Bytes in a file, or in everything inside a folder. A link counts as
    /// itself, never what it points to. Nothing there counts as 0.
    static func of(_ url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return 0 }
        guard attributes[.type] as? FileAttributeType == .typeDirectory else {
            return (attributes[.size] as? NSNumber)?.int64Value ?? 0
        }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .totalFileSizeKey]
        // Doesn't descend into linked folders; does go into packages (.app).
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in enumerator {
            guard let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isRegularFile == true || values.isSymbolicLink == true {
                total += Int64(values.totalFileSize ?? values.fileSize ?? 0)
            }
        }
        return total
    }

    static func of(_ urls: [URL]) -> Int64 {
        urls.reduce(0) { $0 + of($1) }
    }

    /// "1.2 GB", as Finder writes it.
    static func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Moves OpenShelf's own files to the Trash. Only ever the paths in
/// `StorageLocations`; a link where a folder should be is left alone.
struct StorageCleaner {
    var locations: StorageLocations
    /// Tests pass one that records or deletes, to keep the Trash clean.
    var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    /// The URL cache's own files, emptied through `URLCache` instead, since
    /// they're open while OpenShelf runs.
    static let urlCacheFiles: Set<String> = ["Cache.db", "Cache.db-shm", "Cache.db-wal", "fsCachedData"]

    /// Removes one row's files. Tools go through `ToolInstaller`, which
    /// keeps its record; settings only with everything else.
    func remove(_ item: StorageItem, installed: InstalledTools) throws {
        switch item {
        case .model, .practice, .fromShortcuts:
            for url in locations.urls(of: item, installed: installed) {
                try trash(url)
            }
        case .caches:
            try clearCaches()
        case .tool, .settings:
            break
        }
    }

    /// Moves what's in the caches folder to the Trash, but the URL cache's
    /// open files.
    func clearCaches() throws {
        guard StorageLocations.isFolder(locations.caches) else { return }
        let items = try FileManager.default.contentsOfDirectory(at: locations.caches, includingPropertiesForKeys: nil)
        for item in items where !Self.urlCacheFiles.contains(item.lastPathComponent) {
            try trash(item)
        }
    }

    /// Moves OpenShelf's own LibreOffice, its Application Support folder,
    /// caches and web data to the Trash.
    func removeAll(installed: InstalledTools) throws {
        // The record of what OpenShelf installed is in the support folder,
        // so what it installed elsewhere goes first.
        let apps = ExtraTool.allCases.flatMap { locations.ownToolPaths($0, installed: installed) }
            .filter { !StorageLocations.isInside($0, locations.support) }
        for app in apps {
            try trash(app)
        }
        for url in locations.removedWithAllData where StorageLocations.exists(url) {
            let isFile = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeRegular
            guard StorageLocations.isFolder(url) || (isFile && url.pathExtension == "binarycookies") else { continue }
            try trash(url)
        }
    }
}

/// What Settings → General → Storage shows, with sizes measured off the
/// main thread.
@MainActor
@Observable
final class StorageModel {
    static let shared = StorageModel()

    private(set) var items: [StorageItem] = []
    /// Bytes per row, once measured.
    private(set) var sizes: [StorageItem: Int64] = [:]
    /// Bytes in everything Remove All takes, once measured.
    private(set) var total: Int64?
    /// Why the last removal didn't finish.
    private(set) var failure: String?

    /// Runs just before OpenShelf quits after Remove All, so nothing is
    /// written back (the app delegate stops saving shelves).
    @ObservationIgnored var beforeQuitting: (() -> Void)?

    @ObservationIgnored let locations: StorageLocations
    @ObservationIgnored let installer: ToolInstaller
    @ObservationIgnored private var measuring: Task<Void, Never>?

    init(locations: StorageLocations = .standard, installer: ToolInstaller = .shared) {
        self.locations = locations
        self.installer = installer
    }

    private var cleaner: StorageCleaner { StorageCleaner(locations: locations) }

    /// Lists what's there now and measures it in the background.
    func refresh() {
        let installed = installer.installed
        let locations = locations
        let listed = locations.items(installed: installed)
        if listed != items { items = listed }
        measuring?.cancel()
        measuring = Task { [weak self] in
            let measured = await Task.detached(priority: .utility) { () -> ([StorageItem: Int64], Int64) in
                let sizes = Dictionary(uniqueKeysWithValues: listed.map { item in
                    (item, StorageSize.of(locations.urls(of: item, installed: installed)))
                })
                return (sizes, locations.totalSize(installed: installed))
            }.value
            guard !Task.isCancelled, let self else { return }
            self.sizes = measured.0
            self.total = measured.1
        }
    }

    func remove(_ item: StorageItem) {
        failure = nil
        if case .tool(let tool) = item {
            installer.remove(tool)
            failure = installer.failure(of: tool)?.message
        } else {
            do {
                if item == .caches { URLCache.shared.removeAllCachedResponses() }
                try cleaner.remove(item, installed: installer.installed)
            } catch {
                failure = "Couldn’t remove \(item.title): \(error.localizedDescription)"
            }
        }
        refresh()
    }

    /// Moves everything to the Trash, resets settings, turns off opening at
    /// login, and quits, so nothing is written back.
    func removeAll() {
        failure = nil
        do {
            try cleaner.removeAll(installed: installer.installed)
        } catch {
            failure = "Couldn’t remove everything: \(error.localizedDescription)"
            installer.refresh()
            refresh()
            return
        }
        if SMAppService.mainApp.status == .enabled {
            try? SMAppService.mainApp.unregister()
        }
        UserDefaults.standard.removePersistentDomain(forName: StorageLocations.bundleIdentifier)
        beforeQuitting?()
        NSApp.terminate(nil)
    }
}
