import AppKit
import Testing
@testable import OpenShelf

/// Repeat Last Conversion: which files it takes, and what it remembers.
@MainActor
struct RepeatConversionTests {
    let tools = ExternalTools(ffmpeg: nil, libreOffice: nil)
    let files = ["a.png", "b.heic", "c.jpg", "song.mp3"].map { URL(fileURLWithPath: "/tmp/\($0)") }

    @Test func skipsFilesThatCantBecomeTheFormatOrAreInItAlready() {
        let repeating = RepeatConversion()
        repeating.last = .init(format: .jpg)
        #expect(repeating.plan(for: files, tools: tools) == .convert(Array(files[0...1]), .init(format: .jpg), skipped: 2))
        #expect(repeating.menuTitle == "Repeat Last Conversion: JPG")
    }

    @Test func saysSoWhenThereIsNothingToDo() {
        let repeating = RepeatConversion()
        #expect(repeating.menuTitle == "Repeat Last Conversion")
        guard case .refuse(let none) = repeating.plan(for: files, tools: tools) else { Issue.record("Nothing to repeat"); return }
        #expect(none.title == "Nothing to repeat yet")

        repeating.last = .init(format: .jpg)
        guard case .refuse(let one) = repeating.plan(for: [files[3]], tools: tools),
              case .refuse(let several) = repeating.plan(for: Array(files[2...3]), tools: tools)
        else { Issue.record("Neither can become a JPG"); return }
        #expect(one.title == "Can’t convert to JPG" && one.subtitle == "song.mp3")
        #expect(several.subtitle == "None of the 2 files selected")
    }

    /// A one-off choice made with ⌥ is repeated; otherwise Settings → Output
    /// applies as it is by then. A watched folder's conversions don't count.
    @Test func remembersWhatWasChosen() {
        let runner = ConversionRunner()
        var settings = OutputSettings.automatic
        settings.image.removesMetadata = true
        runner.convert([], to: .heic, settings: settings)
        #expect(RepeatConversion.shared.last == .init(format: .heic, settings: settings))
        runner.unattended { runner.convert([], to: .pdf) }
        #expect(RepeatConversion.shared.last?.format == .heic)
        runner.convert([], to: .png)
        #expect(RepeatConversion.shared.last == .init(format: .png))
        RepeatConversion.shared.last = nil
    }

    @Test func theMessageCountsSkippedFiles() {
        let saved = files.prefix(3).map { $0 }
        let outcome = SaveOutcome(saved: saved, unchanged: 1, unchangedLabel: "skipped", detail: "as JPG")
        #expect(outcome.title == "3 saved · 1 skipped")
    }
}
