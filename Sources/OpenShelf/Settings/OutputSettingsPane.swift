import SwiftUI

/// Settings → Output: how the Convert wheel encodes video, sound, images and
/// GIFs. Holding ⌥ on a format chooses them for one conversion instead.
struct OutputSettingsPane: View {
    @Bindable private var preferences = Preferences.shared
    private var installer = ToolInstaller.shared

    var body: some View {
        Form {
            Section {
                VideoOutputControls(video: $preferences.output.video, showsCodec: true, hasFFmpeg: installer.tools.ffmpeg != nil)
            } header: {
                Text("Video")
            } footer: {
                footnote("Codec and constant quality are for MP4, MOV and MKV. HDR stays HEVC.")
            }

            Section {
                AudioBitRatePicker(kbps: $preferences.output.audio.kbps)
            } header: {
                Text("Audio")
            }

            Section {
                ImageQualitiesMenu(image: $preferences.output.image, formats: Self.imageFormats(canEncodeWebP: installer.tools.canEncodeWebP))
                RemoveMetadataRow(
                    whenConverting: $preferences.output.image.removesMetadata,
                    whenSharing: $preferences.removesMetadataWhenSharing
                )
            } header: {
                Text("Images")
            } footer: {
                footnote("Metadata is the camera, date, location and captions. Originals always keep theirs.")
            }

            Section {
                GIFOutputControls(gif: $preferences.output.gif)
                Toggle("Choose start and end first", isOn: $preferences.trimsVideoBeforeGIF)
                    .help(OutputHelp.trimsVideoBeforeGIF)
            } header: {
                Text("GIFs from Videos")
            }

            Section {
                Toggle("Save in the folder you drag over", isOn: $preferences.savesInFolderUnderDrag)
                    .help(OutputHelp.savesInFolderUnderDrag)
                Toggle("Copy converted files to the clipboard", isOn: $preferences.copiesConversions)
                    .help(OutputHelp.copiesConversions)
            } footer: {
                HStack {
                    footnote("Hold ⌥ on a format to choose just once.")
                    Spacer()
                    Button("Reset to Automatic") { preferences.output = .automatic }
                        .disabled(preferences.output == .automatic)
                }
                .padding(.top, 4)
            }
        }
        .settingsPane()
    }

    /// The image formats with a quality row: WebP only when it's on the
    /// wheel, which takes cwebp or an ffmpeg that writes it.
    static func imageFormats(canEncodeWebP: Bool) -> [OutputSettings.Image.Format] {
        OutputSettings.Image.Format.allCases.filter { $0 != .webP || canEncodeWebP }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Controls

// Shared by Settings → Output and the ⌥ options window (`ConvertOptionsView`).

/// Codec, quality (with a constant rate factor or a custom bitrate) and
/// largest size.
struct VideoOutputControls: View {
    @Binding var video: OutputSettings.Video
    var showsCodec: Bool
    /// Constant quality is only offered with ffmpeg, which does the encoding.
    var hasFFmpeg: Bool
    /// Whether to say under the CRF row that ffmpeg is missing. The ⌥ window
    /// says it in its estimate line instead.
    var explainsMissingFFmpeg = true

    var body: some View {
        if showsCodec {
            Picker("Codec", selection: $video.codec) {
                ForEach(OutputSettings.Video.Codec.allCases) { Text($0.title).tag($0) }
            }
            .help(OutputHelp.codec)
        }
        Picker("Quality", selection: $video.quality) {
            ForEach(OutputSettings.Video.Quality.presets) { Text($0.title).tag($0) }
            Divider()
            Text(hasFFmpeg ? OutputSettings.Video.Quality.crf.title : OutputHelp.crfNeedsFFmpegItem)
                .tag(OutputSettings.Video.Quality.crf)
                .disabled(!hasFFmpeg)
            Text(OutputSettings.Video.Quality.custom.title).tag(OutputSettings.Video.Quality.custom)
        }
        .help(OutputHelp.videoQuality)
        if video.quality == .crf {
            LabeledContent {
                CRFField(crf: $video.crf)
            } label: {
                Text("CRF")
                if !hasFFmpeg, explainsMissingFFmpeg {
                    Text(OutputHelp.crfNeedsFFmpeg)
                        .foregroundStyle(.red)
                }
            }
            .help(OutputHelp.crf)
        }
        if video.quality == .custom {
            LabeledContent("Bitrate") {
                MbpsField(mbps: $video.customMbps)
            }
        }
        Picker("Largest size", selection: $video.maxSize) {
            ForEach(OutputSettings.Video.MaxSize.allCases) { Text($0.title).tag($0) }
        }
        .help(OutputHelp.largestSize)
    }
}

/// A custom video bitrate in Mb/s, kept within what's sensible.
struct MbpsField: View {
    @Binding var mbps: Double

    var body: some View {
        HStack(spacing: 4) {
            TextField("Bitrate", value: Binding(
                get: { mbps },
                set: { mbps = OutputSettings.Video.clampedMbps($0) }
            ), format: .number.precision(.fractionLength(0...1)))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
                .accessibilityLabel("Bitrate in megabits per second")
            Text("Mb/s")
                .foregroundStyle(.secondary)
        }
    }
}

/// A constant rate factor, typed or stepped, kept within `crfRange`.
struct CRFField: View {
    @Binding var crf: Int

    var body: some View {
        HStack(spacing: 4) {
            Text("lower is better")
                .foregroundStyle(.secondary)
            TextField("CRF", value: Binding(
                get: { crf },
                set: { crf = OutputSettings.Video.clampedCRF($0) }
            ), format: .number)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 40)
                .accessibilityLabel("Constant rate factor")
            Stepper("CRF", value: $crf, in: OutputSettings.Video.crfRange)
                .labelsHidden()
        }
    }
}

struct AudioBitRatePicker: View {
    @Binding var kbps: Int?
    var title = "Bitrate"

