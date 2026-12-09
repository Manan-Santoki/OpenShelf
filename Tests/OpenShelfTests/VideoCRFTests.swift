import AVFoundation
import Foundation
import Testing
@testable import OpenShelf

/// Constant quality (CRF) for video: how it's stored, the ffmpeg arguments it
/// gives, and that MP4 and MOV go through ffmpeg for it.
struct VideoCRFTests {
    private let all: Set<String> = ["libx264", "libx265", "hevc_videotoolbox", "libvpx-vp9", "libopus", "libmp3lame", "wmav2"]
    private let stereo = SourceAudio(channels: 2, bitRate: nil)

    private func arguments(_ format: OutputFormat, encoders: Set<String>? = nil, isHDR: Bool = false, crf: Int = 22, codec: OutputSettings.Video.Codec = .automatic) -> [String] {
        var settings = OutputSettings.automatic
        settings.video.quality = .crf
        settings.video.crf = crf
        settings.video.codec = codec
        return FFmpegArguments.arguments(for: format, encoders: encoders ?? all, audio: stereo, settings: settings, isHDR: isHDR)
    }

    // MARK: Storing

    @Test func roundTripsThroughJSON() {
        var settings = OutputSettings.automatic
        settings.video = .init(codec: .hevc, quality: .crf, maxSize: .p1080, crf: 22)
        #expect(OutputSettings.decode(settings.stored) == settings)
        #expect(settings.stored.contains(#""crf":22"#))
        #expect(settings.stored.contains(#""quality":"crf""#))
    }

    /// Exactly what 1.10 stored, before there was a CRF: every setting comes
    /// back as it was, with the CRF at its default for when it's chosen.
    @Test func settingsFromBeforeCRFDecodeUnchanged() {
        let old = #"{"video":{"codec":"hevc","quality":"custom","customMbps":2.5,"maxSize":"4k"},"audio":{"kbps":256},"image":{"quality":0.7,"keepsMetadata":false},"gif":{"width":"original","frameRate":24}}"#
        let decoded = OutputSettings.decode(old)
        #expect(decoded.video == .init(codec: .hevc, quality: .custom, customMbps: 2.5, maxSize: .uhd4K))
        #expect(decoded.video.crf == 23)
        #expect(decoded.audio.kbps == 256)
        #expect(decoded.gif == .init(width: .original, frameRate: 24))
        for quality in ["automatic", "best", "balanced", "smaller", "custom"] {
            #expect(OutputSettings.decode(#"{"video":{"quality":"\#(quality)"}}"#).video.quality.rawValue == quality)
        }
        #expect(OutputSettings.decode(#"{"video":{"maxSize":"p720"}}"#).video.quality == .automatic)
    }

    @Test func oddCRFsStayInRange() {
        #expect(OutputSettings.decode(#"{"video":{"quality":"crf","crf":4}}"#).video.crf == 15)
        #expect(OutputSettings.decode(#"{"video":{"quality":"crf","crf":51}}"#).video.crf == 35)
        #expect(OutputSettings.decode(#"{"video":{"quality":"crf","crf":"x"}}"#).video.crf == 23)
        #expect(OutputSettings.Video.clampedCRF(22) == 22)
    }

    @Test func crfReencodesAndTheOptionsWindowKeepsIt() {
        var settings = OutputSettings.automatic
        settings.video.quality = .crf
        #expect(settings.reencodesVideo)
        var chosen = settings
        chosen.video.crf = 28
        let saved = OutputSettings.automatic.applying(OutputOptions(format: .mp4, kinds: [.video]), from: chosen)
        #expect(saved.video.quality == .crf && saved.video.crf == 28)
        // Audio-only outputs leave the video settings alone.
        #expect(OutputSettings.automatic.applying(OutputOptions(format: .mp3, kinds: [.audio]), from: chosen).video.crf == 23)
    }

    // MARK: ffmpeg

    @Test func hevcGetsTheCRFAsItIsWithX265() {
        let hevc = arguments(.mp4, codec: .hevc)
        #expect(hevc.contains(seq: ["-c:v", "libx265", "-preset", "medium", "-crf", "22", "-pix_fmt", "yuv420p", "-tag:v", "hvc1"]))
        #expect(arguments(.mov, codec: .hevc).contains(seq: ["-tag:v", "hvc1"]))
        // MKV has no QuickTime tag.
        let mkv = arguments(.mkv, codec: .hevc)
        #expect(mkv.contains(seq: ["libx265", "-preset", "medium", "-crf", "22"]) && !mkv.contains("-tag:v"))
        #expect(!hevc.contains("-b:v"))
    }

