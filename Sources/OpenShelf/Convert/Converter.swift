import Foundation

enum ConversionError: LocalizedError {
    case unsupported(String)
    case unreadable(URL)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let detail): "This conversion isn’t supported: \(detail)."
        case .unreadable(let url): "“\(url.lastPathComponent)” couldn’t be read."
        case .failed(let detail): detail
        }
    }
}

/// Converts one file into another format, saving the result next to it.
enum Converter {
    /// Returns the files written (several when, e.g., a multi-page PDF becomes images).
    /// - Parameters:
    ///   - settings: How audio, video and images are encoded.
    ///   - clip: The part of a video to make a GIF of (see `MediaConversion`).
    static func convert(
        _ source: URL,
        to format: OutputFormat,
        tools: ExternalTools,
        settings: OutputSettings = .automatic,
        clip: ClosedRange<Double>? = nil,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [URL] {
        do {
            return try await run(source, to: format, tools: tools, settings: settings, clip: clip, progress: progress)
        } catch {
            throw FailureMessage.describe(error, source: source)
        }
    }

    private static func run(
        _ source: URL,
        to format: OutputFormat,
        tools: ExternalTools,
        settings: OutputSettings,
        clip: ClosedRange<Double>?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [URL] {
        switch format {
        case .zip, .tar, .tgz, .txz, .sevenZip:
            return [try await ArchiveConversion.pack([source], as: format)]
        case .extract:
            return [try await ArchiveConversion.extract(source)]
        case .pages, .numbers, .key:
            guard let iWork = format.iWorkFormat else { break }
            return [try await IWorkExport.export(source, as: iWork)]
        default:
            break
        }

        // calibre's conversions: books, and PDFs to Kindle formats.
        if EbookConversion.handles(source, to: format, tools: tools) {
            return [try await EbookConversion.convert(source, to: format, tools: tools, progress: progress)]
        }

        // Pages, Numbers and Keynote files, before their kind's own converters.
        if let iWork = IWorkFormat(url: source) {
            return try await IWorkConversion.convert(source, from: iWork, to: format, tools: tools, settings: settings, progress: progress)
        }

        switch FileKind(url: source) {
        case .image:
            return [try await ImageConversion.convert(source, to: format, tools: tools, settings: settings.image)]
        case .pdf:
            return try PDFConversion.convert(source, to: format, imageQuality: settings.image.pageQuality, progress: progress)
        case .document:
            return [try await DocumentConversion.convert(source, to: format, tools: tools)]
        case .spreadsheet:
            return try await SpreadsheetConversion.convert(source, to: format, tools: tools)
        case .presentation:
            return try await OfficeConversion.convert(source, to: format, tools: tools, progress: progress)
        case .audio, .video:
            if Transcription.handles(format) {
                return [try await Transcription.convert(source, to: format, tools: tools, progress: progress)]
            }
            return [try await MediaConversion.convert(source, to: format, tools: tools, settings: settings, clip: clip, progress: progress)]
        case .subtitle:
            return [try await SubtitleConversion.convert(source, to: format, tools: tools)]
        case .ebook:
            return [try await PandocConversion.convert(source, to: format, tools: tools)]
        case .archive, .folder, .other:
            throw ConversionError.unsupported("\(source.pathExtension.uppercased()) to \(format.title)")
        }
    }
}
