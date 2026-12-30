import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
@testable import OpenShelf

/// Choosing the part of a video before it becomes a GIF.
struct GIFTrimTests {
    private func urls(_ names: String...) -> [URL] {
        names.map { URL(fileURLWithPath: "/tmp/\($0)") }
    }

    // MARK: When the window opens

    @Test func onlyOneVideoGoingToGIFOpensTheWindow() {
        func opens(_ urls: [URL], _ format: OutputFormat = .gif, option: Bool = false, asksFirst: Bool = true) -> Bool {
            GIFTrimView.opens(for: urls, to: format, option: option, asksFirst: asksFirst)
        }
        #expect(opens(urls("a.mov")))
        #expect(opens(urls("a.mkv")))
        #expect(!opens(urls("a.mov", "b.mp4")))
        #expect(!opens(urls("a.mov"), .mp4))
        #expect(!opens(urls("a.png")))
        // Turned off in Settings, ⌥ still asks for it.
        #expect(!opens(urls("a.mov"), asksFirst: false))
        #expect(opens(urls("a.mov"), option: true, asksFirst: false))
        #expect(!opens(urls("a.mov", "b.mp4"), option: true))
    }

    @MainActor
    private static func preferences() throws -> (preferences: Preferences, defaults: UserDefaults, name: String) {
        let name = "openshelf-gif-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        return (Preferences(defaults: defaults), defaults, name)
    }

    @MainActor
    @Test func theWindowIsOnUntilTurnedOff() throws {
        let (preferences, defaults, name) = try Self.preferences()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(preferences.trimsVideoBeforeGIF)
        preferences.trimsVideoBeforeGIF = false
        #expect(!Preferences(defaults: defaults).trimsVideoBeforeGIF)
    }

    // MARK: What it converts

    @MainActor
    @Test func startsWithTheSavedSettingsAndKeepsThemUnlessAsked() throws {
        let (preferences, defaults, name) = try Self.preferences()
        defer { defaults.removePersistentDomain(forName: name) }
        preferences.output.gif.width = .w480
        preferences.output.audio.kbps = 128
        let model = GIFTrimModel(url: urls("a.mov")[0], preferences: preferences)
        #expect(model.gif.width == .w480 && model.gif.frameRate == 12)
        // Nothing read yet: Return converts the whole video.
        #expect(model.clip == nil)

        model.gif.frameRate = 24
        let once = model.settings()
        #expect(once.gif.frameRate == 24 && once.gif.width == .w480 && once.audio.kbps == 128)
        #expect(preferences.output.gif.frameRate == 12)

        model.usesAsDefault = true
        _ = model.settings()
        #expect(preferences.output.gif.frameRate == 24 && preferences.output.audio.kbps == 128)

        model.reset()
        #expect(model.gif == OutputSettings.GIF())
    }

