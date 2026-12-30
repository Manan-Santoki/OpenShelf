import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import OpenShelf

/// Renders the website's screenshots offscreen, at 2×, in dark mode, as PNGs:
/// wheels, tool editors and Settings panes, with sample files made here.
/// Nothing is shown on screen and the app isn't launched. Skipped unless
/// OPENSHELF_RENDER_ASSETS=<folder> is set; `scripts/render-website-assets.sh`
/// runs it and converts the PNGs to WebP.
@Suite(.serialized)
struct WebsiteAssetRenderTests {
    static let folder = ProcessInfo.processInfo.environment["OPENSHELF_RENDER_ASSETS"]

    // MARK: Wheels

    /// The Actions wheel mid-drag with Shelf highlighted, cropped to the disc
    /// (608 × 608) like the site's other wheel pictures; and the whole panel
    /// with the label above it (720 × 720).
    @MainActor
    @Test(.enabled(if: folder != nil))
    func actionsWheel() async throws {
        let model = WheelModel()
        model.show(FileAction.wheelActions(hasShelves: true).map(WheelItem.action))
        model.highlightedSlot = 0
        model.isPresented = true
        let side = WheelGeometry.panelSide
        let disc = (WheelGeometry.outerRadius + 9) * 2

        // The label sits above the rim, outside a 304-point square; masked
        // out so no sliver of it shows at the top edge.
        let masked = WheelView(model: model).mask {
            Circle()
                .frame(width: disc + 40, height: disc + 40)
                .offset(y: 13)
        }
        let image = try await Render.snapshot(masked, size: CGSize(width: side, height: side))
        try Render.write(Render.crop(image, toCentered: CGSize(width: 304, height: 304)), to: "wheel-actions")

        let whole = try await Render.snapshot(WheelView(model: model), size: CGSize(width: side, height: side))
        try Render.write(Render.crop(whole, toCentered: CGSize(width: 360, height: 360)), to: "wheel-actions-label")
    }

    /// A keyboard wheel for a Markdown file, searching "do": the matches from
    /// every wheel as wedges, DOCX first and highlighted, the search bar above.
    @MainActor
    @Test(.enabled(if: folder != nil))
    func searchWheel() async throws {
        let urls = [URL(fileURLWithPath: "/tmp/Meeting Notes.md")]
        let tools = ExternalTools(ffmpeg: nil, cwebp: nil)
        let itemsByKind: [WheelKind: [WheelItem]] = [
            .convert: WheelOrdering.formats(ConversionCatalog.formats(for: urls, tools: tools), for: urls).map(WheelItem.convert),
            .tools: WheelOrdering.tools(FileTool.available(for: urls, tools: tools), for: urls).map(WheelItem.tool),
            .actions: FileAction.wheelActions(hasShelves: true).map(WheelItem.action),
        ]
        let candidates = WheelCycle.order.flatMap { kind in
            (itemsByKind[kind] ?? []).map { WheelSearchCandidate(item: $0, path: [kind.shortTitle]) }
        }
        var query = WheelSearchQuery()
        query.type("do")
        let results = WheelSearch.results(for: query.text, in: candidates)
        #expect(results.first?.item == .convert(.docx))

        let model = WheelModel()
        model.wheelName = WheelKind.convert.shortTitle
        model.search = query
        model.show(results.map(\.item))
        model.searchLabels = Dictionary(results.map { ($0.item.command, $0.label) }, uniquingKeysWith: { first, _ in first })
        model.highlightedSlot = 0
        model.isPresented = true
        let side = WheelGeometry.panelSide
        let image = try await Render.snapshot(WheelView(model: model), size: CGSize(width: side, height: side))
        try Render.write(Render.crop(image, toCentered: CGSize(width: 360, height: 360)), to: "wheel-search")
    }

    // MARK: Editors

    @MainActor
    @Test(.enabled(if: folder != nil))
    func volumeEditor() async throws {
        let urls = [URL(fileURLWithPath: "/tmp/Podcast Episode 12.m4a")]
        try await Render.editor(MediaVolumeEditor(urls: urls, actions: .none), size: MediaVolumeEditor.windowSize, to: "editor-volume")
    }

