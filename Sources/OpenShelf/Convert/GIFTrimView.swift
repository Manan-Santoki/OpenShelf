import AppKit
import Observation
import SwiftUI

/// The window one video opens on its way to GIF: which part to use, on Trim's
/// filmstrip, and the GIF's width and frame rate. It opens with the whole
/// video selected and Settings → Output's choices, so Return converts just as
/// a plain drop would.
struct GIFTrimView: View {
    static let windowSize = CGSize(width: 480, height: 492)

    let actions: EditorActions
    /// Starts the conversion, once the window has closed.
    let onConvert: (OutputSettings, ClosedRange<Double>?) -> Void
    @State private var model: GIFTrimModel
    @State private var hasConverted = false

    init(model: GIFTrimModel, actions: EditorActions, onConvert: @escaping (OutputSettings, ClosedRange<Double>?) -> Void) {
        self.actions = actions
        self.onConvert = onConvert
        _model = State(initialValue: model)
    }

    /// Whether a wedge converting `urls` to `format` opens this window.
    /// Several videos never do.
    /// - Parameters:
    ///   - option: ⌥ is held, which asks for a conversion's options.
    ///   - asksFirst: Settings → Output's "Choose start and end first".
    nonisolated static func opens(for urls: [URL], to format: OutputFormat, option: Bool, asksFirst: Bool) -> Bool {
        format == .gif && urls.count == 1 && (option || asksFirst) && FileKind(url: urls[0]) == .video
    }

    /// - Parameters:
    ///   - location: Where the conversion's progress appears too, as for a
    ///     plain drop.
    ///   - sourceShelfID: The shelf `url` was dragged or selected from, if
    ///     any; carried through to the conversion.
    ///   - folder: Where to save, if not next to `url`; likewise.
    @MainActor
    static func present(_ url: URL, near location: NSPoint = NSEvent.mouseLocation, sourceShelfID: Shelf.ID? = nil, into folder: Task<DropPlace.Folder, Never>? = nil) {
        let model = GIFTrimModel(url: url)
        EditorWindowController.present(size: windowSize, near: location, sources: [url]) { actions in
            GIFTrimView(model: model, actions: actions) { settings, clip in
                ConversionRunner.shared.convert([url], to: .gif, settings: settings, clip: clip, into: folder, near: location, sourceShelfID: sourceShelfID)
            }
        }
    }

    var body: some View {
        EditorChrome(
            title: "Convert to GIF",
            primaryTitle: "Convert",
            actions: actions,
            onReset: { model.reset() },
            onPrimary: convert
        ) {
            VStack(spacing: 14) {
                TrimControls(model: model.trim, videoHeight: 210)

                HStack(spacing: 16) {
                    GIFOutputControls(gif: $model.gif)
                        .fixedSize()
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12))

                Toggle("Use as default", isOn: $model.usesAsDefault)
                    .toggleStyle(.checkbox)
                    .help("Keep this width and frame rate in Settings → Output for later GIFs")
                    .frame(maxWidth: .infinity)
            }
        }
        // Return in a time field goes to the field, not the Convert button.
        .onSubmit(convert)
        .task { await model.trim.load() }
        .onDisappear { model.trim.stop() }
    }

    private func convert() {
        // The window takes a moment to close.
        guard !hasConverted else { return }
        hasConverted = true
        model.trim.player.pause()
        // Return in a time field gets here before the field sets its time.
        Task {
            actions.close()
            onConvert(model.settings(), model.clip)
        }
    }
}

@MainActor
@Observable
final class GIFTrimModel {
    let trim: TrimModel
    var gif: OutputSettings.GIF
    var usesAsDefault = false
    @ObservationIgnored private let preferences: Preferences

    init(url: URL, preferences: Preferences = .shared) {
        trim = TrimModel(url: url)
        self.preferences = preferences
        gif = preferences.output.gif
    }

    /// The seconds to use, or nil for the whole video: while it's still being
    /// read too, so Return works at once.
    var clip: ClosedRange<Double>? {
        trim.isEdited ? trim.start...trim.end : nil
    }

    /// The whole video again, at Automatic's width and frame rate, as Reset
    /// does in the ⌥ window.
    func reset() {
        trim.reset()
        gif = OutputSettings.automatic.gif
    }

    /// The settings to convert with. Keeps the width and frame rate as the
    /// default first if asked to.
    func settings() -> OutputSettings {
        if usesAsDefault { preferences.output.gif = gif }
        var settings = preferences.output
        settings.gif = gif
        return settings
    }
}
