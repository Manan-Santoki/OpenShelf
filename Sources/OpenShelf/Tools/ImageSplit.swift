import CoreGraphics
import Foundation
import ImageIO

enum ImageSplitError: LocalizedError {
    case tooSmall(URL)
    case failed(URL)

    var errorDescription: String? {
        switch self {
        case .tooSmall(let url): "“\(url.lastPathComponent)” is too short to split."
        case .failed(let url): "“\(url.lastPathComponent)” couldn’t be split."
        }
    }
}

/// Cuts an image into horizontal strips of equal height, top to bottom, saved
/// next to the original in the same format: "<name> Top" and "<name> Bottom"
/// for two, "<name> 1 of 4" and so on for more.
enum ImageSplit {
    /// The counts Split's own wheel offers when you rest on it.
    static let partChoices = [2, 4, 6, 8]

    static func splitHorizontally(_ url: URL, parts: Int = 2) throws -> [URL] {
        let image = try EditableImage.load(url)
        let width = image.cgImage.width
        let height = image.cgImage.height
        guard parts >= 2, height >= parts else { throw ImageSplitError.tooSmall(url) }

        // Integer edges spread any leftover rows across the strips, later ones first.
        let edges = (0...parts).map { $0 * height / parts }
        return try (0..<parts).map { index in
            let rect = CGRect(x: 0, y: edges[index], width: width, height: edges[index + 1] - edges[index])
            guard let strip = image.cgImage.cropping(to: rect) else { throw ImageSplitError.failed(url) }
            return try save(strip, suffix: suffix(index, of: parts), for: image)
        }
    }

    static func suffix(_ index: Int, of parts: Int) -> String {
        if parts == 2 { return index == 0 ? "Top" : "Bottom" }
        return "\(index + 1) of \(parts)"
    }

    /// Saves in the original's format with its metadata, pixel dimensions updated.
    private static func save(_ strip: CGImage, suffix: String, for image: EditableImage) throws -> URL {
        let type = EditableImage.writableTypes.contains(image.type) ? image.type : .png
        let destination = OutputNaming.destination(for: image.url, suffix: suffix, pathExtension: image.pathExtension(for: type))
        var metadata = image.properties
        if var exif = metadata[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = strip.width
            exif[kCGImagePropertyExifPixelYDimension] = strip.height
            metadata[kCGImagePropertyExifDictionary] = exif
        }
        try EditableImage.write(strip, to: destination, type: type, quality: 0.92, metadata: metadata)
        return destination
    }
}
