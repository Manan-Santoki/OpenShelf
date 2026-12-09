import Foundation
import Testing
@testable import OpenShelf

/// ASS and TTML subtitles, and SSA files, through ffmpeg, ported from
/// djnesmith/OpenShelf (7020449). The round trips need Homebrew's ffmpeg.
struct SubtitleFormatsTests {
    static let ffmpeg = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    static var hasFFmpeg: Bool { FileManager.default.isExecutableFile(atPath: ffmpeg.path) }

    let none = ExternalTools(ffmpeg: nil, cwebp: nil)
    let withFFmpeg = ExternalTools(ffmpeg: Self.ffmpeg, cwebp: nil)

    func url(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name)") }

    func workspace() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-subtitles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func wheelsWithAndWithoutFFmpeg() {
        #expect(FileKind(url: url("a.ass")) == .subtitle && FileKind(url: url("a.ssa")) == .subtitle)
        // Without ffmpeg, SRT and WebVTT are as before, and ASS has only ZIP.
        #expect(ConversionCatalog.formats(for: url("a.srt"), tools: none) == [.txt, .vtt, .zip])
        #expect(ConversionCatalog.formats(for: url("a.ass"), tools: none) == [.zip])
        #expect(MissingToolAdvice.blockingTool(for: [url("a.ass")], formats: [.zip], tools: none) == .ffmpeg)
        // With it, all on one page: never more than seven wedges.
        #expect(ConversionCatalog.formats(for: url("a.srt"), tools: withFFmpeg) == [.txt, .vtt, .ass, .ttml, .zip])
        #expect(ConversionCatalog.formats(for: url("a.vtt"), tools: withFFmpeg) == [.txt, .srt, .ass, .ttml, .zip])
        #expect(ConversionCatalog.formats(for: url("a.ass"), tools: withFFmpeg) == [.srt, .vtt, .txt, .ttml, .zip])
        #expect(ConversionCatalog.formats(for: url("a.ssa"), tools: withFFmpeg) == [.srt, .vtt, .txt, .ass, .ttml, .zip])
        // ffmpeg writes "SSA" in ASS's dialect, so SSA is read, never written.
        #expect(OutputFormat(rawValue: "ssa") == nil)
        for name in ["a.srt", "a.vtt", "a.ass", "a.ssa"] {
            #expect(WheelPaging.pageCount(forItemCount: ConversionCatalog.formats(for: url(name), tools: withFFmpeg).count) == 1)
        }
        // TTML is written, never read: ffmpeg has no TTML reader.
        #expect(FileKind(url: url("a.ttml")) != .subtitle)
        #expect(SubtitleConversion.ffmpegArguments(url("a.srt"), to: .ttml) == ["-i", "/tmp/a.srt", "-map", "0:s:0", "-c:s", "ttml", "-f", "ttml"])
    }

    @Test func settingsAndShortcutsKnowTheNewFormats() {
        #expect(HiddenWheelFormats.choices(for: .subtitle) == [.txt, .srt, .vtt, .ass, .ttml])
        var hidden = HiddenWheelFormats()
        hidden.setHidden(true, .ttml, for: .subtitle)
        #expect(hidden.filter([.txt, .vtt, .ass, .ttml, .zip], for: [url("a.srt")]) == [.txt, .vtt, .ass, .zip])
        #expect(IntentFormat.ass.outputFormat == .ass && IntentFormat.ttml.outputFormat == .ttml)
        #expect(IntentRouting.convertStep(pathExtension: "srt", to: .ass, available: [.txt, .vtt, .ass, .ttml, .zip]) == .convert)
        #expect(IntentRouting.convertStep(pathExtension: "srt", to: .ass, available: [.txt, .vtt, .zip]) == .unsupported)
    }

    @Test func withoutFFmpegASSSaysSo() async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let srt = folder.appendingPathComponent("Film.srt")
        try "1\n00:00:01,000 --> 00:00:02,000\nHi\n".write(to: srt, atomically: true, encoding: .utf8)
        await #expect(throws: (any Error).self) {
            _ = try await Converter.convert(srt, to: .ass, tools: none) { _ in }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Film.srt"])
    }

    /// SRT → ASS → SRT keeps every cue and its timing; ASS and SSA also
    /// become WebVTT and text, and SRT becomes valid TTML.
    @Test(.enabled(if: hasFFmpeg)) func roundTripsThroughFFmpeg() async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let srt = folder.appendingPathComponent("Film.srt")
        let original = "1\n00:00:01,000 --> 00:00:02,500\nHello there\n\n2\n00:00:03,000 --> 00:00:04,000\nGoodbye\n"
        try original.write(to: srt, atomically: true, encoding: .utf8)

        let ass = try await Converter.convert(srt, to: .ass, tools: withFFmpeg) { _ in }
        let assText = try String(contentsOf: ass[0], encoding: .utf8)
        #expect(ass.map(\.lastPathComponent) == ["Film.ass"])
        #expect(assText.contains("[Script Info]") && assText.contains("[Events]") && assText.contains("Hello there"))
        #expect(FileKind(url: ass[0]) == .subtitle)

        let ttml = try await Converter.convert(srt, to: .ttml, tools: withFFmpeg) { _ in }
        #expect(ttml.map(\.lastPathComponent) == ["Film.ttml"])
        let document = try XMLDocument(contentsOf: ttml[0])
        #expect(document.rootElement()?.name == "tt")
        #expect(try String(contentsOf: ttml[0], encoding: .utf8).contains("Goodbye"))

        // Back to SRT, beside the first (so it gets a number).
        let back = try await Converter.convert(ass[0], to: .srt, tools: withFFmpeg) { _ in }
        #expect(back.map(\.lastPathComponent) == ["Film 2.srt"])
        let cues = SubtitleConversion.parse(try String(contentsOf: back[0], encoding: .utf8))
        #expect(cues == SubtitleConversion.parse(original))

        // An SSA file (the older dialect, "[V4 Styles]") reads too.
        let ssa = folder.appendingPathComponent("Old.ssa")
        try """
            [Script Info]
            ScriptType: v4.00

            [V4 Styles]
            Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding
            Style: Default,Arial,20,16777215,65535,65535,0,0,0,1,2,0,2,10,10,10,0,0

            [Events]
            Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
            Dialogue: Marked=0,0:00:01.00,0:00:02.50,Default,,0,0,0,,Hello there

            """.write(to: ssa, atomically: true, encoding: .utf8)
        let fromSSA = try await Converter.convert(ssa, to: .ass, tools: withFFmpeg) { _ in }
        #expect(try String(contentsOf: fromSSA[0], encoding: .utf8).contains("Hello there"))
        let vtt = try await Converter.convert(ssa, to: .vtt, tools: withFFmpeg) { _ in }
        #expect(try String(contentsOf: vtt[0], encoding: .utf8).hasPrefix("WEBVTT"))
        let text = try await Converter.convert(ass[0], to: .txt, tools: withFFmpeg) { _ in }
        #expect(try String(contentsOf: text[0], encoding: .utf8) == "Hello there\nGoodbye\n")
        // No temporary or partial files are left beside them.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).allSatisfy { !$0.hasPrefix(".") })
    }
}
