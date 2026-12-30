import AppKit
import Testing
@testable import OpenShelf

/// Settings → Output's "Copy converted files to the clipboard".
@MainActor
struct CopyConversionTests {
    let folder: URL
    let picture: URL
    let pasteboard = NSPasteboard.withUniqueName()

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-copy-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        picture = folder.appendingPathComponent("Photo.png")
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: picture)
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)
    }

    /// Runs one batch to its end; returns the names on the clipboard.
    func names(after start: (ConversionRunner) -> Void) async -> [String] {
        let runner = ConversionRunner()
        runner.pasteboard = pasteboard
        start(runner)
        await runner.finish()
        return (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).map(\.lastPathComponent)
    }

    @Test func copiesTheResultAndStillSavesIt() async {
        #expect(await names { $0.convert([picture], to: .jpg, copies: true) } == ["Photo.jpg"])
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Photo.jpg").path))
    }

    @Test func leavesTheClipboardAloneOtherwise() async throws {
        let broken = folder.appendingPathComponent("Broken.png")
        try Data("not a picture".utf8).write(to: broken)
        #expect(await names { $0.convert([picture], to: .jpg, copies: false) }.isEmpty)
        #expect(await names { $0.convert([picture, broken], to: .jpg, copies: true) }.isEmpty)
        #expect(await names { runner in runner.unattended { runner.convert([picture], to: .jpg, copies: true) } }.isEmpty)
        #expect(pasteboard.string(forType: .string) == "before")
    }

    @Test func theMessageSaysItWasCopied() {
        let one = [folder.appendingPathComponent("a.jpg")]
        #expect(SaveOutcome(saved: one, isCopied: true).title == "Saved · copied")
        #expect(SaveOutcome(saved: one + one, isCopied: true).title == "Saved 2 files · copied")
        let mixed = SaveOutcome(saved: one, unchanged: 1, unchangedLabel: "skipped", isCopied: true)
        #expect(mixed.title == "1 saved · 1 skipped" && mixed.subtitle == "Copied to the clipboard")
    }

    /// Undo doesn't leave files from the Trash ready to paste, or clear
    /// something copied since.
    @Test func undoEmptiesTheClipboardOnlyIfTheFilesAreStillOnIt() async throws {
        for copiedSince in [false, true] {
            let result = folder.appendingPathComponent("Result.txt")
            try Data("x".utf8).write(to: result)
            let count = FileActions.copyFiles([result], to: pasteboard)
            // Nothing of the test's goes in the real Trash.
            let undone = SavedFiles([result], madeFrom: []).undo { try FileManager.default.removeItem(at: $0) }
            if copiedSince { pasteboard.clearContents(); pasteboard.setString("newer", forType: .string) }
            SavedFilesActions.forget(undone.trashed, copied: (pasteboard, count))
            #expect(pasteboard.string(forType: .string) == (copiedSince ? "newer" : nil))
            #expect((pasteboard.readObjects(forClasses: [NSURL.self]) ?? []).isEmpty)
        }
    }
}
