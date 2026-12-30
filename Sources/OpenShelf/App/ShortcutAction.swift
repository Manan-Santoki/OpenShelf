import Foundation

/// What a global shortcut does. Each has its own key combination in
/// Settings → Wheels, or none.
enum ShortcutAction: String, CaseIterable, Sendable {
    case openWheel
    case repeatConversion
    case addToShelf
    case toggleShelves

    /// The row's label in Settings.
    var title: String {
        switch self {
        case .openWheel: "Open a wheel for selected files"
        case .repeatConversion: "Repeat the last conversion"
        case .addToShelf: "Add files selected in Finder to a shelf"
        case .toggleShelves: "Show or hide shelves"
        }
    }

    /// Where the combination is stored. The wheel's key predates the others.
    var defaultsKey: String {
        switch self {
        case .openWheel: "openWheelShortcut"
        case .repeatConversion: "repeatConversionShortcut"
        case .addToShelf: "addToShelfShortcut"
        case .toggleShelves: "toggleShelvesShortcut"
        }
    }

    /// Only the wheel has keys from the start; the others are off until
    /// someone records them, so they can't clash with another app's.
    var defaultCombo: KeyCombo? {
        self == .openWheel ? .defaultOpenWheel : nil
    }

    /// Tells the shortcuts apart when macOS reports a press.
    var hotKeyID: UInt32 {
        switch self {
        case .openWheel: 1
        case .addToShelf: 2
        case .toggleShelves: 3
        case .repeatConversion: 4
        }
    }

    init?(hotKeyID: UInt32) {
        guard let action = Self.allCases.first(where: { $0.hotKeyID == hotKeyID }) else { return nil }
        self = action
    }

    /// Why `combo` can't be recorded for another shortcut: this one has it.
    func conflictMessage(for combo: KeyCombo) -> String {
        switch self {
        case .openWheel: "\(combo.displayString) already opens a wheel. Try another."
        case .repeatConversion: "\(combo.displayString) already repeats the last conversion. Try another."
        case .addToShelf: "\(combo.displayString) already adds files to a shelf. Try another."
        case .toggleShelves: "\(combo.displayString) already shows and hides shelves. Try another."
        }
    }
}
