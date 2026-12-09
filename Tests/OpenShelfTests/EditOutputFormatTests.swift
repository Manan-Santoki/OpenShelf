@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import OpenShelf

/// What the media edits save, by format: the container and codecs of each
/// edit's output, checked with ffprobe, so changes to how edits pick their
/// format show up here.
struct EditOutputFormatTests {
    static let ffmpeg = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    static let ffprobe = URL(fileURLWithPath: "/opt/homebrew/bin/ffprobe")
    static var hasFFmpeg: Bool {
        FileManager.default.isExecutableFile(atPath: ffmpeg.path) && FileManager.default.isExecutableFile(atPath: ffprobe.path)
    }

    let tools = ExternalTools(ffmpeg: Self.ffmpeg, cwebp: nil, ffprobe: Self.ffprobe)

    /// A fresh folder with one short file per recipe, named by the key.
    static func make(_ recipes: [String: [String]]) throws -> [String: URL] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-formats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var files: [String: URL] = [:]
        for (name, arguments) in recipes {
            let url = folder.appendingPathComponent(name)
            let process = Process()
            process.executableURL = ffmpeg
            process.arguments = ["-y", "-loglevel", "error"] + arguments + [url.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw MediaToolError.failed("Couldn't make \(name)") }
            files[name] = url
        }
        return files
    }

    static let picture = ["-f", "lavfi", "-i", "testsrc=duration=2:size=320x240:rate=25"]
    static let tone = ["-f", "lavfi", "-i", "sine=frequency=440:duration=2:sample_rate=44100"]
    static let h264 = ["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p"]

    func probe(_ url: URL) async throws -> ProbedMedia {
        try await ProbedMedia.load(url, ffprobe: Self.ffprobe)
    }

    var firstSecond: CMTimeRange {
        CMTimeRange(start: .zero, duration: MediaTime.cmTime(1))
    }

    @Test(.enabled(if: hasFFmpeg)) func audioEditsKeepAppleFormats() async throws {
        let files = try Self.make([
            "aac.m4a": Self.tone + ["-ac", "2", "-c:a", "aac"],
            "tone.wav": Self.tone + ["-c:a", "pcm_s16le"],
            "tone.aiff": Self.tone + ["-c:a", "pcm_s16be"],
        ])
        let expected = ["aac.m4a": "aac", "tone.wav": "pcm_s16le", "tone.aiff": "pcm_s16be"]
        for (name, codec) in expected.sorted(by: { $0.key < $1.key }) {
            let source = try #require(files[name])
            let trimmed = try await MediaTools.trim(source, range: firstSecond, tools: tools) { _ in }
            #expect(trimmed.pathExtension == source.pathExtension, "\(name) → \(trimmed.lastPathComponent)")
            #expect(try await probe(trimmed).audio.first?.codec == codec, "\(name)")
        }
        let m4a = try #require(files["aac.m4a"])
        let faster = try await MediaTools.changeSpeed(m4a, rate: 2, keepsPitch: true, tools: tools) { _ in }
        #expect(faster.pathExtension == "m4a")
        #expect(try await probe(faster).audio.first?.codec == "aac")
    }

    @Test(.enabled(if: hasFFmpeg)) func videoEditsKeepH264AndAACInTheirContainer() async throws {
        let files = try Self.make([
            "clip.mp4": Self.picture + Self.tone + Self.h264 + ["-c:a", "aac"],
            "clip.mov": Self.picture + Self.tone + Self.h264 + ["-c:a", "aac"],
        ])
        for name in ["clip.mp4", "clip.mov"] {
            let source = try #require(files[name])
            let outputs: [URL] = [
                try await MediaTools.trim(source, range: firstSecond, tools: tools) { _ in },
                try await MediaTools.crop(source, to: CGRect(x: 0, y: 0, width: 160, height: 120), tools: tools) { _ in },
                try await MediaTools.rotate(source, by: .right, tools: tools) { _ in },
                try await MediaTools.rotate(source, by: .flipHorizontal, tools: tools) { _ in },
                try await MediaTools.changeSpeed(source, rate: 2, keepsPitch: true, tools: tools) { _ in },
            ]
            for output in outputs {
                #expect(output.pathExtension == source.pathExtension, "\(output.lastPathComponent)")
                let probed = try await probe(output)
                #expect(probed.video?.codec == "h264", "\(output.lastPathComponent)")
                #expect(probed.audio.first?.codec == "aac", "\(output.lastPathComponent)")
            }
            let muted = try await MediaTools.mute(source, tools: tools) { _ in }
            #expect(muted.pathExtension == source.pathExtension)
            #expect(try await probe(muted).audio.isEmpty)
        }
    }

    /// An MP3 trimmed or sped up stays an MP3 with ffmpeg (see `KeepFormat`);
    /// without it, it comes back as AAC in M4A.
    @Test(.enabled(if: hasFFmpeg)) func mp3EditsKeepMP3WithFFmpeg() async throws {
        let files = try Self.make(["tone.mp3": Self.tone + ["-c:a", "libmp3lame", "-b:a", "192k"]])
        let mp3 = try #require(files["tone.mp3"])
        let outputs: [URL] = [
            try await MediaTools.trim(mp3, range: firstSecond, tools: tools) { _ in },
            try await MediaTools.changeSpeed(mp3, rate: 2, keepsPitch: true, tools: tools) { _ in },
        ]
        for output in outputs {
            #expect(output.pathExtension == "mp3", "\(output.lastPathComponent)")
            #expect(try await probe(output).audio.first?.codec == "mp3", "\(output.lastPathComponent)")
        }
        let withoutFFmpeg = try await MediaTools.changeSpeed(mp3, rate: 2, keepsPitch: true, tools: ExternalTools()) { _ in }
        #expect(withoutFFmpeg.pathExtension == "m4a")
        #expect(try await probe(withoutFFmpeg).audio.first?.codec == "aac")
    }

    /// A crop re-encodes HEVC as HEVC (see `KeepFormat.presets`); it used to become H.264.
    @Test(.enabled(if: hasFFmpeg)) func croppedHEVCStaysHEVC() async throws {
        let files = try Self.make([
            "hevc.mp4": Self.picture + ["-c:v", "libx265", "-preset", "ultrafast", "-tag:v", "hvc1", "-pix_fmt", "yuv420p", "-x265-params", "log-level=error"],
        ])
        let hevc = try #require(files["hevc.mp4"])
        let cropped = try await MediaTools.crop(hevc, to: CGRect(x: 0, y: 0, width: 160, height: 120), tools: tools) { _ in }
        #expect(cropped.pathExtension == "mp4")
        #expect(try await probe(cropped).video?.codec == "hevc")
    }
}
