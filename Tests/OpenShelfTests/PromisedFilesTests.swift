import AppKit
import Testing
@testable import OpenShelf

/// Drags from Photos, Mail and Safari promise files instead of carrying their
/// URLs. Everything here runs without a real drag.
@MainActor
struct PromisedFilesTests {
    private static let metadata = NSPasteboard.PasteboardType("com.apple.NSFilePromiseItemMetaData")
    private static let contentType = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type")

    // MARK: Telling a file drag from others

    @Test func promisesCountAsAFileDrag() {
        #expect(DraggedContent(types: [Self.metadata, Self.contentType]) == .filePromises)
        #expect(DraggedContent(types: [Self.contentType]) == .filePromises)
    }

    @Test func olderFilePromisesCountToo() {
        // Safari still writes the older "files promise" kind for some drags.
        let legacy = PromisedFiles.promiseTypes.filter { $0 != Self.metadata && $0 != Self.contentType }
        #expect(!legacy.isEmpty)
        #expect(legacy.allSatisfy { DraggedContent(types: [$0]) == .filePromises })
    }

    @Test func fileURLsWinOverPromises() {
        #expect(DraggedContent(types: [.fileURL, Self.metadata]) == .fileURLs)
        #expect(DraggedContent(types: [.fileURL]) == .fileURLs)
    }

    @Test func textAndLinksAreNotFileDrags() {
        #expect(DraggedContent(types: [.string]) == .none)
        #expect(DraggedContent(types: [.URL, .string, .html]) == .none)
        #expect(DraggedContent(types: []) == .none)
    }

    // MARK: Reading a drag pasteboard