    var body: some View {
        Picker(title, selection: $kbps) {
            Text("Automatic").tag(Int?.none)
            ForEach(OutputSettings.Audio.choices, id: \.self) { Text("\($0) kb/s").tag(Int?.some($0)) }
        }
        .help(OutputHelp.audioBitRate)
    }
}

/// Settings → Output's one Quality row for images: a pop-up menu with a
/// submenu per format, which keeps the pane to the height it always had.
struct ImageQualitiesMenu: View {
    @Binding var image: OutputSettings.Image
    let formats: [OutputSettings.Image.Format]

    var body: some View {
        LabeledContent("Quality") {
            Menu(OutputHelp.summary(of: image, formats: formats)) {
                ForEach(formats) { format in
                    ImageQualityPicker(format: format, image: $image, title: format.title)
                }
                Divider()
                Button("All Automatic") {
                    for format in formats { image[quality: format] = nil }
                }
                .disabled(formats.allSatisfy { image[quality: $0] == nil })
            }
            .fixedSize()
        }
        .help(OutputHelp.imageQualities)
    }
}

/// When images lose their metadata: one row, to keep the pane's height.
struct RemoveMetadataRow: View {
    @Binding var whenConverting: Bool
    @Binding var whenSharing: Bool

    var body: some View {
        LabeledContent("Remove metadata") {
            HStack(spacing: 14) {
                Toggle("When converting", isOn: $whenConverting)
                    .help(OutputHelp.removesMetadata)
                    .accessibilityLabel("Remove metadata when converting")
                Toggle("When sharing", isOn: $whenSharing)
                    .help(OutputHelp.removesMetadataWhenSharing)
                    .accessibilityLabel("Remove metadata when sharing")
            }
            .toggleStyle(.checkbox)
        }
    }
}

/// One image format's quality. Automatic shows the percentage it stands for.
struct ImageQualityPicker: View {
    let format: OutputSettings.Image.Format
    @Binding var image: OutputSettings.Image
    /// "JPEG quality" unless given, as in the ⌥ window's plain "Quality".
    var title: String?
    /// For JPEGs made only from PDF pages, whose Automatic is their own.
    var forPDFPages = false

    var body: some View {
        let usual = forPDFPages ? OutputSettings.Image.usualPageQuality : format.usualQuality
        Picker(title ?? "\(format.title) quality", selection: Binding(
            get: { image[quality: format] },
            set: { image[quality: format] = $0 }
        )) {
            Text("Automatic (\(OutputHelp.percent(usual)))").tag(Double?.none)
            ForEach(OutputSettings.Image.qualityChoices, id: \.self) { Text(OutputHelp.percent($0)).tag(Double?.some($0)) }
        }
        .help(OutputHelp.imageQuality(format))
    }
}

/// Width and frame rate.
struct GIFOutputControls: View {
    @Binding var gif: OutputSettings.GIF

    var body: some View {
        Picker("Width", selection: $gif.width) {
            ForEach(OutputSettings.GIF.Width.allCases) { Text($0.title).tag($0) }
        }
        Picker("Frame rate", selection: $gif.frameRate) {
            ForEach(OutputSettings.GIF.frameRates, id: \.self) { Text("\($0) fps").tag($0) }
        }
    }
}

// MARK: - What Automatic means

/// Each picker's tooltip, here and in the ⌥ window: what its default does.
/// Every claim has to match the code that converts, so keep these in step
/// with `MediaConversion`, `FFmpegArguments`, `VideoCompressionPlan`,
/// `AudioBitRate`, `ImageConversion` and `PDFConversion`.
enum OutputHelp {
    /// The export preset or a stream copy when every setting is Automatic,
    /// x264 otherwise; once anything re-encodes, H.264, or HEVC for HDR.
    static let codec = "Automatic converts as OpenShelf always has: with macOS’s own export, by copying the original when it fits the format, or else to H.264. Once a quality or size is chosen, Automatic is H.264, or HEVC for HDR."

