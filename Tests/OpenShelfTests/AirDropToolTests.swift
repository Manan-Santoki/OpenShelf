import Foundation
import Testing
@testable import OpenShelf

/// Tools → AirDrop, added to every Tools wheel after the rest.
struct AirDropToolTests {
    private let photo = URL(fileURLWithPath: "/tmp/Photo.png")
    private let gif = URL(fileURLWithPath: "/tmp/Loop.gif")
    private let notes = URL(fileURLWithPath: "/tmp/Notes.txt")
    private let movie = URL(fileURLWithPath: "/tmp/Movie.mkv")

    private func wheel(_ urls: [URL]) -> [FileTool] {
        let none = ExternalTools(ffmpeg: nil, cwebp: nil)
        return FileTool.withAirDrop(WheelOrdering.tools(FileTool.available(for: urls, tools: none), for: urls), for: urls, tools: none)
    }

    @Test func comesLastButBeforeLoop() {
        #expect(wheel([photo]).last == .airDrop)
        #expect(Array(wheel([gif]).suffix(2)) == [.airDrop, .gifLoop])
        // The editing tools keep their order.
        #expect(Array(wheel([photo]).dropLast()) == WheelOrdering.tools(FileTool.available(for: [photo])))
    }

    @Test func filesWithoutToolsStillGetIt() {
        #expect(wheel([notes]) == [.airDrop])
        // Video the tools can't open keeps its "convert first" advice.
        #expect(wheel([movie]).isEmpty)
    }

    @Test func noFilesNoWheel() {
        #expect(FileTool.withAirDrop([], for: []).isEmpty)
    }
}
