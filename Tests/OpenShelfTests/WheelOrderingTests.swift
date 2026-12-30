import Foundation
import Testing
@testable import OpenShelf

struct WheelOrderingTests {
    let noTools = ExternalTools(ffmpeg: nil, cwebp: nil)
    let allTools = ExternalTools(
        ffmpeg: URL(fileURLWithPath: "/usr/bin/true"),
        cwebp: URL(fileURLWithPath: "/usr/bin/true"),
        ffprobe: nil,
        libreOffice: URL(fileURLWithPath: "/usr/bin/true")
    )

    private func urls(_ names: String...) -> [URL] {
        names.map { URL(fileURLWithPath: "/tmp/\($0)") }
    }

    private func tools(_ urls: [URL], _ tools: ExternalTools? = nil) -> [FileTool] {
        WheelOrdering.tools(FileTool.available(for: urls, tools: tools ?? noTools), for: urls)
    }

    private func formats(_ urls: [URL], _ tools: ExternalTools) -> [OutputFormat] {
        WheelOrdering.formats(ConversionCatalog.formats(for: urls, tools: tools), for: urls)
    }

    /// The first page of a wheel with these items: the six before More.
    private func firstPage<Element>(_ list: [Element]) -> [Element] {
        Array(list.prefix(WheelPaging.itemsPerPage))
    }

    // MARK: Tools

