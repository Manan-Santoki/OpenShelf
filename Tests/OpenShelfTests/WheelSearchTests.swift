import AppKit
import Carbon.HIToolbox
import Testing
@testable import OpenShelf

// Adapted from David NeSmith's WheelSearchTests (djnesmith/OpenShelf 3c6eae9).
// His fork searches a text wheel with sub-wheels that OpenShelf doesn't have,
// so these cases search the file wheels (Convert, Tools, Actions) instead.

/// Every file wheel's wedges, as a keyboard wheel would offer them.
private enum FileWheels {
    static let formats: [WheelItem] = [.pdf, .docx, .png, .jpg, .txt, .rtf, .html, .md, .epub, .odt, .tgz].map(WheelItem.convert)
    static let tools: [WheelItem] = [.compress, .crop, .resize, .ocr, .removeBackground].map(WheelItem.tool)
    static let actions: [WheelItem] = FileAction.allCases.map(WheelItem.action)

    static func items(_ kind: WheelKind) -> [WheelItem] {
        switch kind {
        case .convert: formats
        case .tools: tools
        case .actions: actions
        }
    }

    static var candidates: [WheelSearchCandidate] {
        WheelCycle.order.flatMap { kind in items(kind).map { WheelSearchCandidate(item: $0, path: [kind.shortTitle]) } }
    }
}

struct WheelSearchTests {
    private func titles(_ query: String, recent: [WheelCommand] = []) -> [String] {
        WheelSearch.results(for: query, in: FileWheels.candidates, recent: recent).map(\.item.title)
    }

    @Test(arguments: [
        ("do", "DOCX"),
        ("docx", "DOCX"),
        ("jpeg", "JPG"),
        ("markdown", "MD"),
        ("tar.gz", "TAR.GZ"),
        ("cp", "Copy Path"),
        ("rbg", "Remove BG"),
        ("air", "Share"),
        ("mail", "Share"),
        ("PNG", "PNG"),
    ])
    func bestMatchComesFirst(query: String, expected: String) {
        #expect(titles(query).first == expected, "\(titles(query).prefix(3))")
    }

    @Test func everyWordMustMatch() {
        #expect(titles("copy path") == ["Copy Path"])
        #expect(titles("zzz").isEmpty)
        #expect(titles("").isEmpty)
    }

    @Test func lettersTogetherInATitleAlwaysMatch() {
        for (query, title) in [("ram", "frame rate"), ("py", "copy path"), ("lank", "remove blank lines")] {
            #expect(WheelSearch.score(query, in: title) != nil, "\(query) in \(title)")
        }
    }

    /// The scoring rules, one at a time: a run of letters, a word start, a prefix.
    @Test func scoringRewardsRunsWordStartsAndPrefixes() {
        #expect(WheelSearch.score("ab", in: "xab") == 4)      // gap of 1 (-1), then a run (+5)
        #expect(WheelSearch.score("c", in: "x case") == 6)    // gap of 2 (-2), word start (+8)
        #expect(WheelSearch.score("c", in: "abcdefg c") == 3) // skips to the word start; gap capped (-5)
        #expect(WheelSearch.score("ab", in: "abc") == 28)     // word start, run, prefix (+15)
        #expect(WheelSearch.score("ba", in: "abc") == nil)
        #expect(WheelSearch.score("", in: "abc") == nil)
    }

    @Test func accentsAndCaseFold() {
        let candidates = [WheelSearchCandidate(item: WheelItem(command: .action(.copyPath), title: "Résumé Écrit", systemImage: nil))]
        #expect(WheelSearch.results(for: "resume ec", in: candidates).count == 1)
    }

    @Test func tiesGoToRecentThenCatalogueOrder() {
        // Two Compress wedges (images, PDFs) score the same; catalogue order, then recency, decides.
        let candidates = [WheelItem.tool(.compress), .tool(.compressPDF)].map { WheelSearchCandidate(item: $0, path: ["Tools"]) }
        #expect(WheelSearch.score("comp", candidates[0]) == WheelSearch.score("comp", candidates[1]))
        #expect(WheelSearch.results(for: "comp", in: candidates).map(\.item) == [.tool(.compress), .tool(.compressPDF)])
        let ranked = WheelSearch.results(for: "comp", in: candidates, recent: [.tool(.compressPDF)])
        #expect(ranked.map(\.item) == [.tool(.compressPDF), .tool(.compress)])
    }

