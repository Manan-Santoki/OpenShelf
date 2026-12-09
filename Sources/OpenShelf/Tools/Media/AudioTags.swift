import Foundation

/// Audio tags: read with ffprobe, written with ffmpeg as a stream copy, so
/// the sound is never re-encoded and the file keeps its format.
///
/// From djnesmith/OpenShelf 01bfaa5 (David NeSmith).
enum AudioTags {
    enum Key: String, CaseIterable, Sendable {
        case title, artist, album, albumArtist, track, disc, year, genre, comment

        var label: String {
            switch self {
            case .title: "Title"
            case .artist: "Artist"
            case .album: "Album"
            case .albumArtist: "Album Artist"
            case .track: "Track"
            case .disc: "Disc"
            case .year: "Year"
            case .genre: "Genre"
            case .comment: "Comment"
            }
        }

        /// The name ffmpeg writes (it maps these to ID3, MP4 atoms, Vorbis comments).
        var ffmpegName: String {
            switch self {
            case .albumArtist: "album_artist"
            case .year: "date"
            default: rawValue
            }
        }

        /// The names a file's tags may use for it, lowercased.
        var readNames: [String] {
            switch self {
            case .albumArtist: ["album_artist", "album artist", "albumartist"]
            case .year: ["date", "year", "tdrc", "tyer"]
            case .track: ["track", "tracknumber"]
            case .disc: ["disc", "discnumber"]
            case .comment: ["comment", "description"]
            default: [rawValue]
            }
        }
    }

    typealias Fields = [Key: String]

