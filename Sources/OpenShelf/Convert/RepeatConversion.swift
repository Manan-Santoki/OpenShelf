import Foundation
import Observation

/// The last conversion someone chose, for Repeat Last Conversion to do again
/// to other files. Kept until OpenShelf quits.
@MainActor
@Observable
final class RepeatConversion {
    static let shared = RepeatConversion()

    struct Choice: Equatable {
        var format: OutputFormat
        /// What was picked for that conversion alone (⌥ on a wedge); nil to
        /// go by Settings → Output, as it is when repeating.
        var settings: OutputSettings?
        /// Likewise whether the result was to go on the clipboard too.
        var copies: Bool?
    }

    var last: Choice?

    var menuTitle: String {
        guard let last else { return "Repeat Last Conversion" }
        return "Repeat Last Conversion: \(last.format.title)"
    }

    /// Whether repeating is possible, and for which of the selected files.
    enum Plan: Equatable {
        /// `skipped` files can't be converted to that format, or are in it already.
        case convert([URL], Choice, skipped: Int)
        case refuse(Toast)
    }

    func plan(for urls: [URL], tools: ExternalTools) -> Plan {
        guard let last else {
            return .refuse(Toast(systemImage: "arrow.clockwise", title: "Nothing to repeat yet", subtitle: "Convert a file first"))
        }
        let files = urls.filter { ConversionCatalog.formats(for: $0, tools: tools).contains(last.format) }
        guard !files.isEmpty else {
            let title = last.format == .extract ? "Nothing to unzip" : "Can’t convert to \(last.format.title)"
            return .refuse(Toast(systemImage: "nosign", title: title, subtitle: urls.count == 1 ? urls[0].lastPathComponent : "None of the \(urls.count) files selected"))
        }
        return .convert(files, last, skipped: urls.count - files.count)
    }
}