    @Test func ffmpegReadsOnlyTheChosenPart() {
        let video = URL(fileURLWithPath: "/tmp/a.mov")
        let filter = FFmpegArguments.gifFilter(OutputSettings.GIF())
        #expect(FFmpegArguments.gif(OutputSettings.GIF(), of: video, clip: 2...5.5) == [
            "-t", "5.500", "-i", "/tmp/a.mov", "-vf", "trim=start=2.000,setpts=PTS-STARTPTS,\(filter)", "-loop", "0",
        ])
        // Far in, it jumps to just before the start.
        #expect(FFmpegArguments.gif(OutputSettings.GIF(), of: video, clip: 100...103).prefix(6) == ["-ss", "70.000", "-t", "33.000", "-i", "/tmp/a.mov"])
    }

    // MARK: Real videos

    /// Two seconds each of red, green and blue.
    private static let ffmpeg = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    static var hasFFmpeg: Bool { FileManager.default.isExecutableFile(atPath: ffmpeg.path) }

    private static func colours(in folder: URL, lead: Double = 0) async throws -> URL {
        let video = folder.appendingPathComponent("Colours.mp4")
        let parts = (lead > 0 ? [("black", lead)] : []) + [("red", 2), ("lime", 2), ("blue", 2)]
        var arguments = ["-v", "error"]
        for (colour, seconds) in parts { arguments += ["-f", "lavfi", "-i", "color=c=\(colour):s=320x180:r=30:d=\(seconds)"] }
        arguments += ["-filter_complex", "concat=n=\(parts.count)", "-c:v", "libx264", "-pix_fmt", "yuv420p", video.path]
        try await ProcessRunner.run(ffmpeg, arguments)
        return video
    }

    /// Each frame's strongest channel, and the GIF's length in seconds.
    private static func read(_ gif: URL) throws -> (frames: String, seconds: Double, width: Int) {
        let source = try #require(CGImageSourceCreateWithURL(gif as CFURL, nil))
        var frames = "", seconds = 0.0, width = 0
        for index in 0..<CGImageSourceGetCount(source) {
            let image = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            width = image.width
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let strongest = max(pixel[0], pixel[1], pixel[2])
            frames += strongest < 60 ? "k" : pixel[0] == strongest ? "r" : pixel[1] == strongest ? "g" : "b"
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            seconds += (properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0
        }
        return (frames, seconds, width)
    }

    /// With ffmpeg and without, the GIF starts and ends where asked.
    @Test(.enabled(if: hasFFmpeg), arguments: [true, false])
    func makesAGIFOfTheChosenPart(usesFFmpeg: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gif-trim-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await Self.colours(in: folder)
        let tools = usesFFmpeg ? ExternalTools(ffmpeg: Self.ffmpeg) : ExternalTools()
        var settings = OutputSettings.automatic
        settings.gif.frameRate = 10
        settings.gif.width = .w480

        let part = try await Converter.convert(video, to: .gif, tools: tools, settings: settings, clip: 1.5...4.5) { _ in }
        #expect(part[0].lastPathComponent == "Colours.gif")
        let gif = try Self.read(part[0])
        // Half a second of red, two of green, half of blue. A still picture
        // may be one long frame, so only the order and the length are fixed.
        #expect(gif.frames.first == "r" && gif.frames.contains("g") && gif.frames.last == "b", "\(gif.frames)")
        #expect(abs(gif.seconds - 3) < 0.15, "\(gif.seconds)")
        #expect(gif.width == 320)

        let whole = try await Converter.convert(video, to: .gif, tools: tools, settings: settings) { _ in }
        #expect(abs(try Self.read(whole[0]).seconds - 6) < 0.15)
        // No partial files are left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["Colours 2.gif", "Colours.gif", "Colours.mp4"])
    }

    /// Past the seek margin ffmpeg jumps ahead first; it must still land right.
    @Test(.enabled(if: hasFFmpeg))
    func aPartFarIntoTheVideo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gif-far-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let video = try await Self.colours(in: folder, lead: 50)
        let output = try await Converter.convert(video, to: .gif, tools: ExternalTools(ffmpeg: Self.ffmpeg), clip: 52...54) { _ in }
        let gif = try Self.read(output[0])
        #expect(Set(gif.frames) == ["g"], "\(gif.frames)")
        #expect(abs(gif.seconds - 2) < 0.15, "\(gif.seconds)")
    }

    // MARK: The keyboard

    /// Return converts as soon as the window opens: the whole video.
    @MainActor
    @Test(.enabled(if: hasFFmpeg))
    func returnConvertsAtOnce() async throws {
        #expect(try await conversions { window in Self.pressReturn(in: window) } == [nil])
    }

    /// In a time field it converts too, once, with the time just typed.
    @MainActor
    @Test(.enabled(if: hasFFmpeg))
    func returnInATimeFieldConvertsWithTheTypedTime() async throws {
        let converted = try await conversions { window in
            try Self.type("0:02.0", inField: 0, of: window)
            Self.pressReturn(in: window)
        }
        #expect(converted == [2...6])
    }

    /// Clicking Convert doesn't take focus from the field being typed in.
    @MainActor
    @Test(.enabled(if: hasFFmpeg))
    func aTypedTimeCountsWithoutLeavingTheField() async throws {
        let folder = try await Self.folderWithVideo()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        let model = GIFTrimModel(url: folder.video)
        let window = try await Self.window(for: model) { _, _ in }
        try Self.type("4", inField: 1, of: window)
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.clip == 0...4)
    }

    private static func folderWithVideo() async throws -> (folder: URL, video: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gif-window-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (folder, try await colours(in: folder))
    }

    /// The parts the window asks to convert while `act` uses it.
    @MainActor
    private func conversions(_ act: (NSWindow) throws -> Void) async throws -> [ClosedRange<Double>?] {
        let folder = try await Self.folderWithVideo()
        defer { try? FileManager.default.removeItem(at: folder.folder) }
        var converted: [ClosedRange<Double>?] = []
        let window = try await Self.window(for: GIFTrimModel(url: folder.video)) { converted.append($1) }
        try act(window)
        try await Task.sleep(for: .milliseconds(300))
        return converted
    }

    /// The GIF window's contents, loaded, in a window that's never shown.
    @MainActor
    private static func window(for model: GIFTrimModel, onConvert: @escaping (OutputSettings, ClosedRange<Double>?) -> Void) async throws -> NSWindow {
        await model.trim.load()
        let size = GIFTrimView.windowSize
        let content = GIFTrimView(model: model, actions: .none, onConvert: onConvert).frame(width: size.width, height: size.height)
        let window = KeyWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        return window
    }

    @MainActor
    private static func type(_ text: String, inField index: Int, of window: NSWindow) throws {
        func fields(in view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField, field.isEditable { return [field] }
            return view.subviews.flatMap(fields)
        }
        let times = fields(in: try #require(window.contentView))
        try #require(times.count == 2)
        window.makeFirstResponder(times[index])
        let editor = try #require(window.firstResponder as? NSTextView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        editor.selectAll(nil)
        editor.insertText(text, replacementRange: editor.selectedRange())
    }

    @MainActor
    private static func pressReturn(in window: NSWindow) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        )
        event.map(window.sendEvent)
    }
}

/// A window that takes typing without being on screen.
private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
}