    /// The fields in ffprobe's tags (any case). `tags` comes first; `more`
    /// (a sound stream's tags, where Ogg keeps them) fills what it lacks.
    static func fields(from tags: [String: String], more: [String: String] = [:]) -> Fields {
        func lowered(_ tags: [String: String]) -> [String: String] {
            Dictionary(tags.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        }
        let lower = lowered(tags).merging(lowered(more)) { first, _ in first }
        var fields: Fields = [:]
        for key in Key.allCases {
            guard let value = key.readNames.lazy.compactMap({ lower[$0] }).first else { continue }
            fields[key] = key == .year ? String(value.prefix(4)) : value
        }
        return fields
    }

    /// For several files: each field's value when every file has the same, and which
    /// fields differ ("mixed", left alone unless typed over).
    static func shared(_ all: [Fields]) -> (fields: Fields, mixed: Set<Key>) {
        var fields: Fields = [:]
        var mixed: Set<Key> = []
        for key in Key.allCases {
            let values = Set(all.map { $0[key] ?? "" })
            if values.count == 1 { fields[key] = values.first.flatMap { $0.isEmpty ? nil : $0 } } else { mixed.insert(key) }
        }
        return (fields, mixed)
    }

    /// The fields to write: those whose value differs from the file's. An emptied field
    /// clears the tag.
    static func changes(from original: Fields, to edited: Fields) -> Fields {
        var changes: Fields = [:]
        for key in Key.allCases where (edited[key] ?? "") != (original[key] ?? "") {
            changes[key] = edited[key] ?? ""
        }
        return changes
    }

    /// `original` with `changes` applied; nothing left when every field is emptied.
    static func applying(_ changes: Fields, to original: Fields) -> Fields {
        original.merging(changes) { _, new in new }.filter { !$0.value.isEmpty }
    }

    enum Cover: Equatable, Sendable {
        case keep
        case remove
        case replace(URL)
    }

    /// Formats that hold cover art ffmpeg can write.
    static let coverExtensions: Set<String> = ["mp3", "m4a", "m4b", "flac"]

    static func holdsCover(_ url: URL) -> Bool {
        coverExtensions.contains(url.pathExtension.lowercased())
    }

    /// Ogg keeps its tags (Vorbis comments) on the sound stream, not the file.
    static func tagsOnStream(_ pathExtension: String) -> Bool {
        ["ogg", "oga", "opus"].contains(pathExtension.lowercased())
    }

    /// ffmpeg's arguments for `input` (everything before the output file): the audio and
    /// existing tags copied as they are, `changes` written over them, and the cover kept,
    /// removed or replaced.
    static func arguments(input: URL, changes: Fields, cover: Cover, pathExtension: String) -> [String] {
        var arguments = ["-i", input.path]
        if case .replace(let image) = cover { arguments += ["-i", image.path] }
        switch cover {
        case .keep: arguments += ["-map", "0"]
        case .remove: arguments += ["-map", "0:a"]
        case .replace: arguments += ["-map", "0:a", "-map", "1:v"]
        }
        arguments += ["-map_metadata", "0", "-c", "copy"]
        if case .replace = cover { arguments += ["-disposition:v:0", "attached_pic"] }
        let option = tagsOnStream(pathExtension) ? "-metadata:s:a:0" : "-metadata"
        for key in Key.allCases {
            if let value = changes[key] { arguments += [option, "\(key.ffmpegName)=\(value)"] }
        }
        // ID3 v2.3 reads everywhere (Finder, Music, most players); v2.4 not always.
        if pathExtension.lowercased() == "mp3" { arguments += ["-id3v2_version", "3"] }
        return arguments
    }

    /// The tags of `url`, as ffprobe reports them.
    static func read(_ url: URL, tools: ExternalTools = .current) async throws -> Fields {
        guard let ffprobe = tools.ffprobe else { throw MissingToolError(name: "ffprobe") }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-tags-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: output) }
        try await ProcessRunner.run(
            ffprobe,
            ["-v", "error", "-select_streams", "a:0", "-show_entries", "format_tags:stream_tags", "-of", "json", url.path],
            standardOutputFile: output
        )
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any]
        func strings(_ tags: Any?) -> [String: String] {
            ((tags as? [String: Any]) ?? [:]).compactMapValues { $0 as? String }
        }
        let format = strings((json?["format"] as? [String: Any])?["tags"])
        let stream = strings(((json?["streams"] as? [[String: Any]])?.first)?["tags"])
        return fields(from: format, more: stream)
    }

    /// The cover art of `url` as a PNG in a temporary folder, or nil when it
    /// has none. The caller removes the file.
    static func extractCover(_ url: URL, tools: ExternalTools = .current) async -> URL? {
        guard let ffmpeg = tools.ffmpeg else { return nil }
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-cover-\(UUID().uuidString).png")
        do {
            try await ProcessRunner.run(ffmpeg, ["-nostdin", "-v", "error", "-i", url.path, "-map", "0:v:0", "-frames:v", "1", "-y", output.path])
            return FileManager.default.fileExists(atPath: output.path) ? output : nil
        } catch {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
    }

    /// Writes `changes` and `cover` into a copy beside `url` ("… Tagged"), or into `url`
    /// itself when `inPlace`. Returns the file written.
    static func write(_ url: URL, changes: Fields, cover: Cover, inPlace: Bool, tools: ExternalTools = .current) async throws -> URL {
        let ffmpeg = try MediaTools.requireFFmpeg(tools)
        let arguments = arguments(input: url, changes: changes, cover: cover, pathExtension: url.pathExtension)
        guard inPlace else {
            let copy = OutputNaming.destination(for: url, suffix: MetadataSuffix.tagged, pathExtension: url.pathExtension.lowercased())
            try SaveError.checkWritable(copy)
            try await FFmpegJob.export(ffmpeg, arguments, to: copy, duration: 0, progress: { _ in })
            return copy
        }
        return try await replace(url) { finished in
            try await FFmpegJob.export(ffmpeg, arguments, to: finished, duration: 0, progress: { _ in })
        }
    }

    /// Takes every tag, chapter and the cover out of `url` (see
    /// `MediaTools.stripMetadata`): into a copy beside it ("… Clean"), or
    /// into `url` itself when `inPlace`. Returns the file written.
    static func removeAll(_ url: URL, inPlace: Bool, tools: ExternalTools = .current) async throws -> URL {
        guard inPlace else {
            return try await MediaTools.stripMetadata(url, tools: tools) { _ in }
        }
        let ffmpeg = try MediaTools.requireFFmpeg(tools)
        let probed = try await ProbedMedia.load(url, ffprobe: tools.ffprobe)
        return try await replace(url) { finished in
            try await FFmpegJob.export(ffmpeg, ["-i", url.path] + FFmpegEdits.stripMetadata(probed), to: finished, duration: probed.duration, progress: { _ in })
        }
    }

    /// Changes `url` itself without ever overwriting it: `write` makes the
    /// changed file in a temporary folder on the same volume, then
    /// `FileManager.replaceItemAt` swaps it in, keeping the original's
    /// creation date and Finder details. A failure leaves `url` as it was.
    static func replace(_ url: URL, write: (_ finished: URL) async throws -> Void) async throws -> URL {
        let manager = FileManager.default
        let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? manager.removeItem(at: folder) }
        let finished = folder.appendingPathComponent(url.lastPathComponent)
        try await write(finished)
        return try manager.replaceItemAt(url, withItemAt: finished) ?? url
    }
}
