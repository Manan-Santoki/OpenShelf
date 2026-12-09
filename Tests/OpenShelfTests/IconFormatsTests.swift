import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import OpenShelf

/// ICNS and ICO on images' Convert wheel, from the icon half of
/// djnesmith/OpenShelf 0b6f8df. Made with ImageIO and /usr/bin/iconutil,
/// so these always run.
struct IconFormatsTests {
    let none = ExternalTools(ffmpeg: nil, cwebp: nil)
    let withWebP = ExternalTools(ffmpeg: nil, cwebp: URL(fileURLWithPath: "/usr/bin/true"))

    func workspace() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-icons-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A `width`×`height` opaque red picture saved as PNG.
    func makePicture(named name: String, in folder: URL, width: Int = 600, height: Int = 400) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = folder.appendingPathComponent(name)
        try EditableImage.write(try #require(context.makeImage()), to: url, type: .png)
        return url
    }

    func url(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name)") }

    /// ICNS and ICO go on page 2 after DOCX: nothing already on the wheel
    /// moves, and the fullest image wheel (a GIF, with WebP) is exactly 12.
    @Test func imageWheelsGainIconsWithoutLosingAnything() {
        let png = WheelOrdering.formats(ConversionCatalog.formats(for: [url("a.png")], tools: withWebP), for: [url("a.png")])
        #expect(png == [.jpg, .heic, .webp, .pdf, .avif, .tiff, .bmp, .docx, .icns, .ico, .zip])
        let gif = ConversionCatalog.formats(for: [url("a.gif")], tools: withWebP)
        #expect(gif.count == ConversionCatalog.maxWedges)
        #expect(WheelOrdering.formats(gif, for: [url("a.gif")]) == [.png, .jpg, .heic, .webp, .pdf, .avif, .tiff, .bmp, .docx, .icns, .ico, .zip])
        #expect(WheelPaging.pageCount(forItemCount: gif.count) == 2)
        for name in ["a.jpg", "a.png", "a.heic", "a.gif", "a.tiff", "a.bmp", "a.webp", "a.avif", "a.icns", "a.ico"] {
            for tools in [none, withWebP] {
                let formats = ConversionCatalog.formats(for: [url(name)], tools: tools)
                #expect(formats.count <= ConversionCatalog.maxWedges, "\(name)")
                // Every format the wheel had before is still there.
                let before: [OutputFormat] = [.png, .jpg, .heic, .tiff, .avif, .bmp, .pdf, .docx] + (tools.canEncodeWebP ? [.webp] : [])
                let ext = (name as NSString).pathExtension
                #expect(before.filter { !$0.matches(extension: ext) }.allSatisfy(formats.contains), "\(name)")
            }
        }
        // An icon isn't offered as itself.
        #expect(!ConversionCatalog.formats(for: [url("a.icns")], tools: none).contains(.icns))
        #expect(!ConversionCatalog.formats(for: [url("a.ico")], tools: none).contains(.ico))
        #expect(HiddenWheelFormats.choices(for: .image).suffix(2) == [.icns, .ico])
        #expect(IntentFormat.icns.outputFormat == .icns && IntentFormat.ico.outputFormat == .ico)
        #expect(WheelSearch.keywords(for: .convert(.ico)).contains("icon"))
    }

    @Test func makesAnICNSWithEverySize() async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = try makePicture(named: "Logo.png", in: folder)
        let output = try await Converter.convert(png, to: .icns, tools: none) { _ in }
        #expect(output.map(\.lastPathComponent) == ["Logo.icns"])
        #expect(FileKind(url: output[0]) == .image)

        // iconutil unpacks it again: 16 to 512 pt at 1x and 2x.
        let iconset = folder.appendingPathComponent("Check.iconset")
        try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/iconutil"), ["-c", "iconset", output[0].path, "-o", iconset.path])
        let names = try FileManager.default.contentsOfDirectory(atPath: iconset.path)
        #expect(Set(names) == Set(IconConversion.iconsetEntries.map { IconConversion.iconsetName(points: $0.points, scale: $0.scale) }))
        for entry in IconConversion.iconsetEntries {
            let member = iconset.appendingPathComponent(IconConversion.iconsetName(points: entry.points, scale: entry.scale))
            let image = try EditableImage.load(member).cgImage
            #expect(image.width == entry.points * entry.scale && image.height == image.width, "\(member.lastPathComponent)")
        }
        // Nothing but the picture and the icon (and the check) is left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["Check.iconset", "Logo.icns", "Logo.png"])
    }

    @Test func makesAnICOWithEverySize() async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = try makePicture(named: "Logo.png", in: folder)
        let output = try await Converter.convert(png, to: .ico, tools: none) { _ in }
        #expect(output.map(\.lastPathComponent) == ["Logo.ico"])
        let source = try #require(CGImageSourceCreateWithURL(output[0] as CFURL, nil))
        let images = (0..<CGImageSourceGetCount(source)).compactMap { CGImageSourceCreateImageAtIndex(source, $0, nil) }
        #expect(images.map(\.width).sorted() == IconConversion.icoSizes)
        #expect(images.allSatisfy { $0.width == $0.height })
    }

    /// A wide picture is fitted, not stretched: its middle is filled and the
    /// band above it is clear.
    @Test func widePicturesAreFittedOnTransparency() throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let wide = try EditableImage.load(try makePicture(named: "Wide.png", in: folder, width: 400, height: 200)).cgImage
        let square = try #require(IconConversion.square(wide, side: 64))
        #expect(square.width == 64 && square.height == 64)
        let context = try #require(CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 64 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(square, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        func alpha(x: Int, y: Int) -> UInt8 { pixels[(y * 64 + x) * 4 + 3] }
        #expect(alpha(x: 32, y: 32) == 255)
        #expect(alpha(x: 32, y: 2) == 0 && alpha(x: 32, y: 61) == 0)
    }
}
