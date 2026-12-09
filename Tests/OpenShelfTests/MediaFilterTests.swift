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

    @Test func metadataIsOfferedOnVideoWithFFmpeg() {
        let clip = [URL(fileURLWithPath: "/tmp/a.mov")]
        let song = [URL(fileURLWithPath: "/tmp/a.mp3")]
        #expect(FileTool.available(for: clip, tools: tools).contains(.mediaMetadata))
        #expect(!FileTool.available(for: clip, tools: ExternalTools(ffmpeg: nil, cwebp: nil)).contains(.mediaMetadata))
        #expect(!FileTool.available(for: [URL(fileURLWithPath: "/tmp/a.jpg")], tools: tools).contains(.mediaMetadata))
        // Audio files remove theirs with Tags → Remove All.
        #expect(!FileTool.available(for: song, tools: tools).contains(.mediaMetadata))
        #expect(FileTool.available(for: song, tools: tools).contains(.audioTags))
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

    // MARK: Volume

    /// ffmpeg volumedetect's mean and peak of the first sound track, in dBFS.
    func levels(_ url: URL) throws -> (mean: Double, peak: Double) {
        let text = try Self.output(Self.ffmpeg, ["-nostats", "-i", url.path, "-map", "0:a:0", "-af", "volumedetect", "-f", "null", "-"], errors: true)
        func value(_ key: String) throws -> Double {
            let line = try #require(text.components(separatedBy: "\n").first { $0.contains(key) })
            return try #require(Double(line.components(separatedBy: key)[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ")[0]))
        }
        return (try value("mean_volume:"), try value("max_volume:"))
    }

    @Test func volumeIsOfferedOnVideoAndAudioWithFFmpeg() {
        for name in ["a.mov", "a.mp3", "a.wav"] {
            #expect(FileTool.available(for: [URL(fileURLWithPath: "/tmp/\(name)")], tools: tools).contains(.volume), "\(name)")
            #expect(!FileTool.available(for: [URL(fileURLWithPath: "/tmp/\(name)")], tools: ExternalTools(ffmpeg: nil, cwebp: nil)).contains(.volume), "\(name)")
        }
        #expect(MediaVolumeEditor.label(6) == "+6 dB" && MediaVolumeEditor.label(-3) == "−3 dB" && MediaVolumeEditor.label(0) == "0 dB")
    }

    @Test func volumeArguments() {
        let probed = ProbedMedia(
            duration: 3,
            video: ProbedMedia.Video(width: 320, height: 240, codec: "h264"),
            audio: [ProbedMedia.Audio(codec: "pcm_s16le", channels: 2)]
        )
        let arguments = FFmpegEdits.filterSound(probed, filter: { _ in FFmpegEdits.volumeFilter(6) }, audio: { ["-c:a:\($0)", $1.codec] })
        #expect(arguments == [
            "-filter_complex", "[0:a:0]volume=6dB,alimiter=limit=0.891:level=false[a0]",
            "-map", "0:V", "-c:v", "copy", "-map", "[a0]", "-c:a:0", "pcm_s16le",
        ])
        #expect(FFmpegEdits.volumeFilter(-20).hasPrefix("volume=-20dB,"))
    }

    @Test(.enabled(if: hasFFmpeg)) func changesVolumeWithoutClippingAndKeepsTheFormat() async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tone = folder.appendingPathComponent("tone.m4a")
        let before = try levels(tone)

        let louder = try await MediaTools.changeVolume(tone, by: 6, tools: tools) { _ in }
        #expect(louder.lastPathComponent == "tone Louder.m4a")
        #expect(abs(try levels(louder).mean - before.mean - 6) < 1)

        let quieter = try await MediaTools.changeVolume(tone, by: -6, tools: tools) { _ in }
        #expect(quieter.lastPathComponent == "tone Quieter.m4a")
        #expect(abs(try levels(quieter).mean - before.mean + 6) < 1)

        // +20 dB would put the peaks well above full scale; the limiter holds
        // them at -1 dBFS. Checked on WAV, which stays WAV at its own depth:
        // AAC's own encoding can overshoot a heavily limited tone slightly.
        #expect(before.peak + 20 > 1)
        let wav = folder.appendingPathComponent("tone.wav")
        try Self.run(Self.ffmpeg, ["-i", tone.path, "-c:a", "pcm_s24le", wav.path])
        let loudest = try await MediaTools.changeVolume(wav, by: 20, tools: tools) { _ in }
        #expect(loudest.lastPathComponent == "tone Louder.wav")
        #expect(try levels(loudest).peak <= -0.9)
        #expect(try await probe(loudest).audio.first?.codec == "pcm_s24le")

        // An MP3 stays an MP3 at its bitrate, with its tags and cover.
        let song = folder.appendingPathComponent("song.mp3")
        let quieterSong = try await MediaTools.changeVolume(song, by: -6, tools: tools) { _ in }
        #expect(quieterSong.lastPathComponent == "song Quieter.mp3")
        let sound = try #require(try await probe(quieterSong).audio.first)
        #expect(sound.codec == "mp3" && sound.channels == 2)
        #expect(abs(Double(sound.bitRate ?? 0) - 192_000) < 8_000)
        #expect(try coverCount(quieterSong) == 1)
        #expect(try tags(quieterSong).contains("Old Song"))
        #expect(KeepFormat.note(source: song, output: quieterSong, tools: tools) == nil)

        // A video's picture is copied.
        let clip = try await MediaTools.changeVolume(folder.appendingPathComponent("clip.mp4"), by: 3, tools: tools) { _ in }
        #expect(clip.lastPathComponent == "clip Louder.mp4")
        let probed = try await probe(clip)
        #expect(probed.video?.codec == "h264" && probed.audio.first?.codec == "aac")

        // A video without sound has nothing to change.
        let silent = folder.appendingPathComponent("silent.mp4")
        try Self.run(Self.ffmpeg, ["-i", folder.appendingPathComponent("clip.mp4").path, "-an", "-c", "copy", silent.path])
        await #expect(throws: MediaToolError.self) { try await MediaTools.changeVolume(silent, by: 3, tools: tools) { _ in } }
    }

    // MARK: Loudness

    /// Integrated loudness in LUFS, as ffmpeg's EBU R128 meter reports it.
    func loudness(_ url: URL) throws -> Double {
        let text = try Self.output(Self.ffmpeg, ["-nostats", "-i", url.path, "-map", "0:a:0", "-af", "ebur128", "-f", "null", "-"], errors: true)
        // The summary's "I:  -16.0 LUFS" line comes last.
        let line = try #require(text.components(separatedBy: "\n").last { $0.contains("I:") && $0.contains("LUFS") })
        let number = line.components(separatedBy: "I:")[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ")[0]
        return try #require(Double(number))
    }

    @Test func loudnessKeepsTheSampleRate() {
        let filter = FFmpegEdits.loudnessFilter(ProbedMedia.Audio(codec: "aac", channels: 2, sampleRate: 44_100))
        #expect(filter == "loudnorm=I=-16:TP=-1.5:LRA=11,aresample=44100")
        #expect(FFmpegEdits.loudnessFilter(ProbedMedia.Audio(codec: "aac", channels: 2)).hasSuffix("aresample=48000"))
    }

    @Test(.enabled(if: hasFFmpeg)) func bringsSoundToTheTarget() async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        // A quiet WAV, well under the target.
        let quiet = folder.appendingPathComponent("quiet.wav")
        try Self.run(Self.ffmpeg, ["-f", "lavfi", "-i", "sine=frequency=330:duration=4:sample_rate=44100", "-af", "volume=-30dB", "-c:a", "pcm_s16le", quiet.path])
        #expect(try loudness(quiet) < -30)
        let output = try await MediaTools.normalizeLoudness(quiet, tools: tools) { _ in }
        #expect(output.lastPathComponent == "quiet Normalized.wav")
        #expect(abs(try loudness(output) - -16) < 1.5)
        let sound = try #require(try await probe(output).audio.first)
        #expect(sound.sampleRate == 44_100 && sound.codec == "pcm_s16le")

        let song = try await MediaTools.normalizeLoudness(folder.appendingPathComponent("song.mp3"), tools: tools) { _ in }
        #expect(song.lastPathComponent == "song Normalized.mp3")
        #expect(abs(try loudness(song) - -16) < 1.5)
        #expect(try coverCount(song) == 1)

        let clip = try await MediaTools.normalizeLoudness(folder.appendingPathComponent("clip.mp4"), tools: tools) { _ in }
        #expect(clip.lastPathComponent == "clip Normalized.mp4")
        #expect(try await probe(clip).video?.codec == "h264")
        #expect(abs(try loudness(clip) - -16) < 1.5)
    }

    // MARK: Mono

    @Test func monoIsOfferedOnAudioOnly() {
        #expect(FileTool.available(for: [URL(fileURLWithPath: "/tmp/a.mp3")], tools: tools).contains(.mono))
        #expect(!FileTool.available(for: [URL(fileURLWithPath: "/tmp/a.mp3")], tools: ExternalTools(ffmpeg: nil, cwebp: nil)).contains(.mono))
        #expect(!FileTool.available(for: [URL(fileURLWithPath: "/tmp/a.mov")], tools: tools).contains(.mono))
    }

    @Test(.enabled(if: hasFFmpeg)) func mixesDownToOneChannelInTheSameFormat() async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tone = folder.appendingPathComponent("tone.m4a")
        #expect(try await probe(tone).audio.first?.channels == 2)
        let output = try await MediaTools.mono(tone, tools: tools) { _ in }
        #expect(output.lastPathComponent == "tone Mono.m4a")
        #expect(try await probe(output).audio.first?.channels == 1)

        let song = try await MediaTools.mono(folder.appendingPathComponent("song.mp3"), tools: tools) { _ in }
        #expect(song.lastPathComponent == "song Mono.mp3")
        let sound = try #require(try await probe(song).audio.first)
        #expect(sound.codec == "mp3" && sound.channels == 1)
        #expect(try coverCount(song) == 1)
        #expect(try tags(song).contains("Old Song"))

        let flac = folder.appendingPathComponent("tone.flac")
        try Self.run(Self.ffmpeg, ["-i", tone.path, "-c:a", "flac", flac.path])
        let monoFLAC = try await MediaTools.mono(flac, tools: tools) { _ in }
        #expect(monoFLAC.lastPathComponent == "tone Mono.flac")
        let lossless = try #require(try await probe(monoFLAC).audio.first)
        #expect(lossless.codec == "flac" && lossless.channels == 1)

        // Already one channel: nothing to do.
        await #expect(throws: MediaToolError.self) { try await MediaTools.mono(output, tools: tools) { _ in } }
    }
}
