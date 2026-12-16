import Foundation
import Testing
@testable import OpenShelf

/// TAR.XZ and 7Z, ported from djnesmith/OpenShelf (fe9573e): packed and
/// unpacked with macOS's own /usr/bin/tar, so these always run.
struct ArchiveFormatsTests {
    let none = ExternalTools(ffmpeg: nil, cwebp: nil)

    /// A fresh, empty folder.
    func workspace() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-archives-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// "Photos" holding a.txt, Sub/b.txt and a Finder .DS_Store.
    func makePhotos(in folder: URL) throws -> URL {
        let photos = folder.appendingPathComponent("Photos", isDirectory: true)
        try FileManager.default.createDirectory(at: photos.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        try "hello".write(to: photos.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "nested".write(to: photos.appendingPathComponent("Sub/b.txt"), atomically: true, encoding: .utf8)
        try "".write(to: photos.appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)
        return photos
    }

    func tree(_ folder: URL) -> [String] {
        (FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).sorted()
    }

    /// What /usr/bin/file says the archive is.
    func describe(_ url: URL) async throws -> String {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-file-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: output) }
        try await ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/file"), ["-b", url.path], standardOutputFile: output)
        return try String(contentsOf: output, encoding: .utf8)
    }

    @Test func foldersAndOtherFilesOfferEveryArchive() throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(ConversionCatalog.formats(for: [folder], tools: none) == [.zip, .tar, .tgz, .txz, .sevenZip])
        #expect(ConversionCatalog.formats(for: [URL(fileURLWithPath: "/tmp/a.xyz123")], tools: none) == ConversionCatalog.archiveFormats)
        // Five wedges: one page, no More.
        #expect(WheelPaging.pageCount(forItemCount: ConversionCatalog.archiveFormats.count) == 1)
        #expect(OutputFormat.txz.title == "TAR.XZ" && OutputFormat.txz.fileExtension == "tar.xz")
        #expect(OutputFormat.sevenZip.title == "7Z" && OutputFormat.sevenZip.fileExtension == "7z")
        // zstd needs a zstd program macOS doesn't have, so it isn't offered.
        #expect(OutputFormat(rawValue: "tzst") == nil)
        #expect(ConversionCatalog.archiveFormats.allSatisfy { HiddenWheelFormats.alwaysShown.contains($0) })
    }

    @Test(arguments: [(OutputFormat.txz, "Photos.tar.xz", "XZ compressed"), (.sevenZip, "Photos.7z", "7-zip archive")])
    func packsAFolderAndUnpacksIt(format: OutputFormat, name: String, magic: String) async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photos = try makePhotos(in: folder)

        let archive = try await Converter.convert(photos, to: format, tools: none) { _ in }
        #expect(archive.map(\.lastPathComponent) == [name])
        #expect(try await describe(archive[0]).contains(magic))
        #expect(FileKind(url: archive[0]) == .archive)
        #expect(ConversionCatalog.formats(for: [archive[0]], tools: none) == [.extract])

        // And back, without Finder's file, beside the original.
        try FileManager.default.removeItem(at: photos)
        let extracted = try await Converter.convert(archive[0], to: .extract, tools: none) { _ in }
        #expect(extracted.map(\.lastPathComponent) == ["Photos"])
        #expect(tree(extracted[0]) == ["Sub", "Sub/b.txt", "a.txt"])
        #expect(try String(contentsOf: extracted[0].appendingPathComponent("Sub/b.txt"), encoding: .utf8) == "nested")
    }

    @Test(arguments: [OutputFormat.txz, .sevenZip])
    func packsSeveralFilesIntoOneArchive(format: OutputFormat) async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photos = try makePhotos(in: folder)
        let note = folder.appendingPathComponent("Note.txt")
        try "note".write(to: note, atomically: true, encoding: .utf8)

        let archive = try await ArchiveConversion.pack([photos, note], as: format)
        #expect(archive.lastPathComponent == "Archive.\(format.fileExtension!)")
        let extracted = try await ArchiveConversion.extract(archive)
        #expect(extracted.lastPathComponent == "Archive")
        #expect(tree(extracted) == ["Note.txt", "Photos", "Photos/Sub", "Photos/Sub/b.txt", "Photos/a.txt"])
    }

    @Test func shortNamesAreArchivesToo() throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["a.7z", "a.txz", "a.tar.xz", "a.rar", "a.RAR"] {
            let url = folder.appendingPathComponent(name)
            try Data().write(to: url)
            #expect(FileKind(url: url) == .archive, "\(name)")
            #expect(ConversionCatalog.formats(for: [url], tools: none) == [.extract], "\(name)")
        }
    }

    @Test(arguments: [
        // Minimal stored RAR 4.x archive containing hello.txt = "hello rar\n".
        (
            "Sample4.rar",
            "526172211a0700cf907300000d00000000000000b4fa74008029000a0000000a000000039dd280b10000000014300900a481000068656c6c6f2e74787468656c6c6f207261720ac43d7b00400700",
            "Sample4",
            "hello rar\n"
        ),
        // Minimal stored RAR 5.x archive containing hello.txt = "hello rar5\n".
        (
            "Sample5.rar",
            "526172211a070100c51a333203010000d1f1c7331702020b040ba403844306e400010968656c6c6f2e74787468656c6c6f20726172350a19b23a3503050000",
            "Sample5",
            "hello rar5\n"
        ),
    ])
    func extractsRARArchives(name: String, hex: String, folderName: String, expectedContent: String) async throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = folder.appendingPathComponent(name)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16)!)
            index = next
        }
        try Data(bytes).write(to: archive)

        #expect(FileKind(url: archive) == .archive)
        #expect(ConversionCatalog.formats(for: [archive], tools: none) == [.extract])

        let extracted = try await Converter.convert(archive, to: .extract, tools: none) { _ in }
        #expect(extracted.map(\.lastPathComponent) == [folderName])
        #expect(tree(extracted[0]) == ["hello.txt"])
        #expect(try String(contentsOf: extracted[0].appendingPathComponent("hello.txt"), encoding: .utf8) == expectedContent)
    }

    @Test func shortcutsPackSeveralFilesLikeTheWheel() {
        #expect(IntentFormat.txz.outputFormat == .txz && IntentFormat.sevenZip.outputFormat == .sevenZip)
        #expect(IntentRouting.convertStep(pathExtension: "7z", to: .sevenZip, available: [.extract]) == .keep)
        #expect(IntentRouting.convertStep(pathExtension: "txt", to: .txz, available: ConversionCatalog.archiveFormats) == .convert)
    }
}
