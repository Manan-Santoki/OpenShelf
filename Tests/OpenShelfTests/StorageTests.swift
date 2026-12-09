import Foundation
import Testing
@testable import OpenShelf

struct StorageTests {
    let fileManager = FileManager.default

    private func makeRoot() throws -> URL {
        let root = fileManager.temporaryDirectory.appendingPathComponent("storage-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    /// Application Support/OpenShelf and ~/Library inside `root`, laid out
    /// as on a Mac, with OpenShelf's LibreOffice in an Applications folder.
    private func makeLocations(in root: URL) -> StorageLocations {
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let support = library.appendingPathComponent("Application Support/OpenShelf", isDirectory: true)
        return StorageLocations(
            support: support,
            library: library,
            install: InstallLocations(
                tools: support.appendingPathComponent("Tools", isDirectory: true),
                applications: root.appendingPathComponent("Applications", isDirectory: true)
            )
        )
    }

    private func write(_ bytes: Int, to url: URL) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
    }

    // MARK: Sizes

    @Test func aFilesSizeIsItsLength() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let file = root.appendingPathComponent("model.bin")
        try write(12_345, to: file)
        #expect(StorageSize.of(file) == 12_345)
    }

    @Test func aFoldersSizeCountsEverythingInside() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let folder = root.appendingPathComponent("Practice", isDirectory: true)
        try write(1_000, to: folder.appendingPathComponent("a.txt"))
        try write(2_000, to: folder.appendingPathComponent("Sub/b.txt"))
        try write(300, to: folder.appendingPathComponent(".hidden"))
        try write(40, to: folder.appendingPathComponent("App.app/Contents/Info.plist"))
        #expect(StorageSize.of(folder) == 3_340)
        #expect(StorageSize.of([folder, folder.appendingPathComponent("a.txt")]) == 4_340)
    }

    @Test func nothingThereIsZero() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        #expect(StorageSize.of(root.appendingPathComponent("missing")) == 0)
        let empty = root.appendingPathComponent("Empty", isDirectory: true)
        try fileManager.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(StorageSize.of(empty) == 0)
    }

    /// A link to someone's folder counts as a link, not as their files.
    @Test func linksAreNotFollowed() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let elsewhere = root.appendingPathComponent("Documents", isDirectory: true)
        try write(50_000, to: elsewhere.appendingPathComponent("big.bin"))
        let folder = root.appendingPathComponent("Models", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: elsewhere)
        #expect(StorageSize.of(folder) < 1_000)
        #expect(StorageSize.of(folder.appendingPathComponent("link")) < 1_000)
    }

    @Test func sizesReadLikeFinder() {
        #expect(StorageSize.formatted(0) == ByteCountFormatter.string(fromByteCount: 0, countStyle: .file))
        #expect(StorageSize.formatted(1_500_000) == ByteCountFormatter.string(fromByteCount: 1_500_000, countStyle: .file))
    }

    // MARK: Paths

    /// Storage lists the same places the rest of OpenShelf writes to. Paths, not
    /// URLs: a folder that exists gets a trailing slash, one that doesn't won't.
    @Test func theStandardPathsAreTheOnesTheAppWrites() {
        let locations = StorageLocations.standard
        let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        #expect(locations.support.standardizedFileURL.path == library.appendingPathComponent("Application Support/OpenShelf").standardizedFileURL.path)
        #expect(locations.install.tools.standardizedFileURL.path == ManagedTools.directory.standardizedFileURL.path)
        #expect(locations.install.applications.standardizedFileURL.path == InstallLocations.standard.applications.standardizedFileURL.path)
        #expect(locations.models.standardizedFileURL.path == ManagedTools.modelsDirectory.standardizedFileURL.path)
        #expect(locations.practice.standardizedFileURL.path == PracticeFiles.folder.standardizedFileURL.path)
        #expect(locations.fromShortcuts.standardizedFileURL.path == IntentFiles.keptFolder.standardizedFileURL.path)
        #expect(locations.shelves.standardizedFileURL.path == ShelfStore.defaultURL.standardizedFileURL.path)
        #expect(locations.watchedFolders.standardizedFileURL.path == WatchedFolderStore.defaultURL.standardizedFileURL.path)
        #expect(locations.caches.path.hasSuffix("/Library/Caches/app.openshelf.OpenShelf"))
        #expect(locations.preferences.path.hasSuffix("/Library/Preferences/app.openshelf.OpenShelf.plist"))
    }

    /// The bundle identifier the paths use is the app's.
    @Test func theBundleIdentifierMatchesInfoPlist() throws {
        let plist = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Support/Info.plist")
        let info = try #require(NSDictionary(contentsOf: plist))
        #expect(info["CFBundleIdentifier"] as? String == StorageLocations.bundleIdentifier)
    }

    /// Remove All and the settings it resets cover the Homebrew cask's zap
    /// list, so both ways of uninstalling leave the same behind.
    @Test func removeAllCoversTheCasksZapList() throws {
        let cask = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Casks/openshelf.rb")
        let text = try String(contentsOf: cask, encoding: .utf8)
        let zapped = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("\"~/Library/") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\",")) }
        #expect(zapped.count >= 4)
        let home = URL(fileURLWithPath: "/Users/someone")
        let locations = StorageLocations(
            support: home.appendingPathComponent("Library/Application Support/OpenShelf"),
            library: home.appendingPathComponent("Library"),
            install: InstallLocations(tools: home.appendingPathComponent("Library/Application Support/OpenShelf/Tools"), applications: home.appendingPathComponent("Applications"))
        )
        let covered = Set((locations.removedWithAllData + [locations.preferences]).map { "~" + $0.path.dropFirst(home.path.count) })
        #expect(Set(zapped) == covered)
    }

    @Test func listsWhatIsThere() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let locations = makeLocations(in: root)
        #expect(locations.items(installed: InstalledTools()).isEmpty)

        try write(10, to: locations.models.appendingPathComponent("base.bin"))
        try write(10, to: locations.models.appendingPathComponent("encoder.mlmodelc/model.bin"))
        try write(10, to: locations.models.appendingPathComponent(".DS_Store"))
        try write(10, to: locations.practice.appendingPathComponent("Letter.txt"))
        try write(10, to: locations.shelves)
        let pandoc = locations.install.tools.appendingPathComponent("pandoc")
        try write(10, to: pandoc)
        var installed = InstalledTools()
        installed[.pandoc] = InstalledTools.Entry(version: "3", paths: [pandoc.path], source: "test")
        // Recorded, but gone: not listed.
        installed[.ffmpeg] = InstalledTools.Entry(version: "7", paths: [locations.install.tools.appendingPathComponent("ffmpeg").path], source: "test")

        #expect(locations.items(installed: installed) == [
            .tool(.pandoc),
            .model("base.bin"),
            .model("encoder.mlmodelc"),
            .practice,
            .settings,
        ])
    }

    /// A record listing paths outside OpenShelf's install folders, a damaged
    /// or edited one, never makes them OpenShelf's.
    @Test func onlyOwnToolPathsCount() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let locations = makeLocations(in: root)
        let own = locations.install.applications.appendingPathComponent("LibreOffice.app", isDirectory: true)
        try write(10, to: own.appendingPathComponent("Contents/Info.plist"))
        let someone = root.appendingPathComponent("Documents/report.docx")
        try write(10, to: someone)
        var installed = InstalledTools()
        installed[.libreOffice] = InstalledTools.Entry(
            version: "25",
            paths: [own.path, someone.path, locations.install.applications.appendingPathComponent("../Documents/report.docx").path],
            source: "test"
        )
        #expect(locations.ownToolPaths(.libreOffice, installed: installed) == [own])
    }

    @Test func modelsAreOnlyFilesDirectlyInTheModelsFolder() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let locations = makeLocations(in: root)
        try write(10, to: locations.models.appendingPathComponent("a.bin"))
        try write(10, to: locations.support.appendingPathComponent("shelves.json"))
        #expect(locations.model(named: "a.bin") != nil)
        #expect(locations.model(named: "../shelves.json") == nil)
        #expect(locations.model(named: ".DS_Store") == nil)
        #expect(locations.model(named: "") == nil)
        #expect(locations.model(named: "missing.bin") == nil)
    }

    // MARK: Removing

    @Test func removingAnItemTrashesOnlyItsFiles() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let locations = makeLocations(in: root)
        let model = locations.models.appendingPathComponent("a.bin")
        try write(10, to: model)
        try write(10, to: locations.models.appendingPathComponent("b.bin"))
        try write(10, to: locations.practice.appendingPathComponent("Letter.txt"))
        try write(10, to: locations.fromShortcuts.appendingPathComponent("Photo.heic"))
        try write(10, to: locations.shelves)

        var trashed: [URL] = []
        let cleaner = StorageCleaner(locations: locations) { trashed.append($0) }
        try cleaner.remove(.model("a.bin"), installed: InstalledTools())
        try cleaner.remove(.model("../shelves.json"), installed: InstalledTools())
        try cleaner.remove(.practice, installed: InstalledTools())
        try cleaner.remove(.fromShortcuts, installed: InstalledTools())
        // Removed only with everything else.
        try cleaner.remove(.settings, installed: InstalledTools())
        #expect(trashed == [model, locations.practice, locations.fromShortcuts])
    }

    /// A link where one of OpenShelf's folders should be is left alone, and
    /// so is the folder it points to.
    @Test func linkedFoldersAreLeftAlone() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let locations = makeLocations(in: root)
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        try write(10, to: documents.appendingPathComponent("thesis.pages"))
        try fileManager.createDirectory(at: locations.support, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: locations.practice, withDestinationURL: documents)
        try fileManager.createSymbolicLink(at: locations.fromShortcuts, withDestinationURL: documents)
        try fileManager.createDirectory(at: locations.caches.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: locations.caches, withDestinationURL: documents)

        var trashed: [URL] = []
        let cleaner = StorageCleaner(locations: locations) { trashed.append($0) }
        try cleaner.remove(.practice, installed: InstalledTools())
        try cleaner.remove(.fromShortcuts, installed: InstalledTools())
        try cleaner.clearCaches()
        #expect(trashed.isEmpty)
        #expect(!locations.items(installed: InstalledTools()).contains(.practice))
    }

    @Test func clearingCachesKeepsTheOpenURLCache() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let locations = makeLocations(in: root)
        for name in ["Cache.db", "Cache.db-wal", "fsCachedData/x"] {
            try write(10, to: locations.caches.appendingPathComponent(name))
        }
        let sparkle = locations.caches.appendingPathComponent("org.sparkle-project.Sparkle", isDirectory: true)
        try write(10, to: sparkle.appendingPathComponent("Installation/update.zip"))

        var trashed: [URL] = []
        try StorageCleaner(locations: locations) { trashed.append($0) }.clearCaches()
        #expect(trashed.map(\.lastPathComponent) == [sparkle.lastPathComponent])
    }

    @Test func removeAllTrashesOpenShelfsPlacesAndNothingElse() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let locations = makeLocations(in: root)
        // OpenShelf's things.
        let libreOffice = locations.install.applications.appendingPathComponent("LibreOffice.app", isDirectory: true)
        try write(10, to: libreOffice.appendingPathComponent("Contents/Info.plist"))
        let ffmpeg = locations.install.tools.appendingPathComponent("ffmpeg")
        try write(10, to: ffmpeg)
        try write(10, to: locations.caches.appendingPathComponent("Cache.db"))
        try write(10, to: locations.httpStorage[1])
        try write(10, to: locations.webKit.appendingPathComponent("WebsiteData/x"))
        try write(10, to: locations.preferences)
        // Someone else's, next to them.
        let keynote = locations.install.applications.appendingPathComponent("Keynote.app", isDirectory: true)
        try write(10, to: keynote.appendingPathComponent("Contents/Info.plist"))
        let otherCaches = locations.library.appendingPathComponent("Caches/com.example.Other/file")
        try write(10, to: otherCaches)

        var installed = InstalledTools()
        installed[.libreOffice] = InstalledTools.Entry(version: "25", paths: [libreOffice.path, "/Applications/Keynote.app"], source: "test")
        installed[.ffmpeg] = InstalledTools.Entry(version: "7", paths: [ffmpeg.path], source: "test")

        var trashed: [URL] = []
        try StorageCleaner(locations: locations) { trashed.append($0) }.removeAll(installed: installed)
        #expect(trashed == [libreOffice, locations.support, locations.caches, locations.httpStorage[1], locations.webKit])
        // What it takes adds up to what Settings shows as the total.
        #expect(locations.totalSize(installed: installed) == 60)
    }

    /// Without the Trash, Remove All really does take the places away.
    @Test func removeAllLeavesTheLibraryOtherwiseAsItWas() throws {
        let root = try makeRoot()
        defer { try? fileManager.removeItem(at: root) }
        let locations = makeLocations(in: root)
        try write(10, to: locations.models.appendingPathComponent("a.bin"))
        try write(10, to: locations.shelves)
        try write(10, to: locations.caches.appendingPathComponent("Cache.db"))
        try write(10, to: locations.preferences)
        let neighbour = locations.library.appendingPathComponent("Application Support/OpenShelfHelper/keep.txt")
        try write(10, to: neighbour)

        try StorageCleaner(locations: locations) { try FileManager.default.removeItem(at: $0) }.removeAll(installed: InstalledTools())
        #expect(!fileManager.fileExists(atPath: locations.support.path))
        #expect(!fileManager.fileExists(atPath: locations.caches.path))
        #expect(fileManager.fileExists(atPath: neighbour.path))
        // Reset through UserDefaults instead, since it's in use.
        #expect(fileManager.fileExists(atPath: locations.preferences.path))
    }
}
