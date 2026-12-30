import Foundation

/// An entry on the Tools wheel. Which tools appear depends on the dragged files.
enum FileTool: CaseIterable, Hashable {
    // Images. `WheelOrdering` sets their order on the wheel.
    case compress
    case metadata
    /// Images: a copy without their metadata, in one step.
    case cleanMetadata
    case edit
    case annotate
    case addBackground
    case crop
    case resize
    case removeBackground
    case redact
    case readQR
    case ocr
    /// Cuts an image into horizontal strips: two, or 4, 6 or 8 from its own wheel.
    case splitImage
    /// GIFs only: how many times they play.
    case gifLoop
    // PDFs (and images, for Combine).
    case combinePDF
    case organizePages
    case splitPDF
    case pdfImages
    case compressPDF
    case pdfMetadata
    // Video and audio.
    case trim
    case speed
    case cropVideo
    case compressVideo
    case mute
    case mergeMedia
    case splitMedia
    case rotateVideo
    case stillFrame
    case fitSize
    /// A copy of a video or audio file without its metadata (ffmpeg).
    case mediaMetadata
    /// Louder or quieter (ffmpeg).
    case volume
    /// An audio file mixed down to one channel (ffmpeg).
    case mono
    /// An audio file's tags and cover art (ffmpeg).
    case audioTags

    var title: String {
        switch self {
        case .compress: "Compress"
        case .metadata: "Metadata"
        case .cleanMetadata: "Clean Metadata"
        case .edit: "Edit"
        case .annotate: "Annotate"
        case .addBackground: "Add BG"
        case .crop: "Crop"
        case .resize: "Resize"
        case .removeBackground: "Remove BG"
        case .redact: "Redact"
        case .ocr: "OCR"
        case .splitImage: "Split"
        case .readQR: "Read QR"
        case .gifLoop: "Loop"
        case .combinePDF: "Combine"
        case .organizePages: "Pages"
        case .splitPDF: "Split"
        case .pdfImages: "Images"
        case .compressPDF: "Compress"
        case .pdfMetadata: "Metadata"
        case .trim: "Trim"
        case .speed: "Speed"
        case .cropVideo: "Crop"
        case .compressVideo: "Compress"
        case .mute: "Mute"
        case .mergeMedia: "Merge"
        case .splitMedia: "Split"
        case .rotateVideo: "Rotate"
        case .stillFrame: "Still"
        case .fitSize: "Fit Size"
        case .mediaMetadata: "Metadata"
        case .volume: "Volume"
        case .mono: "Mono"
        case .audioTags: "Tags"
        }
    }

    var systemImage: String {
        switch self {
        case .compress, .compressPDF, .compressVideo: "arrow.down.right.and.arrow.up.left"
        case .metadata, .pdfMetadata, .mediaMetadata: "tag"
        case .cleanMetadata: "tag.slash"
        case .edit: "slider.horizontal.3"
        case .annotate: "pencil.tip.crop.circle"
        case .addBackground: "photo.on.rectangle"
        case .crop, .cropVideo: "crop"
        case .resize: "arrow.up.left.and.arrow.down.right"
        case .removeBackground: "person.crop.rectangle"
        case .redact: "eye.slash"
        case .ocr: "text.viewfinder"
        case .splitImage: "rectangle.split.1x2"
        case .readQR: "qrcode.viewfinder"
        case .gifLoop: "repeat"
        case .combinePDF: "doc.on.doc"
        case .organizePages: "square.grid.2x2"
        case .splitPDF: "scissors"
        case .pdfImages: "photo.on.rectangle.angled"
        case .trim: "timeline.selection"
        case .speed: "gauge.with.dots.needle.67percent"
        case .mute: "speaker.slash"
        case .mergeMedia: "arrow.triangle.merge"
        case .splitMedia: "scissors"
        case .rotateVideo: "rotate.right"
        case .stillFrame: "photo"
        case .fitSize: "externaldrive.badge.checkmark"
        case .volume: "speaker.wave.3"
        case .mono: "speaker.wave.1"
        case .audioTags: "music.note.list"
        }
    }

    /// Containers Apple's media framework can edit. Others (MKV, WebM, AVI, WMV,
    /// FLV, MKA, WMA, …) only convert, through ffmpeg; AVI is listed by
    /// AVFoundation but its common codecs don't open, so it's left out too.
    static let editableMediaExtensions: Set<String> = [
        "mp4", "mov", "m4v", "3gp", "m4a", "mp3", "wav", "aif", "aiff", "caf", "aac", "flac", "ogg", "opus",
    ]