    @Test func labelsNameTheWheelAResultIsOn() {
        let compress = FileWheels.candidates.first { $0.item == .tool(.compress) }
        #expect(compress?.label == "Compress · Tools")
        #expect(WheelSearchCandidate(item: .convert(.pdf)).label == "PDF")
    }

    @Test func queryTypingSelectAllAndBackspace() {
        var query = WheelSearchQuery()
        query.type("s")
        query.type("o")
        #expect(query.text == "so")
        query.selectAll()
        #expect(query.isAllSelected)
        query.type("u")
        #expect(query.text == "u" && !query.isAllSelected)
        query.deleteBackward()
        #expect(query.isEmpty)
        query.selectAll()
        #expect(!query.isAllSelected)
        query.type("ab")
        query.selectAll()
        query.deleteBackward()
        #expect(query.isEmpty)
    }

    @Test func whatStartsAndContinuesASearch() {
        #expect(WheelSearchQuery.accepts("a", starting: true))
        #expect(WheelSearchQuery.accepts("7", starting: true))
        #expect(WheelSearchQuery.accepts("é", starting: true))
        #expect(!WheelSearchQuery.accepts(" ", starting: true))
        #expect(WheelSearchQuery.accepts(" ", starting: false))
        #expect(!WheelSearchQuery.accepts("\r", starting: false))
        #expect(!WheelSearchQuery.accepts("\u{1B}", starting: false))
        #expect(!WheelSearchQuery.accepts("", starting: true))
    }
}