    @Test func fileURLsAreReadAsTheyAlwaysWere() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let url = URL(fileURLWithPath: "/tmp/openshelf-promise-test.png")
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        #expect(PromisedFiles.draggedFiles(on: pasteboard) == [url])
    }

    @Test func promisesReadAsPlaceholdersOfTheirTypes() throws {
        let source = PromiseSource()
        let pasteboard = source.pasteboard(promising: ["public.heic", "public.jpeg"])
        defer { pasteboard.releaseGlobally() }

        let files = PromisedFiles.draggedFiles(on: pasteboard)
        #expect(files.map(\.pathExtension) == ["heic", "jpeg"])
        #expect(PromisedFiles.arePlaceholders(files))
        #expect(PromisedFiles.drag(ofPlaceholders: files) == pasteboard.changeCount)
    }

    @Test func plainTextHasNoFiles() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("Hello", forType: .string)
        #expect(PromisedFiles.draggedFiles(on: pasteboard).isEmpty)
    }

    // MARK: Placeholders

    @Test func placeholdersTakeTheirTypesExtensions() {
        let files = PromisedFiles.placeholders(
            forFileTypes: ["public.jpeg", "public.heic", "com.apple.quicktime-movie", "com.adobe.pdf", "png", "'JPEG'", ""],
            drag: 42
        )
        #expect(files.map(\.pathExtension) == ["jpeg", "heic", "mov", "pdf", "png", "jpeg", ""])
        #expect(files.map { $0.deletingPathExtension().lastPathComponent } == (1...7).map { "File \($0)" })
        #expect(PromisedFiles.drag(ofPlaceholders: files) == 42)
    }

    @Test func unknownTypesGetNoExtension() {
        #expect(PromisedFiles.pathExtension(forFileType: "com.example.nothing-at-all") == nil)
        #expect(PromisedFiles.pathExtension(forFileType: "dyn.ah62d4rv4gu8y") == nil)
    }

    @Test func onlyPlaceholdersArePlaceholders() {
        let placeholder = PromisedFiles.placeholders(forFileTypes: ["public.png"], drag: 7)[0]
        let real = URL(fileURLWithPath: "/Users/someone/Desktop/File 1.png")
        #expect(PromisedFiles.isPlaceholder(placeholder))
        #expect(!PromisedFiles.isPlaceholder(real))
        #expect(!PromisedFiles.arePlaceholders([placeholder, real]))
        #expect(!PromisedFiles.arePlaceholders([]))
        #expect(PromisedFiles.drag(ofPlaceholders: [real]) == nil)
        // Two drags' placeholders don't belong together.
        let other = PromisedFiles.placeholders(forFileTypes: ["public.png"], drag: 8)[0]
        #expect(PromisedFiles.drag(ofPlaceholders: [placeholder, other]) == nil)
    }

    @Test func wheelsAreBuiltFromThePromisedTypes() {
        let photo = PromisedFiles.placeholders(forFileTypes: ["public.heic"], drag: 1)
        #expect(FileKind(url: photo[0]) == .image)
        let formats = ConversionCatalog.formats(for: photo, tools: ExternalTools())
        #expect(formats.contains(.jpg))
        #expect(!formats.contains(.heic))
        #expect(FileTool.available(for: photo).contains(.crop))

        let attachments = PromisedFiles.placeholders(forFileTypes: ["com.adobe.pdf", "com.adobe.pdf"], drag: 2)
        #expect(FileTool.available(for: attachments).contains(.combinePDF))
    }

    @Test func filesForSomethingElseFailStraightAway() async {
        await #expect(throws: PromisedFileError.nothingPromised) {
            try await PromisedFiles.shared.files(for: [URL(fileURLWithPath: "/tmp/a.png")])
        }
    }

    // MARK: Collecting what arrives

    @Test func collectsEveryFile() async throws {
        let collector = PromiseCollector(expected: 2)
        collector.received(URL(fileURLWithPath: "/tmp/a.jpg"), error: nil)
        collector.received(URL(fileURLWithPath: "/tmp/b.jpg"), error: nil)
        #expect(try await collector.result().map(\.lastPathComponent) == ["a.jpg", "b.jpg"])
    }

    @Test func waitsForTheLastFile() async throws {
        let collector = PromiseCollector(expected: 2)
        collector.received(URL(fileURLWithPath: "/tmp/a.jpg"), error: nil)
        let result = Task { try await collector.result() }
        try await Task.sleep(for: .milliseconds(20))
        collector.received(URL(fileURLWithPath: "/tmp/b.jpg"), error: nil)
        #expect(try await result.value.count == 2)
    }

    @Test func keepsWhatArrivedWhenSomeFail() async throws {
        let collector = PromiseCollector(expected: 2)
        collector.received(URL(fileURLWithPath: "/tmp/a.jpg"), error: CocoaError(.fileReadNoSuchFile))
        collector.received(URL(fileURLWithPath: "/tmp/b.jpg"), error: nil)
        #expect(try await collector.result().map(\.lastPathComponent) == ["b.jpg"])
    }

    @Test func failsWhenNothingArrives() async {
        let collector = PromiseCollector(expected: 1)
        collector.received(URL(fileURLWithPath: "/tmp/a.jpg"), error: CocoaError(.fileReadNoPermission))
        await #expect(throws: CocoaError.self) { try await collector.result() }

        await #expect(throws: PromisedFileError.nothingPromised) {
            try await PromiseCollector(expected: 0).result()
        }
    }

    @Test func cancellingStopsTheWait() async {
        let collector = PromiseCollector(expected: 1)
        let result = Task { try await collector.result() }
        try? await Task.sleep(for: .milliseconds(20))
        result.cancel()
        await #expect(throws: CancellationError.self) { try await result.value }
        // A file arriving afterwards changes nothing.
        collector.received(URL(fileURLWithPath: "/tmp/late.jpg"), error: nil)
    }

    // MARK: Results, keeping and cleaning up

    @Test func resultsMoveFromTheReceivedFolderToTheDestination() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("openshelf-promised-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("Promised")
        let drop = root.appendingPathComponent("drop")
        let desktop = base.appendingPathComponent("Desktop")
        try fm.createDirectory(at: drop, withIntermediateDirectories: true)
        try fm.createDirectory(at: desktop, withIntermediateDirectories: true)
        let converted = drop.appendingPathComponent("IMG_0001.jpg")
        let archive = drop.appendingPathComponent("IMG_0001.tar.gz")
        let extracted = drop.appendingPathComponent("Folder")
        let elsewhere = base.appendingPathComponent("Other.png")
        try Data("jpg".utf8).write(to: converted)
        try Data("tgz".utf8).write(to: archive)
        try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
        try Data("png".utf8).write(to: elsewhere)
        // Already on the Desktop: the result is numbered, not overwritten.
        try Data("old".utf8).write(to: desktop.appendingPathComponent("IMG_0001.jpg"))
        try Data("old".utf8).write(to: desktop.appendingPathComponent("IMG_0001.tar.gz"))

        let moved = try PromisedFiles.relocateOutputs([converted, archive, extracted, elsewhere], from: root, to: desktop)
        #expect(moved.map(\.lastPathComponent) == ["IMG_0001 2.jpg", "IMG_0001 2.tar.gz", "Folder", "Other.png"])
        #expect(moved[3] == elsewhere)
        #expect(try String(contentsOf: moved[0], encoding: .utf8) == "jpg")
        #expect(try String(contentsOf: desktop.appendingPathComponent("IMG_0001.jpg"), encoding: .utf8) == "old")
        #expect(!fm.fileExists(atPath: converted.path))
        #expect(fm.fileExists(atPath: elsewhere.path))
    }

    @Test func resultsElsewhereAreLeftAlone() throws {
        let outputs = [URL(fileURLWithPath: "/tmp/openshelf-not-received.jpg")]
        let root = URL(fileURLWithPath: "/tmp/openshelf-promised-root-\(UUID().uuidString)")
        #expect(try PromisedFiles.relocateOutputs(outputs, from: root, to: root) == outputs)
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func onlyFilesInsideTheFolderCountAsReceived() {
        let root = URL(fileURLWithPath: "/Library/Promised")
        #expect(PromisedFiles.isReceived(URL(fileURLWithPath: "/Library/Promised/drop/a.jpg"), root: root))
        #expect(!PromisedFiles.isReceived(root, root: root))
        #expect(!PromisedFiles.isReceived(URL(fileURLWithPath: "/Library/Promised Else/a.jpg"), root: root))
    }

    @Test func namesSplitAtTheirExtension() {
        #expect(PromisedFiles.splitName("Photo.jpg") == ("Photo", "jpg"))
        #expect(PromisedFiles.splitName("Notes.tar.gz") == ("Notes", "tar.gz"))
        #expect(PromisedFiles.splitName("Folder") == ("Folder", nil))
    }

    @Test func keptFilesMoveOutOfTheReceivedFolder() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("openshelf-kept-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let root = base.appendingPathComponent("Promised")
        let kept = base.appendingPathComponent("Kept")
        let drop = root.appendingPathComponent("drop-1")
        try fm.createDirectory(at: drop, withIntermediateDirectories: true)
        let photo = drop.appendingPathComponent("IMG_0001.heic")
        try Data("heic".utf8).write(to: photo)
        let outside = base.appendingPathComponent("Outside.txt")

        let moved = PromisedFiles.move([photo, outside], receivedIn: root, into: kept)
        #expect(moved[0] == kept.appendingPathComponent("drop-1/IMG_0001.heic"))
        #expect(moved[1] == outside)
        #expect(fm.fileExists(atPath: moved[0].path))
        #expect(!fm.fileExists(atPath: photo.path))
    }

    @Test func cleanupSparesDropsStillArriving() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("openshelf-cleanup-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let done = root.appendingPathComponent("done")
        let arriving = root.appendingPathComponent("arriving")
        try fm.createDirectory(at: done, withIntermediateDirectories: true)
        try fm.createDirectory(at: arriving, withIntermediateDirectories: true)
        try Data().write(to: done.appendingPathComponent("a.jpg"))

        PromisedFiles.removeReceived(in: root, except: [arriving])
        #expect(!fm.fileExists(atPath: done.path))
        #expect(fm.fileExists(atPath: arriving.path))
        // A folder that isn't there yet is nothing to clean.
        PromisedFiles.removeReceived(in: root.appendingPathComponent("missing"), except: [])
    }

    @Test func savedToastNamesTheDesktop() {
        let one = SaveOutcome(saved: [URL(fileURLWithPath: "/tmp/IMG_0001.jpg")], detail: "as JPG", folderName: "Desktop")
        #expect(one.title == "Saved")
        #expect(one.subtitle == "to Desktop")
        let several = SaveOutcome(saved: [URL(fileURLWithPath: "/a.jpg"), URL(fileURLWithPath: "/b.jpg")], detail: "as JPG", folderName: "Desktop")
        #expect(several.title == "Saved 2 files")
        #expect(several.subtitle == "to Desktop")
        // Next to the originals, as before.
        #expect(SaveOutcome(saved: [URL(fileURLWithPath: "/tmp/a.jpg")]).subtitle == "a.jpg")
    }
}

/// Writes real promises to a private pasteboard, as Photos or Mail would to
/// the drag pasteboard.
private final class PromiseSource: NSObject, NSFilePromiseProviderDelegate {
    private let queue = OperationQueue()

    func pasteboard(promising fileTypes: [String]) -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.writeObjects(fileTypes.map { NSFilePromiseProvider(fileType: $0, delegate: self) })
        return pasteboard
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        "Promised." + (PromisedFiles.pathExtension(forFileType: fileType) ?? "dat")
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) {
        do {
            try Data("promised".utf8).write(to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue {
        queue
    }
}
