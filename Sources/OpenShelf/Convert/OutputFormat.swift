import Foundation
import UniformTypeIdentifiers

/// A conversion target.
enum OutputFormat: String, CaseIterable, Hashable, Sendable {
    // Images
    case png, jpg, webp, heic, tiff, avif, bmp, gif
    /// Icons: macOS's and Windows', made from a picture.
    case icns, ico
    // Documents
    case pdf, docx, txt, rtf, html, md, epub, pptx, odt
    // Spreadsheets
    case xlsx, csv, tsv, ods
    // Audio and video
    case mp4, mov, m4a, mp3, wav, aiff, flac, ogg, opus, wma
    case mkv, webm, avi, wmv
    // Subtitles
    case srt, vtt, ass, ttml
    // Kindle books, made by calibre
    case mobi, azw3
    // Archives
    case zip, tar, tgz, extract
    case txz
    case sevenZip = "7z"
    // Apple's own, saved by Pages, Numbers and Keynote
    case pages, numbers, key

    var title: String {
        switch self {
        case .extract: "UNZIP"
        case .tgz: "TAR.GZ"
        case .txz: "TAR.XZ"
        default: rawValue.uppercased()
        }
    }

    /// Extension of the written file; nil for formats that produce a folder.
    var fileExtension: String? {
        switch self {
        case .extract: nil
        case .tgz: "tar.gz"
        case .txz: "tar.xz"
        default: rawValue
        }
    }

    /// Whether a file with this extension is already in this format.
    func matches(extension ext: String) -> Bool {
        let ext = ext.lowercased()
        switch self {
        case .jpg: return ["jpg", "jpeg", "jpe"].contains(ext)
        case .tiff: return ["tif", "tiff"].contains(ext)
        case .heic: return ["heic", "heif"].contains(ext)
        case .html: return ["html", "htm"].contains(ext)
        case .aiff: return ["aif", "aiff"].contains(ext)
        case .txt: return ["txt", "text"].contains(ext)
        case .md: return ["md", "markdown"].contains(ext)
        case .ogg: return ["ogg", "oga"].contains(ext)
        case .tgz: return ext == "tgz"
        case .txz: return ext == "txz"
        default: return ext == rawValue
        }
    }

    /// The ImageIO type for image formats ImageIO can encode.
    var imageIOType: UTType? {
        switch self {
        case .png: .png
        case .jpg: .jpeg
        case .heic: .heic
        case .tiff: .tiff
        case .avif: UTType("public.avif")
        case .bmp: .bmp
        case .gif: .gif
        default: nil
        }
    }

    /// Formats only ffmpeg can write from audio or video. (GIF has a native
    /// fallback, `VideoGIF`.)
    var needsFFmpeg: Bool {
        [.mp3, .ogg, .opus, .wma, .mkv, .webm, .avi, .wmv].contains(self)
    }

    /// The app that saves this format, for PAGES, NUMBERS and KEY.
    var iWorkFormat: IWorkFormat? {
        IWorkFormat.allCases.first { $0.outputFormat == self }
    }

    /// Audio-only outputs, which need a sound track in the source.
    var isAudioOnly: Bool {
        [.m4a, .mp3, .wav, .aiff, .flac, .ogg, .opus, .wma].contains(self)
    }
}

/// Which conversions apply to which files.
///
/// Wheels stay at 12 items or fewer (the largest, audio and video with ffmpeg
/// and whisper.cpp, have 12); more than
/// seven are shown over two pages, in `WheelOrdering`'s order. PAGES, NUMBERS
/// and KEY are offered only with the app installed, which does the saving.
enum ConversionCatalog {
    /// The most wedges a wheel shows; the last one is always ZIP.
    static let maxWedges = 12

    /// What folders and other files can be packed into, all written by
    /// macOS's own zip and bsdtar: nothing to install. Several files go into
    /// one archive.
    static let archiveFormats: [OutputFormat] = [.zip, .tar, .tgz, .txz, .sevenZip]

    /// Formats every file in `urls` can be converted to; `WheelOrdering` orders long lists for the wheel.
    static func formats(for urls: [URL], tools: ExternalTools) -> [OutputFormat] {
        guard let first = urls.first else { return [] }
        var common = formats(for: first, tools: tools)
        for url in urls.dropFirst() {
            let available = Set(formats(for: url, tools: tools))
            common.removeAll { !available.contains($0) }
        }
        return common
    }

