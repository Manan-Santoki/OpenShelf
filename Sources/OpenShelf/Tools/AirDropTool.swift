import Foundation

extension FileTool {
    /// The Tools wheel's wedges with AirDrop added: last, but before Loop so
    /// Loop keeps its wedge. Files the media tools can't open keep their empty
    /// wheel and its "convert first" advice.
    ///
    /// Added after `available` and `WheelOrdering`, so it never reorders or
    /// pages the editing tools, and files with none still get a wheel.
    static func withAirDrop(_ wheel: [FileTool], for urls: [URL], tools: ExternalTools = .current) -> [FileTool] {
        guard !urls.isEmpty, !(wheel.isEmpty && needsConversionForTools(urls, tools: tools)) else { return wheel }
        let index = wheel.firstIndex(of: .gifLoop) ?? wheel.endIndex
        return Array(wheel[..<index]) + [.airDrop] + Array(wheel[index...])
    }
}
