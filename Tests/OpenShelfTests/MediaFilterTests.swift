import Foundation
import Testing
@testable import OpenShelf

/// The ffmpeg-only media tools ported from djnesmith/OpenShelf (Metadata,
/// Volume, Loudness, Mono), run on small files made with ffmpeg and checked
/// with ffprobe. Every edit keeps its file's format.
struct MediaFilterTests {
    static let ffmpeg = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    static let ffprobe = URL(fileURLWithPath: "/opt/homebrew/bin/ffprobe")
    static var hasFFmpeg: Bool {
        FileManager.default.isExecutableFile(atPath: ffmpeg.path) && FileManager.default.isExecutableFile(atPath: ffprobe.path)
    }

    let tools = ExternalTools(ffmpeg: Self.ffmpeg, cwebp: nil, ffprobe: Self.ffprobe)

    /// A fresh folder holding:
    /// - "clip.mp4": 3 seconds of 320×240 H.264 with AAC sound, tagged with a
    ///   title and a location;
    /// - "tone.m4a": a stereo AAC tone tagged with an artist;
    /// - "song.mp3": a stereo 192 kbps MP3 with tags and cover art.
    func workspace() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-filters-\(UUID().uuidString)", isDirectory: true)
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
        let cover = folder.appendingPathComponent("cover.png")
        try Self.run(Self.ffmpeg, ["-f", "lavfi", "-i", "color=c=red:size=64x64", "-frames:v", "1", cover.path])
        try Self.run(Self.ffmpeg, [
            "-f", "lavfi", "-i", "sine=frequency=440:duration=3", "-f", "lavfi", "-i", "sine=frequency=550:duration=3",
            "-i", cover.path,
            "-filter_complex", "[0:a][1:a]join=inputs=2:channel_layout=stereo[a]", "-map", "[a]", "-map", "2:v",
            "-c:a", "libmp3lame", "-b:a", "192k", "-c:v", "copy", "-disposition:v:0", "attached_pic", "-id3v2_version", "3",
            "-metadata", "title=Old Song", "-metadata", "artist=Band", "-metadata", "album=Blue",
            folder.appendingPathComponent("song.mp3").path,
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

    /// What a tool prints to standard output, or standard error with `errors`.
    static func output(_ tool: URL, _ arguments: [String], errors: Bool = false) throws -> String {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        let pipe = Pipe()
        if errors { process.standardError = pipe } else { process.standardOutput = pipe }
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    func probe(_ url: URL) async throws -> ProbedMedia {
        try await ProbedMedia.load(url, ffprobe: Self.ffprobe)
    }

    /// The container's and streams' tags, as ffprobe lists them.
    func tags(_ url: URL) throws -> String {
        try Self.output(Self.ffprobe, ["-v", "error", "-show_entries", "format_tags:stream_tags", "-of", "json", url.path])
    }

    /// How many streams of `url` are cover art.
    func coverCount(_ url: URL) throws -> Int {
        try Self.output(Self.ffprobe, ["-v", "error", "-show_entries", "stream_disposition=attached_pic", "-of", "csv=p=0", url.path])
            .split(separator: "\n").filter { $0.trimmingCharacters(in: .whitespaces) == "1" }.count
    }

    // MARK: Metadata

    @Test func metadataIsOfferedOnVideoAndAudioWithFFmpeg() {
        let clip = [URL(fileURLWithPath: "/tmp/a.mov")]
        let song = [URL(fileURLWithPath: "/tmp/a.mp3")]
        #expect(FileTool.available(for: clip, tools: tools).contains(.mediaMetadata))
        #expect(!FileTool.available(for: clip, tools: ExternalTools(ffmpeg: nil, cwebp: nil)).contains(.mediaMetadata))
        #expect(!FileTool.available(for: [URL(fileURLWithPath: "/tmp/a.jpg")], tools: tools).contains(.mediaMetadata))
        #expect(FileTool.available(for: song, tools: tools).contains(.mediaMetadata))
    }

    @Test func strippingCopiesPictureAndSound() {
        let probed = ProbedMedia(duration: 3, video: ProbedMedia.Video(width: 320, height: 240, codec: "hevc"), audio: [ProbedMedia.Audio(codec: "aac", channels: 2)])
        let arguments = FFmpegEdits.stripMetadata(probed)
        #expect(arguments.starts(with: ["-map", "0:V?", "-map", "0:a?", "-c:v", "copy", "-tag:v", "hvc1", "-c:a", "copy"]))
        #expect(arguments.contains("-map_metadata") && arguments.contains("-map_chapters"))
        #expect(!FFmpegEdits.stripMetadata(ProbedMedia(duration: 3, video: nil, audio: [ProbedMedia.Audio(codec: "mp3", channels: 2)])).contains("-c:v"))
    }

    @Test(.enabled(if: hasFFmpeg)) func stripsTagsWithoutReencoding() async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clip = folder.appendingPathComponent("clip.mp4")
        #expect(try tags(clip).contains("Secret title"))
        let output = try await MediaTools.stripMetadata(clip, tools: tools) { _ in }
        #expect(output.lastPathComponent == "clip Clean.mp4")
        let left = try tags(output)
        #expect(!left.contains("Secret title"))
        #expect(!left.contains("48.8584"))
        #expect(!left.contains("Lavf"))
        let probed = try await probe(output)
        #expect(probed.video?.codec == "h264" && probed.audio.count == 1)
        #expect(abs(probed.duration - 3) < 0.2)

        let tone = folder.appendingPathComponent("tone.m4a")
        #expect(try tags(tone).contains("Someone"))
        let sound = try await MediaTools.stripMetadata(tone, tools: tools) { _ in }
        #expect(sound.lastPathComponent == "tone Clean.m4a")
        #expect(!(try tags(sound).contains("Someone")))

        // An MP3 stays an MP3, its sound copied, without its tags or cover.
        let song = folder.appendingPathComponent("song.mp3")
        #expect(try coverCount(song) == 1)
        let clean = try await MediaTools.stripMetadata(song, tools: tools) { _ in }
        #expect(clean.lastPathComponent == "song Clean.mp3")
        #expect(!(try tags(clean).contains("Old Song")))
        #expect(try coverCount(clean) == 0)
        let cleanSound = try #require(try await probe(clean).audio.first)
        #expect(cleanSound.codec == "mp3" && cleanSound.channels == 2)

        // MKV keeps its container.
        let mkv = folder.appendingPathComponent("clip.mkv")
        try Self.run(Self.ffmpeg, ["-i", clip.path, "-c", "copy", "-metadata", "title=Secret title", mkv.path])
        let cleanMKV = try await MediaTools.stripMetadata(mkv, tools: tools) { _ in }
        #expect(cleanMKV.lastPathComponent == "clip Clean.mkv")
        #expect(!(try tags(cleanMKV).contains("Secret title")))
    }
}
