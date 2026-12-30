import AppKit
import Observation
import SwiftUI

/// The window ⌥ opens for a Convert wheel format: the output settings that
/// apply to it, prefilled from Settings → Output, for this conversion only
/// unless "Use as default" is ticked.
struct ConvertOptionsView: View {
    let actions: EditorActions
    /// Where the conversion's progress appears, as for a plain drop.
    let location: NSPoint
    @State private var model: ConvertOptionsModel

    init(urls: [URL], format: OutputFormat, options: OutputOptions, location: NSPoint, sourceShelfID: Shelf.ID?, folder: Task<DropPlace.Folder, Never>?, actions: EditorActions) {
        self.actions = actions
        self.location = location
        _model = State(initialValue: ConvertOptionsModel(urls: urls, format: format, options: options, sourceShelfID: sourceShelfID, folder: folder))
    }

    /// Opens the window for converting `urls` to `format`, when the format
    /// has anything to choose for these files. Returns whether it opened.
    /// - Parameter sourceShelfID: The shelf `urls` were dragged or selected
    ///   from, if any; carried through to the conversion it starts.
    @MainActor @discardableResult
    static func present(_ urls: [URL], to format: OutputFormat, near location: NSPoint = NSEvent.mouseLocation, sourceShelfID: Shelf.ID? = nil, into folder: Task<DropPlace.Folder, Never>? = nil) -> Bool {
        let options = OutputOptions(format: format, urls: urls)
        guard !urls.isEmpty, !options.isEmpty else { return false }
        EditorWindowController.present(size: windowSize(for: options), near: location, sources: urls) { actions in
            ConvertOptionsView(urls: urls, format: format, options: options, location: location, sourceShelfID: sourceShelfID, folder: folder, actions: actions)
        }
        return true
    }

    /// Room for the rows `options` show (and the custom bitrate's or CRF's,
    /// so choosing either never crowds the window), the estimate and the
    /// checkbox.
    static func windowSize(for options: OutputOptions) -> CGSize {
        var rows: Int = 0
        if options.videoCodec { rows += 1 }
        if options.video { rows += 3 }
        if options.audioBitRate { rows += 1 }
        if options.imageQuality != nil { rows += 1 }
        if options.imageMetadata { rows += 1 }
        if options.gif { rows += 2 }
        // Title bar, file name, checkbox and the button bar; then each row,
        // and the estimate line for video.
        let height: CGFloat = 172 + CGFloat(rows) * 30 + (options.video ? 28 : 0)
        return CGSize(width: 380, height: height)
    }

    var body: some View {
        EditorChrome(
            title: "Convert to \(model.format.title)",
            primaryTitle: "Convert",
            actions: actions,
            onReset: { model.reset() },
            onPrimary: { model.convert(actions: actions, near: location) }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text(model.subject)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity)

                Form {
                    let options = model.options
                    if options.video {
                        VideoOutputControls(video: $model.settings.video, showsCodec: options.videoCodec, hasFFmpeg: model.hasFFmpeg, explainsMissingFFmpeg: false)
                    }
                    if options.audioBitRate {
                        AudioBitRatePicker(kbps: $model.settings.audio.kbps, title: options.video ? "Audio" : "Bitrate")
                    }
                    if let format = options.imageQuality {
                        ImageQualityPicker(format: format, image: $model.settings.image, title: "Quality", forPDFPages: model.isPDFPages)
                    }
                    if options.imageMetadata {
                        Toggle("Remove metadata", isOn: $model.settings.image.removesMetadata)
                            .help(OutputHelp.removesMetadata)
                    }
                    if options.gif {
                        GIFOutputControls(gif: $model.settings.gif)
                    }
                }
                .formStyle(.columns)
                .frame(maxWidth: .infinity)

                if let estimate = model.estimateText {
                    Label(estimate, systemImage: model.needsFFmpeg ? "exclamationmark.triangle" : "internaldrive")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }

                HStack(spacing: 20) {
                    Toggle("Copy to clipboard", isOn: $model.copies)
                        .help(OutputHelp.copiesConversions)
                    Toggle("Use as default", isOn: $model.usesAsDefault)
                        .help("Keep these choices in Settings → Output for later conversions")
                }
                .toggleStyle(.checkbox)
                .frame(maxWidth: .infinity)
            }
        }
        .task { await model.load() }
    }
}

