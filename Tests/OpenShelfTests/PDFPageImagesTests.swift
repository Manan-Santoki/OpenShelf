import Foundation
import ImageIO
import PDFKit
import Testing
@testable import OpenShelf

/// A PDF whose pages are `widths` points wide and 200 tall, so the page an
/// image came from can be told by its width.
private func writePDF(widths: [CGFloat], named name: String, in directory: URL) throws -> URL {
    let document = PDFDocument()
    for (index, width) in widths.enumerated() {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: width, height: 200), for: .mediaBox)
        document.insert(page, at: index)
    }
    let url = directory.appendingPathComponent(name)
    guard document.write(to: url) else { throw PDFToolError.unwritable(url) }
    return url
}

private func makeDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-page-images-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func pixelSize(of url: URL) throws -> (width: Int, height: Int) {
    let image = try EditableImage.load(url).cgImage
    return (image.width, image.height)
}

/// Tools wheel → Images on PDFs: chosen pages saved as PNG or JPEG at a
/// chosen resolution. Ported from David NeSmith's fork (f6ab6eb).
struct PDFPageImagesTests {
    // MARK: Choosing pages

    @Test func emptyMeansEveryPage() {
        #expect(PDFTools.selectedPages("", pageCount: 3) == .success([0, 1, 2]))
        #expect(PDFTools.selectedPages("  ", pageCount: 2) == .success([0, 1]))
        #expect(PDFTools.selectedPages("", pageCount: 0) == .success([]))
    }

    @Test func pagesAreReadWithSplitsParserOnceEachAndInOrder() {
        #expect(PDFTools.selectedPages("1-3, 7", pageCount: 8) == .success([0, 1, 2, 6]))
        #expect(PDFTools.selectedPages("3, 1-2, 2", pageCount: 5) == .success([0, 1, 2]))
        #expect(PDFTools.selectedPages("4-", pageCount: 5) == .success([3, 4]))
        #expect(PDFTools.selectedPages("-2", pageCount: 5) == .success([0, 1]))
        // The same messages as Split's ranges.
        #expect(PDFTools.selectedPages("9", pageCount: 5) == .failure(PDFTools.RangeError(message: "“9” is outside pages 1–5.")))
        #expect(PDFTools.selectedPages("3-1", pageCount: 5) == .failure(PDFTools.RangeError(message: "“3-1” runs backwards.")))
        #expect(PDFTools.selectedPages("two", pageCount: 5) == .failure(PDFTools.RangeError(message: "“two” isn’t a page or range.")))
    }

    @Test func onePageListIsReadAgainstTheLongestPDFAndCutToEach() {
        #expect(PDFTools.selectedPages("2-9", pageCount: 9, rangeLimit: 9) == .success(Array(1...8)))
        #expect(PDFTools.selectedPages("2-9", pageCount: 4, rangeLimit: 9) == .success([1, 2, 3]))
        #expect(PDFTools.selectedPages("1, 5-6", pageCount: 3, rangeLimit: 9) == .success([0]))
        // Nothing of a PDF shorter than every page asked for.
        #expect(PDFTools.selectedPages("5-6", pageCount: 3, rangeLimit: 9) == .success([]))
        // Pages past the longest PDF are still a mistake.
        guard case .failure = PDFTools.selectedPages("12", pageCount: 3, rangeLimit: 9) else {
            Issue.record("page 12 accepted when the longest PDF has 9")
            return
        }
    }

    // MARK: Resolution

    @Test func dpiSetsThePixelSize() {
        let letter = CGSize(width: 612, height: 792)
        #expect(PDFConversion.pixelSize(of: letter, dpi: 72) == CGSize(width: 612, height: 792))
        #expect(PDFConversion.pixelSize(of: letter, dpi: 150) == CGSize(width: 1275, height: 1650))
        #expect(PDFConversion.pixelSize(of: letter, dpi: 300) == CGSize(width: 2550, height: 3300))
        #expect(PDFConversion.pixelSize(of: letter, dpi: 600) == CGSize(width: 5100, height: 6600))
        // A4 isn't a whole number of points; pixels are rounded.
        #expect(PDFConversion.pixelSize(of: CGSize(width: 595.28, height: 841.89), dpi: 300) == CGSize(width: 2480, height: 3508))
        #expect(PDFConversion.pixelSize(of: .zero, dpi: 300) == .zero)
    }

    @Test func pagesTooBigForMemoryAreDrawnSmallerInProportion() {
        // A0 at 600 dpi would be 19,867 × 28,083 px, over 2 GB in memory.
        let a0 = CGSize(width: 2384, height: 3370)
        let pixels = PDFConversion.pixelSize(of: a0, dpi: 600)
        #expect(pixels.width * pixels.height <= PDFConversion.maxPagePixels)
        #expect(pixels.width * pixels.height > PDFConversion.maxPagePixels * 0.99)
        #expect(abs(pixels.width / pixels.height - a0.width / a0.height) < 0.001)
        // A Letter page at 600 dpi and A0 at 150 dpi fit as they are.
        #expect(PDFConversion.pixelSize(of: a0, dpi: 150) == CGSize(width: 4967, height: 7021))
    }

