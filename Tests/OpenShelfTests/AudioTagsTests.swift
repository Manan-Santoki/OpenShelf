import Foundation
import Testing
@testable import OpenShelf

/// Audio tags: the rules as pure functions, then real round trips through
/// ffmpeg and ffprobe when they're installed.
///
/// From djnesmith/OpenShelf 01bfaa5 (David NeSmith), with Ogg, cover art,
/// Remove All and changing the original added.
struct AudioTagsTests {
    @Test func readsTagsInAnyCaseAndUnderTheirOtherNames() {
        let fields = AudioTags.fields(from: [
            "TITLE": "Song", "Artist": "Band", "album_artist": "Various", "TRACK": "3/12",
            "date": "2019-05-01", "DISCNUMBER": "1", "genre": "Jazz", "description": "nice",
        ])
        #expect(fields[.title] == "Song")
        #expect(fields[.artist] == "Band")
        #expect(fields[.albumArtist] == "Various")
        #expect(fields[.track] == "3/12")
        #expect(fields[.year] == "2019")
        #expect(fields[.disc] == "1")
        #expect(fields[.comment] == "nice")
        #expect(fields[.album] == nil)
    }

    /// Ogg keeps its tags on the sound stream; the file's own come first.
    @Test func streamTagsFillWhatTheFileLacks() {
        let fields = AudioTags.fields(from: ["title": "File"], more: ["TITLE": "Stream", "ARTIST": "Band"])
        #expect(fields[.title] == "File")
        #expect(fields[.artist] == "Band")
    }

    @Test func severalFilesShareWhatTheyAgreeOn() {
        let (fields, mixed) = AudioTags.shared([
            [.album: "Blue", .artist: "A", .title: "One"],
            [.album: "Blue", .artist: "B", .title: "Two"],
        ])
        #expect(fields[.album] == "Blue")
        #expect(mixed == [.artist, .title])
        #expect(fields[.artist] == nil)
        // A field one file lacks and another has is mixed too.
        #expect(AudioTags.shared([[.genre: "Jazz"], [:]]).mixed == [.genre])
    }

    /// Only what changed is written; an emptied field clears its tag.
    @Test func writesOnlyWhatChanged() {
        let original: AudioTags.Fields = [.title: "Old", .artist: "Band"]
        #expect(AudioTags.changes(from: original, to: [.title: "New", .artist: "Band"]) == [.title: "New"])
        #expect(AudioTags.changes(from: original, to: [.title: "Old", .artist: ""]) == [.artist: ""])
        #expect(AudioTags.changes(from: original, to: original).isEmpty)
        #expect(AudioTags.applying([.artist: "", .title: ""], to: original).isEmpty)
        #expect(AudioTags.applying([.artist: ""], to: original) == [.title: "Old"])
    }