@MainActor
@Observable
final class ConvertOptionsModel {
    let urls: [URL]
    let format: OutputFormat
    let options: OutputOptions
    let sourceShelfID: Shelf.ID?
    /// Where to save, if not next to the originals.
    let folder: Task<DropPlace.Folder, Never>?
    var settings: OutputSettings
    /// Whether the result goes on the clipboard too.
    var copies: Bool
    var usesAsDefault = false
    /// Whether ffmpeg is installed, for constant quality (CRF).
    let hasFFmpeg: Bool
    /// JPEGs made only from PDF pages, whose Automatic quality is their own.
    let isPDFPages: Bool
    /// The videos, read once for the size estimate.
    private(set) var sources: [VideoSourceInfo]?
    private(set) var cannotEstimate = false

    init(
        urls: [URL], format: OutputFormat, options: OutputOptions, sourceShelfID: Shelf.ID? = nil, folder: Task<DropPlace.Folder, Never>? = nil,
        settings: OutputSettings = Preferences.shared.output, copies: Bool = Preferences.shared.copiesConversions, hasFFmpeg: Bool = ExternalTools.current.ffmpeg != nil
    ) {
        self.urls = urls
        self.format = format
        self.options = options
        self.sourceShelfID = sourceShelfID
        self.folder = folder
        self.settings = settings
        self.copies = copies
        self.hasFFmpeg = hasFFmpeg
        isPDFPages = format == .jpg && urls.allSatisfy { FileKind(url: $0) == .pdf }
    }

    /// Constant quality is chosen but there's no ffmpeg to encode with.
    var needsFFmpeg: Bool {
        options.video && settings.video.quality == .crf && !hasFFmpeg
    }

    var subject: String {
        urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
    }

    /// The estimated total output for video, summed over every file; nil
    /// until the videos are read, or when their length is unknown.
    var estimate: Int64? {
        guard let sources else { return nil }
        let total: Int64 = sources.reduce(0) { $0 + VideoCompressionPlan(source: $1, settings: settings).estimatedBytes }
        return total > 0 ? total : nil
    }

    /// "About 24 MB", "Estimating…" while the videos are read, or nil when
    /// there's no estimate to give. Constant quality has no size to predict,
    /// so it says so instead, or that it needs ffmpeg.
    var estimateText: String? {
        guard options.video else { return nil }
        if settings.video.quality == .crf {
            if !hasFFmpeg { return OutputHelp.crfNeedsFFmpeg }
            // VP9, MPEG-4 and WMV have no x264-style CRF (see `FFmpegArguments`).
            return options.videoCodec ? "Size varies with constant quality" : "Automatic quality: CRF is for MP4, MOV and MKV"
        }
        guard !cannotEstimate else { return nil }
        guard sources != nil else { return "Estimating…" }
        guard let estimate else { return nil }
        let size = MediaSize.format(estimate)
        return urls.count == 1 ? "About \(size)" : "About \(size) for \(urls.count) videos"
    }

    func load() async {
        guard options.video else { return }
        var loaded: [VideoSourceInfo] = []
        for url in urls {
            guard let source = try? await VideoSourceInfo.load(url) else {
                cannotEstimate = true
                return
            }
            loaded.append(source)
        }
        sources = loaded
    }

    /// Back to Automatic for what the window shows.
    func reset() {
        settings = settings.applying(options, from: .automatic)
    }

    /// Converts with these settings, keeping what the window shows as the
    /// default first if asked to.
    func convert(actions: EditorActions, near location: NSPoint) {
        if usesAsDefault {
            let preferences = Preferences.shared
            preferences.output = preferences.output.applying(options, from: settings)
            preferences.copiesConversions = copies
        }
        actions.close()
        ConversionRunner.shared.convert(urls, to: format, settings: settings, copies: copies, into: folder, near: location, sourceShelfID: sourceShelfID)
    }
}
