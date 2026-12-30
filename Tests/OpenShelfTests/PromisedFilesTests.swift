import AppKit
import Testing
@testable import OpenShelf

/// Drags from Photos, Mail and Safari promise files instead of (or as well
/// as) carrying their URLs. Everything here runs without a real drag.
@MainActor
struct PromisedFilesTests {
    private static let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)

    /// The types Photos (macOS 27) put on the drag pasteboard for one photo
    /// (besides one more dyn.* type).
    private static let photosTypes: [NSPasteboard.PasteboardType] = [
        "com.apple.NSFilePromiseItemMetaData",
        "com.apple.pasteboard.promised-file-name",
        "com.apple.pasteboard.promised-suggested-file-name",
        "com.apple.pasteboard.promised-file-content-type",
        "com.apple.pasteboard.NSFilePromiseID",
        "com.apple.photos.object-reference.asset",
        "public.jpeg",
        "public.file-url",
        "com.apple.pasteboard.promised-file-url",
        "dyn.ah62d4rv4gu8yc6durvwwa3xmrvw1gkdusm1044pxqyuha2pxsvw0e55bsmwca7d3sbwu",
    ].map(NSPasteboard.PasteboardType.init(rawValue:))

    /// The reduced-size copy inside the library that Photos' file URL points to.
    private static let photosDerivative = URL(
        fileURLWithPath: "/Users/someone/Pictures/Photos Library.photoslibrary/resources/derivatives/F/F1E1C78B-CE55-4C2A_1_105_c.jpeg"
    )

    // MARK: Telling what a drag carries

    @Test func photosDragsArePromisesNotTheLibraryCopy() {
        let files = DraggedFiles.classify(types: Self.photosTypes, fileURLs: [Self.photosDerivative], promisedFileTypes: ["public.jpeg"], home: Self.home)
        #expect(files == .promised(fileTypes: ["public.jpeg"]))
    }

    @Test func mailAttachmentsArePromisesNotMailsCopy() {
        let attachment = URL(fileURLWithPath: "/Users/someone/Library/Containers/com.apple.mail/Data/Library/Mail Downloads/1A2B/Invoice.pdf")
        let types: [NSPasteboard.PasteboardType] = [.init("com.apple.NSFilePromiseItemMetaData"), .fileURL]
        #expect(DraggedFiles.classify(types: types, fileURLs: [attachment], promisedFileTypes: ["com.adobe.pdf"], home: Self.home) == .promised(fileTypes: ["com.adobe.pdf"]))
        let groupContainer = URL(fileURLWithPath: "/Users/someone/Library/Group Containers/group.com.example/Shared/a.png")
        #expect(DraggedFiles.classify(types: types, fileURLs: [groupContainer], promisedFileTypes: ["public.png"], home: Self.home) == .promised(fileTypes: ["public.png"]))
    }

    @Test func finderDragsStayAsTheyAre() {
        let file = URL(fileURLWithPath: "/Users/someone/Desktop/Photo.heic")
        #expect(DraggedFiles.classify(types: [.fileURL], fileURLs: [file], promisedFileTypes: [], home: Self.home) == .urls([file]))
        // Without a promise, even a file in a container is used where it is.
        let contained = URL(fileURLWithPath: "/Users/someone/Library/Containers/com.example/Data/a.png")
        #expect(DraggedFiles.classify(types: [.fileURL], fileURLs: [contained], promisedFileTypes: [], home: Self.home) == .urls([contained]))
        // A promise alongside a URL somewhere ordinary: the URL, as before.
        let types = [NSPasteboard.PasteboardType("com.apple.NSFilePromiseItemMetaData"), .fileURL]
        #expect(DraggedFiles.classify(types: types, fileURLs: [file], promisedFileTypes: ["public.heic"], home: Self.home) == .urls([file]))
    }

    @Test func promisesThatDecodeToNothingOpenNoWheel() {
        // Not even the library copy is used instead.
        #expect(DraggedFiles.classify(types: Self.photosTypes, fileURLs: [Self.photosDerivative], promisedFileTypes: [], home: Self.home) == .none)
        #expect(DraggedFiles.classify(types: [.init("com.apple.NSFilePromiseItemMetaData")], fileURLs: [], promisedFileTypes: [], home: Self.home) == .none)
    }

    @Test func linkAndTextPromisesOpenNoWheel() {
        let types = [NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type"), .URL, .string]
        for fileType in ["com.apple.web-internet-location", "webloc", "public.url", "public.utf8-plain-text", "com.apple.finder.textclipping"] {
            #expect(DraggedFiles.classify(types: types, fileURLs: [], promisedFileTypes: [fileType], home: Self.home) == .none, "\(fileType)")
        }
        // A link promised with a real file still counts.
        #expect(DraggedFiles.classify(types: types, fileURLs: [], promisedFileTypes: ["webloc", "public.jpeg"], home: Self.home) == .promised(fileTypes: ["webloc", "public.jpeg"]))
    }

    @Test func olderFilePromisesCountToo() {
        // Safari still writes the older "files promise" kind for some drags.
        let legacy = NSPasteboard.PasteboardType("dyn.ah62d4rv4gu8yc6durvwwa3xmrvw1gkdusm1044pxqyuha2pxsvw0e55bsmwca7d3sbwu")
        #expect(PromisedFiles.promiseTypes.contains(legacy))
        #expect(DraggedFiles.classify(types: [legacy], fileURLs: [], promisedFileTypes: ["jpg"], home: Self.home) == .promised(fileTypes: ["jpg"]))
    }

    @Test func textAndLinksAreNotFileDrags() {
        #expect(DraggedFiles.classify(types: [.string], fileURLs: [], promisedFileTypes: [], home: Self.home) == .none)
        #expect(DraggedFiles.classify(types: [.URL, .string, .html], fileURLs: [], promisedFileTypes: [], home: Self.home) == .none)
    }

    // MARK: Reading a drag pasteboard

    @Test func fileURLsAreReadAsTheyAlwaysWere() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let url = URL(fileURLWithPath: "/tmp/openshelf-promise-test.png")
        pasteboard.clearContents()
        pasteboard.writeObjects([url as NSURL])
        #expect(PromisedFiles.draggedFiles(on: pasteboard) == [url])
    }

    @Test func aPhotosLikePasteboardReadsAsPromisedPlaceholders() {
        let source = PromiseSource()
        let pasteboard = source.pasteboard(promising: ["public.jpeg"], alsoCarrying: Self.photosDerivative)
        defer { pasteboard.releaseGlobally() }
        let written = Set((pasteboard.types ?? []).map(\.rawValue))
        let photos = ["com.apple.NSFilePromiseItemMetaData", "com.apple.pasteboard.promised-file-content-type", "com.apple.photos.object-reference.asset", "public.jpeg", "public.file-url"]
        #expect(Set(photos).isSubset(of: written))

        let files = PromisedFiles.draggedFiles(on: pasteboard)
        #expect(files.map(\.pathExtension) == ["jpeg"])
        #expect(PromisedFiles.arePlaceholders(files))
        #expect(PromisedFiles.drag(ofPlaceholders: files) == pasteboard.changeCount)
    }

    @Test func severalPromisesReadAsSeveralPlaceholders() {
        let source = PromiseSource()
        let pasteboard = source.pasteboard(promising: ["public.heic", "com.adobe.pdf"])
        defer { pasteboard.releaseGlobally() }
        #expect(PromisedFiles.draggedFiles(on: pasteboard).map(\.pathExtension) == ["heic", "pdf"])
    }

    @Test func fakePhotosItemsThatDontDecodeHaveNoFiles() {
        // Photos' exact types, but metadata no receiver can read: no wheel,
        // and the library copy isn't used instead.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        for type in Self.photosTypes where type != .fileURL {
            item.setData(Data(), forType: type)
        }
        item.setString("public.jpeg", forType: .init("com.apple.pasteboard.promised-file-content-type"))
        item.setString(Self.photosDerivative.absoluteString, forType: .fileURL)
        pasteboard.writeObjects([item])
        #expect(PromisedFiles.draggedFiles(on: pasteboard).isEmpty)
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

    @Test func unknownTypesGetNoExtensionButStillCount() {
        #expect(PromisedFiles.pathExtension(forFileType: "com.example.nothing-at-all") == nil)
        #expect(PromisedFiles.pathExtension(forFileType: "dyn.ah62d4rv4gu8y") == nil)
        #expect(PromisedFiles.isReceivable(fileType: "com.example.nothing-at-all"))
        #expect(PromisedFiles.isReceivable(fileType: ""))
        #expect(PromisedFiles.isReceivable(fileType: "public.html"))
        #expect(!PromisedFiles.isReceivable(fileType: "public.plain-text"))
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
        let photo = PromisedFiles.placeholders(forFileTypes: ["public.jpeg"], drag: 1)
        #expect(FileKind(url: photo[0]) == .image)
        let formats = ConversionCatalog.formats(for: photo, tools: ExternalTools())
        #expect(formats.contains(.png))
        #expect(!formats.contains(.jpg))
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

    @Test func theReaderWorksOffTheMainThread() async throws {
        // AppKit calls the reader on the promise queue, never the main thread.
        let collector = PromiseCollector(quietPeriod: .milliseconds(10))
        let reader = collector.reader
        collector.expect(2)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                #expect(!Thread.isMainThread)
                reader(URL(fileURLWithPath: "/tmp/a.jpg"), nil)
                reader(URL(fileURLWithPath: "/tmp/b.jpg"), nil)
                done.resume()
            }
        }
        #expect(try await collector.result() == .init(urls: [URL(fileURLWithPath: "/tmp/a.jpg"), URL(fileURLWithPath: "/tmp/b.jpg")], missing: 0))
    }

    @Test func takesMoreFilesThanThePromisesNamed() async throws {
        // An older-style promise lists one type for three files.
        let collector = PromiseCollector(quietPeriod: .milliseconds(100))
        collector.received(URL(fileURLWithPath: "/tmp/a.jpg"), error: nil)
        collector.expect(1)
        collector.received(URL(fileURLWithPath: "/tmp/b.jpg"), error: nil)
        collector.received(URL(fileURLWithPath: "/tmp/c.jpg"), error: nil)
        #expect(try await collector.result().urls.count == 3)
    }

    @Test func waitsForTheLastFile() async throws {
        // Far longer than a slow machine takes to get back to this test.
        let collector = PromiseCollector(quietPeriod: .milliseconds(10), stallTimeout: .seconds(600))
        collector.expect(2)
        collector.received(URL(fileURLWithPath: "/tmp/a.jpg"), error: nil)
        let result = Task { try await collector.result() }
        try await Task.sleep(for: .milliseconds(50))
        collector.received(URL(fileURLWithPath: "/tmp/b.jpg"), error: nil)
        #expect(try await result.value == .init(urls: [URL(fileURLWithPath: "/tmp/a.jpg"), URL(fileURLWithPath: "/tmp/b.jpg")], missing: 0))
    }

    @Test func saysHowManyDidntArrive() async throws {
        let collector = PromiseCollector(quietPeriod: .milliseconds(10), stallTimeout: .milliseconds(50))
        collector.expect(3)
        collector.received(URL(fileURLWithPath: "/tmp/a.jpg"), error: CocoaError(.fileReadNoSuchFile))
        collector.received(URL(fileURLWithPath: "/tmp/b.jpg"), error: nil)
        // The third never comes.
        #expect(try await collector.result() == .init(urls: [URL(fileURLWithPath: "/tmp/b.jpg")], missing: 2))
    }

    @Test func failsWhenNothingArrives() async {
        let collector = PromiseCollector(quietPeriod: .milliseconds(10))
        collector.expect(1)
        collector.received(URL(fileURLWithPath: "/tmp/a.jpg"), error: CocoaError(.fileReadNoPermission))
        await #expect(throws: CocoaError.self) { try await collector.result() }

        let empty = PromiseCollector()
        empty.expect(0)
        await #expect(throws: PromisedFileError.nothingPromised) { try await empty.result() }
    }

    @Test func cancellingStopsTheWait() async {
        let collector = PromiseCollector()
        collector.expect(1)
        let result = Task { try await collector.result() }
        try? await Task.sleep(for: .milliseconds(20))
        result.cancel()
        await #expect(throws: CancellationError.self) { try await result.value }
        // A file arriving afterwards changes nothing.
        collector.received(URL(fileURLWithPath: "/tmp/late.jpg"), error: nil)
    }

    // MARK: Saying what went wrong

    @Test func failuresAreSaidInWords() {
        let photo = PromisedFiles.placeholders(forFileTypes: ["public.jpeg"], drag: 1)
        let noun = PromisedFiles.noun(for: photo)
        let refused = PromisedFiles.failureToast(for: CocoaError(.fileWriteNoPermission), noun: noun, count: 1, source: "Photos")
        #expect(refused.title == "Photos didn’t hand over the photo")
        #expect(refused.subtitle == "Try dragging again")

        let pdfs = PromisedFiles.placeholders(forFileTypes: ["com.adobe.pdf", "com.adobe.pdf"], drag: 2)
        let notDropped = PromisedFiles.failureToast(for: PromisedFileError.notDropped, noun: PromisedFiles.noun(for: pdfs), count: 2, source: "Mail")
        #expect(notDropped.title == "Nothing was dropped")
        #expect(notDropped.subtitle == "Let go over the wheel to use the files")

        #expect(PromisedFiles.failureToast(for: CancellationError(), noun: noun, count: 1, source: nil).title == "Cancelled")
        #expect(PromisedFiles.failureToast(for: PromisedFileError.notDelivered, noun: noun, count: 1, source: nil).title == "The app didn’t hand over the photo")
    }

    // MARK: Where results go

    @Test func otherAppsStorageIsRecognised() {
        #expect(SaveLocation.isAnotherAppsStorage(Self.photosDerivative, home: Self.home))
        #expect(SaveLocation.isAnotherAppsStorage(URL(fileURLWithPath: "/Volumes/Photos/Old.photoslibrary/originals/a.heic"), home: Self.home))
        #expect(SaveLocation.isAnotherAppsStorage(URL(fileURLWithPath: "/Users/someone/Library/Containers/com.apple.mail/Data/a.pdf"), home: Self.home))
        #expect(SaveLocation.isAnotherAppsStorage(URL(fileURLWithPath: "/Users/someone/Library/Group Containers/group.x/a.pdf"), home: Self.home))
        #expect(SaveLocation.isAnotherAppsStorage(URL(fileURLWithPath: "/Users/someone/Library/Mail/V10/a.emlx"), home: Self.home))
        #expect(!SaveLocation.isAnotherAppsStorage(URL(fileURLWithPath: "/Users/someone/Desktop/a.jpg"), home: Self.home))
        #expect(!SaveLocation.isAnotherAppsStorage(URL(fileURLWithPath: "/Users/someone/Library/Mobile Documents/a.jpg"), home: Self.home))
        #expect(!SaveLocation.isAnotherAppsStorage(URL(fileURLWithPath: "/Users/someone/Pictures/Photos Library Export/a.jpg"), home: Self.home))
    }

    @Test func resultsGoToTheDesktopInsteadOfAnotherAppsStorage() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("openshelf-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let desktop = base.appendingPathComponent("Desktop")
        let downloads = base.appendingPathComponent("Downloads")
        let received = base.appendingPathComponent("Promised")
        try fm.createDirectory(at: desktop, withIntermediateDirectories: true)
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        let places = SaveLocation.Places(home: Self.home, received: [received], fallbacks: [desktop, downloads])

        let library = Self.photosDerivative.deletingLastPathComponent()
        #expect(SaveLocation.folder(forResultsIn: library, places: places) == desktop)
        #expect(SaveLocation.folder(forResultsIn: received.appendingPathComponent("drop"), places: places) == desktop)
        let ordinary = base.appendingPathComponent("Pictures")
        #expect(SaveLocation.folder(forResultsIn: ordinary, places: places) == ordinary)

        // A Desktop that can't be written to: Downloads.
        let unwritable = SaveLocation.Places(home: Self.home, received: [received], fallbacks: [base.appendingPathComponent("Missing"), downloads])
        #expect(SaveLocation.folder(forResultsIn: library, places: unwritable) == downloads)
    }

    /// The folder a screenshot is in while its floating thumbnail shows (#71).
    private static let thumbnailFolder = URL(
        fileURLWithPath: "/var/folders/ab/cd1234/T/TemporaryItems/NSIRD_screencaptureui_x1Y2z3", isDirectory: true
    )

    @Test func temporaryItemsAreRecognised() {
        #expect(SaveLocation.isTemporaryItems(Self.thumbnailFolder))
        #expect(SaveLocation.isTemporaryItems(URL(fileURLWithPath: "/private" + Self.thumbnailFolder.path)))
        #expect(SaveLocation.isScreenshotThumbnailFolder(Self.thumbnailFolder))
        let otherApp = URL(fileURLWithPath: "/var/folders/ab/cd1234/T/TemporaryItems/NSIRD_Preview_x1Y2z3")
        #expect(SaveLocation.isTemporaryItems(otherApp))
        #expect(!SaveLocation.isScreenshotThumbnailFolder(otherApp))
        // OpenShelf's own scratch folders, and a person's folder of that name.
        #expect(!SaveLocation.isTemporaryItems(IntentFiles.temporaryFolder))
        #expect(!SaveLocation.isTemporaryItems(URL(fileURLWithPath: "/Users/someone/TemporaryItems")))
    }

    @Test func screenshotThumbnailResultsGoWhereScreenshotsAreSaved() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("openshelf-shots-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let desktop = base.appendingPathComponent("Desktop")
        let screenshots = base.appendingPathComponent("Screenshots")
        try fm.createDirectory(at: desktop, withIntermediateDirectories: true)
        try fm.createDirectory(at: screenshots, withIntermediateDirectories: true)

        var places = SaveLocation.Places(home: Self.home, received: [], fallbacks: [desktop], screenshots: screenshots)
        #expect(SaveLocation.folder(forResultsIn: Self.thumbnailFolder, places: places) == screenshots)
        // Only screenshots go there; anything else redirected goes to the Desktop.
        let otherApp = Self.thumbnailFolder.deletingLastPathComponent().appendingPathComponent("NSIRD_Preview_x1Y2z3")
        #expect(SaveLocation.folder(forResultsIn: otherApp, places: places) == desktop)
        #expect(SaveLocation.folder(forResultsIn: Self.photosDerivative.deletingLastPathComponent(), places: places) == desktop)

        // A screenshot folder that's gone, or none known: the Desktop.
        places.screenshots = base.appendingPathComponent("Missing")
        #expect(SaveLocation.folder(forResultsIn: Self.thumbnailFolder, places: places) == desktop)
        places.screenshots = nil
        #expect(SaveLocation.folder(forResultsIn: Self.thumbnailFolder, places: places) == desktop)
    }

    @Test func outputNamingNeverPicksAScreenshotsTemporaryFolder() {
        let screenshot = Self.thumbnailFolder.appendingPathComponent("Screenshot.png")
        #expect(!SaveLocation.isTemporaryItems(OutputNaming.destination(for: screenshot, pathExtension: "jpg")))
    }

    @Test func outputNamingNeverPicksAPhotosLibrary() {
        let destination = OutputNaming.destination(for: Self.photosDerivative, pathExtension: "png")
        #expect(!SaveLocation.isAnotherAppsStorage(destination))
        #expect(destination.lastPathComponent.hasSuffix(".png"))
        let received = PromisedFiles.receivingFolder.appendingPathComponent("drop/IMG_0001.heic")
        #expect(!SaveLocation.isInside(OutputNaming.destination(for: received, pathExtension: "jpg"), PromisedFiles.receivingFolder))
        let kept = PromisedFiles.keptFolder.appendingPathComponent("drop/IMG_0001.heic")
        #expect(!SaveLocation.isInside(OutputNaming.destination(for: kept, pathExtension: "jpg"), PromisedFiles.keptFolder))
    }

    @Test func theToastNamesWhereResultsWent() {
        let places = SaveLocation.Places(home: Self.home, received: [], fallbacks: [])
        let saved = [URL(fileURLWithPath: "/Users/someone/Desktop/Photo.png")]
        #expect(SaveLocation.redirectedFolderName(sources: [Self.photosDerivative], saved: saved, places: places) == "Desktop")
        let finder = URL(fileURLWithPath: "/Users/someone/Desktop/Photo.jpg")
        #expect(SaveLocation.redirectedFolderName(sources: [finder], saved: saved, places: places) == nil)

        let one = SaveOutcome(saved: saved, detail: "as PNG", folderName: "Desktop")
        #expect(one.title == "Saved")
        #expect(one.subtitle == "to Desktop")
        #expect(SaveOutcome(saved: saved).subtitle == "Photo.png")
    }

    // MARK: Keeping and cleaning up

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

    @Test func cleanupSparesArrivingAndHeldFiles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("openshelf-cleanup-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let done = root.appendingPathComponent("done")
        let arriving = root.appendingPathComponent("arriving")
        let held = root.appendingPathComponent("held")
        for folder in [done, arriving, held] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent("a.jpg"))
        }

        PromisedFiles.removeReceived(in: root, sparing: [arriving], held: [held.appendingPathComponent("a.jpg").path])
        #expect(!fm.fileExists(atPath: done.path))
        #expect(fm.fileExists(atPath: arriving.path))
        #expect(fm.fileExists(atPath: held.path))
        // A folder that isn't there yet is nothing to clean.
        PromisedFiles.removeReceived(in: root.appendingPathComponent("missing"), sparing: [], held: [])
    }

    @Test func keptFilesNoShelfHoldsAreSweptOnceOld() throws {
        let fm = FileManager.default
        let kept = fm.temporaryDirectory.appendingPathComponent("openshelf-sweep-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: kept) }
        let old = kept.appendingPathComponent("old")
        let shelved = kept.appendingPathComponent("shelved")
        let recent = kept.appendingPathComponent("recent")
        for folder in [old, shelved, recent] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent("a.jpg"))
        }
        let twoDaysAgo = Date(timeIntervalSinceNow: -2 * 24 * 60 * 60)
        try fm.setAttributes([.creationDate: twoDaysAgo], ofItemAtPath: old.path)
        try fm.setAttributes([.creationDate: twoDaysAgo], ofItemAtPath: shelved.path)

        PromisedFiles.sweepKept(in: kept, sparing: [shelved.appendingPathComponent("a.jpg")], before: Date(timeIntervalSinceNow: -24 * 60 * 60))
        #expect(!fm.fileExists(atPath: old.path))
        #expect(fm.fileExists(atPath: shelved.path))
        #expect(fm.fileExists(atPath: recent.path))
    }
}