    @Test func h264GetsTheCRFAsItIs() {
        for codec in [OutputSettings.Video.Codec.automatic, .h264] {
            let h264 = arguments(.mp4, crf: 18, codec: codec)
            #expect(h264.contains(seq: ["-c:v", "libx264", "-preset", "medium", "-crf", "18", "-pix_fmt", "yuv420p"]), "\(codec)")
        }
        #expect(arguments(.mkv, crf: 30).contains(seq: ["-c:v", "libx264", "-preset", "medium", "-crf", "30"]))
    }

    @Test func hdrStaysTenBitHEVC() {
        let hdr = arguments(.mp4, isHDR: true, codec: .h264)
        #expect(hdr.contains(seq: ["-c:v", "libx265", "-preset", "medium", "-crf", "22", "-pix_fmt", "yuv420p10le"]))
        let toolbox = arguments(.mov, encoders: ["hevc_videotoolbox"], isHDR: true)
        #expect(toolbox.contains(seq: ["-pix_fmt", "p010le", "-profile:v", "main10"]))
    }

    /// VideoToolbox has no CRF: the nearest quality, in line with the presets.
    @Test func videoToolboxGetsTheNearestQuality() {
        let toolbox = arguments(.mov, encoders: ["hevc_videotoolbox", "libx264"], crf: 25, codec: .hevc)
        #expect(toolbox.contains(seq: ["-c:v", "hevc_videotoolbox", "-q:v", "65"]))
        #expect(FFmpegArguments.toolboxQuality(crf: 23) == 71)
        #expect(FFmpegArguments.toolboxQuality(crf: 33) == 41)
        #expect(FFmpegArguments.toolboxQuality(crf: 15) == 95)
        #expect(FFmpegArguments.toolboxQuality(crf: 35) == 35)
        // When VideoToolbox fails, the retry without it is x264 at the same CRF.
        let others = arguments(.mov, encoders: ["libx264"], crf: 25, codec: .hevc)
        #expect(others.contains(seq: ["-c:v", "libx264", "-preset", "medium", "-crf", "25"]))
    }

    @Test func otherContainersKeepAutomaticQuality() {
        var automatic = OutputSettings.automatic
        automatic.video.maxSize = .p720
        for format in [OutputFormat.webm, .avi, .wmv] {
            var crf = automatic
            crf.video.quality = .crf
            crf.video.crf = 18
            let withCRF = FFmpegArguments.arguments(for: format, encoders: all, audio: stereo, settings: crf)
            let withAutomatic = FFmpegArguments.arguments(for: format, encoders: all, audio: stereo, settings: automatic)
            #expect(withCRF == withAutomatic, "\(format)")
        }
    }

    // MARK: Who encodes

    @Test func mp4AndMOVGoThroughFFmpegForCRF() {
        var crf = OutputSettings.automatic
        crf.video.quality = .crf
        let none = ExternalTools()
        for format in [OutputFormat.mp4, .mov] {
            #expect(MediaConversion.usesFFmpeg(to: format, isNative: true, settings: crf, tools: none), "\(format)")
            #expect(!MediaConversion.usesFFmpeg(to: format, isNative: true, settings: .automatic, tools: none), "\(format)")
            var balanced = OutputSettings.automatic
            balanced.video.quality = .balanced
            #expect(!MediaConversion.usesFFmpeg(to: format, isNative: true, settings: balanced, tools: none), "\(format)")
        }
        // Sound and GIFs don't use the video quality.
        #expect(!MediaConversion.usesFFmpeg(to: .m4a, isNative: true, settings: crf, tools: none))
        #expect(!MediaConversion.usesFFmpeg(to: .gif, isNative: true, settings: crf, tools: none))
    }

    @Test func outputPaneGrowsForTheCRFRow() {
        let automatic = SettingsTab.outputSignature(quality: .automatic, hasFFmpeg: true)
        let crf = SettingsTab.outputSignature(quality: .crf, hasFFmpeg: true)
        #expect(automatic != crf)
        #expect(crf == SettingsTab.outputSignature(quality: .custom, hasFFmpeg: true))
        #expect(SettingsTab.outputSignature(quality: .crf, hasFFmpeg: false) != crf)
        #expect(SettingsTab.outputSignature(quality: .best, hasFFmpeg: false) == automatic)
    }