    /// The formats a Convert wheel's wedges offer.
    static func formats(in items: [WheelItem]) -> [OutputFormat] {
        items.compactMap { item in
            if case .convert(let format) = item.command { return format }
            return nil
        }
    }

    static func formats(for url: URL, tools: ExternalTools) -> [OutputFormat] {
        let ext = url.pathExtension.lowercased()
        let hasFFmpeg = tools.ffmpeg != nil
        var formats: [OutputFormat]

        // Pages, Numbers and Keynote files, whether zip files or folders.
        if let iWork = IWorkFormat(url: url) {
            formats = IWorkConversion.formats(for: url, format: iWork, tools: tools)
            return formats.isEmpty ? [.zip] : Array(formats.prefix(maxWedges - 1)) + [.zip]
        }

        switch FileKind(url: url) {
        case .image:
            formats = [.png, .jpg, .heic, .tiff, .avif, .bmp, .pdf, .docx, .icns, .ico]
            if tools.canEncodeWebP { formats.insert(.webp, at: 2) }
        case .pdf:
            formats = [.docx, .jpg, .png, .txt, .md, .epub, .pptx, .xlsx]
            if tools.ebookConvert != nil { formats += EbookConversion.formatsForPDF }
        case .document:
            formats = [.pdf, .docx, .txt, .md, .epub, .html, .rtf]
            // Only Pandoc writes OpenDocument text well.
            if tools.pandoc != nil, PandocConversion.readers[ext] != nil { formats.append(.odt) }
        case .spreadsheet:
            formats = spreadsheetFormats(ext: ext, tools: tools)
        case .presentation:
            // Slides need LibreOffice to render.
            formats = tools.libreOffice != nil ? [.pdf, .jpg, .png] : []
        case .audio:
            if MediaFormats.isAVFoundationReadable(url) {
                formats = [.m4a, .wav, .aiff, .flac]
                if hasFFmpeg { formats = [.mp3] + formats + [.ogg, .opus, .wma] }
            } else {
                // Ogg, Opus, WMA and friends can only be decoded by ffmpeg.
                formats = hasFFmpeg ? [.mp3, .m4a, .wav, .aiff, .flac, .ogg, .opus, .wma] : []
            }
            // Speech to text, once there's a way to read the sound.
            if tools.canTranscribe, !formats.isEmpty { formats += Transcription.audioFormats }
        case .video:
            if MediaFormats.isAVFoundationReadable(url) {
                // GIF is made natively when ffmpeg isn't installed.
                formats = [.mp4, .mov, .m4a, .gif]
                if hasFFmpeg { formats += [.mp3, .mkv, .webm, .avi, .wmv] }
            } else {
                formats = hasFFmpeg ? [.mp4, .mov, .m4a, .gif, .mp3, .mkv, .webm, .avi, .wmv] : []
            }
            if tools.canTranscribe, !formats.isEmpty { formats += Transcription.videoFormats }
            // Silent videos have nothing to extract as audio, or to transcribe.
            if MediaProbe.hasAudioTrack(url.resolvingSymlinksInPath(), ffprobe: tools.ffprobe) == false {
                formats.removeAll { $0.isAudioOnly || Transcription.handles($0) }
            }
        case .subtitle:
            formats = SubtitleConversion.formats(for: url, tools: tools)
            guard !formats.isEmpty else { return [.zip] }
        case .ebook:
            // Without a tool that reads books, a book is just a file, as before.
            formats = EbookConversion.formats(forBook: url, tools: tools)
            guard !formats.isEmpty else { return archiveFormats }
        case .archive:
            return [.extract]
        case .folder, .other:
            return archiveFormats
        }
        // Pages, Numbers and Keynote save what they open as their own documents.
        if let iWork = IWorkFormat.importing(extension: ext), tools.iWorkApps.contains(iWork) {
            formats.append(iWork.outputFormat)
        }
        formats.removeAll { $0.matches(extension: ext) }
        return Array(formats.prefix(maxWedges - 1)) + [.zip]
    }

    private static func spreadsheetFormats(ext: String, tools: ExternalTools) -> [OutputFormat] {
        let hasOffice = tools.libreOffice != nil
        switch ext {
        case "csv", "tsv", "xlsx":
            // Built in: CSV ⇄ TSV ⇄ XLSX and a table PDF; ODS needs LibreOffice.
            return [.xlsx, .csv, .tsv, .pdf] + (hasOffice ? [.ods] : [])
        default:
            // XLS and ODS can only be opened by LibreOffice.
            return hasOffice ? [.xlsx, .csv, .pdf, .ods] : []
        }
    }
}
