import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

extension PDFTools {
    // MARK: Pages as images

    /// The resolutions offered, in dots per inch.
    static let imageResolutions: [Double] = [72, 150, 300, 600]
    /// The Convert wheel's PDF → PNG/JPG resolution, so both agree by default.
    static let usualImageResolution = 300.0

    /// The pages in `text` ("1-3, 7"; empty for all), 0-based, each once and
    /// in order, read with Split's parser (`ranges`). With a `rangeLimit`
    /// (the longest of several PDFs), pages are read up to it and cut to
    /// this PDF's: "2-9" is pages 2-4 of a 4-page PDF.
    static func selectedPages(_ text: String, pageCount: Int, rangeLimit: Int? = nil) -> Result<[Int], RangeError> {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return .success(Array(0..<max(pageCount, 0))) }
        return ranges(text, pageCount: max(rangeLimit ?? pageCount, pageCount)).map { groups in
            Set(groups.joined()).filter { $0 < pageCount }.sorted()
        }
    }

    /// "Page 3" for the page at index 2, as in "Report Page 3.png".
    static func pageImageSuffix(_ index: Int) -> String {
        "Page \(index + 1)"
    }

    /// "png", or "jpg" as the Convert wheel and Still Frame name JPEGs.
    static func pageImageExtension(_ type: UTType) -> String {
        type == .jpeg ? "jpg" : "png"
    }

    /// The JPEG quality for page images: Settings → Output's JPEG quality,
    /// as the Convert wheel's PDF → JPG uses, or its usual for PDF pages.
    static func pageImageQuality(_ settings: OutputSettings) -> Double {
        settings.image.pageQuality ?? OutputSettings.Image.usualPageQuality
    }

    /// Saves each of `pages` (0-based) beside `url` as "<name> Page N.png"
    /// (or .jpg) at `dpi`. Pages are drawn and written one at a time, so a
    /// long PDF at 600 dpi holds a single page in memory, and pages too big
    /// for memory at `dpi` are drawn smaller (`PDFConversion.pixelSize`).
    /// - Parameter progress: Reported 0...1 as each page is written.
    static func savePageImages(
        of url: URL,
        pages: [Int],
        as type: UTType,
        dpi: Double,
        quality: Double = OutputSettings.Image.usualPageQuality,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> [URL] {
        let work = Task.detached(priority: .userInitiated) {
            try savePageImagesNow(of: url, pages: pages, as: type, dpi: dpi, quality: quality, progress: progress)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    static func savePageImagesNow(
        of url: URL,
        pages: [Int],
        as type: UTType,
        dpi: Double,
        quality: Double = OutputSettings.Image.usualPageQuality,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) throws -> [URL] {
        guard !pages.isEmpty else { throw PDFToolError.nothingToSave }
        let document = try open(url)
        var saved: [URL] = []
        for (position, index) in pages.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index),
                      let image = PDFConversion.renderPage(page, dpi: dpi)
                else {
                    throw ConversionError.failed("Page \(index + 1) of “\(url.lastPathComponent)” couldn’t be drawn.")
                }
                // Recorded so the image prints at the page's size; less than
                // `dpi` when the page had to be drawn smaller.
                let width = PDFConversion.displaySize(of: page).width
                let drawnDPI = width > 0 ? Double(image.width) * 72 / width : dpi
                let destination = OutputNaming.destination(
                    for: url, suffix: pageImageSuffix(index), pathExtension: pageImageExtension(type)
                )
                try EditableImage.write(
                    image, to: destination, type: type, quality: quality,
                    metadata: [kCGImagePropertyDPIWidth: drawnDPI, kCGImagePropertyDPIHeight: drawnDPI]
                )
                saved.append(destination)
            }
            progress(Double(position + 1) / Double(pages.count))
        }
        return saved
    }
}

/// The "Images" tool: chosen pages of a PDF saved as PNG or JPEG at a chosen
/// resolution. Given several PDFs, a filmstrip moves between them, and one
/// page list can apply to all of them or each can have its own. The Convert
/// wheel's PDF → PNG/JPG still saves every page at 300 dpi.
struct PDFImagesEditor: View {
    static func windowSize(for count: Int) -> CGSize {
        // The filmstrip takes the place of the file header.
        CGSize(width: 440, height: count > 1 ? 400 + EditorFilmstrip.height - 44 : 400)
    }

    let urls: [URL]
    let actions: EditorActions

    @State private var index = 0
    /// Each PDF's pages, as typed; empty is every page.
    @State private var pageTexts: [String]
    /// One page list for every PDF, each as far as its pages go.
    @State private var sameForAll = true
    @State private var format = UTType.png
    @State private var dpi = PDFTools.usualImageResolution
    @State private var batch = MediaBatchExport()
    private let pageSizes: [[CGSize]]
    private let locked: [Bool]
    private let thumbnails: [CGImage]

    init(urls: [URL], actions: EditorActions) {
        self.urls = urls
        self.actions = actions
        let documents = urls.map(PDFDocument.init(url:))
        locked = documents.map { $0?.isLocked ?? false }
        pageSizes = documents.map { document in
            guard let document, !document.isLocked else { return [] }
            return (0..<document.pageCount).map { document.page(at: $0).map(PDFConversion.displaySize) ?? .zero }
        }
        thumbnails = urls.count > 1 ? urls.map { PDFTools.firstPageThumbnail(of: $0) } : []
        _pageTexts = State(initialValue: Array(repeating: "", count: urls.count))
    }

    private var isBatch: Bool { urls.count > 1 }
    private var pageCounts: [Int] { pageSizes.map(\.count) }
    private var pageCount: Int { pageCounts[index] }
    private var isWorking: Bool { batch.progress != nil }

