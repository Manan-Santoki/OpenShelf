import Foundation
import Testing
@testable import OpenShelf

/// Move opens its folder picker on the folder it last put files in.
/// Adapted from David NeSmith's 62488c2 (see docs/FORK_REVIEW.md).
@MainActor
struct MoveLastFolderTests {
    let fm = FileManager.default

    /// Scratch defaults and a folder, both thrown away by `cleanUp`.
    func scratch() throws -> (defaults: UserDefaults, suite: String, root: URL, file: URL, target: URL) {
        let suite = "OpenShelfTests.moveLastFolder.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = fm.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let file = root.appendingPathComponent("Here/Report.pdf")
        let target = root.appendingPathComponent("Target", isDirectory: true)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        return (defaults, suite, root, file, target)
    }

    func cleanUp(_ s: (defaults: UserDefaults, suite: String, root: URL, file: URL, target: URL)) {
        s.defaults.removePersistentDomain(forName: s.suite)
        try? fm.removeItem(at: s.root)
    }

    func start(_ s: (defaults: UserDefaults, suite: String, root: URL, file: URL, target: URL)) -> String? {
        FileActions.startingFolder(for: [s.file], defaults: s.defaults)?.standardizedFileURL.resolvingSymlinksInPath().path
    }

    func path(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    @Test func opensOnTheLastFolderAFileWentTo() throws {
        let s = try scratch()
        defer { cleanUp(s) }
        let here = path(s.file.deletingLastPathComponent())
        // Nothing remembered: where the first file is.
        #expect(start(s) == here)
        // A Move that put nothing there (all skipped or failed) isn't remembered.
        FileActions.rememberFolder(s.target, afterMoving: 0, defaults: s.defaults)
        #expect(start(s) == here)
        // One that did is.
        FileActions.rememberFolder(s.target, afterMoving: 2, defaults: s.defaults)
        #expect(start(s) == path(s.target))
        // Stored as a bookmark, not a bare path.
        #expect(s.defaults.data(forKey: FileActions.lastFolderKey) != nil)
        #expect(s.defaults.string(forKey: FileActions.lastFolderKey) == nil)
    }

    @Test func followsTheFolderWhenItIsRenamed() throws {
        let s = try scratch()
        defer { cleanUp(s) }
        FileActions.rememberFolder(s.target, afterMoving: 1, defaults: s.defaults)
        let renamed = s.root.appendingPathComponent("Renamed", isDirectory: true)
        try fm.moveItem(at: s.target, to: renamed)
        #expect(start(s) == path(renamed))
    }

    @Test func fallsBackWhenTheFolderIsGone() throws {
        let s = try scratch()
        defer { cleanUp(s) }
        let here = path(s.file.deletingLastPathComponent())
        FileActions.rememberFolder(s.target, afterMoving: 1, defaults: s.defaults)
        try fm.removeItem(at: s.target)
        #expect(start(s) == here)
        // A file now where the folder was isn't a folder to open on.
        try Data().write(to: s.target)
        #expect(start(s) == here)
    }

    @Test func fallsBackWhenTheFolderIsInTheTrash() throws {
        let s = try scratch()
        defer { cleanUp(s) }
        FileActions.rememberFolder(s.target, afterMoving: 1, defaults: s.defaults)
        let trash = s.root.appendingPathComponent(".Trash", isDirectory: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        try fm.moveItem(at: s.target, to: trash.appendingPathComponent("Target"))
        #expect(start(s) == path(s.file.deletingLastPathComponent()))
    }

    @Test func fallsBackOnUnreadableData() throws {
        let s = try scratch()
        defer { cleanUp(s) }
        s.defaults.set(Data("not a bookmark".utf8), forKey: FileActions.lastFolderKey)
        #expect(start(s) == path(s.file.deletingLastPathComponent()))
        // An empty list of files with nothing remembered has nowhere to start.
        s.defaults.removeObject(forKey: FileActions.lastFolderKey)
        #expect(FileActions.startingFolder(for: [], defaults: s.defaults) == nil)
    }

    /// A folder on a disk that has been ejected: the picker opens where the file
    /// is, and nothing tries to mount the disk again.
    @Test func fallsBackWhenItsDiskIsEjected() throws {
        let s = try scratch()
        defer { cleanUp(s) }
        let image = s.root.appendingPathComponent("Disk.dmg")
        let mountPoint = s.root.appendingPathComponent("Mounted", isDirectory: true)
        try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        guard hdiutil(["create", "-size", "2m", "-fs", "APFS", "-volname", "OpenShelfMoveTest", "-quiet", image.path]),
              hdiutil(["attach", "-nobrowse", "-noverify", "-noautoopen", "-mountpoint", mountPoint.path, "-quiet", image.path])
        else {
            Issue.record("Couldn't make a disk image to eject")
            return
        }
        var attached = true
        defer { if attached { _ = hdiutil(["detach", "-force", "-quiet", mountPoint.path]) } }
        let onDisk = mountPoint.appendingPathComponent("Folder", isDirectory: true)
        try fm.createDirectory(at: onDisk, withIntermediateDirectories: true)
        FileActions.rememberFolder(onDisk, afterMoving: 1, defaults: s.defaults)
        #expect(start(s) == path(onDisk))

        #expect(hdiutil(["detach", "-quiet", mountPoint.path]))
        attached = false
        #expect(start(s) == path(s.file.deletingLastPathComponent()))
        // Still ejected: resolving didn't mount it.
        #expect(!fm.fileExists(atPath: onDisk.path))
    }

    func hdiutil(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
