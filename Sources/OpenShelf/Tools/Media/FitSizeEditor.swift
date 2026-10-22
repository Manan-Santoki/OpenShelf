import SwiftUI

/// Re-encodes videos and audio files to come in under a chosen size, for
/// email and chat limits. Files already under it are left alone.
struct FitSizeEditor: View {
    static func windowSize(for count: Int) -> CGSize {
        CGSize(width: 440, height: 260)
    }

    static let presets: [Int] = [10, 25, 50]
    static let defaultMegabytes = 25

    let urls: [URL]
    let actions: EditorActions
    @State private var megabytes: Int? = Self.defaultMegabytes
    @State private var batch = MediaBatchExport()

    init(urls: [URL], actions: EditorActions) {
        self.urls = urls
        self.actions = actions
    }

    private var title: String {
        urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
    }

    private var isValid: Bool { (megabytes ?? 0) > 0 }

    var body: some View {
        EditorChrome(
            title: "Fit Size",
            primaryTitle: "Save",
            isPrimaryEnabled: batch.progress == nil && isValid,
            actions: actions,
            onReset: { megabytes = Self.defaultMegabytes },
            onPrimary: save
        ) {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                EditorRow(label: "Under") {
                    ForEach(Self.presets, id: \.self) { preset in
                        Button("\(preset) MB") { megabytes = preset }
                            .buttonStyle(.bordered)
                            .tint(megabytes == preset ? .accentColor : nil)
                    }
                    TextField("MB", value: $megabytes, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("Size in megabytes")
                    Text("MB").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Text("Video becomes H.264 MP4 and audio AAC M4A, at the best quality that fits. Files already under the size are left alone.")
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
        guard let megabytes, megabytes > 0 else { return }
        // ByteCountFormatter's MB, as the saved name shows it: 1,000,000 bytes.
        let bytes = Int64(megabytes) * 1_000_000
        let jobs = urls.filter { !MediaTools.isAlreadyUnder($0, bytes: bytes) }
        let outcome = SaveOutcome(
            saved: [], unchanged: urls.count - jobs.count,
            savedLabel: "fitted", unchangedLabel: "already under \(megabytes) MB"
        )
        batch.start(jobs.count, outcome: outcome, actions: actions) { index, progress in
            [try await MediaTools.fitSize(jobs[index], bytes: bytes, progress: progress)]
        }
    }
}
