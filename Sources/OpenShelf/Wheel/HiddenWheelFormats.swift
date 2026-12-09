import Foundation

/// Formats left off the Convert wheel, chosen for each kind of file in
/// Settings → Wheels, so a wheel only offers what someone uses.
///
/// Only the wheel changes: Shortcuts and Watched Folders still convert to a
/// hidden format. ZIP (and UNZIP and the other archives) can't be hidden, and a
/// wheel never loses its last conversion to hiding: when every one it would
/// show is hidden, it shows them all.
struct HiddenWheelFormats: Equatable, Sendable {
    /// The kinds of file whose Convert wheel can be trimmed, in Settings' order.
    static let kinds: [FileKind] = [.image, .pdf, .document, .spreadsheet, .presentation, .video, .audio, .subtitle, .ebook]

    /// Every format `kind`'s Convert wheel can offer with every tool
    /// installed, in wheel order, but ZIP, which always stays.
    /// `ConversionCatalog` decides which of them a file actually gets.
    static func choices(for kind: FileKind) -> [OutputFormat] {
        if let ordered = WheelOrdering.formatsBySource[kind] {
            return ordered.filter { $0 != .zip }
        }
        return switch kind {
        // Pages documents become pictures of their pages too.
        case .document: [.pdf, .docx, .txt, .md, .epub, .html, .rtf, .odt, .pages, .jpg, .png]
        case .spreadsheet: [.xlsx, .csv, .tsv, .pdf, .ods, .numbers, .jpg, .png]
        case .presentation: [.pdf, .jpg, .png, .pptx, .key]
        case .subtitle: [.txt, .srt, .vtt, .ass, .ttml]
        default: []
        }
    }

    /// Formats that always stay, whatever is stored.
    static let alwaysShown = Set(ConversionCatalog.archiveFormats + [.extract])

    private(set) var formats: [FileKind: Set<OutputFormat>] = [:]

    /// Hidden formats, over every kind.
    var count: Int {
        formats.values.reduce(0) { $0 + $1.count }
    }

    func isHidden(_ format: OutputFormat, for kind: FileKind) -> Bool {
        formats[kind]?.contains(format) ?? false
    }

    /// Whether `format` may be hidden for `kind`: not when it's the last of
    /// `kind`'s choices still shown.
    func canHide(_ format: OutputFormat, for kind: FileKind) -> Bool {
        let shown = Self.choices(for: kind).filter { !isHidden($0, for: kind) }
        return shown != [format] && Self.choices(for: kind).contains(format)
    }

    /// Hides or shows `format` on `kind`'s wheel. Formats that aren't a
    /// choice for `kind`, or the last one shown, stay as they are.
    mutating func setHidden(_ hidden: Bool, _ format: OutputFormat, for kind: FileKind) {
        if hidden {
            guard canHide(format, for: kind) else { return }
            formats[kind, default: []].insert(format)
        } else {
            formats[kind]?.remove(format)
            if formats[kind]?.isEmpty == true { formats[kind] = nil }
        }
    }

    /// `catalog` (from `ConversionCatalog`) for files of `kinds`, without the
    /// formats hidden for any of them, unless that would leave nothing but
    /// ZIP and the like.
    func filter(_ catalog: [OutputFormat], kinds: Set<FileKind>) -> [OutputFormat] {
        let shown = catalog.filter { format in
            Self.alwaysShown.contains(format) || !kinds.contains { isHidden(format, for: $0) }
        }
        let converts = { (list: [OutputFormat]) in list.contains { !Self.alwaysShown.contains($0) } }
        return converts(shown) || !converts(catalog) ? shown : catalog
    }

    func filter(_ catalog: [OutputFormat], for urls: [URL]) -> [OutputFormat] {
        guard !formats.isEmpty else { return catalog }
        return filter(catalog, kinds: Set(urls.map { FileKind(url: $0) }))
    }

    // MARK: Storing

    /// JSON, as kept in UserDefaults: {"image": ["avif", "bmp"]}.
    var stored: String {
        var object: [String: [String]] = [:]
        for (kind, hidden) in formats {
            guard let key = kind.storageKey else { continue }
            object[key] = hidden.map(\.rawValue).sorted()
        }
        guard let data = try? JSONEncoder().encode(object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Nothing stored, or something unreadable, hides nothing. Unknown kinds
    /// and formats, and formats that aren't a kind's choices, are dropped;
    /// so is a kind with every choice hidden.
    static func decode(_ stored: String?) -> HiddenWheelFormats {
        guard let stored, let object = try? JSONDecoder().decode([String: [String]].self, from: Data(stored.utf8)) else {
            return HiddenWheelFormats()
        }
        var result = HiddenWheelFormats()
        for kind in kinds {
            guard let key = kind.storageKey, let names = object[key] else { continue }
            let choices = choices(for: kind)
            let hidden = Set(names.compactMap(OutputFormat.init(rawValue:))).intersection(choices)
            if !hidden.isEmpty, hidden.count < choices.count {
                result.formats[kind] = hidden
            }
        }
        return result
    }
}

extension FileKind {
    /// The name `HiddenWheelFormats` stores the kind under, for those listed.
    var storageKey: String? {
        switch self {
        case .image: "image"
        case .pdf: "pdf"
        case .document: "document"
        case .spreadsheet: "spreadsheet"
        case .presentation: "presentation"
        case .video: "video"
        case .audio: "audio"
        case .subtitle: "subtitle"
        case .ebook: "ebook"
        case .archive, .folder, .other: nil
        }
    }

    /// Settings → Wheels' name for files of this kind.
    var pluralTitle: String {
        switch self {
        case .image: "Images"
        case .pdf: "PDFs"
        case .document: "Documents"
        case .spreadsheet: "Spreadsheets"
        case .presentation: "Presentations"
        case .video: "Videos"
        case .audio: "Audio"
        case .subtitle: "Subtitles"
        case .ebook: "Books"
        case .archive: "Archives"
        case .folder: "Folders"
        case .other: "Other files"
        }
    }
}
