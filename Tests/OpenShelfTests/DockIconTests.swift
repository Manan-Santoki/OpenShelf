import AppKit
import Testing
@testable import OpenShelf

/// The optional Dock icon: its setting, and the files its icon accepts.
@MainActor
struct DockIconTests {
    @Test func isOffUntilTurnedOnAndIsRemembered() throws {
        let suite = "openshelf-dock-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        #expect(!preferences.showsDockIcon)
        preferences.showsDockIcon = true
        #expect(Preferences(defaults: defaults).showsDockIcon)
    }

    @Test func theSettingDecidesWhetherTheAppIsInTheDock() {
        #expect(DockIcon.policy(shown: true) == .regular)
        #expect(DockIcon.policy(shown: false) == .accessory)
    }

    /// Every file and folder can be dropped on the icon, without OpenShelf
    /// offering to open them anywhere else.
    @Test func theDeclarationAcceptsAnyFileButClaimsNone() throws {
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Support/Info.plist")
        let info = try #require(NSDictionary(contentsOf: plist) as? [String: Any])
        let types = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(types.count == 1)
        let entry = try #require(types.first)
        #expect(entry["LSHandlerRank"] as? String == "None")
        #expect(Set(entry["LSItemContentTypes"] as? [String] ?? []) == ["public.item", "public.data", "public.folder"])
        // No icon until the setting adds it.
        #expect(info["LSUIElement"] as? Bool == true)
    }

    @Test func dropsLeaveOutLinksMissingFilesAndRepeats() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-dock-\(UUID().uuidString).txt").standardizedFileURL
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let gone = file.deletingLastPathComponent().appendingPathComponent("gone-\(UUID().uuidString).txt")
        let link = try #require(URL(string: "https://example.com/a.txt"))
        #expect(WheelService.existingFiles(in: [link, file, gone, file]).map(\.path) == [file.path])
    }
}