/// The search driven through the wheel's own key handling, with key events
/// made in the test; nothing is sent to any app.
@MainActor
struct WheelSearchKeyTests {
    private func key(_ text: String, _ keyCode: Int, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(keyCode)
        )!
    }

    private func type(_ text: String, into controller: WheelController) {
        for character in text { #expect(controller.handleKey(key(String(character), kVK_ANSI_A))) }
    }

    /// Opens a keyboard wheel for a file, on Convert, with every file wheel to search.
    private func openFileWheel(_ controller: WheelController) -> [WheelItem] {
        controller.itemsProvider = { kind, _ in FileWheels.items(kind) }
        #expect(controller.presentForKeyboard(urls: [URL(fileURLWithPath: "/tmp/a.pdf")], at: NSPoint(x: 400, y: 400)))
        return controller.model.items
    }

    @Test func typingStartsASearchAndReturnRunsTheTopMatch() {
        let controller = WheelController()
        var ran: [WheelItem] = []
        controller.onDrop = { item, _, _, _ in ran.append(item) }
        let items = openFileWheel(controller)
        defer { controller.endKeyboardMode(hidingWheel: true) }
        #expect(items == FileWheels.formats)

        type("do", into: controller)
        #expect(controller.model.search?.text == "do")
        #expect(controller.model.items.first == .convert(.docx))
        #expect(controller.model.highlightedSlot == 0)
        #expect(controller.model.searchLabels[.convert(.docx)] == "DOCX · Convert")
        #expect(controller.model.searchResultLabel == "DOCX · Convert")

        #expect(controller.handleKey(key("\r", kVK_Return)))
        #expect(ran == [.convert(.docx)])
        #expect(controller.recentCommands.first == .convert(.docx))
    }

    @Test func arrowsAndCommandNumbersPickAmongMatches() {
        let controller = WheelController()
        var ran: [WheelItem] = []
        controller.onDrop = { item, _, _, _ in ran.append(item) }
        _ = openFileWheel(controller)
        defer { controller.endKeyboardMode(hidingWheel: true) }
        type("c", into: controller)
        let matches = controller.model.items
        #expect(matches.count > 2)
        #expect(controller.handleKey(key("", kVK_RightArrow)))
        #expect(controller.model.highlightedSlot == 1)
        #expect(controller.handleKey(key("3", kVK_ANSI_3, .command)))
        #expect(ran == [matches[2]])
    }

    @Test func backspaceToEmptyAndEscRestoreTheWheel() {
        let controller = WheelController()
        let items = openFileWheel(controller)
        defer { controller.endKeyboardMode(hidingWheel: true) }

        type("cr", into: controller)
        #expect(controller.model.items != items)
        #expect(controller.handleKey(key("", kVK_Delete)))
        #expect(controller.model.search?.text == "c")
        #expect(controller.handleKey(key("", kVK_Delete)))
        #expect(controller.model.search == nil)
        #expect(controller.model.items == items)

        type("zzz", into: controller)
        #expect(controller.model.items.isEmpty)
        #expect(controller.model.highlightedSlot == nil)
        #expect(controller.model.searchResultLabel == "No tool matches")
        // First Esc leaves the search; the wheel stays open.
        #expect(controller.handleKey(key("\u{1B}", kVK_Escape)))
        #expect(controller.model.search == nil)
        #expect(controller.model.items == items)
        #expect(controller.isInKeyboardMode)
        // The second closes it.
        #expect(controller.handleKey(key("\u{1B}", kVK_Escape)))
        #expect(!controller.isInKeyboardMode)
    }

    @Test func commandFOpensTheBarThenSelectsWhatItHolds() {
        let controller = WheelController()
        let items = openFileWheel(controller)
        defer { controller.endKeyboardMode(hidingWheel: true) }

        #expect(controller.handleKey(key("f", kVK_ANSI_F, .command)))
        #expect(controller.model.search == WheelSearchQuery())
        #expect(controller.model.items == items)

        type("docx", into: controller)
        #expect(controller.handleKey(key("f", kVK_ANSI_F, .command)))
        #expect(controller.model.search?.isAllSelected == true)
        type("oc", into: controller)
        #expect(controller.model.search?.text == "oc")
        #expect(controller.model.items.first == .tool(.ocr))
    }

    @Test func escapeAfterASearchRestoresTheHighlightAndPage() {
        let controller = WheelController()
        let items = openFileWheel(controller)
        defer { controller.endKeyboardMode(hidingWheel: true) }
        // Eleven formats: the wheel has a second page, reached through More.
        #expect(controller.model.pageCount > 1)
        #expect(controller.handleKey(key("0", kVK_ANSI_0, .command)))
        #expect(controller.model.page == 1)
        #expect(controller.handleKey(key("", kVK_RightArrow)))
        let highlight = controller.model.highlightedSlot
        type("re", into: controller)
        #expect(controller.model.highlightedSlot == 0)
        #expect(controller.model.page == 0)
        #expect(controller.handleKey(key("\u{1B}", kVK_Escape)))
        #expect(controller.model.items == items)
        #expect(controller.model.page == 1)
        #expect(controller.model.highlightedSlot == highlight)
    }

    @Test func commandFThenBackspaceClearsTheSelectedQuery() {
        let controller = WheelController()
        let items = openFileWheel(controller)
        defer { controller.endKeyboardMode(hidingWheel: true) }
        type("docx", into: controller)
        #expect(controller.handleKey(key("f", kVK_ANSI_F, .command)))
        #expect(controller.handleKey(key("", kVK_Delete)))
        #expect(controller.model.search == nil)
        #expect(controller.model.items == items)
    }

    @Test func manyMatchesPageAndTheNextLetterStartsOver() {
        let controller = WheelController()
        _ = openFileWheel(controller)
        defer { controller.endKeyboardMode(hidingWheel: true) }
        type("e", into: controller)
        #expect(controller.model.pageCount > 1)
        #expect(controller.handleKey(key("0", kVK_ANSI_0, .command)))
        #expect(controller.model.page == 1)
        type("x", into: controller)
        #expect(controller.model.page == 0)
    }

    /// Search covers every page: a format only on the second page is found
    /// from the first, and More, which isn't a tool, isn't recorded as used.
    @Test func searchReachesLaterPagesAndMoreIsNotRecentUse() {
        let controller = WheelController()
        let items = openFileWheel(controller)
        defer { controller.endKeyboardMode(hidingWheel: true) }
        #expect(!controller.model.slots.contains { $0.item == .convert(.odt) })
        // More is the last wedge; Return on it turns the page.
        #expect(controller.handleKey(key("", kVK_LeftArrow)))
        #expect(controller.model.highlighted?.item == nil)
        #expect(controller.handleKey(key("\r", kVK_Return)))
        #expect(controller.model.page == 1)
        #expect(controller.recentCommands.isEmpty)
        #expect(controller.model.items == items)

        type("odt", into: controller)
        #expect(controller.model.items.first == .convert(.odt))
    }

    @Test func modifiedLettersDoNotSearch() {
        let controller = WheelController()
        _ = openFileWheel(controller)
        defer { controller.endKeyboardMode(hidingWheel: true) }
        #expect(!controller.handleKey(key("ß", kVK_ANSI_S, .option)))
        #expect(!controller.handleKey(key("s", kVK_ANSI_S, .control)))
        #expect(!controller.handleKey(key("q", kVK_ANSI_Q, .command)))
        #expect(!controller.handleKey(key("F", kVK_ANSI_F, [.command, .shift])))
        #expect(controller.model.search == nil)
    }

    /// A wheel opened by a drag has no keyboard session; typing does nothing.
    @Test func dragOpenedWheelIgnoresTyping() {
        let controller = WheelController()
        controller.present(FileWheels.formats, at: NSPoint(x: 400, y: 400))
        defer { controller.dismiss(after: .zero) }
        #expect(!controller.handleKey(key("d", kVK_ANSI_D)))
        #expect(controller.model.search == nil)
        #expect(controller.model.items == FileWheels.formats)
    }

    @Test func fileWheelsSearchEveryKindAndPage() {
        let controller = WheelController()
        let formats = Array(OutputFormat.allCases.prefix(10)).map(WheelItem.convert)
        controller.itemsProvider = { kind, _ in
            switch kind {
            case .convert: formats
            case .tools: [WheelItem.tool(.compress)]
            default: []
            }
        }
        var ran: [WheelItem] = []
        controller.onDrop = { item, _, _, _ in ran.append(item) }
        #expect(controller.presentForKeyboard(urls: [URL(fileURLWithPath: "/tmp/a.png")], at: NSPoint(x: 400, y: 400)))
        defer { controller.endKeyboardMode(hidingWheel: true) }
        let last = formats[9]
        type(last.title, into: controller)
        #expect(controller.model.items.first == last)
        #expect(controller.handleKey(key("\u{1B}", kVK_Escape)))
        #expect(controller.handleKey(key("f", kVK_ANSI_F, .command)))
        type("compress", into: controller)
        #expect(controller.model.items.first == WheelItem.tool(.compress))
        #expect(controller.model.searchLabels[WheelItem.tool(.compress).command]?.hasSuffix("· \(WheelKind.tools.shortTitle)") == true)
        #expect(controller.handleKey(key("\r", kVK_Return)))
        #expect(ran == [WheelItem.tool(.compress)])
    }

    private func flags(_ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: UInt16(kVK_Shift)
        )!
    }

    /// ⇧ or ⌃ tapped mid-search would switch file wheels under the search; Tab
    /// leaves the search first, then switches.
    @Test func wheelSwitchesDuringASearch() {
        let controller = WheelController()
        let formats = Array(OutputFormat.allCases.prefix(3)).map(WheelItem.convert)
        let tools = [WheelItem.tool(.compress), WheelItem.tool(.crop)]
        controller.itemsProvider = { kind, _ in
            switch kind {
            case .convert: formats
            case .tools: tools
            case .actions: [WheelItem.action(.copyPath)]
            }
        }
        #expect(controller.presentForKeyboard(urls: [URL(fileURLWithPath: "/tmp/a.png")], at: NSPoint(x: 400, y: 400)))
        defer { controller.endKeyboardMode(hidingWheel: true) }
        let start = controller.model.items
        type("c", into: controller)
        let filtered = controller.model.items
        // Every single modifier: whichever ones are wheel triggers, none switches now.
        for tap in [NSEvent.ModifierFlags.shift, .control, .option] {
            #expect(controller.handleKey(flags(tap)))
            #expect(controller.handleKey(flags([])))
        }
        #expect(controller.model.search?.text == "c")
        #expect(controller.model.items == filtered)

        #expect(controller.handleKey(key("\t", kVK_Tab)))
        #expect(controller.model.search == nil)
        #expect(controller.model.items != start)
        #expect([formats, tools, [WheelItem.action(.copyPath)]].contains(controller.model.items))
    }
}
