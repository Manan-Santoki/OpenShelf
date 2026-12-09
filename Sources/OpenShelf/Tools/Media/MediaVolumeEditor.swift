import SwiftUI

/// Makes videos and audio files louder or quieter. One setting applies to
/// every file given; each keeps its format.
struct MediaVolumeEditor: View {
    static let windowSize = CGSize(width: 420, height: 250)
    static let defaultDecibels = 6

    let urls: [URL]
    let actions: EditorActions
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
            isPrimaryEnabled: batch.progress == nil && Int(decibels) != 0,
            actions: actions,
            onReset: { decibels = Double(Self.defaultDecibels) },
            onPrimary: save
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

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

                Text("A limiter keeps louder sound from distorting. A video’s picture is copied as it is.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let progress = batch.progress {
                    MediaExportProgress(progress: progress, detail: batch.detail)
                }
                Spacer(minLength: 0)
            }
        }
        .onDisappear { batch.cancel() }
    }

    private func save() {
        let urls = urls
        let decibels = Int(decibels)
        let outcome = SaveOutcome(saved: [], savedLabel: decibels > 0 ? "made louder" : "made quieter")
        batch.start(urls.count, outcome: outcome, editing: urls, actions: actions) { index, progress in
            [try await MediaTools.changeVolume(urls[index], by: decibels, progress: progress)]
        }
    }
}
