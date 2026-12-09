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

    static func requireFFmpeg(_ tools: ExternalTools) throws -> URL {
        guard let ffmpeg = tools.ffmpeg else { throw MissingToolError(name: "ffmpeg") }
        return ffmpeg
    }
}

extension FFmpegEdits {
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