    /// The shown PDF's pages. With Same for All on, typing changes every PDF's.
    private var pageText: Binding<String> {
        Binding {
            pageTexts[index]
        } set: { text in
            if isBatch && sameForAll {
                pageTexts = pageTexts.map { _ in text }
            } else {
                pageTexts[index] = text
            }
        }
    }

    /// While one list covers every PDF, pages go up to the longest one; kept
    /// when Same for All is turned off, as in Split.
    private var pageLimit: Int {
        isBatch ? pageCounts.max() ?? 0 : pageCount
    }

    private func selection(_ index: Int) -> Result<[Int], PDFTools.RangeError> {
        PDFTools.selectedPages(pageTexts[index], pageCount: pageCounts[index], rangeLimit: isBatch ? pageLimit : nil)
    }

    /// PDFs with pages to save; the rest are left out.
    private var edited: [Bool] {
        urls.indices.map { index in
            guard !locked[index], let pages = try? selection(index).get() else { return false }
            return !pages.isEmpty
        }
    }

    private var editedCount: Int { edited.filter { $0 }.count }

    /// Images saved from every PDF with pages to save.
    private var imageCount: Int {
        urls.indices.filter { edited[$0] }.reduce(0) { $0 + ((try? selection($1).get().count) ?? 0) }
    }

    private var quality: Double { PDFTools.pageImageQuality(Preferences.shared.output) }

    var body: some View {
        EditorChrome(
            title: "Save Pages as Images",
            primaryTitle: primaryTitle,
            isPrimaryEnabled: !isWorking && imageCount > 0,
            actions: actions,
            onReset: reset,
            onPrimary: save
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if isBatch {
                    EditorFilmstrip(
                        thumbnails: thumbnails,
                        names: urls.map(\.lastPathComponent),
                        selection: $index,
                        edited: edited,
                        sameForAll: $sameForAll,
                        placeholder: "doc",
                        itemName: "PDF"
                    )
                    .onChange(of: sameForAll) { _, isOn in
                        // Turning it on gives every PDF the shown one's pages.
                        if isOn { pageText.wrappedValue = pageTexts[index] }
                    }
                } else {
                    PDFFileHeader(url: urls[0], detail: pageCount == 1 ? "1 page" : "\(pageCount) pages")
                }

                EditorRow(label: "Pages") {
                    TextField("Pages", text: pageText, prompt: Text("All, or e.g. 1-3, \(min(max(pageLimit, 1), 7))"))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Pages")
                }
                EditorRow(label: "Format") {
                    Picker("Format", selection: $format) {
                        Text("PNG").tag(UTType.png)
                        Text("JPEG").tag(UTType.jpeg)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                EditorRow(label: "Resolution") {
                    Picker("Resolution", selection: $dpi) {
                        ForEach(PDFTools.imageResolutions, id: \.self) { Text("\(Int($0)) dpi").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Text(format == .jpeg
                    ? "JPEG quality \(Int((quality * 100).rounded()))%, from Settings → Output."
                    : "PNG keeps every pixel. Saved beside the PDF.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                summary
                if let progress = batch.progress {
                    MediaExportProgress(progress: progress, detail: batch.detail)
                }
                Spacer(minLength: 0)
            }
        }
        .onDisappear { batch.cancel() }
    }

    private var primaryTitle: String {
        if isWorking { return "Saving…" }
        switch imageCount {
        case 0: return "Save Images"
        case 1: return "Save 1 Image"
        default: return "Save \(imageCount) Images"
        }
    }

    @ViewBuilder private var summary: some View {
        HStack(spacing: 8) {
            if locked[index] {
                Label("This PDF is password-protected.", systemImage: "lock")
                    .foregroundStyle(.orange)
            } else {
                switch selection(index) {
                case .success(let pages) where pages.isEmpty:
                    Label(pageCount == 1 ? "Left out: it has 1 page" : "Left out: it has \(pageCount) pages", systemImage: "equal.circle")
                        .foregroundStyle(.secondary)
                case .success(let pages):
                    Label(sizeLine(pages), systemImage: "photo.on.rectangle.angled")
                        .foregroundStyle(.primary)
                case .failure(let error):
                    Label(error.message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 0)
            if isBatch {
                Text(imageCount == 1 ? "1 image in all" : "\(imageCount) images in all")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.05)))
    }

    /// "3 images · page 1 is 2550 × 3300 px".
    private func sizeLine(_ pages: [Int]) -> String {
        let count = pages.count == 1 ? "1 image" : "\(pages.count) images"
        guard let first = pages.first else { return count }
        let pageSize = pageSizes[index][first]
        let pixels = PDFConversion.pixelSize(of: pageSize, dpi: dpi)
        let reduced = pixels.width < (pageSize.width * dpi / 72).rounded() ? ", made smaller to fit" : ""
        return "\(count) · page \(first + 1) is \(Int(pixels.width)) × \(Int(pixels.height)) px\(reduced)"
    }

    private func reset() {
        pageText.wrappedValue = ""
        format = .png
        dpi = PDFTools.usualImageResolution
    }

    private func save() {
        let jobs = urls.indices.filter { edited[$0] }.map { (url: urls[$0], pages: (try? selection($0).get()) ?? []) }
        guard !jobs.isEmpty else { return }
        // PDFs that are password-protected, too short for the pages or given
        // pages with a problem are left out.
        let outcome = SaveOutcome(saved: [], unchanged: urls.count - jobs.count, savedLabel: "saved", unchangedLabel: "left out")
        let type = format
        let dpi = dpi
        let quality = quality
        batch.start(jobs.count, outcome: outcome, actions: actions) { index, progress in
            try await PDFTools.savePageImages(
                of: jobs[index].url, pages: jobs[index].pages, as: type, dpi: dpi, quality: quality, progress: progress
            )
        }
    }
}
