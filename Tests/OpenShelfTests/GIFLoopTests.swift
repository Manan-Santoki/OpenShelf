import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import OpenShelf

/// Tools wheel → Loop on GIFs, ported from djnesmith/OpenShelf (e684f12).
struct GIFLoopTests {
    func workspace() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-gifloop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A solid square of `gray`.
    func frame(_ gray: CGFloat, side: Int = 64) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return try #require(context.makeImage())
    }

    /// A three-frame GIF, 0.25 s a frame, playing `loopCount` times (ImageIO's count).
    func makeGIF(named name: String, in folder: URL, loopCount: Int = 0) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 3, nil))
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loopCount]] as CFDictionary)
        for gray in [0.1, 0.5, 0.9] {
            CGImageDestinationAddImage(destination, try frame(gray), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.25]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    func gifURLs(_ names: String...) -> [URL] { names.map { URL(fileURLWithPath: "/tmp/\($0)") } }

    @Test func onlyGIFsGetLoop() {
        #expect(FileTool.available(for: gifURLs("a.gif")).last == .gifLoop)
        #expect(FileTool.available(for: gifURLs("a.GIF", "b.gif")).last == .gifLoop)
        #expect(!FileTool.available(for: gifURLs("a.png")).contains(.gifLoop))
        #expect(!FileTool.available(for: gifURLs("a.gif", "b.png")).contains(.gifLoop))
        #expect(FileTool.gifLoop.title == "Loop")
    }

    /// Loop never moves another tool: it takes the last wedge. Only
    /// Clean Metadata, which GIFs don't need, makes way.
    @Test func loopComesLastOnTheWheel() {
        let one = WheelOrdering.tools(FileTool.available(for: gifURLs("a.gif")))
        #expect(one.count == 13 && one.last == .gifLoop)
        #expect(WheelPaging.pageCount(forItemCount: one.count) == 3)
        let photo = WheelOrdering.tools(FileTool.available(for: gifURLs("a.jpg")))
        #expect(Array(one.dropLast()) == photo.filter { $0 != .cleanMetadata })

        let several = WheelOrdering.tools(FileTool.available(for: gifURLs("a.gif", "b.gif")))
        let photos = WheelOrdering.tools(FileTool.available(for: gifURLs("a.jpg", "b.jpg")))
        #expect(Array(several.dropLast()) == photos.filter { $0 != .cleanMetadata } && several.last == .gifLoop)
    }

    @Test func setsHowManyTimesAGIFPlays() throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let gif = try makeGIF(named: "Anim.gif", in: folder)
        #expect(GIFLoop.loopCount(of: gif) == 0)

        let thrice = try #require(try GIFLoop.save(gif, plays: .threeTimes))
        #expect(thrice.lastPathComponent == "Anim Plays 3×.gif")
        #expect(GIFLoop.loopCount(of: thrice) == 3)
        // In the file, the GIF's own repeat count: two more after the first play.
        let data = try Data(contentsOf: thrice)
        let netscape = try #require(data.range(of: Data("NETSCAPE2.0".utf8)))
        #expect(Array(data[netscape.upperBound..<netscape.upperBound + 4]) == [3, 1, 2, 0])
        // Every frame and its timing are kept.
        let source = try #require(CGImageSourceCreateWithURL(thrice as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 3)
        for index in 0..<3 {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let delay = (properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFDelayTime] as? Double
            #expect(delay == 0.25)
        }

        let once = try #require(try GIFLoop.save(gif, plays: .once))
        #expect(once.lastPathComponent == "Anim Plays Once.gif")
        #expect(GIFLoop.loopCount(of: once) == 1)
        #expect(try Data(contentsOf: once).range(of: Data("NETSCAPE2.0".utf8)) == nil)

        // And back to forever.
        let forever = try #require(try GIFLoop.save(once, plays: .forever))
        #expect(forever.lastPathComponent == "Anim Plays Once Loop Forever.gif")
        #expect(GIFLoop.loopCount(of: forever) == 0)
    }

    @Test func gifsThatAlreadyPlayThatOftenAreLeftAlone() throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let looping = try makeGIF(named: "Looping.gif", in: folder, loopCount: 0)
        let twice = try makeGIF(named: "Twice.gif", in: folder, loopCount: 2)

        let outcome = try GIFLoop.save([looping, twice], plays: .forever)
        #expect(outcome.saved.map(\.lastPathComponent) == ["Twice Loop Forever.gif"])
        #expect(outcome.unchanged == 1)
        #expect(outcome.unchangedLabel == "already plays forever")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 3)
    }

    @Test func unreadableFilesSaySo() throws {
        let folder = try workspace()
        defer { try? FileManager.default.removeItem(at: folder) }
        let fake = folder.appendingPathComponent("Fake.gif")
        try Data("not a gif".utf8).write(to: fake)
        #expect(throws: (any Error).self) { try GIFLoop.save(fake, plays: .twice) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Fake.gif"])
    }
}
