import AppKit
import Carbon.HIToolbox
import Testing
@testable import OpenShelf

/// The global shortcuts' keys: what's stored, and recording them in Settings.
@MainActor
struct ShortcutActionTests {
    let defaults: UserDefaults
    let shelfKeys = KeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: [.control, .option], keyName: "S")

    init() throws {
        _ = NSApplication.shared
        defaults = try #require(UserDefaults(suiteName: "openshelf-shortcuts-\(UUID().uuidString)"))
    }

    /// Stands in for macOS's hot keys: remembers what's registered, and
    /// refuses one combination as if another app had it.
    final class FakeHotKeys {
        var registered: [ShortcutAction: KeyCombo] = [:]
        var taken: KeyCombo?

        func register(_ shortcuts: [ShortcutAction: KeyCombo]) -> Set<ShortcutAction> {
            registered = shortcuts.filter { $0.value != taken }
            return Set(shortcuts.filter { $0.value == taken }.keys)
        }
    }

    func recording(_ preferences: Preferences, _ hotKeys: FakeHotKeys) -> ShortcutRecording {
        ShortcutRecording(preferences: preferences) { hotKeys.register($0) }
    }

    // MARK: Storage

    @Test func onlyTheWheelHasKeysFromTheStart() {
        let preferences = Preferences(defaults: defaults)
        #expect(preferences.shortcuts == [.openWheel: .defaultOpenWheel])
    }

    /// What 1.11 and earlier stored under the wheel's key still counts.
    @Test func aWheelShortcutSavedByAnEarlierVersionIsKept() {
        defaults.set(#"{"keyCode":40,"modifierFlags":1048576,"keyName":"K"}"#, forKey: "openWheelShortcut")
        #expect(Preferences(defaults: defaults).openWheelShortcut?.displayString == "⌘K")
        defaults.set("off", forKey: "openWheelShortcut")
        #expect(Preferences(defaults: defaults).shortcuts.isEmpty)
    }

    @Test func shortcutsAreRememberedAndTurnedOff() {
        let preferences = Preferences(defaults: defaults)
        preferences.setShortcut(shelfKeys, for: .toggleShelves)
        #expect(Preferences(defaults: defaults).shortcuts == [.openWheel: .defaultOpenWheel, .toggleShelves: shelfKeys])
        preferences.setShortcut(nil, for: .toggleShelves)
        #expect(Preferences(defaults: defaults).shortcut(for: .toggleShelves) == nil)
    }

    @Test func aDamagedShelfShortcutIsOffRatherThanTheWheelsDefault() {
        defaults.set("garbage", forKey: ShortcutAction.addToShelf.defaultsKey)
        #expect(Preferences(defaults: defaults).shortcut(for: .addToShelf) == nil)
    }

    @Test func eachShortcutHasItsOwnHotKeyAndKey() {
        #expect(Set(ShortcutAction.allCases.map(\.hotKeyID)).count == ShortcutAction.allCases.count)
        #expect(Set(ShortcutAction.allCases.map(\.defaultsKey)).count == ShortcutAction.allCases.count)
        for action in ShortcutAction.allCases {
            #expect(ShortcutAction(hotKeyID: action.hotKeyID) == action)
        }
        #expect(ShortcutAction(hotKeyID: 99) == nil)
    }

    // MARK: Recording

    @Test func recordingPausesEveryShortcutThenTakesTheKeys() {
        let preferences = Preferences(defaults: defaults), hotKeys = FakeHotKeys()
        let recorder = recording(preferences, hotKeys)
        recorder.start(.toggleShelves)
        #expect(recorder.recording == .toggleShelves && hotKeys.registered.isEmpty)
        recorder.keyPressed(shelfKeys)
        #expect(recorder.recording == nil && recorder.problems.isEmpty)
        #expect(hotKeys.registered == [.openWheel: .defaultOpenWheel, .toggleShelves: shelfKeys])
    }

    @Test func keysOfAnotherOpenShelfShortcutAreRefused() {
        let preferences = Preferences(defaults: defaults), hotKeys = FakeHotKeys()
        let recorder = recording(preferences, hotKeys)
        recorder.start(.addToShelf)
        // Named differently, as on another keyboard layout.
        recorder.keyPressed(KeyCombo(keyCode: UInt32(kVK_Space), modifiers: [.control, .option], keyName: " "))
        #expect(recorder.problems[.addToShelf]?.contains("already opens a wheel") == true)
        #expect(preferences.shortcut(for: .addToShelf) == nil)
        // Still recording, so another combination can be tried right away.
        #expect(recorder.recording == .addToShelf)
        recorder.keyPressed(shelfKeys)
        #expect(preferences.shortcut(for: .addToShelf) == shelfKeys && recorder.problems.isEmpty)
    }

    /// The wheel's Default button, once its default belongs to a shelf shortcut.
    @Test func theDefaultIsRefusedWhileAnotherShortcutHasIt() {
        let preferences = Preferences(defaults: defaults), hotKeys = FakeHotKeys()
        preferences.setShortcut(nil, for: .openWheel)
        preferences.setShortcut(.defaultOpenWheel, for: .toggleShelves)
        let recorder = recording(preferences, hotKeys)
        recorder.set(.defaultOpenWheel, for: .openWheel)
        #expect(preferences.openWheelShortcut == nil)
        #expect(recorder.problems[.openWheel]?.contains("shows and hides shelves") == true)
    }

    @Test func recordingTheSameKeysAgainIsFine() {
        let preferences = Preferences(defaults: defaults), hotKeys = FakeHotKeys()
        let recorder = recording(preferences, hotKeys)
        recorder.start(.openWheel)
        recorder.keyPressed(.defaultOpenWheel)
        #expect(recorder.problems.isEmpty && preferences.openWheelShortcut == .defaultOpenWheel)
    }

    @Test func escapeKeepsTheOldKeysAndTurnsShortcutsBackOn() {
        let preferences = Preferences(defaults: defaults), hotKeys = FakeHotKeys()
        let recorder = recording(preferences, hotKeys)
        recorder.start(.openWheel)
        recorder.keyPressed(KeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: .shift, keyName: "S"))
        #expect(recorder.problems[.openWheel]?.contains("Include") == true)
        recorder.keyPressed(KeyCombo(keyCode: UInt32(kVK_Escape), modifiers: [], keyName: "⎋"))
        #expect(recorder.recording == nil && recorder.problems.isEmpty)
        #expect(hotKeys.registered == [.openWheel: .defaultOpenWheel])
    }

    @Test func startingAnotherRowEndsTheFirst() {
        let preferences = Preferences(defaults: defaults), hotKeys = FakeHotKeys()
        let recorder = recording(preferences, hotKeys)
        recorder.start(.addToShelf)
        recorder.start(.toggleShelves)
        recorder.keyPressed(shelfKeys)
        #expect(preferences.shortcut(for: .addToShelf) == nil)
        #expect(preferences.shortcut(for: .toggleShelves) == shelfKeys)
    }

    @Test func saysWhenAnotherAppHasTheKeys() {
        let preferences = Preferences(defaults: defaults), hotKeys = FakeHotKeys()
        hotKeys.taken = shelfKeys
        let recorder = recording(preferences, hotKeys)
        recorder.start(.addToShelf)
        recorder.keyPressed(shelfKeys)
        #expect(recorder.problems[.addToShelf] == "Another app already uses that shortcut.")
    }

    // MARK: Showing and hiding shelves

    @Test func theShortcutOpensAShelfWhenThereIsNoneThenHidesAndShowsIt() {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("openshelf-shelves-\(UUID().uuidString).json")
        let manager = ShelfManager(storeURL: store)
        defer { manager.closeAll() }
        manager.toggleHiddenOrOpenShelf(near: NSPoint(x: 400, y: 400))
        #expect(manager.openShelves.count == 1 && manager.openShelves.first?.items.isEmpty == true)
        #expect(!manager.areHidden)
        manager.toggleHiddenOrOpenShelf()
        #expect(manager.areHidden && manager.openShelves.count == 1)
        manager.toggleHiddenOrOpenShelf()
        #expect(!manager.areHidden && manager.openShelves.count == 1)
    }
}