/// Writes real promises to a private pasteboard, as Photos or Mail would to
/// the drag pasteboard; optionally with a file URL and Photos' other types.
private final class PromiseSource: NSObject, NSFilePromiseProviderDelegate {
    func pasteboard(promising fileTypes: [String], alsoCarrying fileURL: URL? = nil) -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.writeObjects(fileTypes.map { fileType in
            let provider = PhotosLikeProvider(fileType: fileType, delegate: self)
            provider.fileURL = fileURL
            return provider
        })
        return pasteboard
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        "Promised." + (PromisedFiles.pathExtension(forFileType: fileType) ?? "dat")
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping ((any Error)?) -> Void) {
        completionHandler(nil)
    }
}

/// A promise that also carries a URL to the app's own copy and an asset
/// reference, like Photos' drags.
private final class PhotosLikeProvider: NSFilePromiseProvider {
    var fileURL: URL?
    private static let asset = NSPasteboard.PasteboardType("com.apple.photos.object-reference.asset")

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        let types = super.writableTypes(for: pasteboard)
        guard fileURL != nil else { return types }
        return types + [Self.asset, .init("public.jpeg"), .fileURL]
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        switch type {
        case .fileURL: fileURL?.absoluteString
        case Self.asset, .init("public.jpeg"): Data([0xFF, 0xD8])
        default: super.pasteboardPropertyList(forType: type)
        }
    }
}