    @Test func imageToolsLeadWithTheEverydayOnes() {
        #expect(tools(urls("a.jpg")) == [
            .compress, .crop, .resize, .splitImage, .annotate, .removeBackground, .edit,
            .metadata, .cleanMetadata, .redact, .addBackground, .ocr, .readQR,
        ])
    }

    /// GIFs hold no camera, date or location, so they have Loop instead.
    @Test func cleanMetadataIsBesideMetadataExceptForGIFs() {
        let one = tools(urls("a.jpg"))
        #expect(one.firstIndex(of: .cleanMetadata) == one.firstIndex(of: .metadata).map { $0 + 1 })
        #expect(tools(urls("a.gif")) == one.filter { $0 != .cleanMetadata } + [.gifLoop])
        #expect(tools(urls("a.jpg", "b.gif")) == one + [.combinePDF])
    }

    @Test func severalImagesAddCombineAtTheEnd() {
        let tools = tools(urls("a.jpg", "b.png"))
        #expect(tools.count == 14)
        #expect(firstPage(tools) == [.compress, .crop, .resize, .splitImage, .annotate, .removeBackground])
        #expect(tools.last == .combinePDF)
    }

    @Test func severalVideosPutMergeFirst() {
        #expect(tools(urls("a.mov", "b.mp4")) == [.mergeMedia, .trim, .compressVideo, .cropVideo, .rotateVideo, .splitMedia, .speed, .mute, .stillFrame])
    }

    @Test func oneVideoPagesInWheelOrder() {
        #expect(tools(urls("a.mov")) == [.trim, .compressVideo, .cropVideo, .rotateVideo, .splitMedia, .speed, .mute, .stillFrame])
    }

    @Test func fitSizeFollowsCompressWithFFmpeg() {
        let ffmpeg = ExternalTools(ffmpeg: URL(fileURLWithPath: "/usr/bin/true"), cwebp: nil, ffprobe: URL(fileURLWithPath: "/usr/bin/true"))
        #expect(firstPage(tools(urls("a.mov"), ffmpeg)) == [.trim, .compressVideo, .fitSize, .cropVideo, .rotateVideo, .splitMedia])
        #expect(tools(urls("a.mp3"), ffmpeg) == [.trim, .speed, .splitMedia, .volume, .mono, .audioTags, .fitSize])
    }

    /// With ffmpeg, a video's wheel holds two pages: the everyday edits,
    /// then Speed, Mute, Still, Volume and Metadata. Several videos add
    /// Merge and fill both pages exactly.
    @Test func ffmpegToolsFollowOnTheVideoWheelsSecondPage() {
        let ffmpeg = ExternalTools(ffmpeg: URL(fileURLWithPath: "/usr/bin/true"), cwebp: nil, ffprobe: URL(fileURLWithPath: "/usr/bin/true"))
        let one = tools(urls("a.mov"), ffmpeg)
        #expect(WheelPaging.pageCount(forItemCount: one.count) == 2)
        #expect(Array(one.dropFirst(WheelPaging.itemsPerPage)) == [.speed, .mute, .stillFrame, .volume, .mediaMetadata])
        let several = tools(urls("a.mov", "b.mp4"), ffmpeg)
        #expect(several.count == 2 * WheelPaging.itemsPerPage)
        #expect(Array(several.dropFirst(WheelPaging.itemsPerPage)) == [.splitMedia, .speed, .mute, .stillFrame, .volume, .mediaMetadata])
    }

    /// One audio file's seven tools fit on one page; several add Merge and
    /// page, with Volume and Tags on the first page and Fit Size last.
    @Test func audioToolsWithFFmpeg() {
        let ffmpeg = ExternalTools(ffmpeg: URL(fileURLWithPath: "/usr/bin/true"), cwebp: nil, ffprobe: URL(fileURLWithPath: "/usr/bin/true"))
        let one = tools(urls("a.mp3"), ffmpeg)
        #expect(one.count == WheelPaging.slotCount && WheelPaging.pageCount(forItemCount: one.count) == 1)
        let several = tools(urls("a.mp3", "b.wav"), ffmpeg)
        #expect(several == [.mergeMedia, .trim, .volume, .audioTags, .splitMedia, .speed, .mono, .fitSize])
    }

    @Test func toolWheelsThatFitOnOnePageKeepTheirOrder() {
        #expect(tools(urls("a.pdf")) == [.organizePages, .splitPDF, .pdfImages, .compressPDF, .pdfMetadata, .ocr])
        #expect(tools(urls("a.pdf", "b.pdf")) == [.combinePDF, .organizePages, .splitPDF, .pdfImages, .compressPDF, .pdfMetadata, .ocr])
        #expect(tools(urls("a.mp3", "b.m4a")) == [.mergeMedia, .trim, .speed, .splitMedia])
    }

    // MARK: Convert

    @Test func imageFormatsLeaveOutTheSourceFormat() {
        #expect(formats(urls("a.png"), allTools) == [.jpg, .heic, .webp, .pdf, .avif, .tiff, .bmp, .docx, .icns, .ico, .zip])
        #expect(formats(urls("a.heic"), allTools) == [.png, .jpg, .webp, .pdf, .avif, .tiff, .bmp, .docx, .icns, .ico, .zip])
    }

    @Test func imageFormatsWithoutAWebPEncoder() {
        #expect(formats(urls("a.gif"), noTools) == [.png, .jpg, .heic, .pdf, .avif, .tiff, .bmp, .docx, .icns, .ico, .zip])
    }

    @Test func pdfFormats() {
        #expect(formats(urls("a.pdf"), noTools) == [.docx, .jpg, .png, .txt, .pptx, .xlsx, .md, .epub, .zip])
    }

    @Test func videoFormatsWithFFmpeg() {
        #expect(formats(urls("a.mov"), allTools) == [.mp4, .gif, .mp3, .m4a, .webm, .mkv, .avi, .wmv, .zip])
        #expect(formats(urls("a.mkv"), allTools) == [.mp4, .mov, .gif, .mp3, .m4a, .webm, .avi, .wmv, .zip])
    }

    @Test func videoFormatsWithoutFFmpegFitOnOnePage() {
        // GIF is made natively, so it stays without ffmpeg.
        #expect(formats(urls("a.mov"), noTools) == [.mp4, .m4a, .gif, .zip])
    }

    @Test func audioFormatsWithFFmpeg() {
        #expect(formats(urls("a.m4a"), allTools) == [.mp3, .wav, .flac, .aiff, .ogg, .opus, .wma, .zip])
        #expect(formats(urls("a.ogg"), allTools) == [.mp3, .m4a, .wav, .flac, .aiff, .opus, .wma, .zip])
    }

    @Test func audioFormatsWithoutFFmpegKeepTheCatalogOrder() {
        #expect(formats(urls("a.mp3"), noTools) == [.m4a, .wav, .aiff, .flac, .zip])
    }

    @Test func otherKindsKeepTheCatalogOrder() {
        let catalog = ConversionCatalog.formats(for: urls("a.docx"), tools: allTools)
        #expect(formats(urls("a.docx"), allTools) == catalog)
    }

    @Test func zipStaysLastAndNothingIsLost() {
        for name in ["a.png", "a.jpg", "a.pdf", "a.mov", "a.mp4", "a.webm", "a.mp3", "a.wav", "a.flac"] {
            let catalog = ConversionCatalog.formats(for: urls(name), tools: allTools)
            let ordered = formats(urls(name), allTools)
            #expect(Set(ordered) == Set(catalog) && ordered.count == catalog.count, "\(name)")
            #expect(ordered.last == .zip, "\(name)")
        }
    }

    @Test func everyCatalogFormatHasAPriority() {
        let sources: [(String, FileKind)] = [
            ("a.png", .image), ("a.gif", .image), ("a.pdf", .pdf),
            ("a.mov", .video), ("a.mkv", .video), ("a.mp3", .audio), ("a.ogg", .audio),
        ]
        for (name, kind) in sources {
            let priority = Set(WheelOrdering.formatsBySource[kind] ?? [])
            for format in ConversionCatalog.formats(for: urls(name), tools: allTools) {
                #expect(priority.contains(format), "\(format) for \(name)")
            }
        }
    }

    @Test func unlistedElementsFollowInTheirOriginalOrder() {
        #expect(WheelOrdering.ordered([5, 1, 9, 2, 7], by: [2, 1]) == [2, 1, 5, 9, 7])
    }
}