    /// The window one video opens on its way to GIF, for a clip made with
    /// ffmpeg: as it opens, and with a part of it chosen.
    @MainActor
    @Test(.enabled(if: folder != nil && ExternalTools.current.ffmpeg != nil))
    func gifTrimmer() async throws {
        let ffmpeg = try #require(ExternalTools.current.ffmpeg)
        let folder = try Render.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = folder.appendingPathComponent("Clip.mp4")
        try await ProcessRunner.run(ffmpeg, [
            "-v", "error", "-f", "lavfi", "-i", "gradients=size=1280x720:rate=30:duration=8:speed=0.06:c0=0x1b2a6b:c1=0xe8735a:c2=0xf4c95d:n=3",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", clip.path,
        ])
        let defaults = try #require(UserDefaults(suiteName: "openshelf-render-gif"))
        defer { defaults.removePersistentDomain(forName: "openshelf-render-gif") }
        for isTrimmed in [false, true] {
            let model = GIFTrimModel(url: clip, preferences: Preferences(defaults: defaults))
            await model.trim.load()
            if isTrimmed {
                model.trim.setEnd(5.5)
                model.trim.setStart(2)
            }
            let editor = GIFTrimView(model: model, actions: .none) { _, _ in }
            try await Render.editor(editor, size: GIFTrimView.windowSize, to: isTrimmed ? "editor-gif-trimmed" : "editor-gif", settle: 1.5)
        }
    }

    /// A short tone made with ffmpeg, tagged and with a cover, read back by
    /// the editor as it opens.
    @MainActor
    @Test(.enabled(if: folder != nil && ExternalTools.current.ffmpeg != nil && ExternalTools.current.ffprobe != nil))
    func tagsEditor() async throws {
        let ffmpeg = try #require(ExternalTools.current.ffmpeg)
        let folder = try Render.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cover = folder.appendingPathComponent("cover.png")
        try Render.writePNG(Samples.cover(side: 600), to: cover)
        let song = folder.appendingPathComponent("Morning Walk.mp3")
        let tags = [
            "title=Morning Walk", "artist=The Sample Band", "album=Field Recordings", "album_artist=The Sample Band",
            "track=3/10", "disc=1/1", "date=2024", "genre=Ambient", "comment=A demo track",
        ]
        try await ProcessRunner.run(ffmpeg, [
            "-v", "error", "-y",
            "-f", "lavfi", "-i", "sine=frequency=330:duration=2",
            "-i", cover.path,
            "-map", "0:a", "-map", "1:v", "-c:a", "libmp3lame", "-c:v", "png", "-disposition:v", "attached_pic",
            "-id3v2_version", "3",
        ] + tags.flatMap { ["-metadata", $0] } + [song.path])

        try await Render.editor(AudioTagsEditor(urls: [song], actions: .none), size: AudioTagsEditor.windowSize, to: "editor-tags", settle: 4)
    }

    /// Three sample PDFs, so the filmstrip shows their first pages.
    @MainActor
    @Test(.enabled(if: folder != nil))
    func pdfImagesEditor() async throws {
        let folder = try Render.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdfs = [
            ("Annual Report.pdf", 12, NSColor(calibratedRed: 0.20, green: 0.42, blue: 0.85, alpha: 1)),
            ("Product Brochure.pdf", 6, NSColor(calibratedRed: 0.90, green: 0.45, blue: 0.30, alpha: 1)),
            ("Field Guide.pdf", 9, NSColor(calibratedRed: 0.22, green: 0.62, blue: 0.45, alpha: 1)),
        ].map { name, pages, color in
            let url = folder.appendingPathComponent(name)
            Samples.writePDF(to: url, title: (name as NSString).deletingPathExtension, pages: pages, color: color)
            return url
        }
        try await Render.editor(PDFImagesEditor(urls: pdfs, actions: .none), size: PDFImagesEditor.windowSize(for: pdfs.count), to: "editor-pdf-images")
    }

    // MARK: Settings

