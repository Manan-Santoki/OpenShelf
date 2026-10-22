import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Picks a moment in a video and saves that frame as an image. Given several
/// videos, a filmstrip moves between them; each keeps its own moment, or one
/// time can apply to all of them.
struct StillFrameEditor: View {
    static func windowSize(for count: Int) -> CGSize {
        CGSize(width: 460, height: count > 1 ? 500 + EditorFilmstrip.height : 500)
    }

    let actions: EditorActions
    @State private var models: [StillFrameModel]
    @State private var index = 0
    /// One time for every video, as far as each is long.
    @State private var sameForAll = false
    @State private var format = UTType.png
    @State private var thumbnails: [CGImage?]
    @State private var batch = MediaBatchExport()

    init(urls: [URL], actions: EditorActions) {
        self.actions = actions
        _models = State(initialValue: urls.map(StillFrameModel.init))
        _thumbnails = State(initialValue: urls.map { _ in nil })
    }

    private var model: StillFrameModel { models[index] }
    private var isBatch: Bool { models.count > 1 }
    /// Every video that can be read gets a frame saved.
    private var edited: [Bool] { models.map { $0.loadError == nil } }
    private var editedCount: Int { edited.filter { $0 }.count }

    var body: some View {
        EditorChrome(
            title: "Still Frame",
            primaryTitle: primaryTitle,
            isPrimaryEnabled: isBatch
                ? batch.progress == nil && editedCount > 0
                : model.duration > 0 && batch.progress == nil,
            actions: actions,
            onReset: { setTime(MediaLoading.posterTime(model.duration)) },
            onPrimary: save
        ) {
            VStack(spacing: 14) {
                Group {
                    if let frame = model.preview {
                        Image(decorative: frame, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .padding(12)
                            .accessibilityLabel("Frame at \(MediaTime.format(model.time))")
                    } else if let error = model.loadError {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 280)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.18)))

                HStack(spacing: 10) {
                    Slider(value: timeBinding, in: 0...max(model.duration, 0.1))
                        .disabled(model.duration <= 0)
                        .accessibilityLabel("Time")
                    // Type an exact moment, as in Trim's Start and End fields.
                    TimeField(label: "Frame time", seconds: timeBinding)
                        .disabled(model.duration <= 0)
                }
                // The field starts afresh on each video, so typing can't carry over.
                .id(index)

                if isBatch {
                    EditorFilmstrip(
                        thumbnails: thumbnails,
                        names: models.map(\.url.lastPathComponent),
                        selection: $index,
                        edited: edited,
                        sameForAll: $sameForAll,
                        placeholder: "film",
                        itemName: "video"
                    )
                    .onChange(of: sameForAll) { _, isOn in
                        // Turning it on gives every video the shown one's time.
                        if isOn { setTime(model.time) }
                    }
                }

                HStack {
                    Picker("Format", selection: $format) {
                        Text("PNG").tag(UTType.png)
                        Text("JPEG").tag(UTType.jpeg)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160)
                    Spacer(minLength: 0)
                    Text("Full size, beside the video")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if let progress = batch.progress {
                    MediaExportProgress(progress: progress, detail: batch.detail)
                }
                Spacer(minLength: 0)
            }
        }
        .task(id: index) { await model.load() }
        .task(id: PreviewKey(index: index, time: model.time)) { await model.updatePreview() }
        .task {
            guard isBatch else { return }
            for index in models.indices {
                thumbnails[index] = await MediaBatch.thumbnail(of: models[index].url)
            }
        }
        .onDisappear { batch.cancel() }
    }

    private var primaryTitle: String {
        guard isBatch else { return "Save Frame" }
        switch editedCount {
        case 0: return "Save Frames"
        case 1: return "Save 1 Frame"
        default: return "Save \(editedCount) Frames"
        }
    }

    /// What the preview depends on, to load it again when either changes.
    private struct PreviewKey: Equatable {
        var index: Int
        var time: Double
    }

    private var timeBinding: Binding<Double> {
        Binding { model.time } set: { setTime($0) }
    }

    /// Moves the shown video's frame, or every video's while they share one time.
    private func setTime(_ seconds: Double) {
        if isBatch && sameForAll {
            models.forEach { $0.setTime(seconds) }
        } else {
            model.setTime(seconds)
        }
    }

    private func save() {
        let format = format
        // Videos not shown yet haven't loaded; they save at their poster time.
        let jobs = models.filter { $0.loadError == nil }.map { ($0.url, $0.chosenTime) }
        let outcome = SaveOutcome(saved: [], unchanged: models.count - jobs.count, savedLabel: "saved", unchangedLabel: "unreadable")
        batch.start(jobs.count, outcome: outcome, actions: actions) { index, progress in
            let (url, time) = jobs[index]
            let output = try await MediaTools.stillFrame(url, at: time, as: format)
            progress(1)
            return [output]
        }
    }
}

@MainActor
@Observable
final class StillFrameModel {
    let url: URL
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    private(set) var preview: CGImage?
    private(set) var loadError: String?
    /// A time set before the length was known (Same for All), applied once it is.
    @ObservationIgnored private var pendingTime: Double?
    @ObservationIgnored private var hasLoaded = false

    init(url: URL) {
        self.url = url
    }

    /// The moment to save: the chosen one, or, for a video never shown, the
    /// time it was given or a second in.
    var chosenTime: Double? {
        hasLoaded ? time : pendingTime
    }

    func setTime(_ seconds: Double) {
        guard hasLoaded else {
            pendingTime = max(seconds, 0)
            return
        }
        time = min(max(seconds, 0), duration)
    }

    func load() async {
        guard !hasLoaded, loadError == nil else { return }
        do {
            let basics = try await MediaLoading.basics(of: url)
            guard basics.hasVideo else {
                loadError = "This file has no picture."
                return
            }
            duration = basics.duration
            hasLoaded = true
            setTime(pendingTime ?? MediaLoading.posterTime(duration))
        } catch {
            // Moving to another video cancels this; it loads again when shown.
            guard !Task.isCancelled else { return }
            loadError = MediaLoading.loadError(error, otherwise: "This video can’t be read.")
        }
    }

    /// Shows the frame under the slider, after it has rested for a moment.
    func updatePreview() async {
        guard duration > 0 else { return }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        if let frame = try? await MediaTools.frame(of: url, at: time, maximumSize: 900) {
            preview = frame
        }
    }
}
