import CoreGraphics
import Foundation
import ImageIO

/// App and file icons from an image, for the Convert wheel's ICNS and ICO:
/// a macOS .icns and a Windows .ico, each holding the sizes those systems
/// pick from, the picture fitted inside a transparent square.
///
/// Ported from djnesmith/OpenShelf (0b6f8df, David NeSmith), where one Icon
/// tool saved both.
enum IconConversion {
    private static let iconutil = URL(fileURLWithPath: "/usr/bin/iconutil")

    /// The .iconset's points and scales, as iconutil expects them: 16 to
    /// 512 pt at 1x and 2x, so 16 to 1024 px.
    static let iconsetEntries: [(points: Int, scale: Int)] = [16, 32, 128, 256, 512].flatMap { [($0, 1), ($0, 2)] }
    /// What Windows picks from, as its icon guidelines list them; 256 is
    /// the largest an .ico holds, and ImageIO writes at most six.
    static let icoSizes = [16, 24, 32, 48, 64, 256]

    /// "icon_32x32@2x.png", as an .iconset names its pictures.
    static func iconsetName(points: Int, scale: Int) -> String {
        "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    }

    /// ImageIO's ICNS writer drops some sizes, so this goes the way Xcode's
    /// icons do: an .iconset folder through macOS's iconutil. iconutil
    /// writes a hidden file beside `url`, moved into place once it's done.
    static func writeICNS(_ image: CGImage, to url: URL) async throws {
        try SaveError.checkWritable(url)
        let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-\(UUID().uuidString).iconset", isDirectory: true)
        try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: iconset) }
        for entry in iconsetEntries {
            guard let square = square(image, side: entry.points * entry.scale) else { throw EditableImageError.unwritable(url) }
            try EditableImage.write(square, to: iconset.appendingPathComponent(iconsetName(points: entry.points, scale: entry.scale)), type: .png)
        }
        let partial = MediaTools.partialURL(for: url)
        do {
            try await ProcessRunner.run(iconutil, ["-c", "icns", iconset.path, "-o", partial.path])
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        try MediaTools.moveIntoPlace(partial, destination: url)
    }

    /// Every size in `icoSizes`, in one .ico through ImageIO.
    static func writeICO(_ image: CGImage, to url: URL) throws {
        try SaveError.checkWritable(url)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.microsoft.ico" as CFString, icoSizes.count, nil) else {
            throw SaveError.diagnose(url)
        }
        for side in icoSizes {
            guard let square = square(image, side: side) else { throw EditableImageError.unwritable(url) }
            CGImageDestinationAddImage(destination, square, nil)
        }
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw SaveError.diagnose(url)
        }
    }

    /// `image` fitted inside a `side`-pixel square, centred on transparency.
    static func square(_ image: CGImage, side: Int) -> CGImage? {
        guard image.width > 0, image.height > 0, let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        let scale = Double(side) / Double(max(image.width, image.height))
        let width = Double(image.width) * scale, height = Double(image.height) * scale
        context.draw(image, in: CGRect(x: (Double(side) - width) / 2, y: (Double(side) - height) / 2, width: width, height: height))
        return context.makeImage()
    }
}