    /// General, with sample sizes in Storage rather than this Mac's.
    @MainActor
    @Test(.enabled(if: folder != nil))
    func generalSettings() async throws {
        let folder = try Render.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = try Samples.storage(in: folder)
        storage.refresh()
        // Sizes are measured in the background.
        for _ in 0..<50 where storage.total == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Render.settingsWindow(.general, pane: GeneralSettingsPane(storage: storage), to: "settings-storage")
    }

    @MainActor
    @Test(.enabled(if: folder != nil))
    func outputSettings() async throws {
        try await Render.settingsWindow(.output, pane: OutputSettingsPane(), to: "settings-output")
    }

    @MainActor
    @Test(.enabled(if: folder != nil))
    func aboutSettings() async throws {
        let support = Render.repository.appendingPathComponent("Support")
        let version = try #require(Render.releasedVersion)
        // This process is the test runner, so take OpenShelf's icon from the repo.
        let app = NSApplication.shared
        let previousIcon = app.applicationIconImage
        app.applicationIconImage = NSImage(contentsOf: support.appendingPathComponent("AppIcon.icns"))
        defer { app.applicationIconImage = previousIcon }
        try await Render.settingsWindow(.about, pane: AboutSettingsPane(version: "Version \(version)"), to: "settings-about")
    }
}

extension EditorActions {
    /// For an editor that is only drawn.
    @MainActor static let none = EditorActions(close: {}, finished: { _ in }, failed: { _ in }, focus: {})
}

/// Offscreen drawing and the website's framing.
@MainActor
private enum Render {
    static let scale: CGFloat = 2
    /// Room around a window for its shadow, in points, as in the site's
    /// existing editor pictures.
    static let shadowInsets = NSEdgeInsets(top: 26, left: 23, bottom: 36, right: 23)

    static var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The newest release in CHANGELOG.md ("## [1.11.0] - …"), which can be
    /// ahead of Support/Info.plist until the release build; else Info.plist's.
    static var releasedVersion: String? {
        let changelog = (try? String(contentsOf: repository.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)) ?? ""
        let heading = changelog.split(separator: "\n").first { $0.hasPrefix("## [") && !$0.hasPrefix("## [Unreleased]") }
        if let heading, let open = heading.firstIndex(of: "["), let close = heading.firstIndex(of: "]") {
            return String(heading[heading.index(after: open)..<close])
        }
        let info = NSDictionary(contentsOf: repository.appendingPathComponent("Support/Info.plist"))
        return info?["CFBundleShortVersionString"] as? String
    }

