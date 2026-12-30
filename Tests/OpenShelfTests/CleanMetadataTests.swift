import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OpenShelf

/// Metadata left out of converted images, shared copies and Clean Metadata's
/// copies, checked by reading the files back.
struct CleanMetadataTests {
    private static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-clean-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Red on the left, blue on the right, see-through at the bottom, in Display P3.
    private static func picture() -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let context = CGContext(data: nil, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(colorSpace: space, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: 20, width: 32, height: 20))
        context.setFillColor(CGColor(colorSpace: space, components: [0, 0, 1, 1])!)
        context.fill(CGRect(x: 32, y: 20, width: 32, height: 20))
        return context.makeImage()!
    }

    /// What a phone writes: place, camera, dates, captions and a turned picture.
    private static var details: [CFString: Any] { [
        kCGImagePropertyOrientation: 6,
        kCGImagePropertyGPSDictionary: [
            kCGImagePropertyGPSLatitude: 33.42, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 111.93, kCGImagePropertyGPSLongitudeRef: "W",
        ],
        kCGImagePropertyTIFFDictionary: [
            kCGImagePropertyTIFFMake: "TestCam", kCGImagePropertyTIFFModel: "One",
            kCGImagePropertyTIFFDateTime: "2026:10:20 10:00:00", kCGImagePropertyTIFFOrientation: 6,
        ],
        kCGImagePropertyExifDictionary: [
            kCGImagePropertyExifDateTimeOriginal: "2026:10:20 10:00:00", kCGImagePropertyExifLensModel: "TestLens",
        ],
        kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: "Private caption"],
    ] }

    private static func write(_ type: UTType, to url: URL, pictures: [[CFString: Any]] = [details]) throws {
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, pictures.count, nil))
        for properties in pictures { CGImageDestinationAddImage(destination, picture(), properties as CFDictionary) }
        try #require(CGImageDestinationFinalize(destination))
    }

    private static func properties(_ url: URL) throws -> [CFString: Any] {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    /// Nothing private by name in ImageIO's properties, nor as text in the bytes.
    private static func expectClean(_ url: URL, _ comment: Comment) throws {
        let properties = try Self.properties(url)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil, comment)
        #expect(properties[kCGImagePropertyIPTCDictionary] == nil, comment)
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect(tiff?[kCGImagePropertyTIFFMake] == nil && tiff?[kCGImagePropertyTIFFDateTime] == nil, comment)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil && exif?[kCGImagePropertyExifLensModel] == nil, comment)
        let bytes = try Data(contentsOf: url)
        for text in ["TestCam", "TestLens", "2026:10:20", "Private caption"] {
            #expect(bytes.range(of: Data(text.utf8)) == nil, comment)
        }
        #expect(MetadataStripper.leftoverMetadata(at: url).isEmpty, comment)
    }

    /// The colour at a point of the picture as it shows, from its top left.
    private static func color(_ image: CGImage, x: Double, y: Double) -> (red: Int, blue: Int, alpha: Int) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let width = Double(image.width), height = Double(image.height)
        context.draw(image, in: CGRect(x: -(x * width).rounded(.down), y: -((1 - y) * height).rounded(.down), width: width, height: height))
        return (Int(pixel[0]), Int(pixel[2]), Int(pixel[3]))
    }

    /// Orientation 6 turns the picture a quarter clockwise: red on top, blue
    /// below, and the see-through half on the left.
    private static func expectUpright(_ url: URL, isTransparent: Bool, _ comment: Comment) throws {
        let image = try EditableImage.load(url)
        #expect(image.cgImage.width == 40 && image.cgImage.height == 64, comment)
        let top = color(image.cgImage, x: 0.75, y: 0.25), bottom = color(image.cgImage, x: 0.75, y: 0.75)
        #expect(top.red > 180 && top.blue < 80, comment)
        #expect(bottom.blue > 180 && bottom.red < 80, comment)
        if isTransparent { #expect(color(image.cgImage, x: 0.25, y: 0.5).alpha < 20, comment) }
        #expect((image.properties[kCGImagePropertyProfileName] as? String)?.contains("P3") == true, comment)
    }

    // MARK: Convert

    @Test(arguments: [UTType.jpeg, .heic])
    func convertedImagesLoseTheirMetadata(from type: UTType) async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("Photo.\(type == .jpeg ? "jpg" : "heic")")
        try Self.write(type, to: photo)
        let before = try Data(contentsOf: photo)
        #expect(MetadataStripper.leftoverMetadata(at: photo).contains("location"))

        var settings = OutputSettings.automatic
        settings.image.removesMetadata = true
        for format in [OutputFormat.png, .jpg, .heic, .tiff, .avif, .bmp, .gif] {
            // Not every Mac writes AVIF.
            guard let result = format.imageIOType, result != type, EditableImage.writableTypes.contains(result) else { continue }
            let output = try await Converter.convert(photo, to: format, tools: ExternalTools(), settings: settings) { _ in }
            try Self.expectClean(output[0], "\(format)")
            // BMP and GIF hold no profile, and macOS writes JPEG from flattened sRGB pixels.
            if ![.bmp, .gif, .jpg].contains(format) {
                try Self.expectUpright(output[0], isTransparent: type == .heic, "\(format)")
            }
        }
        #expect(try Data(contentsOf: photo) == before)
    }

    /// Off, as it is by default, conversions keep what they always have.
    @Test func convertedImagesKeepTheirMetadataByDefault() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("Photo.heic")
        try Self.write(.heic, to: photo)
        #expect(!OutputSettings.automatic.image.removesMetadata)
        let output = try await Converter.convert(photo, to: .jpg, tools: ExternalTools()) { _ in }
        #expect(MetadataStripper.leftoverMetadata(at: output[0]).contains("location"))
    }

    // MARK: Share

    @Test(arguments: [UTType.jpeg, .heic])
    func sharedImagesAreCleanCopies(of type: UTType) throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = "Photo.\(type == .jpeg ? "jpg" : "heic")"
        let photo = folder.appendingPathComponent(name)
        try Self.write(type, to: photo)
        let before = try Data(contentsOf: photo)
        let notes = folder.appendingPathComponent("Notes.txt")
        try Data("notes".utf8).write(to: notes)

        let root = folder.appendingPathComponent("Shared", isDirectory: true)
        let files = try ShareCleaning.clean([photo, notes], in: root)

        #expect(files.count == 2 && files[1] == notes)
        // The person receiving it sees the original's name.
        #expect(files[0].lastPathComponent == name)
        #expect(files[0].path.hasPrefix(root.path))
        try Self.expectClean(files[0], "\(type)")
        try Self.expectUpright(files[0], isTransparent: type == .heic, "\(type)")
        #expect(try Data(contentsOf: photo) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["Notes.txt", name, "Shared"].sorted())
    }

    @Test func aCleanImageIsSharedAsACopyWithoutFindersNotes() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = folder.appendingPathComponent("Plain.png")
        try Self.write(.png, to: picture, pictures: [[:]])
        #expect(setxattr(picture.path, "com.apple.metadata:kMDItemWhereFroms", "secret", 6, 0, 0) == 0)

        let copy = try ShareCleaning.clean([picture], in: folder.appendingPathComponent("Shared"))[0]
        #expect(copy != picture)
        #expect(try Data(contentsOf: copy) == Data(contentsOf: picture))
        #expect(getxattr(copy.path, "com.apple.metadata:kMDItemWhereFroms", nil, 0, 0, 0) == -1)
    }

    @Test func imagesWithTheSameNameBothArrive() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photos = try ["a", "b"].map { name in
            let sub = folder.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
            let photo = sub.appendingPathComponent("Photo.jpg")
            try Self.write(.jpeg, to: photo)
            return photo
        }
        let files = try ShareCleaning.clean(photos, in: folder.appendingPathComponent("Shared"))
        #expect(files.map(\.lastPathComponent) == ["Photo.jpg", "Photo 2.jpg"])
    }

    /// An image nobody can read might hold anything, so nothing is shared:
    /// not even the copies already made.
    @Test func anImageThatCantBeCleanedStopsTheShare() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("Photo.jpg"), broken = folder.appendingPathComponent("Broken.jpg")
        try Self.write(.jpeg, to: photo)
        try Data("not a picture".utf8).write(to: broken)
        let root = folder.appendingPathComponent("Shared", isDirectory: true)
        #expect(throws: ShareCleaning.Failure(file: "Broken.jpg")) {
            try ShareCleaning.clean([photo, broken], in: root)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

        let alone = ShareCleaning.toast(for: .init(file: "Broken.jpg"), sharing: 1)
        #expect(alone.title == "Couldn’t remove metadata" && alone.subtitle == "“Broken.jpg” wasn’t shared")
        #expect(ShareCleaning.toast(for: .init(file: "Broken.jpg"), sharing: 2).subtitle == "Nothing shared: “Broken.jpg”")
    }

    @MainActor
    @Test func sharingIsUnchangedUnlessAsked() async throws {
        let name = "openshelf-share-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults: defaults)
        #expect(!preferences.removesMetadataWhenSharing)
        preferences.removesMetadataWhenSharing = true
        #expect(Preferences(defaults: defaults).removesMetadataWhenSharing)

        let missing = [URL(fileURLWithPath: "/nowhere/Photo.jpg")]
        #expect(await ShareCleaning.files(toShare: missing, removesMetadata: false) == missing)
    }

    @Test func oldCopiesAreCleared() throws {
        let root = try Self.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let share = root.appendingPathComponent("share", isDirectory: true)
        try FileManager.default.createDirectory(at: share, withIntermediateDirectories: true)
        ShareCleaning.sweep(root)
        #expect(FileManager.default.fileExists(atPath: share.path))
        ShareCleaning.sweep(root, now: Date(timeIntervalSinceNow: ShareCleaning.lifetime + 60))
        #expect(!FileManager.default.fileExists(atPath: share.path))
    }

    // MARK: Clean Metadata

    @Test func cleanMetadataSavesACopyBesideTheOriginal() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("Photo.heic")
        try Self.write(.heic, to: photo)
        let before = try Data(contentsOf: photo)
        let copy = try #require(try MetadataStripper.cleanCopy(of: photo))
        #expect(copy.lastPathComponent == "Photo Clean.heic")
        try Self.expectClean(copy, "copy")
        #expect(try Data(contentsOf: photo) == before)
        // Nothing left to remove, so nothing more is saved.
        #expect(try MetadataStripper.cleanCopy(of: copy) == nil)
    }

    /// A HEIC can hold several pictures, each with its own metadata.
    @Test func findsMetadataInLaterPictures() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let burst = folder.appendingPathComponent("Burst.heic")
        try Self.write(.heic, to: burst, pictures: [[:], Self.details])
        #expect(MetadataStripper.hasIdentifyingMetadata(at: burst))
        let copy = try #require(try MetadataStripper.cleanCopy(of: burst))
        let source = try #require(CGImageSourceCreateWithURL(copy as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 2)
        #expect(MetadataStripper.leftoverMetadata(at: copy).isEmpty)
    }

    /// A GIF's comment goes; its frames, timing and loop count stay.
    @Test func animationsStayAnimated() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let gif = folder.appendingPathComponent("Anim.gif")
        let destination = try #require(CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, 3, nil))
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for _ in 0..<3 {
            CGImageDestinationAddImage(destination, Self.picture(), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]] as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(destination))
        var bytes = try Data(contentsOf: gif)
        bytes.insert(contentsOf: Data([0x21, 0xFE, 6]) + Data("secret".utf8) + Data([0]), at: bytes.count - 1)
        try bytes.write(to: gif)

        let shared = try ShareCleaning.clean([gif], in: folder.appendingPathComponent("Shared"))[0]
        #expect(try Data(contentsOf: shared).range(of: Data("secret".utf8)) == nil)
        let source = try #require(CGImageSourceCreateWithURL(shared as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 3)
        let frame = CGImageSourceCopyPropertiesAtIndex(source, 1, nil) as? [CFString: Any]
        #expect((frame?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double == 0.2)
    }
}
