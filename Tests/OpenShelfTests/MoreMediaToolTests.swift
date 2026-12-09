@preconcurrency import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import OpenShelf

/// Still frame and other media tools ported from djnesmith/OpenShelf, run on
/// small clips made with ffmpeg and checked with ffprobe.
struct MoreMediaToolTests {
    static let ffmpeg = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    static let ffprobe = URL(fileURLWithPath: "/opt/homebrew/bin/ffprobe")
    static var hasFFmpeg: Bool {
        FileManager.default.isExecutableFile(atPath: ffmpeg.path) && FileManager.default.isExecutableFile(atPath: ffprobe.path)
    }

    let tools = ExternalTools(ffmpeg: Self.ffmpeg, cwebp: nil, ffprobe: Self.ffprobe)

    /// A fresh folder holding a 3-second 320×240 MP4 with sound ("clip.mp4",
    /// tagged with a title and a location) and a stereo M4A ("tone.m4a").
    func workspace() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-more-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.run(Self.ffmpeg, [
            "-f", "lavfi", "-i", "testsrc=duration=3:size=320x240:rate=25",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=3:sample_rate=48000",
            "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac", "-ac", "2",
            "-metadata", "title=Secret title", "-metadata", "location=+48.8584+002.2945/",
            folder.appendingPathComponent("clip.mp4").path,
        ])
        try Self.run(Self.ffmpeg, [
            "-f", "lavfi", "-i", "sine=frequency=440:duration=3", "-f", "lavfi", "-i", "sine=frequency=660:duration=3",
            "-filter_complex", "[0:a][1:a]join=inputs=2:channel_layout=stereo[a]", "-map", "[a]",
            "-c:a", "aac", "-metadata", "artist=Someone", folder.appendingPathComponent("tone.m4a").path,
        ])
        return folder
    }

    static func run(_ tool: URL, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = tool
        process.arguments = ["-y", "-loglevel", "error"] + arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw MediaToolError.failed("Couldn't make \(arguments.last ?? "")") }
    }

    func probe(_ url: URL) async throws -> ProbedMedia {
        try await ProbedMedia.load(url, ffprobe: Self.ffprobe)
    }

    // MARK: Still frame

    @Test func stillFrameNamesTheTime() {
        #expect(MediaTools.stillFrameSuffix(12.5) == "Frame 12.5s")
        #expect(MediaTools.stillFrameSuffix(3) == "Frame 3s")
        #expect(MediaTools.stillFrameSuffix(-1) == "Frame 0s")
    }

    @Test func stillFrameTimeStaysInsideTheVideo() {
        #expect(MediaTools.stillFrameTime(1.5, duration: 3) == 1.5)
        #expect(MediaTools.stillFrameTime(-2, duration: 3) == 0)
        // No frame starts at the very end, so the last one is taken.
        #expect(abs(MediaTools.stillFrameTime(10, duration: 3) - 2.9) < 0.0001)
        // No time chosen: a second in, or halfway through a short clip.
        #expect(MediaTools.stillFrameTime(nil, duration: 3) == 1)
        #expect(MediaTools.stillFrameTime(nil, duration: 1) == 0.5)
    }

    @Test(.enabled(if: hasFFmpeg)) func stillFrameSavesAFullSizeImage() async throws {
        let folder = try workspace()
        let clip = folder.appendingPathComponent("clip.mp4")
        let png = try await MediaTools.stillFrame(clip, at: 1.5, as: .png, tools: tools)
        #expect(png.lastPathComponent == "clip Frame 1.5s.png")
        let source = try #require(CGImageSourceCreateWithURL(png as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 320 && image.height == 240)

        let jpeg = try await MediaTools.stillFrame(clip, at: 1.5, as: .jpeg, tools: tools)
        #expect(jpeg.lastPathComponent == "clip Frame 1.5s.jpg")

        // A time past the end, as Same for All can give a shorter video, takes the last frame.
        let last = try await MediaTools.stillFrame(clip, at: 30, as: .png, tools: tools)
        #expect(last.lastPathComponent.hasPrefix("clip Frame 2.9"))
        #expect(CGImageSourceCreateWithURL(last as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.width == 320)

        // A stream AVFoundation can't open is read by ffmpeg instead.
        let stream = folder.appendingPathComponent("stream.mp4")
        try Self.run(Self.ffmpeg, ["-i", clip.path, "-c", "copy", "-f", "mpegts", stream.path])
        let fromStream = try await MediaTools.stillFrame(stream, at: 1, as: .png, tools: tools)
        #expect(fromStream.lastPathComponent == "stream Frame 1s.png")
        #expect(CGImageSourceCreateWithURL(fromStream as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }?.height == 240)

        // Sound has no frame to save.
        await #expect(throws: MediaToolError.self) {
            try await MediaTools.stillFrame(folder.appendingPathComponent("tone.m4a"), at: 1, tools: tools)
        }
    }

    // MARK: Fit size

    @Test func plansBitratesForASize() throws {
        // 25 MB over a minute: about 3.2 Mbit/s, so 128k sound and 1080p at most.
        let video = try FitSizePlan.make(bytes: 25_000_000, duration: 60, hasVideo: true)
        #expect(video.audioBitRate == 128_000 && video.videoBitRate == 3_038_666 && video.maximumHeight == 1080)
        let audio = try FitSizePlan.make(bytes: 10_000_000, duration: 600, hasVideo: false)
        #expect(audio.videoBitRate == nil && audio.audioBitRate == 126_666)
        let tiny = try FitSizePlan.make(bytes: 2_000_000, duration: 60, hasVideo: true)
        #expect(tiny.maximumHeight == 360 && tiny.audioBitRate == 64_000)
        // A silent video gives all its bits to the picture.
        let silent = try FitSizePlan.make(bytes: 25_000_000, duration: 60, hasVideo: true, hasAudio: false)
        #expect(silent.audioBitRate == 0 && silent.videoBitRate == 3_166_666)
        // A second try aims lower.
        let lower = try FitSizePlan.make(bytes: 25_000_000, duration: 60, hasVideo: true, scale: 0.9)
        #expect(lower.videoBitRate! < video.videoBitRate!)
    }

    @Test func tooLongToFitSaysTheSmallestSizeThatWorks() throws {
        // An hour needs 164 kbit/s at least: about 78 MB with headroom.
        #expect {
            try FitSizePlan.make(bytes: 1_000_000, duration: 3600, hasVideo: true)
        } throws: { error in
            let message = error.localizedDescription
            return message.hasPrefix("Too long to fit in 1 MB.") && message.hasSuffix("It needs at least 77.7 MB.")
        }
        // Sound alone needs far less.
        #expect(throws: Never.self) { try FitSizePlan.make(bytes: 20_000_000, duration: 3600, hasVideo: false) }
    }

    @Test func filesAlreadyUnderTheSizeAreLeftAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-fit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let small = folder.appendingPathComponent("small.mp4")
        try Data(count: 1_000).write(to: small)
        #expect(MediaTools.isAlreadyUnder(small, bytes: 1_000))
        #expect(!MediaTools.isAlreadyUnder(small, bytes: 999))
    }

    @Test(.enabled(if: hasFFmpeg)) func fitsUnderTheSize() async throws {
        let folder = try workspace()
        // 10 seconds of busy 720p at a generous rate: several MB.
        let big = folder.appendingPathComponent("big.mp4")
        try Self.run(Self.ffmpeg, ["-f", "lavfi", "-i", "testsrc2=duration=10:size=1280x720:rate=30", "-f", "lavfi", "-i", "sine=duration=10",
            "-c:v", "libx264", "-preset", "ultrafast", "-b:v", "8M", "-pix_fmt", "yuv420p", "-c:a", "aac", big.path])
        let target: Int64 = 1_000_000
        let progress = ProgressLog()
        let scratch = folder.appendingPathComponent("scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let output = try await MediaTools.fitSize(big, bytes: target, tools: tools, scratch: scratch) { progress.add($0) }
        #expect(output.lastPathComponent == "big 1MB.mp4")
        let size = try #require(try output.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        #expect(size <= target && size > target / 2)
        let probed = try await probe(output)
        #expect(probed.video?.height == 480 && probed.video?.codec == "h264")
        #expect(probed.audio.first?.codec == "aac")
        #expect(abs(probed.duration - 10) < 0.5)
        #expect(progress.last == 1)
        // No two-pass logs left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)

        // Sound becomes AAC in M4A, under the size.
        let wav = folder.appendingPathComponent("long.wav")
        try Self.run(Self.ffmpeg, ["-f", "lavfi", "-i", "sine=frequency=440:duration=20:sample_rate=48000", "-ac", "2", wav.path])
        let fitted = try await MediaTools.fitSize(wav, bytes: 200_000, tools: tools) { _ in }
        #expect(fitted.lastPathComponent == "long 200KB.m4a")
        #expect(try #require(try fitted.resourceValues(forKeys: [.fileSizeKey]).fileSize) <= 200_000)
        #expect(try await probe(fitted).audio.first?.codec == "aac")

        // Already under: nothing saved.
        let tone = folder.appendingPathComponent("tone.m4a")
        await #expect(throws: MediaToolError.self) { try await MediaTools.fitSize(tone, bytes: 50_000_000, tools: tools) { _ in } }
        // Too long for the size: nothing saved either.
        await #expect(throws: MediaToolError.self) { try await MediaTools.fitSize(big, bytes: 10_000, tools: tools) { _ in } }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("big 10KB.mp4").path))
    }
}