    @Test func aTurnedPageIsDrawnTurned() throws {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
        page.rotation = 90
        #expect(PDFConversion.displaySize(of: page) == CGSize(width: 792, height: 612))
        let image = try #require(PDFConversion.renderPage(page, dpi: 144))
        #expect(image.width == 1584 && image.height == 1224)
    }

    // MARK: Saving

    @Test func savesTheChosenPagesNamedByPageAtTheResolution() async throws {
        let folder = try makeDirectory()
        let pdf = try writePDF(widths: [200, 300, 400], named: "Doc.pdf", in: folder)
        let outputs = try await PDFTools.savePageImages(of: pdf, pages: [0, 2], as: .png, dpi: 144)
        #expect(outputs.map(\.lastPathComponent) == ["Doc Page 1.png", "Doc Page 3.png"])
        // Twice 72 dpi: page 1 is 400 px wide, page 3 800.
        #expect(try pixelSize(of: outputs[0]) == (400, 400))
        #expect(try pixelSize(of: outputs[1]) == (800, 400))
        // The resolution is recorded, so the image prints at the page's size.
        let properties = try EditableImage.load(outputs[0]).properties
        #expect(properties[kCGImagePropertyDPIWidth] as? Double == 144)
    }

    @Test func jpegsAreNamedJPGAndNeverReplaceEarlierOnes() async throws {
        let folder = try makeDirectory()
        let pdf = try writePDF(widths: [200, 300], named: "Report.pdf", in: folder)
        let first = try await PDFTools.savePageImages(of: pdf, pages: [1], as: .jpeg, dpi: 72, quality: 0.6)
        let again = try await PDFTools.savePageImages(of: pdf, pages: [1], as: .jpeg, dpi: 72)
        #expect(first.map(\.lastPathComponent) == ["Report Page 2.jpg"])
        #expect(again.map(\.lastPathComponent) == ["Report Page 2 2.jpg"])
        #expect(try pixelSize(of: first[0]) == (300, 200))
        #expect(CGImageSourceGetType(try #require(CGImageSourceCreateWithURL(first[0] as CFURL, nil))) as String? == "public.jpeg")
    }

    @Test func reportsProgressPageByPage() async throws {
        let folder = try makeDirectory()
        let pdf = try writePDF(widths: [100, 100, 100, 100], named: "Four.pdf", in: folder)
        let reports = Reports()
        _ = try PDFTools.savePageImagesNow(of: pdf, pages: [0, 1, 2, 3], as: .png, dpi: 72) { reports.append($0) }
        #expect(reports.values == [0.25, 0.5, 0.75, 1])
    }

    @Test func refusesNoPagesAndPasswordProtectedPDFs() async throws {
        let folder = try makeDirectory()
        let pdf = try writePDF(widths: [100], named: "One.pdf", in: folder)
        await #expect(throws: PDFToolError.self) { try await PDFTools.savePageImages(of: pdf, pages: [], as: .png, dpi: 72) }

        let document = try #require(PDFDocument(url: pdf))
        let locked = folder.appendingPathComponent("Locked.pdf")
        #expect(document.write(to: locked, withOptions: [.userPasswordOption: "secret", .ownerPasswordOption: "secret"]))
        await #expect(throws: PDFToolError.self) { try await PDFTools.savePageImages(of: locked, pages: [0], as: .png, dpi: 72) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["Locked.pdf", "One.pdf"])
    }

    @Test func jpegFollowsSettingsOutputJPEGQuality() {
        var settings = OutputSettings()
        #expect(PDFTools.pageImageQuality(settings) == OutputSettings.Image.usualPageQuality)
        settings.image[quality: .jpeg] = 0.7
        #expect(PDFTools.pageImageQuality(settings) == 0.7)
        // Other formats' qualities don't apply.
        settings.image[quality: .jpeg] = nil
        settings.image[quality: .heic] = 0.5
        #expect(PDFTools.pageImageQuality(settings) == OutputSettings.Image.usualPageQuality)
    }

    @Test func imagesIsOnTheToolsWheelForOneOrSeveralPDFs() {
        let one = [URL(fileURLWithPath: "/tmp/a.pdf")]
        let two = one + [URL(fileURLWithPath: "/tmp/b.pdf")]
        #expect(FileTool.available(for: one).contains(.pdfImages))
        #expect(FileTool.available(for: two).contains(.pdfImages))
        #expect(!FileTool.available(for: [URL(fileURLWithPath: "/tmp/a.png")]).contains(.pdfImages))
        #expect(FileTool.pdfImages.title == "Images")
        // Seven tools still fit the wheel without paging.
        #expect(WheelPaging.pageCount(forItemCount: FileTool.available(for: two).count) == 1)
    }
}

/// Progress values, collected from a `@Sendable` callback.
private final class Reports: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []

    func append(_ value: Double) {
        lock.withLock { stored.append(value) }
    }

    var values: [Double] {
        lock.withLock { stored }
    }
}
