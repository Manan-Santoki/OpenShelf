import Foundation

/// Tools left off the Tools wheel, chosen for each kind of file in
/// Settings → Wheels, so a wheel only offers what someone uses.
///
/// Only the wheel changes: Watched Folders still run a hidden tool. A wheel
/// never loses its last tool to hiding: when every one it would show is
/// hidden, it shows them all.
struct HiddenWheelTools: Equatable, Sendable {
    /// The kinds of file whose Tools wheel can be trimmed, in Settings' order.
    static let kinds: [FileKind] = [.image, .pdf, .video, .audio]

    /// Every tool `kind`'s Tools wheel can offer, in wheel order.
    /// `FileTool.available` decides which of them some files actually get.
    static func choices(for kind: FileKind) -> [FileTool] {
        switch kind {
        case .image: WheelOrdering.imageTools
        case .pdf: [.combinePDF, .organizePages, .splitPDF, .pdfImages, .compressPDF, .pdfMetadata, .ocr]
        case .video: WheelOrdering.videoTools
        case .audio: WheelOrdering.audioTools
        default: []
        }
    }

    private(set) var tools: [FileKind: Set<FileTool>] = [:]

    /// Hidden tools, over every kind.
    var count: Int {
        tools.values.reduce(0) { $0 + $1.count }
    }

    func isHidden(_ tool: FileTool, for kind: FileKind) -> Bool {
        tools[kind]?.contains(tool) ?? false
    }

    /// Whether `tool` may be hidden for `kind`: not when it's the last of
    /// `kind`'s choices still shown.
    func canHide(_ tool: FileTool, for kind: FileKind) -> Bool {
        let shown = Self.choices(for: kind).filter { !isHidden($0, for: kind) }
        return shown != [tool] && Self.choices(for: kind).contains(tool)
    }

    /// Hides or shows `tool` on `kind`'s wheel. Tools that aren't a choice
    /// for `kind`, or the last one shown, stay as they are.
    mutating func setHidden(_ hidden: Bool, _ tool: FileTool, for kind: FileKind) {
        if hidden {
            guard canHide(tool, for: kind) else { return }
            tools[kind, default: []].insert(tool)
        } else {
            tools[kind]?.remove(tool)
            if tools[kind]?.isEmpty == true { tools[kind] = nil }
        }
    }

    /// `available` (from `FileTool.available`) without the tools hidden for
    /// any of `urls`' kinds, unless that would leave none.
    func filter(_ available: [FileTool], for urls: [URL]) -> [FileTool] {
        guard !tools.isEmpty else { return available }
        let kinds = Set(urls.map { FileKind(url: $0) })
        let shown = available.filter { tool in !kinds.contains { isHidden(tool, for: $0) } }
        return shown.isEmpty ? available : shown
    }

    // MARK: Storing

    /// A tool's name in storage: its case name, e.g. "removeBackground".
    private static func storageName(_ tool: FileTool) -> String {
        String(describing: tool)
    }

    /// JSON, as kept in UserDefaults: {"image": ["edit", "removeBackground"]}.
    var stored: String {
        var object: [String: [String]] = [:]
        for (kind, hidden) in tools {
            guard let key = kind.storageKey else { continue }
            object[key] = hidden.map(Self.storageName).sorted()
        }
        guard let data = try? JSONEncoder().encode(object) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Nothing stored, or something unreadable, hides nothing. Unknown kinds
    /// and tools, and tools that aren't a kind's choices, are dropped; so is
    /// a kind with every choice hidden.
    static func decode(_ stored: String?) -> HiddenWheelTools {
        guard let stored, let object = try? JSONDecoder().decode([String: [String]].self, from: Data(stored.utf8)) else {
            return HiddenWheelTools()
        }
        var result = HiddenWheelTools()
        for kind in kinds {
            guard let key = kind.storageKey, let names = object[key] else { continue }
            let choices = choices(for: kind)
            let hidden = Set(choices.filter { names.contains(storageName($0)) })
            if !hidden.isEmpty, hidden.count < choices.count {
                result.tools[kind] = hidden
            }
        }
        return result
    }
}
