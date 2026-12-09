import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Ported from djnesmith/OpenShelf (e684f12, David NeSmith): set how many
// times a GIF plays.

/// How many times an animated GIF plays.
enum GIFPlays: Hashable, CaseIterable, Identifiable, Sendable {
    case forever, once, twice, threeTimes, fiveTimes

    var id: Self { self }

    var title: String {
        switch self {
        case .forever: "Forever"
        case .once: "Once"
        case .twice: "2×"
        case .threeTimes: "3×"
        case .fiveTimes: "5×"
        }
    }

    /// ImageIO's loop count: how many times it plays in all, 0 for forever.
    /// ImageIO writes the GIF's own repeat count (one fewer) itself, and no
    /// loop block at all for a single play.
    var loopCount: Int {
        switch self {
        case .forever: 0
        case .once: 1
        case .twice: 2
        case .threeTimes: 3
        case .fiveTimes: 5
        }
    }

    /// For the file name: "Loop Forever", "Plays Once", "Plays 3×".
    var suffix: String {
        self == .forever ? "Loop Forever" : "Plays \(title)"
    }

    /// How a GIF that plays `loopCount` times (ImageIO's count) is described:
    /// "plays forever", "plays once", "plays 4×".
    static func describe(loopCount: Int) -> String {
        switch loopCount {
        case 0: "plays forever"
        case 1: "plays once"
        default: "plays \(loopCount)×"
        }
    }
}

enum GIFLoop {
    /// A copy of `url`, every frame and its timing kept, that plays `plays`
    /// times; nil when it already does.
    static func save(_ url: URL, plays: GIFPlays) throws -> URL? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw ConversionError.unreadable(url)
        }
        guard loopCount(of: source) != plays.loopCount else { return nil }
        let count = CGImageSourceGetCount(source)
        let destinationURL = OutputNaming.destination(for: url, suffix: plays.suffix, pathExtension: "gif")
        try SaveError.checkWritable(destinationURL)
        guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw SaveError.diagnose(destinationURL)
        }
        let gif: [CFString: Any] = [kCGImagePropertyGIFLoopCount: plays.loopCount]
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: gif] as CFDictionary)
        for index in 0..<count {
            CGImageDestinationAddImageFromSource(destination, source, index, nil)
        }
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: destinationURL)
            throw SaveError.diagnose(destinationURL)
        }
        return destinationURL
    }

    /// Copies of every GIF in `urls` playing `plays` times; those that
    /// already do are counted, not copied.
    static func save(_ urls: [URL], plays: GIFPlays) throws -> SaveOutcome {
        var saved: [URL] = []
        var unchanged = 0
        for url in urls {
            if let output = try save(url, plays: plays) {
                saved.append(output)
            } else {
                unchanged += 1
            }
        }
        return SaveOutcome(saved: saved, unchanged: unchanged, unchangedLabel: "already \(GIFPlays.describe(loopCount: plays.loopCount))")
    }

    /// How many times `url` plays, as ImageIO counts: 0 for forever, 1 for a
    /// GIF without a loop block, which plays once.
    static func loopCount(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return loopCount(of: source)
    }

    private static func loopCount(of source: CGImageSource) -> Int {
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        return gif?[kCGImagePropertyGIFLoopCount] as? Int ?? 1
    }

    /// Whether every one of `urls` is a GIF, by its name: the Loop tool's files.
    static func areGIFs(_ urls: [URL]) -> Bool {
        !urls.isEmpty && urls.allSatisfy { $0.resolvingSymlinksInPath().pathExtension.lowercased() == "gif" }
    }
}

/// Tools wheel → Loop on GIFs: sets how many times they play.
struct GIFLoopEditor: View {
    static let windowSize = CGSize(width: 420, height: 220)

    let urls: [URL]
    let actions: EditorActions
    @State private var plays = GIFPlays.forever
    @State private var isWorking = false
    private let now: String

    init(urls: [URL], actions: EditorActions) {
        self.urls = urls
        self.actions = actions
        let counts = Set(urls.compactMap(GIFLoop.loopCount(of:)))
        now = counts.count == 1 ? "Now \(GIFPlays.describe(loopCount: counts.first!))" : "Now they play different numbers of times"
    }

    var body: some View {
        EditorChrome(
            title: "Loop",
            primaryTitle: isWorking ? "Saving…" : "Save",
            isPrimaryEnabled: !isWorking,
            actions: actions,
            onReset: { plays = .forever },
            onPrimary: save
        ) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) GIFs")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(now)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                EditorRow(label: "Plays") {
                    Picker("Plays", selection: $plays) {
                        ForEach(GIFPlays.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func save() {
        isWorking = true
        let urls = urls
        let plays = plays
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try GIFLoop.save(urls, plays: plays) }
            }.value
            isWorking = false
            switch result {
            case .success(let outcome): actions.finished(outcome)
            case .failure(let error): actions.failed(error)
            }
        }
    }
}
