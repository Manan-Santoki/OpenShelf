import AppKit
import SwiftUI
import Testing
@testable import OpenShelf

@MainActor
struct TransparencyTests {
    private func preferences(_ body: (Preferences, UserDefaults) throws -> Void) throws {
        let suite = "OpenShelfTests.transparency.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(Preferences(defaults: defaults), defaults)
    }

    @Test func followsTheSystemByDefaultAndPersists() throws {
        try preferences { preferences, defaults in
            #expect(preferences.transparency == .system)
            preferences.transparency = .off
            #expect(Preferences(defaults: defaults).transparency == .off)
            defaults.set("nonsense", forKey: "transparency")
            #expect(Preferences(defaults: defaults).transparency == .system)
        }
    }

    /// What the views inside see, with macOS's setting on and off, as the
    /// setting changes while they're showing.
    @Test(arguments: [false, true])
    func viewsSeeTheSetting(system: Bool) throws {
        try preferences { preferences, _ in
            let seen = Seen()
            let root = EnvironmentReader(seen: seen)
                .followsTransparencySetting(preferences)
                .environment(\._accessibilityReduceTransparency, system)
            let hosted = Hosted(root, size: CGSize(width: 20, height: 20))
            #expect(seen.reduces == system)
            preferences.transparency = .off
            hosted.settle()
            #expect(seen.reduces == true)
            preferences.transparency = .on
            hosted.settle()
            #expect(seen.reduces == false)
            preferences.transparency = .system
            hosted.settle()
            #expect(seen.reduces == system)
        }
    }

    /// Solid, no panel has a layer that samples what's behind it, which is the
    /// blur's cost; see-through, each does.
    @Test(arguments: TransparencySample.allCases)
    func solidPanelsHaveNoBlur(sample: TransparencySample) throws {
        try preferences { preferences, _ in
            preferences.transparency = .on
            let hosted = Hosted(sample.view.followsTransparencySetting(preferences), size: sample.size)
            #expect(hosted.backdropCount > 0)
            preferences.transparency = .off
            hosted.settle()
            #expect(hosted.backdropCount == 0)
        }
    }

    private final class Seen { var reduces: Bool? }

    private struct EnvironmentReader: View {
        let seen: Seen
        @Environment(\.accessibilityReduceTransparency) private var reduces

        var body: some View {
            let _ = seen.reduces = reduces
            Color.clear
        }
    }
}

/// A view in a window that is never put on screen.
@MainActor
private struct Hosted {
    let view: NSView
    let window: NSWindow

    init(_ content: some View, size: CGSize, appearance: NSAppearance.Name = .aqua) {
        view = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        view.frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = view
        view.wantsLayer = true
        settle()
    }

    func settle(_ seconds: TimeInterval = 0.1) {
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        view.layoutSubtreeIfNeeded()
    }

    var backdropCount: Int { view.layer.map(Self.backdrops) ?? 0 }

    private static func backdrops(in layer: CALayer) -> Int {
        let own = String(describing: Swift.type(of: layer)).contains("Backdrop") ? 1 : 0
        return (layer.sublayers ?? []).reduce(own) { $0 + backdrops(in: $1) }
    }
}

/// Each kind of floating panel, with something in it.
enum TransparencySample: String, CaseIterable, Sendable {
    case wheel, search, shelf, edgeTab, toast, progress

    @MainActor
    var size: CGSize {
        switch self {
        case .wheel, .search: CGSize(width: WheelGeometry.panelSide, height: WheelGeometry.panelSide)
        case .shelf: ShelfLayout.size(itemCount: 3, isExpanded: true, viewMode: .grid)
        case .edgeTab: EdgeHiding.tabSize
        case .toast, .progress: CGSize(width: 300, height: 92)
        }
    }

    @MainActor @ViewBuilder
    var view: some View {
        switch self {
        case .wheel: WheelView(model: Self.wheelModel(searching: false))
        case .search: WheelView(model: Self.wheelModel(searching: true))
        case .shelf: ShelfView(shelf: Self.sampleShelf(), close: {})
        case .edgeTab: EdgeTabView(model: Self.tabModel())
        case .toast: ToastView(model: Self.toastModel(Toast(systemImage: "checkmark", title: "Converted to PNG", subtitle: "Holiday Photo.png")))
        case .progress: ToastView(model: Self.toastModel(Toast(systemImage: "film", title: "Converting to MP4", subtitle: "42%", progress: .determinate(0.42))))
        }
    }

    @MainActor
    private static func wheelModel(searching: Bool) -> WheelModel {
        let model = WheelModel()
        model.show([.png, .jpg, .webp, .heic, .tiff, .pdf, .zip].map(WheelItem.convert))
        model.highlightedSlot = searching ? 0 : 1
        if searching {
            var query = WheelSearchQuery()
            query.type("p")
            model.search = query
        }
        model.isPresented = true
        return model
    }

    @MainActor
    private static func sampleShelf() -> Shelf {
        let shelf = Shelf()
        shelf.add(["Applications", "Library", "Users"].map { URL(fileURLWithPath: "/\($0)") })
        shelf.isExpanded = true
        if let first = shelf.items.first { shelf.select(first, modifiers: []) }
        return shelf
    }

    @MainActor
    private static func tabModel() -> EdgeTabModel {
        let model = EdgeTabModel()
        model.count = 3
        model.isPresented = true
        return model
    }

    @MainActor
    private static func toastModel(_ toast: Toast) -> ToastModel {
        let model = ToastModel()
        model.toast = toast
        model.isPresented = true
        return model
    }
}

/// Draws each panel offscreen, see-through and solid, in light and dark mode,
/// over a busy background, to PNGs for a look. Run with
/// OPENSHELF_RENDER_TRANSPARENCY=<folder>.
struct TransparencyRenderTests {
    static let folder = ProcessInfo.processInfo.environment["OPENSHELF_RENDER_TRANSPARENCY"]

    @MainActor
    @Test(.enabled(if: folder != nil), arguments: TransparencySample.allCases)
    func renders(sample: TransparencySample) throws {
        let folder = URL(fileURLWithPath: try #require(Self.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for (look, reduces) in [("see-through", false), ("solid", true)] {
                let size = CGSize(width: sample.size.width + 40, height: sample.size.height + 40)
                let content = sample.view
                    .frame(width: sample.size.width, height: sample.size.height)
                    .environment(\._accessibilityReduceTransparency, reduces)
                    .padding(20)
                    .background(Desk())
                let hosted = Hosted(content, size: size, appearance: appearance)
                hosted.settle(0.6)
                let bitmap = try #require(NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
                ))
                bitmap.size = size
                hosted.view.cacheDisplay(in: hosted.view.bounds, to: bitmap)
                let png = try #require(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: folder.appendingPathComponent("\(sample.rawValue)-\(mode)-\(look).png"))
            }
        }
    }

    /// Stripes of colour, so see-through panels show it.
    private struct Desk: View {
        var body: some View {
            HStack(spacing: 0) {
                ForEach(Array([Color.blue, .orange, .green, .pink, .white, .black, .teal, .yellow].enumerated()), id: \.offset) { $1 }
            }
        }
    }
}
