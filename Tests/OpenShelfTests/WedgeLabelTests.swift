import AppKit
import Testing
@testable import OpenShelf

// Adapted from David NeSmith's WedgeLabelTests (djnesmith/OpenShelf b7e3a42),
// without the fork-only text wheel's names.

/// Every name a wheel can show, measured with the wedge's real font at the
/// narrowest wedge a wheel draws (seven), so a long one is caught here
/// rather than cut off on screen.
struct WedgeLabelTests {
    static let narrowest = WheelGeometry(wedgeCount: WheelPaging.slotCount)

    /// Every wedge a file wheel can show. An iWork format shows its app's
    /// icon, and a smaller label, only where the app is installed, so both.
    static var fileItems: [WheelItem] {
        let formats = OutputFormat.allCases.flatMap { format -> [WheelItem] in
            let plain = WheelItem(command: .convert(format), title: format.title, systemImage: nil)
            guard format.iWorkFormat != nil else { return [plain] }
            return [plain, WheelItem(command: .convert(format), title: format.title, systemImage: nil, appIconPath: "/Applications")]
        }
        return formats + FileTool.allCases.map(WheelItem.tool) + FileAction.allCases.map(WheelItem.action)
    }

    static func tooBig(_ items: [WheelItem]) -> [String] {
        let width = narrowest.labelWidth
        return items.filter { WedgeLabel.fontSize(for: $0.title, base: WedgeLabel.baseSize(for: $0), width: width) == nil }.map(\.title)
    }

    @Test func everyFileWedgeNameFits() {
        #expect(Self.tooBig(Self.fileItems) == [])
    }

    @Test func aLongNameWrapsAtSpacesBeforeItShrinks() {
        let width = Self.narrowest.labelWidth
        #expect(WedgeLabel.lines("Remove Blank Lines", size: 9, width: width)?.count == 2)
        #expect(WedgeLabel.fontSize(for: "Trim", base: 9, width: width) == 9)
        // A sub-wheel's ▸ stays with the word before it.
        #expect(WedgeLabel.lines("Join & Split ▸", size: 9, width: width) == ["JOIN &", "SPLIT\u{00A0}▸"])
        #expect(WedgeLabel.lines("Check Safety", size: 9, width: width) == ["CHECK", "SAFETY"])
        #expect(WedgeLabel.fontSize(for: "Check Safety", base: 9, width: width) == 9)
        // The second line is held a little narrower, so "BLANK LINES" shrinks a step.
        let blank = WedgeLabel.fontSize(for: "Remove Blank Lines", base: 9, width: width)
        #expect(blank.map { $0 < 9 && $0 >= 9 * WedgeLabel.minimumScale } == true)
        // One word too wide for the wedge shrinks instead.
        let constant = WedgeLabel.fontSize(for: "CONSTANT_CASE", base: 9, width: width)
        #expect(constant.map { $0 < 9 && $0 >= 9 * WedgeLabel.minimumScale } == true)
        // One word too wide even at the smallest size doesn't fit.
        #expect(WedgeLabel.fontSize(for: "Supercalifragilistic", base: 9, width: width) == nil)
        // Three lines' worth doesn't fit either.
        #expect(WedgeLabel.fontSize(for: "Aaaa Bbbb Cccc Dddd Eeee Ffff Gggg", base: 9, width: width) == nil)
    }

    /// Halfway out across the flipfile-sized petal (radius 87.8, chord less margin ~68.2 pt).
    @Test func theSevenWedgeLabelSitsMidPetalAndFitsFlipfileWidth() {
        #expect(abs(Self.narrowest.labelRadius - 87.8) < 0.01)
        #expect(abs(Self.narrowest.labelWidth - 68.19) < 0.05)
    }

    /// The search bar with a query as long as the name it finds shows
    /// "· Name · Wheel" in full, nothing cut.
    @Test func everySearchResultFitsTheSearchBarUncut() {
        let files = Self.fileItems.flatMap { item in WheelKind.allCases.map { WheelSearchCandidate(item: item, path: [$0.shortTitle]) } }
        let cut = files.filter {
            let query = $0.item.title.lowercased()
            return PillText.search(query: query, result: $0.label) != (query, $0.label)
        }
        #expect(cut.map(\.label) == [])
    }
}
