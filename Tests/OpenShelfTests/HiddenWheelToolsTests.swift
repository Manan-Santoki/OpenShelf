import Foundation
import Testing
@testable import OpenShelf

/// Settings → Wheels → Tools wheel: tools hidden from each kind of file's wheel.
struct HiddenWheelToolsTests {
    private let photo = URL(fileURLWithPath: "/tmp/Photo.png")
    private let report = URL(fileURLWithPath: "/tmp/Report.pdf")

    private func wheel(_ hidden: HiddenWheelTools, _ urls: [URL]) -> [FileTool] {
        WheelOrdering.tools(hidden.filter(FileTool.available(for: urls), for: urls), for: urls)
    }

    /// Everything an image or PDF can get is a choice in Settings.
    @Test func choicesCoverTheWheel() {
        #expect(Set(FileTool.available(for: [photo, photo])).isSubset(of: HiddenWheelTools.choices(for: .image)))
        #expect(Set(FileTool.available(for: [report, report])).isSubset(of: HiddenWheelTools.choices(for: .pdf)))
    }

    /// Hiding Edit and Remove BG takes them off the wheel and brings the
    /// next tools up onto the first page.
    @Test func hidingTwoToolsShortensTheFirstPage() {
        var hidden = HiddenWheelTools()
        hidden.setHidden(true, .edit, for: .image)
        hidden.setHidden(true, .removeBackground, for: .image)
        let tools = wheel(hidden, [photo])
        #expect(!tools.contains(.edit) && !tools.contains(.removeBackground))
        #expect(Array(tools.prefix(WheelPaging.itemsPerPage)) == [.compress, .crop, .resize, .splitImage, .annotate, .metadata])
        // PDFs keep their own tools.
        #expect(wheel(hidden, [report]) == wheel(HiddenWheelTools(), [report]))
    }

    /// Only images lose OCR when it's hidden for images.
    @Test func hidingIsPerKind() {
        var hidden = HiddenWheelTools()
        hidden.setHidden(true, .ocr, for: .image)
        #expect(!wheel(hidden, [photo]).contains(.ocr))
        #expect(wheel(hidden, [report]).contains(.ocr))
    }

    /// The last tool shown can't be hidden.
    @Test func keepsOneTool() {
        var hidden = HiddenWheelTools()
        let choices = HiddenWheelTools.choices(for: .audio)
        for tool in choices { hidden.setHidden(true, tool, for: .audio) }
        #expect(hidden.count == choices.count - 1)
    }

    @Test func storesAndRestores() {
        var hidden = HiddenWheelTools()
        hidden.setHidden(true, .edit, for: .image)
        hidden.setHidden(true, .removeBackground, for: .image)
        #expect(hidden.stored == #"{"image":["edit","removeBackground"]}"#)
        #expect(HiddenWheelTools.decode(hidden.stored) == hidden)
        #expect(HiddenWheelTools.decode("nonsense") == HiddenWheelTools())
        #expect(HiddenWheelTools.decode(#"{"image":["bogus"]}"#) == HiddenWheelTools())
    }
}

