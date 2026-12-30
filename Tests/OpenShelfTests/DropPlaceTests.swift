import AppKit
import Testing
@testable import OpenShelf

/// Settings → Output's "Save in the folder you drag over".
@MainActor
struct DropPlaceTests {
    static let finder: pid_t = 10, own: pid_t = 20, other: pid_t = 30
    /// Front to back: a dragged picture, a shelf, an invisible overlay, a
    /// browser over half of a Finder window, and the desktop.
    static let windows: [DropPlace.Window] = [
        .init(number: 1, owner: finder, layer: 500, bounds: CGRect(x: 0, y: 0, width: 1000, height: 800)),
        .init(number: 2, owner: own, layer: 3, bounds: CGRect(x: 0, y: 0, width: 100, height: 100)),
        .init(number: 3, owner: other, layer: 0, bounds: CGRect(x: 0, y: 0, width: 1000, height: 800), isInvisible: true),
        .init(number: 4, owner: other, layer: 0, bounds: CGRect(x: 200, y: 200, width: 200, height: 200)),
        .init(number: 5, owner: finder, layer: 0, bounds: CGRect(x: 300, y: 200, width: 300, height: 200)),
        .init(number: 6, owner: finder, layer: -100, bounds: CGRect(x: 0, y: 0, width: 1000, height: 800)),
        .init(number: 7, owner: other, layer: -200, bounds: CGRect(x: 0, y: 0, width: 1000, height: 800)),
    ]

    @Test(arguments: [
        (CGPoint(x: 50, y: 50), DropPlace.Hit.ownWindow),
        (CGPoint(x: 350, y: 300), .elsewhere),
        (CGPoint(x: 500, y: 300), .place(.finderWindow(5))),
        (CGPoint(x: 900, y: 700), .place(.desktop)),
        (CGPoint(x: 2000, y: 700), .elsewhere),
    ])
    func findsWhatTheDragIsOver(point: CGPoint, expected: DropPlace.Hit) {
        #expect(DropPlace.hit(at: point, in: Self.windows, finder: Self.finder, own: Self.own) == expected)
    }

    /// Two folders, with a picture in the first.
    private func folders() throws -> (a: URL, b: URL, picture: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-place-\(UUID().uuidString)", isDirectory: true).standardizedFileURL
        let a = root.appendingPathComponent("A", isDirectory: true), b = root.appendingPathComponent("B", isDirectory: true)
        for folder in [a, b] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let picture = a.appendingPathComponent("Photo.png")
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: picture)
        return (a, b, picture)
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    @Test(arguments: [OutputFormat.jpg, .pdf, .zip, .tgz])
    func savesInTheFolderDraggedOver(format: OutputFormat) async throws {
        let (a, b, picture) = try folders()
        let runner = ConversionRunner()
        runner.convert([picture], to: format, copies: false, into: Task { .found(b) })
        await runner.finish()
        #expect(try names(in: a) == ["Photo.png"])
        #expect(try names(in: b).count == 1)
        // The next conversion isn't affected.
        runner.convert([picture], to: format, copies: false)
        await runner.finish()
        #expect(try names(in: a).count == 2 && names(in: b).count == 1)
    }

    @Test func extractsIntoTheFolderDraggedOver() async throws {
        let (a, b, picture) = try folders()
        let archive = try await ArchiveConversion.zip([picture])
        let runner = ConversionRunner()
        runner.convert([archive], to: .extract, copies: false, into: Task { .found(b) })
        await runner.finish()
        #expect(try names(in: a) == ["Photo.png", archive.lastPathComponent].sorted())
        #expect(try names(in: b).count == 1)
    }

    @Test func savesNextToTheOriginalWhenItCannot() async throws {
        let (a, b, picture) = try folders()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: b.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: b.path) }
        let runner = ConversionRunner()
        for (folder, count) in zip([DropPlace.Folder.none, .notPermitted, .found(b)], 2...) {
            runner.convert([picture], to: .jpg, copies: false, into: Task { folder })
            await runner.finish()
            #expect(try names(in: a).count == count)
        }
        #expect(try names(in: b).isEmpty)
        #expect(ConversionRunner.choice(.found(b), for: [picture]).note == "Can’t save in “B”")
        #expect(ConversionRunner.choice(.notPermitted, for: [picture]).note != nil)
        #expect(ConversionRunner.choice(DropPlace.Folder.none, for: [picture]) == (nil, nil))
        // Already there: nothing to say.
        #expect(ConversionRunner.choice(.found(a), for: [picture]) == (nil, nil))
    }

    @Test func neverSavesInTheTrashOrAnotherAppsStorage() throws {
        let (a, _, picture) = try folders()
        for name in [".Trash", "Photos Library.photoslibrary"] {
            let folder = a.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #expect(SaveLocation.Choice(folder, for: [picture]) == nil)
        }
        #expect(SaveLocation.Choice(picture, for: [picture]) == nil)
    }

    /// Files a conversion makes on the way stay in its own scratch folder.
    @Test func onlyResultsAreSentThere() throws {
        let (a, b, picture) = try folders()
        let choice = try #require(SaveLocation.Choice(b, for: [picture]))
        SaveLocation.$choice.withValue(choice) {
            #expect(OutputNaming.destination(for: picture, pathExtension: "jpg").deletingLastPathComponent().path == b.path)
            let scratch = a.deletingLastPathComponent().appendingPathComponent("Page.html")
            #expect(OutputNaming.destination(for: scratch, pathExtension: "pdf").deletingLastPathComponent().path == a.deletingLastPathComponent().path)
        }
    }

    @Test func isOffByDefault() throws {
        let defaults = try #require(UserDefaults(suiteName: "openshelf-place-\(UUID().uuidString)"))
        let preferences = Preferences(defaults: defaults)
        #expect(!preferences.savesInFolderUnderDrag && !preferences.copiesConversions)
        preferences.savesInFolderUnderDrag = true
        #expect(Preferences(defaults: defaults).savesInFolderUnderDrag)
    }
}
