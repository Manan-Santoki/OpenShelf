import Foundation
import Testing
@testable import OpenShelf

/// Move asks about names already taken at the destination: Keep Both, Replace
/// (the existing item goes to the Trash) or Skip, with Apply to all.
/// Adapted from David NeSmith's 634e18d (see docs/FORK_REVIEW.md).
@MainActor
struct MoveConflictTests {
    let fm = FileManager.default

    /// A source folder holding Report.pdf (with an extended attribute and an old
    /// date) and Album/Inner/photo.jpg, a target folder, and a stand-in Trash.
    func workspace() throws -> (root: URL, source: URL, target: URL, trash: URL, report: URL, album: URL) {
        let root = fm.temporaryDirectory.appendingPathComponent("openshelf-move-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        let target = root.appendingPathComponent("Target", isDirectory: true)
        let trash = root.appendingPathComponent("Trash", isDirectory: true)
        for url in [source, target, trash] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        let report = source.appendingPathComponent("Report.pdf")
        try "new".write(to: report, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: report.path)
        #expect(setxattr(report.path, "com.example.tag", "kept", 4, 0, 0) == 0)
        let album = source.appendingPathComponent("Album", isDirectory: true)
        try fm.createDirectory(at: album.appendingPathComponent("Inner"), withIntermediateDirectories: true)
        try "x".write(to: album.appendingPathComponent("Inner/photo.jpg"), atomically: true, encoding: .utf8)
        return (root, source, target, trash, report, album)
    }

    /// A fixed answer for every clash.
    static func always(_ choice: FileActions.ConflictChoice, applyToAll: Bool = false) -> FileActions.ConflictPrompt {
        { _, _, _ in FileActions.ConflictDecision(choice: choice, applyToAll: applyToAll) }
    }

    static func never(_ name: String, _ destination: URL, _ offersApplyToAll: Bool) -> FileActions.ConflictDecision {
        Issue.record("Asked about \(name) without a clash")
        return FileActions.ConflictDecision(choice: .skip)
    }

    /// Records what would have been trashed, failing the test if anything is.
    static func noTrash(_ url: URL) throws {
        Issue.record("Trashed \(url.lastPathComponent)")
    }

    /// A Trash inside the test folder, so tests never touch the real one.
    func trash(into folder: URL) -> (URL) throws -> Void {
        { [fm] url in try fm.moveItem(at: url, to: folder.appendingPathComponent(url.lastPathComponent)) }
    }

    func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    @Test func movesWithoutAskingWhenNothingClashes() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        let result = FileActions.move([w.report, w.album], into: w.target, onConflict: Self.never, trash: Self.noTrash)
        #expect(result.failures.isEmpty && result.skipped == 0)
        #expect(result.moves == [
            w.report.standardizedFileURL: w.target.appendingPathComponent("Report.pdf").standardizedFileURL,
            w.album.standardizedFileURL: w.target.appendingPathComponent("Album").standardizedFileURL,
        ])
        #expect(!fm.fileExists(atPath: w.report.path) && !fm.fileExists(atPath: w.album.path))
        #expect(fm.fileExists(atPath: w.target.appendingPathComponent("Album/Inner/photo.jpg").path))
        // A move keeps the file's attributes and dates.
        var value = [CChar](repeating: 0, count: 8)
        #expect(getxattr(w.target.appendingPathComponent("Report.pdf").path, "com.example.tag", &value, 8, 0, 0) == 4)
        let date = try fm.attributesOfItem(atPath: w.target.appendingPathComponent("Report.pdf").path)[.modificationDate] as? Date
        #expect(date == Date(timeIntervalSince1970: 1_000_000_000))
    }

    @Test func asksWithTheNameAndFolder() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        try "old".write(to: w.target.appendingPathComponent("Report.pdf"), atomically: true, encoding: .utf8)
        var asked: [String] = []
        let result = FileActions.move([w.report, w.album], into: w.target, onConflict: { name, destination, offersApplyToAll in
            asked.append(name)
            #expect(destination == w.target)
            // The only clash: nothing follows it, so no Apply to all.
            #expect(!offersApplyToAll)
            return FileActions.ConflictDecision(choice: .skip)
        }, trash: Self.noTrash)
        #expect(asked == ["Report.pdf"])
        #expect(result.moves.count == 1 && result.skipped == 1)
    }

    @Test func keepBothNumbersTheMovedOne() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        try "old".write(to: w.target.appendingPathComponent("Report.pdf"), atomically: true, encoding: .utf8)
        try "taken".write(to: w.target.appendingPathComponent("Report 2.pdf"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: w.target.appendingPathComponent("Album"), withIntermediateDirectories: true)
        let result = FileActions.move([w.report, w.album], into: w.target, onConflict: Self.always(.keepBoth), trash: Self.noTrash)
        #expect(result.failures.isEmpty)
        #expect(result.moves[w.report.standardizedFileURL]?.lastPathComponent == "Report 3.pdf")
        #expect(result.moves[w.album.standardizedFileURL]?.lastPathComponent == "Album 2")
        #expect(try text(w.target.appendingPathComponent("Report.pdf")) == "old")
        #expect(try text(w.target.appendingPathComponent("Report 2.pdf")) == "taken")
        #expect(try text(w.target.appendingPathComponent("Report 3.pdf")) == "new")
        #expect(fm.fileExists(atPath: w.target.appendingPathComponent("Album 2/Inner/photo.jpg").path))
    }

    @Test func keepBothKeepsAHiddenFileHidden() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        let hidden = w.source.appendingPathComponent(".env")
        try "new".write(to: hidden, atomically: true, encoding: .utf8)
        try "old".write(to: w.target.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        let result = FileActions.move([hidden], into: w.target, onConflict: Self.always(.keepBoth), trash: Self.noTrash)
        #expect(result.moves[hidden.standardizedFileURL]?.lastPathComponent == ".env 2")
    }

    @Test func replaceTrashesTheExistingItemAndNeverDeletesIt() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        try "old".write(to: w.target.appendingPathComponent("Report.pdf"), atomically: true, encoding: .utf8)
        // An existing folder is replaced whole, not merged.
        try fm.createDirectory(at: w.target.appendingPathComponent("Album/OnlyInOld"), withIntermediateDirectories: true)
        var trashed: [String] = []
        let result = FileActions.move([w.report, w.album], into: w.target, onConflict: Self.always(.replace)) { url in
            trashed.append(url.lastPathComponent)
            try trash(into: w.trash)(url)
        }
        #expect(result.failures.isEmpty && result.moves.count == 2)
        #expect(trashed == ["Report.pdf", "Album"])
        // The old ones are in the Trash, intact.
        #expect(try text(w.trash.appendingPathComponent("Report.pdf")) == "old")
        #expect(fm.fileExists(atPath: w.trash.appendingPathComponent("Album/OnlyInOld").path))
        // The moved ones are in their place.
        #expect(try text(w.target.appendingPathComponent("Report.pdf")) == "new")
        #expect(!fm.fileExists(atPath: w.target.appendingPathComponent("Album/OnlyInOld").path))
        #expect(fm.fileExists(atPath: w.target.appendingPathComponent("Album/Inner/photo.jpg").path))
        #expect(!fm.fileExists(atPath: w.report.path))
    }

    @Test func replaceUsesTheRealTrashByDefault() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        let name = "openshelf-replace-\(UUID().uuidString).txt"
        let existing = w.target.appendingPathComponent(name)
        let moving = w.source.appendingPathComponent(name)
        try "old".write(to: existing, atomically: true, encoding: .utf8)
        try "new".write(to: moving, atomically: true, encoding: .utf8)
        // The name is unique, so the Trash keeps it; the test empties it again.
        let trashFolder = try fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: existing, create: false)
        let inTrash = trashFolder.appendingPathComponent(name)
        defer { try? fm.removeItem(at: inTrash) }
        let result = FileActions.move([moving], into: w.target, onConflict: Self.always(.replace))
        #expect(result.failures.isEmpty && result.moves.count == 1)
        #expect(try text(existing) == "new")
        #expect(try text(inTrash) == "old")
    }

    @Test func aFailedTrashLeavesBothFilesAlone() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        try "old".write(to: w.target.appendingPathComponent("Report.pdf"), atomically: true, encoding: .utf8)
        struct NoTrash: Error {}
        let result = FileActions.move([w.report], into: w.target, onConflict: Self.always(.replace)) { _ in throw NoTrash() }
        #expect(result.moves.isEmpty && result.failures.count == 1)
        #expect(try text(w.report) == "new")
        #expect(try text(w.target.appendingPathComponent("Report.pdf")) == "old")
    }

    @Test func replaceRefusesAFolderThatHoldsTheMovedItem() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        // Moving Target/Album/Album up into Target would trash the folder it is in.
        let outer = w.target.appendingPathComponent("Album", isDirectory: true)
        let inner = outer.appendingPathComponent("Album", isDirectory: true)
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        let result = FileActions.move([inner], into: w.target, onConflict: Self.always(.replace), trash: Self.noTrash)
        #expect(result.moves.isEmpty && result.failures.count == 1)
        #expect(fm.fileExists(atPath: inner.path))
    }

    @Test func skipLeavesEverythingAsItWas() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        try "old".write(to: w.target.appendingPathComponent("Report.pdf"), atomically: true, encoding: .utf8)
        let result = FileActions.move([w.report], into: w.target, onConflict: Self.always(.skip), trash: Self.noTrash)
        #expect(result.moves.isEmpty && result.skipped == 1 && result.failures.isEmpty)
        #expect(try text(w.report) == "new")
        #expect(try text(w.target.appendingPathComponent("Report.pdf")) == "old")
        #expect(try fm.contentsOfDirectory(atPath: w.trash.path).isEmpty)
    }

    @Test func applyToAllAsksOnce() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        let names = ["a.txt", "b.txt", "c.txt"]
        func reset() throws {
            for name in names {
                try "new".write(to: w.source.appendingPathComponent(name), atomically: true, encoding: .utf8)
                try "old".write(to: w.target.appendingPathComponent(name), atomically: true, encoding: .utf8)
            }
        }
        try reset()
        let files = names.map { w.source.appendingPathComponent($0) }
        // Without Apply to all, each clash is asked about; the last isn't offered it.
        let perFile: FileActions.ConflictPrompt = { name, _, offersApplyToAll in
            #expect(offersApplyToAll == (name != "c.txt"), "\(name)")
            return FileActions.ConflictDecision(choice: name == "b.txt" ? .skip : .keepBoth)
        }
        let each = FileActions.move(files, into: w.target, onConflict: perFile, trash: Self.noTrash)
        #expect(each.moves.values.map(\.lastPathComponent).sorted() == ["a 2.txt", "c 2.txt"] && each.skipped == 1)

        // With it, the first answer is used for the rest: only a.txt is asked about.
        try reset()
        var asked: [String] = []
        let once: FileActions.ConflictPrompt = { name, _, _ in
            asked.append(name)
            return FileActions.ConflictDecision(choice: .replace, applyToAll: true)
        }
        let all = FileActions.move(files, into: w.target, onConflict: once, trash: trash(into: w.trash))
        #expect(asked == ["a.txt"])
        #expect(all.moves.count == 3 && all.failures.isEmpty)
        for name in names {
            #expect(try text(w.target.appendingPathComponent(name)) == "new")
            #expect(try text(w.trash.appendingPathComponent(name)) == "old")
        }
    }

    @Test func movingIntoItsOwnFolderDoesNothing() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        let result = FileActions.move([w.report], into: w.source, onConflict: Self.never, trash: Self.noTrash)
        #expect(result.moves.isEmpty && result.failures.isEmpty && result.skipped == 0)
        #expect(try text(w.report) == "new")
    }

    @Test func aMissingFileIsReportedAndTheRestMove() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        let missing = w.source.appendingPathComponent("Gone.txt")
        let result = FileActions.move([missing, w.report], into: w.target, onConflict: Self.never, trash: Self.noTrash)
        #expect(result.failures.count == 1 && result.failures[0].hasPrefix("Gone.txt"))
        #expect(result.moves.keys.map(\.lastPathComponent) == ["Report.pdf"])
    }

    // MARK: Shelves follow each choice

    @Test func shelvesFollowKeepBothAndKeepSkippedItems() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        let other = w.source.appendingPathComponent("Other.txt")
        try "other".write(to: other, atomically: true, encoding: .utf8)
        try "old".write(to: w.target.appendingPathComponent("Report.pdf"), atomically: true, encoding: .utf8)
        try "old".write(to: w.target.appendingPathComponent("Other.txt"), atomically: true, encoding: .utf8)
        let shelf = Shelf()
        shelf.add([w.report, other, w.album])
        shelf.selectAll()
        let decide: FileActions.ConflictPrompt = { name, _, _ in
            FileActions.ConflictDecision(choice: name == "Report.pdf" ? .keepBoth : .skip)
        }
        let result = FileActions.move([w.report, other, w.album], into: w.target, onConflict: decide, trash: Self.noTrash)
        shelf.relocate(result.moves)
        #expect(shelf.items.map(\.url) == [
            w.target.appendingPathComponent("Report 2.pdf").standardizedFileURL,
            other.standardizedFileURL,
            w.target.appendingPathComponent("Album").standardizedFileURL,
        ])
        #expect(shelf.items.allSatisfy { $0.exists })
        #expect(shelf.selectedItems.count == 3)
    }

    @Test func replaceLeavesOneShelfItemForTheReplacedPath() throws {
        let w = try workspace()
        defer { try? fm.removeItem(at: w.root) }
        let existing = w.target.appendingPathComponent("Report.pdf")
        try "old".write(to: existing, atomically: true, encoding: .utf8)
        // The shelf holds both the file being moved and the one it replaces.
        let shelf = Shelf()
        let keep = w.source.appendingPathComponent("Keep.txt")
        try "keep".write(to: keep, atomically: true, encoding: .utf8)
        shelf.add([existing, keep, w.report])
        shelf.select(shelf.items[2], modifiers: [])
        shelf.scrollTarget = shelf.items[2].id
        // Another shelf holds only the replaced file: it still names that path.
        let second = Shelf()
        second.add([existing])
        let result = FileActions.move([w.report], into: w.target, onConflict: Self.always(.replace), trash: trash(into: w.trash))
        shelf.relocate(result.moves)
        second.relocate(result.moves)
        #expect(shelf.items.map(\.url) == [keep.standardizedFileURL, existing.standardizedFileURL])
        #expect(shelf.selectedItems.map(\.url) == [existing.standardizedFileURL])
        #expect(shelf.scrollTarget == shelf.items[1].id)
        #expect(second.items.map(\.url) == [existing.standardizedFileURL])
        #expect(try text(existing) == "new")
        // Shift-select from the moved item's anchor reaches the first item.
        shelf.select(shelf.items[0], modifiers: .shift)
        #expect(shelf.selectedItems.count == 2)
    }
}
