import Foundation

/// Edits only ffmpeg does, from djnesmith/OpenShelf (David NeSmith). Each
/// keeps the file's format, like the other edits (see `KeepFormat`).
extension MediaTools {
    // MARK: Strip metadata

    /// A copy without its tags (title, location, dates, camera), chapters,
    /// cover art or timed-metadata tracks. Picture and sound are copied as
    /// they are, so nothing is re-encoded and the format is kept; subtitles
    /// are left out.
    static func stripMetadata(_ url: URL, tools: ExternalTools = .current, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let ffmpeg = try requireFFmpeg(tools)
        let probed = try await ProbedMedia.load(url, ffprobe: tools.ffprobe)
        guard probed.video != nil || !probed.audio.isEmpty else { throw MediaToolError.noTracks(url) }
        let destination = OutputNaming.destination(for: url, suffix: MetadataSuffix.removed, pathExtension: url.pathExtension.lowercased())
        try SaveError.checkWritable(destination)
        try await FFmpegJob.export(ffmpeg, ["-i", url.path] + FFmpegEdits.stripMetadata(probed), to: destination, duration: probed.duration, progress: progress)
        return destination
    }

    // MARK: Volume

    /// Every sound track made `decibels` louder (or quieter, below 0), with a
    /// limiter so a boost can't clip.
    static func changeVolume(
        _ url: URL,
        by decibels: Int,
        tools: ExternalTools = .current,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let suffix = decibels > 0 ? "Louder" : "Quieter"
        return try await filterSound(url, suffix: suffix, tools: tools, progress: progress) { _ in FFmpegEdits.volumeFilter(decibels) }
    }

    // MARK: Loudness

    /// Every sound track brought to -16 LUFS (EBU R128), the level podcasts
    /// and streaming use.
    static func normalizeLoudness(_ url: URL, tools: ExternalTools = .current, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await filterSound(url, suffix: "Normalized", tools: tools, progress: progress, filter: FFmpegEdits.loudnessFilter)
    }

    // MARK: Mono

    /// The first sound track of an audio file mixed down to one channel, in
    /// the file's own format.
    static func mono(_ url: URL, tools: ExternalTools = .current, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let ffmpeg = try requireFFmpeg(tools)
        let probed = try await ProbedMedia.load(url, ffprobe: tools.ffprobe)
        guard let track = probed.audio.first else { throw MediaToolError.noAudio(url) }
        guard track.channels > 1 else { throw MediaToolError.failed("“\(url.lastPathComponent)” is already mono.") }
        let encoders = FFmpegEncoders.available(in: ffmpeg)
        var plan = KeepFormat.audio(for: url, track: track, encoders: encoders)
        if plan.extra.contains("-ac") {
            // ffmpeg's own Vorbis encoder writes stereo only, so that sound becomes M4A.
            plan = KeepFormat.audio(for: url.deletingPathExtension().appendingPathExtension("m4a"), track: track, encoders: encoders)
        }
        let destination = OutputNaming.destination(for: url, suffix: "Mono", pathExtension: plan.pathExtension)
        try SaveError.checkWritable(destination)
        let arguments: [String] = ["-i", url.path, "-map", "0:a:0"] + plan.arguments(index: 0) + ["-ac", "1"]
        try await FFmpegJob.export(ffmpeg, attempts: [arguments + FFmpegEdits.keepCover, arguments], to: destination, duration: probed.duration, progress: progress)
        return destination
    }

    /// Every sound track of `url` through the ffmpeg audio filter `filter`
    /// gives for it, re-encoded in the file's own format (see `soundPlan`).
    /// A video's picture is copied as it is; an audio file keeps its cover
    /// art where its format holds one.
    static func filterSound(
        _ url: URL,
        suffix: String,
        tools: ExternalTools,
        progress: @escaping @Sendable (Double) -> Void,
        filter: @escaping (ProbedMedia.Audio) -> String
    ) async throws -> URL {
        let ffmpeg = try requireFFmpeg(tools)
        let probed = try await ProbedMedia.load(url, ffprobe: tools.ffprobe)
        guard !probed.audio.isEmpty else { throw MediaToolError.noAudio(url) }
        let sound = soundPlan(url, probed: probed, ffmpeg: ffmpeg)
        let destination = OutputNaming.destination(for: url, suffix: suffix, pathExtension: sound.container)
        try SaveError.checkWritable(destination)
        let arguments: [String] = ["-i", url.path] + FFmpegEdits.filterSound(probed, filter: filter, audio: sound.encode)
        // WAV, Ogg and the like hold no cover, so a failed first try goes without.
        let attempts: [[String]] = probed.video == nil ? [arguments + FFmpegEdits.keepCover, arguments] : [arguments]
        try await FFmpegJob.export(ffmpeg, attempts: attempts, to: destination, duration: probed.duration, progress: progress)
        return destination
    }

    static func requireFFmpeg(_ tools: ExternalTools) throws -> URL {
        guard let ffmpeg = tools.ffmpeg else { throw MissingToolError(name: "ffmpeg") }
        return ffmpeg
    }
}

extension FFmpegEdits {
    // MARK: Sound filters

    /// Every sound track through `filter`, each written with `audio`; a
    /// picture is copied.
    static func filterSound(
        _ probed: ProbedMedia,
        filter: (ProbedMedia.Audio) -> String,
        audio: (Int, ProbedMedia.Audio) -> [String]
    ) -> [String] {
        var graph: [String] = []
        var arguments: [String] = []
        if let video = probed.video {
            arguments += ["-map", "0:V"] + videoCopy(for: video)
        }
        for (index, track) in probed.audio.enumerated() {
            graph.append("[0:a:\(index)]\(filter(track))[a\(index)]")
            arguments += ["-map", "[a\(index)]"] + audio(index, track)
        }
        return ["-filter_complex", graph.joined(separator: ";")] + arguments
    }

    /// An audio file's cover art (its only picture stream), copied.
    static let keepCover: [String] = ["-map", "0:v?", "-c:v", "copy"]

    /// The range the Volume tool offers, in dB.
    static let volumeRange: ClosedRange<Int> = -20...20

    /// The gain changed by `decibels`, then through `alimiter` holding peaks
    /// at -1 dBFS (0.891), without its automatic levelling, so loud parts
    /// flatten instead of clipping.
    static func volumeFilter(_ decibels: Int) -> String {
        "volume=\(decibels)dB,alimiter=limit=0.891:level=false"
    }

    /// Target loudness for `normalizeLoudness`, in LUFS.
    static let loudnessTarget = -16

    /// ffmpeg's one-pass `loudnorm`, resampled back to the track's own rate
    /// (loudnorm works at 192 kHz).
    static func loudnessFilter(_ track: ProbedMedia.Audio) -> String {
        let rate = Int((track.sampleRate ?? 48_000).rounded())
        return "loudnorm=I=\(loudnessTarget):TP=-1.5:LRA=11,aresample=\(rate)"
    }

    /// Every picture and sound stream copied, with no global, stream or
    /// chapter metadata and no encoder tag. Cover art (an attached picture)
    /// and data tracks aren't picture streams, so they're left out.
    static func stripMetadata(_ probed: ProbedMedia) -> [String] {
        let picture: [String] = probed.video.map(videoCopy(for:)) ?? []
        return ["-map", "0:V?", "-map", "0:a?"] + picture + [
            "-c:a", "copy",
            "-map_metadata", "-1", "-map_chapters", "-1",
            "-fflags", "+bitexact", "-flags:v", "+bitexact", "-flags:a", "+bitexact",
        ]
    }
}