    @Test func copiesTheSoundAndWritesTheChanges() {
        let input = URL(fileURLWithPath: "/m/song.mp3")
        let keep = AudioTags.arguments(input: input, changes: [.title: "A", .year: "2020"], cover: .keep, pathExtension: "MP3")
        #expect(keep == ["-i", "/m/song.mp3", "-map", "0", "-map_metadata", "0", "-c", "copy",
                         "-metadata", "title=A", "-metadata", "date=2020", "-id3v2_version", "3"])
        let removed = AudioTags.arguments(input: input, changes: [:], cover: .remove, pathExtension: "flac")
        #expect(removed == ["-i", "/m/song.mp3", "-map", "0:a", "-map_metadata", "0", "-c", "copy"])
        let replaced = AudioTags.arguments(input: input, changes: [.albumArtist: "V"], cover: .replace(URL(fileURLWithPath: "/m/c.jpg")), pathExtension: "m4a")
        #expect(replaced == ["-i", "/m/song.mp3", "-i", "/m/c.jpg", "-map", "0:a", "-map", "1:v", "-map_metadata", "0", "-c", "copy",
                             "-disposition:v:0", "attached_pic", "-metadata", "album_artist=V"])
        let ogg = AudioTags.arguments(input: URL(fileURLWithPath: "/m/song.ogg"), changes: [.artist: ""], cover: .keep, pathExtension: "ogg")
        #expect(ogg.suffix(2) == ["-metadata:s:a:0", "artist="])
    }

    @Test func coverArtOnlyWhereTheFormatHoldsIt() {
        #expect(AudioTags.holdsCover(URL(fileURLWithPath: "/m/a.MP3")))
        #expect(AudioTags.holdsCover(URL(fileURLWithPath: "/m/a.flac")))
        #expect(!AudioTags.holdsCover(URL(fileURLWithPath: "/m/a.wav")))
        #expect(!AudioTags.holdsCover(URL(fileURLWithPath: "/m/a.ogg")))
    }

    @Test func tagsAreOfferedOnAudioWithFFmpeg() {
        let tools = ExternalTools(ffmpeg: URL(fileURLWithPath: "/usr/bin/true"), cwebp: nil, ffprobe: URL(fileURLWithPath: "/usr/bin/true"))
        #expect(FileTool.available(for: [URL(fileURLWithPath: "/m/a.mp3"), URL(fileURLWithPath: "/m/b.flac")], tools: tools).contains(.audioTags))
        #expect(!FileTool.available(for: [URL(fileURLWithPath: "/m/a.mp3")], tools: ExternalTools(ffmpeg: nil, cwebp: nil)).contains(.audioTags))
        #expect(!FileTool.available(for: [URL(fileURLWithPath: "/m/a.mov")], tools: tools).contains(.audioTags))
    }

    // MARK: With ffmpeg

    static let ffmpeg = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
    static let ffprobe = URL(fileURLWithPath: "/opt/homebrew/bin/ffprobe")
    static var hasFFmpeg: Bool {
        FileManager.default.isExecutableFile(atPath: ffmpeg.path) && FileManager.default.isExecutableFile(atPath: ffprobe.path)
    }

    let tools = ExternalTools(ffmpeg: Self.ffmpeg, cwebp: nil, ffprobe: Self.ffprobe)

    func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-tags-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func make(_ arguments: [String]) async throws {
        try await ProcessRunner.run(Self.ffmpeg, ["-v", "error", "-y"] + arguments)
    }

    /// How many streams of `url` are cover art.
    func coverCount(_ url: URL) async throws -> Int {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-cover-count-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        try await ProcessRunner.run(Self.ffprobe, ["-v", "error", "-show_entries", "stream_disposition=attached_pic", "-of", "csv=p=0", url.path], standardOutputFile: output)
        return try String(contentsOf: output, encoding: .utf8).split(separator: "\n").filter { $0.trimmingCharacters(in: .whitespaces) == "1" }.count
    }

    /// A short silent file in `format`, tagged, read back; the original is left alone
    /// unless the change is made in place.
    @Test(.enabled(if: hasFFmpeg), arguments: [("mp3", "libmp3lame"), ("m4a", "aac"), ("flac", "flac"), ("ogg", "libopus"), ("wav", "pcm_s16le")])
    func roundTrip(format: String, codec: String) async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("song.\(format)")
        try await make(["-f", "lavfi", "-i", "anullsrc=r=48000:cl=mono", "-t", "0.3", "-c:a", codec, "-metadata", "title=Old", "-metadata", "artist=Band", file.path])
        #expect(try await AudioTags.read(file, tools: tools)[.title] == "Old")

        let copy = try await AudioTags.write(file, changes: [.title: "New", .album: "Blue", .year: "2021"], cover: .keep, inPlace: false, tools: tools)
        #expect(copy.lastPathComponent == "song Tagged.\(format)")
        let tagged = try await AudioTags.read(copy, tools: tools)
        #expect(tagged[.title] == "New")
        #expect(tagged[.artist] == "Band")
        #expect(tagged[.album] == "Blue")
        #expect(tagged[.year] == "2021")
        #expect(try await AudioTags.read(file, tools: tools)[.title] == "Old")

        _ = try await AudioTags.write(file, changes: [.artist: ""], cover: .keep, inPlace: true, tools: tools)
        let changed = try await AudioTags.read(file, tools: tools)
        #expect(changed[.title] == "Old")
        #expect((changed[.artist] ?? "").isEmpty)
        // Nothing left over beside the file.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["song Tagged.\(format)", "song.\(format)"])
    }

    @Test(.enabled(if: hasFFmpeg)) func replacesAndRemovesCoverArt() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let song = folder.appendingPathComponent("song.mp3")
        let cover = folder.appendingPathComponent("cover.png")
        try await make(["-f", "lavfi", "-i", "color=c=blue:size=32x32", "-frames:v", "1", cover.path])
        try await make(["-f", "lavfi", "-i", "sine=duration=0.5", "-c:a", "libmp3lame", "-metadata", "title=Old", song.path])
        #expect(try await coverCount(song) == 0)
        #expect(await AudioTags.extractCover(song, tools: tools) == nil)

        let covered = try await AudioTags.write(song, changes: [:], cover: .replace(cover), inPlace: false, tools: tools)
        #expect(try await coverCount(covered) == 1)
        #expect(try await AudioTags.read(covered, tools: tools)[.title] == "Old")
        let extracted = try #require(await AudioTags.extractCover(covered, tools: tools))
        defer { try? FileManager.default.removeItem(at: extracted) }
        #expect(FileManager.default.fileExists(atPath: extracted.path))

        let bare = try await AudioTags.write(covered, changes: [:], cover: .remove, inPlace: true, tools: tools)
        #expect(bare == covered)
        #expect(try await coverCount(covered) == 0)
    }

    /// Every field emptied and the cover removed: no tags, chapters or cover left.
    @Test(.enabled(if: hasFFmpeg)) func removeAllLeavesNothing() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let song = folder.appendingPathComponent("song.m4a")
        let cover = folder.appendingPathComponent("cover.png")
        try await make(["-f", "lavfi", "-i", "color=c=green:size=32x32", "-frames:v", "1", cover.path])
        try await make(["-f", "lavfi", "-i", "sine=duration=0.5", "-i", cover.path, "-map", "0:a", "-map", "1:v",
                        "-c:a", "aac", "-c:v", "copy", "-disposition:v:0", "attached_pic",
                        "-metadata", "title=Old", "-metadata", "artist=Band", song.path])
        #expect(try await coverCount(song) == 1)

        let clean = try await AudioTags.removeAll(song, inPlace: false, tools: tools)
        #expect(clean.lastPathComponent == "song Clean.m4a")
        #expect(try await AudioTags.read(clean, tools: tools).isEmpty)
        #expect(try await coverCount(clean) == 0)

        let created = try FileManager.default.attributesOfItem(atPath: song.path)[.creationDate] as? Date
        let replaced = try await AudioTags.removeAll(song, inPlace: true, tools: tools)
        #expect(replaced == song)
        #expect(try await AudioTags.read(song, tools: tools).isEmpty)
        #expect(try await coverCount(song) == 0)
        // Swapped in by FileManager.replaceItemAt, which keeps the original's creation date.
        #expect(try FileManager.default.attributesOfItem(atPath: song.path)[.creationDate] as? Date == created)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["cover.png", "song Clean.m4a", "song.m4a"])
    }

    /// A failed write leaves the original as it was.
    @Test(.enabled(if: hasFFmpeg)) func aFailedChangeLeavesTheOriginal() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let song = folder.appendingPathComponent("song.mp3")
        try await make(["-f", "lavfi", "-i", "sine=duration=0.5", "-c:a", "libmp3lame", "-metadata", "title=Old", song.path])
        let before = try Data(contentsOf: song)
        let missing = folder.appendingPathComponent("missing.png")
        await #expect(throws: (any Error).self) {
            try await AudioTags.write(song, changes: [.title: "New"], cover: .replace(missing), inPlace: true, tools: tools)
        }
        #expect(try Data(contentsOf: song) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["song.mp3"])
    }
}