    static func output(_ name: String) throws -> URL {
        let folder = URL(fileURLWithPath: try #require(WebsiteAssetRenderTests.folder))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name).appendingPathExtension("png")
    }

    static func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-render-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Lets SwiftUI lay out, run `.task`s and finish loading for `seconds`:
    /// turns of the run loop, with the main actor let go in between.
    static func settle(_ seconds: TimeInterval) async throws {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            turnRunLoop(0.02)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Runs the main run loop for `seconds`, for SwiftUI's layout and updates.
    static func turnRunLoop(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// `content` drawn at `size` points in a dark, borderless window that is
    /// never put on screen.
    static func snapshot(_ content: some View, size: CGSize, settle seconds: TimeInterval = 0.3) async throws -> CGImage {
        let view = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        view.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try await settle(seconds)
        return try capture(view)
    }

    /// `view` drawn into a bitmap at 2×, in sRGB.
    static func capture(_ view: NSView) throws -> CGImage {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int((view.bounds.width * scale).rounded()),
            pixelsHigh: Int((view.bounds.height * scale).rounded()),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        return try #require(rep.converting(to: .sRGB, renderingIntent: .default)?.cgImage)
    }

    /// The middle `size` points of `image`.
    static func crop(_ image: CGImage, toCentered size: CGSize) throws -> CGImage {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let rect = CGRect(x: (image.width - width) / 2, y: (image.height - height) / 2, width: width, height: height)
        return try #require(image.cropping(to: rect))
    }

    /// An editor in its window's rounded glass, as `EditorWindowController`
    /// hosts it, with a window shadow around it.
    static func editor(_ editor: some View, size: CGSize, to name: String, settle seconds: TimeInterval = 0.5) async throws {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let window = editor
            .background {
                shape.fill(.regularMaterial)
                    .overlay { shape.strokeBorder(.white.opacity(0.25), lineWidth: 0.8) }
            }
            .clipShape(shape)
        let image = try await snapshot(window, size: size, settle: seconds)
        try write(shadowed(image), to: name)
    }

    /// The Settings window on `tab`, with its toolbar, showing `pane`.
    static func settingsWindow(_ selected: SettingsTab, pane: some View, to name: String) async throws {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for tab in SettingsTab.allCases {
            // Only the chosen tab's pane is drawn; the rest only need their toolbar item.
            let controller: NSViewController = tab == selected
                ? host(pane)
                : host(Color.clear.frame(width: SettingsTab.width, height: 10))
            controller.title = tab.title
            let item = NSTabViewItem(viewController: controller)
            item.identifier = tab.rawValue
            item.label = tab.title
            item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
            tabs.addTabViewItem(item)
        }
        tabs.selectedTabViewItemIndex = SettingsTab.allCases.firstIndex(of: selected) ?? 0

        let window = NSWindow(contentViewController: tabs)
        window.isReleasedWhenClosed = false
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.appearance = NSAppearance(named: .darkAqua)
        let height = NSHostingView(rootView: pane.fixedSize(horizontal: false, vertical: true)).fittingSize.height
        window.setContentSize(NSSize(width: SettingsTab.width, height: height.rounded(.up)))
        try await settle(0.6)
        let frameView = try #require(window.contentView?.superview)
        frameView.layoutSubtreeIfNeeded()
        let image = try capture(frameView)
        try write(shadowed(rounded(image, radius: windowCornerRadius)), to: name)
    }

    /// The corner radius of a window with a toolbar.
    static let windowCornerRadius: CGFloat = 16

    /// A pane for a tab; the window sets its size, as in Settings.
    static func host(_ pane: some View) -> NSViewController {
        let controller = NSHostingController(rootView: pane)
        controller.sizingOptions = []
        return controller
    }

    /// `image` with its corners cut round.
    static func rounded(_ image: CGImage, radius: CGFloat) throws -> CGImage {
        let context = try bitmapContext(width: image.width, height: image.height)
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius * scale, cornerHeight: radius * scale, transform: nil))
        context.clip()
        context.draw(image, in: rect)
        return try #require(context.makeImage())
    }

    /// A window picture on a transparent canvas with a soft window shadow,
    /// like a macOS window screenshot.
    static func shadowed(_ image: CGImage) throws -> CGImage {
        let insets = shadowInsets
        let left = Int(insets.left * scale), right = Int(insets.right * scale)
        let top = Int(insets.top * scale), bottom = Int(insets.bottom * scale)
        let context = try bitmapContext(width: image.width + left + right, height: image.height + top + bottom)
        let rect = CGRect(x: left, y: bottom, width: image.width, height: image.height)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 30 * scale, color: NSColor.black.withAlphaComponent(0.45).cgColor)
        context.draw(image, in: rect)
        context.restoreGState()
        // A second, tight shadow for the window's edge.
        context.setShadow(offset: .zero, blur: 1.5 * scale, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        context.draw(image, in: rect)
        return try #require(context.makeImage())
    }

    static func bitmapContext(width: Int, height: Int) throws -> CGContext {
        try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
    }

    static func write(_ image: CGImage, to name: String) throws {
        try writePNG(image, to: output(name))
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}

/// Neutral sample content: no real people, files or places.
@MainActor
private enum Samples {
    /// A square album cover: a dusk gradient with a low sun.
    static func cover(side: Int) -> CGImage {
        let context = try! Render.bitmapContext(width: side, height: side)
        let colors = [
            NSColor(calibratedRed: 0.16, green: 0.20, blue: 0.45, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.85, green: 0.45, blue: 0.45, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.50, alpha: 1).cgColor,
        ] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 0.6, 1])!
        let size = CGFloat(side)
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])
        context.setFillColor(NSColor(calibratedRed: 1, green: 0.95, blue: 0.82, alpha: 1).cgColor)
        context.fillEllipse(in: CGRect(x: size * 0.32, y: size * 0.12, width: size * 0.36, height: size * 0.36))
        context.setFillColor(NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.30, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size * 0.22))
        return context.makeImage()!
    }

    /// A Letter-size PDF: a title page in `color`, then pages of grey
    /// text lines and a chart block.
    static func writePDF(to url: URL, title: String, pages: Int, color: NSColor) {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: title] as CFDictionary)!
        for page in 0..<pages {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            if page == 0 {
                context.setFillColor(color.cgColor)
                context.fill(CGRect(x: 0, y: 432, width: 612, height: 360))
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 44, weight: .bold), .foregroundColor: NSColor.white]
                (title as NSString).draw(at: CGPoint(x: 54, y: 500), withAttributes: attributes)
                let subtitle: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.white.withAlphaComponent(0.85)]
                ("Sample document" as NSString).draw(at: CGPoint(x: 56, y: 465), withAttributes: subtitle)
                lines(in: context, from: 380, to: 120)
            } else {
                context.setFillColor(color.withAlphaComponent(0.85).cgColor)
                context.fill(CGRect(x: 54, y: 700, width: 260, height: 22))
                lines(in: context, from: 660, to: 420)
                for bar in 0..<6 {
                    let height = CGFloat(40 + (bar * 37 + page * 23) % 150)
                    context.setFillColor(color.withAlphaComponent(0.35 + 0.1 * CGFloat(bar % 3)).cgColor)
                    context.fill(CGRect(x: 72 + CGFloat(bar) * 78, y: 200, width: 52, height: height))
                }
                lines(in: context, from: 160, to: 70)
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
    }

    private static func lines(in context: CGContext, from top: CGFloat, to bottom: CGFloat) {
        context.setFillColor(NSColor(white: 0.78, alpha: 1).cgColor)
        var y = top
        var line = 0
        while y > bottom {
            let width: CGFloat = line % 5 == 4 ? 300 : 504 - CGFloat((line * 37) % 60)
            context.fill(CGRect(x: 54, y: y, width: width, height: 8))
            y -= 18
            line += 1
        }
    }

    /// Storage with a typical set of things in it, as files that take no
    /// room (sparse), in `root`.
    static func storage(in root: URL) throws -> StorageModel {
        let support = root.appendingPathComponent("Application Support/OpenShelf", isDirectory: true)
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let install = InstallLocations(tools: support.appendingPathComponent("Tools", isDirectory: true), applications: root.appendingPathComponent("Applications", isDirectory: true))
        let locations = StorageLocations(support: support, library: library, install: install)

        let ffmpeg = install.tools.appendingPathComponent("ffmpeg")
        let ffprobe = install.tools.appendingPathComponent("ffprobe")
        let pandoc = install.tools.appendingPathComponent("pandoc")
        try sparse(ffmpeg, megabytes: 79)
        try sparse(ffprobe, megabytes: 78)
        try sparse(pandoc, megabytes: 196)
        var installed = InstalledTools()
        installed[.ffmpeg] = .init(version: "8.0", paths: [ffmpeg.path, ffprobe.path], source: "mirror")
        installed[.pandoc] = .init(version: "3.8", paths: [pandoc.path], source: "github")
        try installed.save(to: install.record)

        try sparse(locations.models.appendingPathComponent("ggml-base.en.bin"), megabytes: 148)
        try sparse(locations.practice.appendingPathComponent("Practice.zip"), megabytes: 3.4)
        try sparse(locations.caches.appendingPathComponent("Cache.db"), megabytes: 12.6)
        try sparse(locations.shelves, megabytes: 0.02)
        try sparse(locations.preferences, megabytes: 0.01)

        return StorageModel(locations: locations, installer: ToolInstaller(locations: install))
    }

    private static func sparse(_ url: URL, megabytes: Double) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(megabytes * 1_000_000))
        try handle.close()
    }
}