    /// Whether the media tools can edit `url`: what Apple's media framework
    /// edits, and with ffmpeg also MKV, WebM and AVI (see `KeepFormat`).
    static func isEditable(_ url: URL, tools: ExternalTools = .current) -> Bool {
        editableMediaExtensions.contains(url.resolvingSymlinksInPath().pathExtension.lowercased())
            || (tools.ffmpeg != nil && KeepFormat.isFFmpegContainer(url))
    }

    /// Whether every file is audio or video the media tools can't open.
    static func needsConversionForTools(_ urls: [URL], tools: ExternalTools = .current) -> Bool {
        !urls.isEmpty && urls.allSatisfy { url in
            let kind = FileKind(url: url)
            return (kind == .video || kind == .audio) && !isEditable(url, tools: tools)
        }
    }

    /// What to tell someone who opened the Tools wheel on such files, mid-drag.
    /// Short enough for the toast's single-line title and subtitle. Converting
    /// MKV, WebM, WMA and friends takes ffmpeg; without it, say that instead.
    /// - Parameter convertKeys: The Convert wheel's trigger, e.g. "⇧".
    static func convertFirstToast(for urls: [URL], convertKeys: String, tools: ExternalTools) -> Toast {
        let unreadable = urls.filter { !MediaFormats.isAVFoundationReadable($0) }
        if tools.ffmpeg == nil, !unreadable.isEmpty {
            return MissingToolAdvice.toast(for: unreadable, needing: .ffmpeg, tools: tools)
        }
        let kinds = Set(urls.map { FileKind(url: $0) })
        var format = "MP4 or M4A"
        if kinds == [.video] {
            format = "MP4"
        } else if kinds == [.audio] {
            format = "M4A"
        }
        return Toast(
            systemImage: "arrow.triangle.2.circlepath",
            title: "Convert to \(format) first",
            subtitle: "Tap \(convertKeys) while dragging to convert"
        )
    }

    /// Tools that apply to every file in `urls`; `WheelOrdering` orders long lists for the wheel.
    /// - Parameter tools: Fit Size, Metadata, Volume, Mono and Tags are only
    ///   offered with ffmpeg and ffprobe. Audio files get Metadata's removal
    ///   through Tags → Remove All.
    static func available(for urls: [URL], tools: ExternalTools = .current) -> [FileTool] {
        guard !urls.isEmpty else { return [] }
        let kinds = Set(urls.map { FileKind(url: $0) })
        let combine: [FileTool] = urls.count > 1 && kinds.isSubset(of: [.image, .pdf]) ? [.combinePDF] : []

        if kinds == [.image] {
            // GIFs hold no camera, date or location, so they get Loop
            // rather than Clean Metadata; Metadata still clears comments.
            let last: FileTool = GIFLoop.areGIFs(urls) ? .gifLoop : .cleanMetadata
            return [.compress, .metadata, .edit, .annotate, .addBackground, .crop, .resize, .removeBackground, .redact, .readQR, .ocr, .splitImage] + combine + [last]
        }
        if kinds == [.pdf] {
            return combine + [.organizePages, .splitPDF, .pdfImages, .compressPDF, .pdfMetadata, .ocr]
        }
        if kinds.isSubset(of: [.video, .audio]), !urls.allSatisfy({ isEditable($0, tools: tools) }) {
            return []
        }
        let merge: [FileTool] = urls.count > 1 ? [.mergeMedia] : []
        // Tools only ffmpeg does.
        let hasFFmpeg = tools.ffmpeg != nil && tools.ffprobe != nil
        if kinds == [.video] {
            return merge + [.trim, .speed, .cropVideo, .rotateVideo, .splitMedia, .compressVideo, .mute, .stillFrame]
                + (hasFFmpeg ? [.volume, .mediaMetadata, .fitSize] : [])
        }
        if kinds == [.audio] {
            return merge + [.trim, .speed, .splitMedia] + (hasFFmpeg ? [.volume, .mono, .audioTags, .fitSize] : [])
        }
        return kinds.isSubset(of: [.image, .pdf]) ? combine + [.ocr] : combine
    }
}