    /// `Quality.sourceShare` is 1 for Automatic: a native re-encode is capped
    /// at the source's own rate.
    static let videoQuality = "Automatic keeps about the original’s quality. When other settings have macOS re-encode an MP4 or MOV, it never spends more than the original did on the same picture."

    /// `Video.needsFFmpeg(for:)`, `FFmpegArguments.videoEncoding` and `hevc`
    /// (the CRF as it is), `vp9Rate` and `quantizer` (Automatic's).
    static let crf = "Spends what each scene needs instead of a fixed bitrate. Lower keeps more detail in a bigger file; 18–28 is usual, and HEVC looks about the same as H.264 at 5 more. Encoded by ffmpeg’s x264 or x265, so MP4 and MOV aren’t made by macOS. WebM, AVI and WMV keep their Automatic quality."

    /// The Quality menu's CRF item without ffmpeg, which can't be chosen.
    static let crfNeedsFFmpegItem = "Constant quality (CRF): needs ffmpeg"
    /// Under the CRF row when it's chosen but ffmpeg has gone.
    static let crfNeedsFFmpeg = "Needs ffmpeg: install it in Extra Formats"

    /// `MaxSize.original` has no bounds; the others fit without enlarging.
    static let largestSize = "Original keeps each video’s size. The others shrink bigger videos to fit, either way round, and never enlarge one."

    /// `AudioBitRate.target`, unless the Apple M4A or Highest Quality preset
    /// does the whole export.
    static let audioBitRate: String = {
        let ceilings = AudioBitRate.Codec.allCases.map(\.kbpsRange.ceiling)
        let range = "\(ceilings.min() ?? 0)–\(ceilings.max() ?? 0) kb/s"
        return "For MP3, M4A, OGG, Opus and WMA, and the sound in videos. Automatic matches the original’s bitrate, up to \(range) depending on the format (half that for mono), and copies sound that needs no change. When macOS exports the whole file (M4A, or MP4 and MOV with Automatic video), it picks the rate."
    }()

    /// Settings → Output's Quality menu, for every format at once.
    static let imageQualities: String = {
        typealias Image = OutputSettings.Image
        return "Each format’s quality. Automatic writes JPEG, HEIC and AVIF at \(percent(Image.usualQuality)), WebP at \(Image.usualWebPQuality)%, and PDF pages at \(percent(Image.usualPageQuality)) unless JPEG has a quality chosen. Higher keeps more detail in a bigger file."
    }()

    /// The Quality menu's title: "Automatic", or the formats given a
    /// quality, as "JPEG 90%, HEIC 98%".
    static func summary(of image: OutputSettings.Image, formats: [OutputSettings.Image.Format]) -> String {
        let chosen = formats.compactMap { format in image[quality: format].map { "\(format.title) \(percent($0))" } }
        return chosen.isEmpty ? "Automatic" : chosen.joined(separator: ", ")
    }

    /// `Image.Format.usualQuality`, and `pageQuality` for PDF pages.
    static func imageQuality(_ format: OutputSettings.Image.Format) -> String {
        let usual = "Automatic writes \(format.title) at \(percent(format.usualQuality))"
        let pages = format == .jpeg ? ", and PDF pages at \(percent(OutputSettings.Image.usualPageQuality)); a chosen quality applies to both" : ""
        return "\(usual)\(pages). Higher keeps more detail in a bigger file."
    }

    /// `ImageConversion`, which checks the result with `MetadataStripper`.
    static let removesMetadata = "Leaves the camera, date, location and captions out of converted images. The way up, colours, transparency and the original file stay as they are."

    /// `ShareCleaning`.
    static let removesMetadataWhenSharing = "Share and AirDrop get temporary copies of images without the camera, date, location and captions. If one can’t be cleaned, nothing is shared. Videos and other files are shared as they are."

    /// `GIFTrimView.opens`.
    static let savesInFolderUnderDrag = "Drag a file over another Finder window or the desktop, then open the Convert wheel: the result is saved there. Anywhere else, it’s saved next to the original. macOS asks once whether OpenShelf may control Finder."
    static let copiesConversions = "Converted files are saved as usual and also copied, ready to paste into a chat, a message or a folder. Tools, watched folders and Shortcuts leave the clipboard alone."
    static let trimsVideoBeforeGIF = "Dropping one video on GIF opens a small window to choose the part to use, its width and frame rate. Several videos, Shortcuts and watched folders convert straight away."

    /// 0.9 as "90%".
    static func percent(_ quality: Double) -> String {
        "\(Int((quality * 100).rounded()))%"
    }
}
