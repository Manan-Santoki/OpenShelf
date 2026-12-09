import SwiftUI

/// Makes videos and audio files louder or quieter, or evens out their
/// loudness. One setting applies to every file given; each keeps its format.
struct MediaVolumeEditor: View {
    static let windowSize = CGSize(width: 420, height: 290)
    static let defaultDecibels = 6

    enum Mode: CaseIterable {
        /// Louder or quieter by a number of decibels.
        case change
        /// To -16 LUFS (`FFmpegEdits.loudnessTarget`).
        case evenOut

        var title: String {
            switch self {
            case .change: "Louder or Quieter"
            case .evenOut: "Even Out"
            }
        }
    }

    let urls: [URL]
    let actions: EditorActions
    @State private var mode = Mode.change
    @State private var decibels = Double(Self.defaultDecibels)
    @State private var batch = MediaBatchExport()

    init(urls: [URL], actions: EditorActions) {
        self.urls = urls
        self.actions = actions
    }

    private var title: String {
        urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
    }

    /// "+6 dB", "−3 dB", "0 dB".
    static func label(_ decibels: Int) -> String {
        decibels > 0 ? "+\(decibels) dB" : decibels < 0 ? "−\(-decibels) dB" : "0 dB"
    }

    var body: some View {
        EditorChrome(
            title: "Volume",
            primaryTitle: "Save",
            isPrimaryEnabled: batch.progress == nil && (mode == .evenOut || Int(decibels) != 0),
            actions: actions,
            onReset: {
                mode = .change
                decibels = Double(Self.defaultDecibels)
            },
            onPrimary: save
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Picker("Change", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch mode {
                case .change:
                    EditorRow(label: "Volume") {
                        Slider(
                            value: $decibels,
                            in: Double(FFmpegEdits.volumeRange.lowerBound)...Double(FFmpegEdits.volumeRange.upperBound),
                            step: 1
                        )
                        .controlSize(.small)
                        .accessibilityValue(Self.label(Int(decibels)))
                        Text(Self.label(Int(decibels)))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 56, alignment: .trailing)
                    }
                    note("A limiter keeps louder sound from distorting.")
                case .evenOut:
                    note("Brings the sound to \(FFmpegEdits.loudnessTarget) LUFS, the level podcasts and streaming use, so quiet and loud recordings match.")
                }

                if let progress = batch.progress {
                    MediaExportProgress(progress: progress, detail: batch.detail)
                }
                Spacer(minLength: 0)
            }
        }
        .onDisappear { batch.cancel() }
    }

    private func note(_ text: String) -> some View {
        let hasVideo = urls.contains { FileKind(url: $0) == .video }
        return Text(hasVideo ? text + " A video’s picture is copied as it is." : text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        let urls = urls
        let decibels = Int(decibels)
        let mode = mode
        let label = switch mode {
        case .change: decibels > 0 ? "made louder" : "made quieter"
        case .evenOut: "evened out"
        }
        batch.start(urls.count, outcome: SaveOutcome(saved: [], savedLabel: label), editing: urls, actions: actions) { index, progress in
            switch mode {
            case .change: [try await MediaTools.changeVolume(urls[index], by: decibels, progress: progress)]
            case .evenOut: [try await MediaTools.normalizeLoudness(urls[index], progress: progress)]
            }
        }
    }
}
