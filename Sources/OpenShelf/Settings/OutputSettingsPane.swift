import SwiftUI

/// Settings → Output: how the Convert wheel encodes video, sound, images and
/// GIFs. Holding ⌥ on a format chooses them for one conversion instead.
struct OutputSettingsPane: View {
    @Bindable private var preferences = Preferences.shared

    var body: some View {
        Form {
            Section {
                VideoOutputControls(video: $preferences.output.video, showsCodec: true)
            } header: {
                Text("Video")
            } footer: {
                footnote("Automatic converts as OpenShelf always has. The codec is for MP4, MOV and MKV; HDR videos stay HEVC to keep their colours.")
            }

            Section {
                AudioBitRatePicker(kbps: $preferences.output.audio.kbps)
            } header: {
                Text("Audio")
            } footer: {
                footnote("Applies to MP3, M4A, OGG, Opus and WMA, and the sound in videos.")
            }

            Section {
                ImageQualityPicker(quality: $preferences.output.image.quality)
                Toggle("Keep metadata", isOn: $preferences.output.image.keepsMetadata)
            } header: {
                Text("Images")
            } footer: {
                footnote("Quality applies to JPEG, HEIC, AVIF and WebP.")
            }

            Section {
                GIFOutputControls(gif: $preferences.output.gif)
            } header: {
                Text("GIFs from Videos")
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

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Controls

// Shared by Settings → Output and the ⌥ options window (`ConvertOptionsView`).

/// Codec, quality (with a custom bitrate) and largest size.
struct VideoOutputControls: View {
    @Binding var video: OutputSettings.Video
    var showsCodec: Bool

    var body: some View {
        if showsCodec {
            Picker("Codec", selection: $video.codec) {
                ForEach(OutputSettings.Video.Codec.allCases) { Text($0.title).tag($0) }
            }
            .help(OutputHelp.codec)
        }
        Picker("Quality", selection: $video.quality) {
            ForEach(OutputSettings.Video.Quality.allCases) { Text($0.title).tag($0) }
        }
        .help(OutputHelp.videoQuality)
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

struct ImageQualityPicker: View {
    @Binding var quality: Double?

    var body: some View {
        Picker("Quality", selection: $quality) {
            Text("Automatic").tag(Double?.none)
            ForEach(OutputSettings.Image.qualityChoices, id: \.self) { Text(OutputHelp.percent($0)).tag(Double?.some($0)) }
        }
        .help(OutputHelp.imageQuality)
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

    /// `MaxSize.original` has no bounds; the others fit without enlarging.
    static let largestSize = "Original keeps each video’s size. The others shrink bigger videos to fit, either way round, and never enlarge one."

    /// `AudioBitRate.target`, unless the Apple M4A or Highest Quality preset
    /// does the whole export.
    static let audioBitRate: String = {
        let ceilings = AudioBitRate.Codec.allCases.map(\.kbpsRange.ceiling)
        let range = "\(ceilings.min() ?? 0)–\(ceilings.max() ?? 0) kb/s"
        return "Automatic matches the original’s bitrate, up to \(range) depending on the format (half that for mono), and copies sound that needs no change. When macOS exports the whole file (M4A, or MP4 and MOV with Automatic video), it picks the rate."
    }()

    static let imageQuality: String = {
        typealias Image = OutputSettings.Image
        return "Automatic uses each format’s usual quality: \(percent(Image.usualQuality)) for JPEG, HEIC and AVIF, \(Image.usualWebPQuality)% for WebP, and \(percent(Image.usualPageQuality)) for PDF pages."
    }()

    /// 0.9 as "90%".
    static func percent(_ quality: Double) -> String {
        "\(Int((quality * 100).rounded()))%"
    }
}
