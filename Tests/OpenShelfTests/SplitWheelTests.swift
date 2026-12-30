import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OpenShelf

/// Split on the image Tools wheel: resting on it opens a wheel of 2, 4, 6
/// and 8, and each count cuts images into that many strips.
@MainActor
struct SplitWheelTests {
    private var imageTools: [WheelItem] {
        let urls = [URL(fileURLWithPath: "/tmp/Photo.png")]
        return WheelOrdering.tools(FileTool.available(for: urls), for: urls).map(WheelItem.tool)
    }

    @Test func splitOffersTwoFourSixEight() {
        let split = WheelItem.tool(.splitImage)
        #expect(split.subItems.map(\.command) == [2, 4, 6, 8].map { .splitImage(parts: $0) })
        #expect(split.subItems.map(\.title) == ["2", "4", "6", "8"])
        #expect(WheelSlot.item(split).isDwellTarget)
        // Other tools run when dropped on and don't open a wheel.
        #expect(!WheelSlot.item(.tool(.crop)).isDwellTarget)
        #expect(WheelSlot.up.isDwellTarget)
    }

    @Test func subwheelOpensAndReturnsToTheSamePage() throws {
        let model = WheelModel()
        model.show(imageTools)
        model.showPage(1)
        let split = try #require(imageTools.first { $0.command == .tool(.splitImage) })
        model.openSubwheel(of: split)
        #expect(model.isInSubwheel)
        #expect(model.slots == split.subItems.map(WheelSlot.item) + [.up])

        model.closeSubwheel()
        #expect(!model.isInSubwheel)
        #expect(model.page == 1)
        #expect(model.items == imageTools)

        // A new wheel never starts inside Split's.
        model.openSubwheel(of: split)
        model.show(imageTools)
        #expect(!model.isInSubwheel && model.page == 0)
    }

    @Test func cutsIntoStripsTopToBottom() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Tall.png")
        try writeImage(width: 30, height: 81, to: source)

        let four = try ImageSplit.splitHorizontally(source, parts: 4)
        #expect(four.map(\.lastPathComponent) == ["Tall 1 of 4.png", "Tall 2 of 4.png", "Tall 3 of 4.png", "Tall 4 of 4.png"])
        let heights = try four.map(pixelHeight)
        #expect(heights.reduce(0, +) == 81)
        #expect(heights.max()! - heights.min()! <= 1)

        let two = try ImageSplit.splitHorizontally(source)
        #expect(two.map(\.lastPathComponent) == ["Tall Top.png", "Tall Bottom.png"])

        #expect(throws: ImageSplitError.self) { try ImageSplit.splitHorizontally(source, parts: 100) }
    }

    private func writeImage(width: Int, height: Int, to url: URL) throws {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    private func pixelHeight(_ url: URL) throws -> Int {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return try #require(properties[kCGImagePropertyPixelHeight] as? Int)
    }
}
