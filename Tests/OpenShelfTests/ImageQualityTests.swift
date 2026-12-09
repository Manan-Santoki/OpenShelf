import CoreGraphics
import Foundation
import Testing
@testable import OpenShelf

/// Settings → Output → Images: a quality for each of JPEG, HEIC, AVIF and
/// WebP, and settings from when one quality applied to all of them.
struct ImageQualityTests {
    private var mixed: OutputSettings.Image {
        OutputSettings.Image(qualities: [.heic: 0.98, .jpeg: 0.9, .webP: 0.75])
    }

    @Test func eachFormatWritesItsOwn() {
        let image = mixed
        #expect(image.quality(for: OutputFormat.heic) == 0.98)
        #expect(image.quality(for: OutputFormat.jpg) == 0.9)
        #expect(image.webPQuality == "75")
        // AVIF wasn't chosen: its usual.
        #expect(image.quality(for: OutputFormat.avif) == OutputSettings.Image.usualQuality)
        #expect(image[quality: .avif] == nil)
        // Lossless formats ignore it, but get something sensible.
        #expect(image.quality(for: OutputFormat.png) == OutputSettings.Image.usualQuality)
        #expect(image.pageQuality == 0.9)
        #expect(OutputSettings.Image.Format(.jpg) == .jpeg && OutputSettings.Image.Format(.png) == nil)
    }

    @Test func roundTripsThroughJSON() throws {
        var settings = OutputSettings.automatic
        settings.image = mixed
        settings.image.keepsMetadata = false
        #expect(OutputSettings.decode(settings.stored) == settings)
        let image = String(decoding: try JSONEncoder().encode(settings.image), as: UTF8.self)
        #expect(image.contains(#""webp":0.75"#) && image.contains(#""qualities":{"#))
        #expect(!image.contains(#""quality":"#))
        #expect(OutputSettings.decode(OutputSettings.automatic.stored).image == OutputSettings.Image())
    }

