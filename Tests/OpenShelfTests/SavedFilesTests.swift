import AppKit
import SwiftUI
import Testing
@testable import OpenShelf

/// Undo on the "Saved" message: it takes back exactly what was written.
@MainActor
struct SavedFilesTests {
    let folder: URL
    let trash: URL

    init() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-undo-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
        folder = root.appendingPathComponent("Files", isDirectory: true)
        trash = root.appendingPathComponent("Trash", isDirectory: true)
        for directory in [folder, trash] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    func file(_ name: String, _ text: String = "x") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Undoes into a folder of the test's own rather than the real Trash.
    func undo(_ files: SavedFiles) -> SavedFiles.Undone {
        files.undo { try FileManager.default.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent)) }
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func trashesWhatWasWrittenAndKeepsTheOriginals() throws {
        let original = try file("Photo.png")
        let saved = [try file("Photo.jpg"), try file("Photo 2.jpg")]
        let undone = undo(SavedFiles(saved, madeFrom: [original]))
        #expect(undone == SavedFiles.Undone(trashed: saved))
        #expect(exists(original) && !saved.contains(where: exists))
        #expect(undone.toast.title == "Moved 2 files to Trash" && undone.toast.subtitle == nil)
    }

    @Test func leavesFilesThatChangedMovedOrWereReplaced() throws {
        let saved = try ["edited.jpg", "same size.jpg", "gone.jpg", "replaced.jpg", "kept.jpg"].map { try file($0) }
        let files = SavedFiles(saved, madeFrom: [])
        try Data("longer".utf8).write(to: saved[0])
        // Same length, written in place later on.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: saved[1].path)
        try FileManager.default.moveItem(at: saved[2], to: folder.appendingPathComponent("elsewhere.jpg"))
        // Another file with the same name, size and date.
        let date = try #require(try FileManager.default.attributesOfItem(atPath: saved[3].path)[.modificationDate] as? Date)
        try FileManager.default.moveItem(at: saved[3], to: folder.appendingPathComponent("old.jpg"))
        _ = try file("replaced.jpg")
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: saved[3].path)

        let undone = undo(files)
        #expect(undone.trashed == [saved[4]] && undone.leftAlone == 4)
        #expect(exists(saved[0]) && exists(saved[1]) && exists(saved[3]))
        #expect(undone.toast.title == "Moved to Trash" && undone.toast.subtitle == "4 changed or moved since")
    }

    /// An extracted archive is one folder. Looking at it in Finder doesn't
    /// count as a change; adding something to it does.
    @Test func aFolderIsUndoneOnlyWithTheSameContents() throws {
        _ = try file("Archive/a.txt")
        _ = try file("Archive/Sub/b.txt")
        let archive = folder.appendingPathComponent("Archive", isDirectory: true)
        let files = SavedFiles([archive], madeFrom: [])
        _ = try file("Archive/.DS_Store")
        let mine = try file("Archive/Sub/mine.txt")
        #expect(undo(files) == SavedFiles.Undone(leftAlone: 1))
        #expect(exists(mine))
        try FileManager.default.removeItem(at: mine)
        #expect(undo(files).trashed == [archive])
    }

    @Test func neverTouchesAnOriginal() throws {
        let original = try file("Photo.jpg")
        #expect(SavedFiles([original], madeFrom: [original]).isEmpty)
        #expect(exists(original))
    }

    /// Some disks have no Trash: the file stays, and the message says why.
    @Test func aDiskWithoutATrashKeepsTheFile() throws {
        let saved = try file("Photo.jpg")
        let undone = SavedFiles([saved], madeFrom: []).undo { _ in throw CocoaError(.featureUnsupported) }
        #expect(undone.trashed.isEmpty && undone.failure != nil && exists(saved))
        #expect(undone.toast.title == "Couldn’t undo" && undone.toast.subtitle == undone.failure)
    }

    @Test func nothingSavedMeansNoButtons() throws {
        #expect(SavedFilesActions.buttons(for: [], madeFrom: []).isEmpty)
        #expect(SavedFilesActions.buttons(for: [try file("a.jpg")], madeFrom: []).map(\.title) == ["Reveal", "Undo"])
    }

    /// One line, however long the file's name is.
    @Test func theButtonsFitBesideTheName() throws {
        let buttons = SavedFilesActions.buttons(for: [try file("a.jpg")], madeFrom: [])
        let short = ToastController.size(of: Toast(systemImage: "checkmark", title: "Saved", subtitle: "a.jpg"), actions: buttons)
        let long = ToastController.size(of: Toast(systemImage: "checkmark", title: "Saved", subtitle: String(repeating: "Holiday ", count: 20) + ".jpg"), actions: buttons)
        #expect(short.height == long.height && short.height < 75)
        #expect(short.width < long.width && long.width < 460)
    }

    @Test func undoneFilesLeaveTheirShelf() throws {
        let manager = ShelfManager(storeURL: folder.appendingPathComponent("shelves.json"))
        let original = try file("Photo.png"), saved = try file("Photo.jpg")
        let shelf = manager.newShelf(with: [original, saved])
        defer { manager.closeAll() }
        manager.forget([saved])
        #expect(shelf.items.map(\.url.lastPathComponent) == ["Photo.png"])
    }
}
