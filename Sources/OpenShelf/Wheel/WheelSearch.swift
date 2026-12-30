import Foundation

/// A wedge search can find, from anywhere the open wheel leads.
struct WheelSearchCandidate: Hashable {
    let item: WheelItem
    /// The wheels it sits under, for the label: ["Lines", "Order"].
    var path: [String] = []

    /// "Sort Natural · Lines › Order".
    var label: String {
        path.isEmpty ? item.title : "\(item.title) · \(path.joined(separator: " › "))"
    }
}

/// Fuzzy search over a wheel's wedges: letters in order, not necessarily
/// together, scoring word starts and runs higher. Pure, so it is tested
/// without a wheel.
enum WheelSearch {
    /// The matches for `query`, best first. Ties go to the more recently
    /// used wedge (`recent`, newest first), then to catalogue order.
    static func results(for query: String, in candidates: [WheelSearchCandidate], recent: [WheelCommand] = []) -> [WheelSearchCandidate] {
        let scored = candidates.enumerated().compactMap { offset, candidate -> (WheelSearchCandidate, Int, Int)? in
            guard let score = score(query, candidate) else { return nil }
            return (candidate, score, offset)
        }
        func recency(_ candidate: WheelSearchCandidate) -> Int {
            recent.firstIndex(of: candidate.item.command) ?? Int.max
        }
        return scored.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            let (ra, rb) = (recency(a.0), recency(b.0))
            if ra != rb { return ra < rb }
            return a.2 < b.2
        }.map(\.0)
    }

    /// A candidate's score: its title, or one of its keywords a little lower.
    /// Every word of the query has to match.
    static func score(_ query: String, _ candidate: WheelSearchCandidate) -> Int? {
        let words = fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return nil }
        let targets = [(candidate.item.title, 0)] + keywords(for: candidate.item.command).map { ($0, 3) }
        var total = 0
        for word in words {
            let best = targets.compactMap { target, penalty in score(word, in: fold(target)).map { $0 - penalty } }.max()
            guard let best else { return nil }
            total += best
        }
        return total
    }

    /// How well `query`'s letters, in order, match `text` (both folded), or
    /// nil if they don't all appear.
    static func score(_ query: String, in text: String) -> Int? {
        let query = Array(query), text = Array(text)
        guard !query.isEmpty else { return nil }
        // Jumping to word starts can skip past letters a plain match needs
        // ("ram" in "Frame Rate"), so try both ways and keep the better.
        let scores = [true, false].compactMap { score(query, in: text, preferWordStarts: $0) }
        return scores.max()
    }

    private static func score(_ query: [Character], in text: [Character], preferWordStarts: Bool) -> Int? {
        var score = 0
        var position = 0
        var previous = -2
        for letter in query {
            // Prefer the letter where a word starts, if it comes before the next plain one would.
            let plain = (position..<text.count).first { text[$0] == letter }
            guard let plain else { return nil }
            let wordStart = preferWordStarts ? (position..<text.count).first { text[$0] == letter && isWordStart(text, $0) } : nil
            let found = (wordStart != nil && plain != previous + 1) ? wordStart! : plain
            if found == previous + 1 { score += 5 }
            if isWordStart(text, found) { score += 8 }
            score -= min(found - position, 5)
            previous = found
            position = found + 1
        }
        if text.starts(with: query) { score += 15 }
        return score
    }

    /// Lower case without accents, so "e" finds "É" and "Ç".
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func isWordStart(_ text: [Character], _ index: Int) -> Bool {
        index == 0 || !(text[index - 1].isLetter || text[index - 1].isNumber)
    }

    /// Other words people type for a wedge: a format's file extension and
    /// its common other names, and what the Share menu offers.
    static func keywords(for command: WheelCommand) -> [String] {
        switch command {
        case .convert(let format):
            [format.fileExtension, format == .jpg ? "jpeg" : nil, format == .md ? "markdown" : nil, format == .icns || format == .ico ? "icon" : nil].compactMap { $0 }
        // Share opens the menu that holds these, so typing one finds it.
        case .action(.share): ["AirDrop", "Messages", "Mail"]
        case .tool(.metadata), .tool(.cleanMetadata): ["EXIF", "GPS", "Location"]
        case .action, .tool, .splitImage: []
        }
    }
}

/// What has been typed into the wheel's search, and whether it is all
/// selected (after ⌘F), so the next letter replaces it.
struct WheelSearchQuery: Equatable {
    private(set) var text = ""
    private(set) var isAllSelected = false

    var isEmpty: Bool { text.isEmpty }

    mutating func type(_ characters: String) {
        text = isAllSelected ? characters : text + characters
        isAllSelected = false
    }

    /// Deletes the last character, or all of it when selected.
    mutating func deleteBackward() {
        if isAllSelected { text = "" } else if !text.isEmpty { text.removeLast() }
        isAllSelected = false
    }

    mutating func selectAll() {
        isAllSelected = !text.isEmpty
    }

    /// Whether typing `characters` adds to a search: letters, digits and a
    /// few marks that appear in tool names. Starting one needs a letter or digit.
    static func accepts(_ characters: String, starting: Bool) -> Bool {
        guard characters.count == 1, let character = characters.first else { return false }
        if character.isLetter || character.isNumber { return true }
        return !starting && " -_.→".contains(character)
    }
}