    /// What earlier versions stored: one quality for every format, which
    /// carries over to each, PDF pages included, exactly as it converted.
    @Test func oneQualityFromEarlierVersionsAppliesToEveryFormat() {
        let old = OutputSettings.decode(#"{"video":{"codec":"automatic","quality":"automatic","customMbps":8,"maxSize":"original"},"audio":{},"image":{"quality":0.8,"keepsMetadata":false},"gif":{"width":"720","frameRate":12}}"#)
        for format in OutputSettings.Image.Format.allCases {
            #expect(old.image[quality: format] == 0.8, "\(format)")
        }
        #expect(!old.image.keepsMetadata)
        #expect(old.image.webPQuality == "80")
        #expect(old.image.pageQuality == 0.8)
        #expect(old.video.isAutomatic && old.audio.kbps == nil && old.gif == .init())
        // Automatic stays Automatic for every format, and PDF pages keep 92%.
        let automatic = OutputSettings.decode(#"{"image":{"keepsMetadata":true}}"#).image
        #expect(automatic == OutputSettings.Image())
        #expect(automatic.pageQuality == nil)
        // The old menu's steps are all still offered, so nothing moves.
        for step in [1, 0.9, 0.8, 0.7, 0.6, 0.5, 0.4] {
            #expect(OutputSettings.decode(#"{"image":{"quality":\#(step)}}"#).image == .init(quality: step))
            #expect(OutputSettings.Image.qualityChoices.contains(step))
        }
    }

    @MainActor
    @Test func preferencesMigrateAndSaveTheNewShape() throws {
        let suite = "OpenShelfTests.imageQuality.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(#"{"image":{"quality":0.7,"keepsMetadata":true}}"#, forKey: "outputSettings")
        let preferences = Preferences(defaults: defaults)
        #expect(preferences.output.image == .init(quality: 0.7))
        preferences.output.image[quality: .webP] = 0.5
        let reopened = Preferences(defaults: defaults).output.image
        #expect(reopened[quality: .webP] == 0.5 && reopened[quality: .jpeg] == 0.7 && reopened[quality: .heic] == 0.7)
    }

    @Test func newShapeWinsAndOddValuesSnap() {
        let both = OutputSettings.decode(#"{"image":{"quality":0.4,"qualities":{"heic":0.98}}}"#).image
        #expect(both == OutputSettings.Image(qualities: [.heic: 0.98]))
        let odd = OutputSettings.decode(#"{"image":{"qualities":{"jpeg":0.97,"heic":0.1,"avif":3,"webp":0.77,"png":0.5,"bmp":"x"}}}"#).image
        // One unreadable value spoils the dictionary; readable ones snap.
        #expect(odd == OutputSettings.Image())
        let snapped = OutputSettings.decode(#"{"image":{"qualities":{"jpeg":0.97,"heic":0.1,"avif":3,"webp":0.77,"png":0.5}}}"#).image
        #expect(snapped.qualities == [.jpeg: 0.98, .heic: 0.4, .avif: 1, .webP: 0.75])
        #expect(OutputSettings.Image.snapped(.nan) == nil)
    }

    @Test func theOptionsWindowTouchesOnlyItsFormat() {
        var saved = OutputSettings.automatic
        saved.image = mixed
        var chosen = saved
        chosen.image = .init(quality: 0.5)
        let webp = saved.applying(OutputOptions(format: .webp, kinds: [.image]), from: chosen)
        #expect(webp.image.qualities == [.heic: 0.98, .jpeg: 0.9, .webP: 0.5])
        let reset = saved.applying(OutputOptions(format: .heic, kinds: [.image]), from: .automatic)
        #expect(reset.image.qualities == [.jpeg: 0.9, .webP: 0.75])
        #expect(OutputOptions(format: .avif, kinds: [.image]).imageQuality == .avif)
        #expect(OutputOptions(format: .heic, kinds: [.pdf]).imageQuality == nil)
    }

    @MainActor
    @Test func pdfPagesShowTheirOwnAutomatic() {
        let pdf = [URL(fileURLWithPath: "/tmp/Report.pdf")]
        let pages = ConvertOptionsModel(urls: pdf, format: .jpg, options: OutputOptions(format: .jpg, kinds: [.pdf]), settings: .automatic, hasFFmpeg: false)
        #expect(pages.isPDFPages)
        let photo = [URL(fileURLWithPath: "/tmp/Photo.png")]
        let jpeg = ConvertOptionsModel(urls: photo, format: .jpg, options: OutputOptions(format: .jpg, kinds: [.image]), settings: .automatic, hasFFmpeg: false)
        #expect(!jpeg.isPDFPages)
    }

    @MainActor
    @Test func webPRowOnlyWithAWayToWriteIt() {
        #expect(OutputSettingsPane.imageFormats(canEncodeWebP: true) == [.jpeg, .heic, .avif, .webP])
        #expect(OutputSettingsPane.imageFormats(canEncodeWebP: false) == [.jpeg, .heic, .avif])
    }

    @Test func theQualityMenuSaysWhatsChosen() {
        let all = OutputSettings.Image.Format.allCases
        #expect(OutputHelp.summary(of: OutputSettings.Image(), formats: all) == "Automatic")
        #expect(OutputHelp.summary(of: mixed, formats: all) == "JPEG 90%, HEIC 98%, WebP 75%")
        // A WebP quality kept while WebP can't be written isn't shown.
        #expect(OutputHelp.summary(of: OutputSettings.Image(qualities: [.webP: 0.5]), formats: [.jpeg, .heic, .avif]) == "Automatic")
        let help = OutputHelp.imageQualities
        #expect(help.contains("JPEG, HEIC and AVIF at 90%, WebP at 88%, and PDF pages at 92% unless JPEG has a quality chosen"))
    }

    // MARK: Converting

    /// A noisy 400 × 300 photo, which shows quality in the file's size.
    private func makePhoto(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("Photo.tiff")
        let width = 400
        let height = 300
        var state: UInt32 = 54_321
        let bytes: [UInt8] = (0..<width * height * 4).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: state >> 24)
        }
        let image = try #require(bytes.withUnsafeBytes { raw -> CGImage? in
            CGContext(
                data: UnsafeMutableRawPointer(mutating: raw.baseAddress), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )?.makeImage()
        })
        try EditableImage.write(image, to: url, type: .tiff)
        return url
    }

    @Test func sizesFollowEachFormatsQuality() async throws {
        let folder = try ToolFolder("image-quality")
        defer { folder.remove() }
        let photo = try makePhoto(in: folder.root)
        let jpegSmall = OutputSettings.Image(qualities: [.jpeg: 0.5, .heic: 1])
        let heicSmall = OutputSettings.Image(qualities: [.jpeg: 1, .heic: 0.5])

        let smallJPEG = try await ImageConversion.convert(photo, to: .jpg, tools: ExternalTools(), settings: jpegSmall)
        let bigJPEG = try await ImageConversion.convert(photo, to: .jpg, tools: ExternalTools(), settings: heicSmall)
        #expect(MediaSize.fileSize(smallJPEG) < MediaSize.fileSize(bigJPEG) * 2 / 3)
        let bigHEIC = try await ImageConversion.convert(photo, to: .heic, tools: ExternalTools(), settings: jpegSmall)
        let smallHEIC = try await ImageConversion.convert(photo, to: .heic, tools: ExternalTools(), settings: heicSmall)
        #expect(MediaSize.fileSize(smallHEIC) < MediaSize.fileSize(bigHEIC) * 2 / 3)
    }

    @Test func webPGoesToCWebPAtItsOwnQuality() async throws {
        let folder = try ToolFolder("webp-quality")
        defer { folder.remove() }
        let photo = try makePhoto(in: folder.root)
        let log = folder.root.appendingPathComponent("args.txt")
        // Records its arguments and writes the file named after -o.
        let cwebp = try folder.file("bin/cwebp", contents: """
        #!/bin/sh
        echo "$@" >> '\(log.path)'
        while [ "$#" -gt 0 ]; do [ "$1" = "-o" ] && : > "$2"; shift; done
        """)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cwebp.path)

        _ = try await ImageConversion.convert(photo, to: .webp, tools: ExternalTools(ffmpeg: nil, cwebp: cwebp), settings: mixed)
        let arguments = try String(contentsOf: log, encoding: .utf8)
        #expect(arguments.hasPrefix("-quiet -q 75 "))
    }
}