    @MainActor
    @Test func optionsWindowSaysTheSizeVaries() {
        var settings = OutputSettings.automatic
        settings.video.quality = .crf
        let clip = [URL(fileURLWithPath: "/tmp/Clip.mov")]
        let mp4 = ConvertOptionsModel(urls: clip, format: .mp4, options: OutputOptions(format: .mp4, kinds: [.video]), settings: settings, hasFFmpeg: true)
        #expect(mp4.estimateText == "Size varies with constant quality")
        #expect(!mp4.needsFFmpeg)
        let missing = ConvertOptionsModel(urls: clip, format: .mp4, options: OutputOptions(format: .mp4, kinds: [.video]), settings: settings, hasFFmpeg: false)
        #expect(missing.estimateText == OutputHelp.crfNeedsFFmpeg)
        #expect(missing.needsFFmpeg)
        let webm = ConvertOptionsModel(urls: clip, format: .webm, options: OutputOptions(format: .webm, kinds: [.video]), settings: settings, hasFFmpeg: true)
        #expect(webm.estimateText == "Automatic quality: CRF is for MP4, MOV and MKV")
        // Bitrates still get an estimate once the videos are read.
        let automatic = ConvertOptionsModel(urls: clip, format: .mp4, options: OutputOptions(format: .mp4, kinds: [.video]), settings: .automatic, hasFFmpeg: false)
        #expect(automatic.estimateText == "Estimating…")
    }

    /// The tooltip's claims, against the code.
    @Test func helpClaimsHold() {
        #expect(OutputHelp.crf.contains("18–28 is usual"))
        #expect(OutputSettings.Video.crfRange.contains(18) && OutputSettings.Video.crfRange.contains(28))
        // "HEVC looks about the same as H.264 at 5 more": the presets' own offset.
        #expect(OutputHelp.crf.contains("at 5 more"))
        var balanced = OutputSettings.Video()
        balanced.quality = .balanced
        let x265 = FFmpegArguments.hevc(for: .mkv, balanced, encoders: ["libx265"], isHDR: false) ?? []
        #expect(x265.contains(seq: ["-crf", "\(FFmpegArguments.x264CRF(.balanced) + 5)"]))
        #expect(OutputHelp.crf.contains("WebM, AVI and WMV keep their Automatic quality"))
        #expect(OutputHelp.crf.contains("MP4 and MOV aren’t made by macOS"))
        #expect(OutputSettings.Video(quality: .crf).needsFFmpeg(for: .mp4))
    }
}

/// CRF through MediaConversion with a stand-in ffmpeg, which records what it's
/// asked and writes an empty file.
struct VideoCRFConversionTests {
    private func fakeFFmpeg(in folder: ToolFolder, log: URL) throws -> URL {
        let script = """
        #!/bin/sh
        echo "$@" >> '\(log.path)'
        case "$*" in
          *-encoders*) printf ' V....D libx264              H.264\\n V....D libx265              H.265\\n'; exit 0;;
        esac
        for last; do :; done
        : > "$last"
        """
        let url = try folder.file("bin/ffmpeg", contents: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @Test func nativeMOVToHEVCAtCRF22GoesThroughFFmpeg() async throws {
        let folder = try ToolFolder("crf")
        defer { folder.remove() }
        let log = folder.root.appendingPathComponent("args.txt")
        let ffmpeg = try fakeFFmpeg(in: folder, log: log)
        let clip = try await OutputSettingsEndToEndTests().makeClip(in: folder.root)

        var settings = OutputSettings.automatic
        settings.video = .init(codec: .hevc, quality: .crf, crf: 22)
        let output = try await MediaConversion.convert(clip, to: .mp4, tools: ExternalTools(ffmpeg: ffmpeg, cwebp: nil), settings: settings) { _ in }
        #expect(output.lastPathComponent == "Clip.mp4")
        let calls = try String(contentsOf: log, encoding: .utf8).split(separator: "\n")
        let encode = try #require(calls.last { $0.contains(clip.path) })
        #expect(encode.contains("-c:v libx265 -preset medium -crf 22 -pix_fmt yuv420p -tag:v hvc1"))
        #expect(!encode.contains("-c copy"))
    }

    @Test func withoutFFmpegCRFAsksForIt() async throws {
        let folder = try ToolFolder("crf-missing")
        defer { folder.remove() }
        let clip = try await OutputSettingsEndToEndTests().makeClip(in: folder.root)
        var settings = OutputSettings.automatic
        settings.video.quality = .crf
        let error = await #expect(throws: ConversionError.self) {
            try await MediaConversion.convert(clip, to: .mov, tools: ExternalTools(), settings: settings) { _ in }
        }
        #expect(error?.localizedDescription == "Constant quality (CRF) needs ffmpeg: install it in Extra Formats.")
        // Nothing half-written is left beside the clip.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.root.path)
        #expect(names == ["Clip.mov"])
    }
}

private extension Array where Element == String {
    func contains(seq: [String]) -> Bool {
        guard seq.count <= count else { return false }
        return (0...(count - seq.count)).contains { Array(self[$0..<$0 + seq.count]) == seq }
    }
}
