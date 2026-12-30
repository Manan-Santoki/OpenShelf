import AppKit
import Observation

/// User settings, persisted in `UserDefaults`.
@MainActor
@Observable
final class Preferences {
    static let shared = Preferences()

    private enum Key {
        static let removeAfterDragOut = "removeAfterDragOut"
        static let restoresShelves = "restoresShelves"
        static let hidesDockedShelves = "hidesDockedShelves"
        static let addsConversionResultsToShelf = "addsConversionResultsToShelf"
        static let output = "outputSettings"
        static let removesMetadataWhenSharing = "removesMetadataWhenSharing"
        static let trimsVideoBeforeGIF = "trimsVideoBeforeGIF"
        static let copiesConversions = "copiesConversions"
        static let savesInFolderUnderDrag = "savesInFolderUnderDrag"
        static let showsMenuBarIcon = "showsMenuBarIcon"
        static let showsDockIcon = "showsDockIcon"
        static let hiddenWheelFormats = "hiddenConvertWheelFormats"
        static let hiddenWheelTools = "hiddenToolsWheelTools"
        static let playsWheelClicks = "playsWheelClicks"
        static let transparency = "transparency"

        static func trigger(_ kind: WheelKind) -> String {
            switch kind {
            case .convert: "convertWheelTrigger"
            case .tools: "toolsWheelTrigger"
            case .actions: "actionsWheelTrigger"
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Modifier keys that open each wheel during a file drag.
    private(set) var triggers: [WheelKind: NSEvent.ModifierFlags]

    /// Remove files from a shelf once they have been dragged out of it.
    var removeAfterDragOut: Bool {
        didSet { defaults.set(removeAfterDragOut, forKey: Key.removeAfterDragOut) }
    }

    /// Reopen the shelves that were open when OpenShelf last quit.
    var restoresShelves: Bool {
        didSet { defaults.set(restoresShelves, forKey: Key.restoresShelves) }
    }

    /// Slide shelves docked to a screen edge out of the way, leaving a tab.
    var hidesDockedShelves: Bool {
        didSet { defaults.set(hidesDockedShelves, forKey: Key.hidesDockedShelves) }
    }

    /// Add a conversion's or tool's output back to the shelf it was started
    /// from.
    var addsConversionResultsToShelf: Bool {
        didSet { defaults.set(addsConversionResultsToShelf, forKey: Key.addsConversionResultsToShelf) }
    }

    /// The global shortcuts that are on (Settings → Wheels); change them with
    /// `setShortcut`.
    private(set) var shortcuts: [ShortcutAction: KeyCombo]

    /// Show OpenShelf's icon in the menu bar. With it hidden, Settings is
    /// reached by opening OpenShelf again from Finder or Spotlight.
    var showsMenuBarIcon: Bool {
        didSet { defaults.set(showsMenuBarIcon, forKey: Key.showsMenuBarIcon) }
    }

    /// Show OpenShelf in the Dock too, where files can be dropped on it (see
    /// `DockIcon`).
    var showsDockIcon: Bool {
        didSet { defaults.set(showsDockIcon, forKey: Key.showsDockIcon) }
    }

    /// How the Convert wheel encodes what it writes (Settings → Output).
    var output: OutputSettings {
        didSet { defaults.set(output.stored, forKey: Key.output) }
    }

    /// Share copies of images without their metadata (see `ShareCleaning`).
    var removesMetadataWhenSharing: Bool {
        didSet { defaults.set(removesMetadataWhenSharing, forKey: Key.removesMetadataWhenSharing) }
    }

    /// Choose the part of a video to use before the wheel makes a GIF of it
    /// (see `GIFTrimView`).
    var trimsVideoBeforeGIF: Bool {
        didSet { defaults.set(trimsVideoBeforeGIF, forKey: Key.trimsVideoBeforeGIF) }
    }

    /// Whether converted files are also put on the clipboard, ready to paste.
    var copiesConversions: Bool {
        didSet { defaults.set(copiesConversions, forKey: Key.copiesConversions) }
    }

    /// Whether a file dragged over another Finder window, or the desktop, is
    /// converted into that folder rather than next to the original.
    var savesInFolderUnderDrag: Bool {
        didSet { defaults.set(savesInFolderUnderDrag, forKey: Key.savesInFolderUnderDrag) }
    }

    /// Formats left off the Convert wheel, by kind of file (Settings → Wheels).
    var hiddenWheelFormats: HiddenWheelFormats {
        didSet { defaults.set(hiddenWheelFormats.stored, forKey: Key.hiddenWheelFormats) }
    }

    /// Tools left off the Tools wheel, by kind of file (Settings → Wheels).
    var hiddenWheelTools: HiddenWheelTools {
        didSet { defaults.set(hiddenWheelTools.stored, forKey: Key.hiddenWheelTools) }
    }

    /// Click as the wheel's highlight moves to another wedge (Settings → Wheels).
    var playsWheelClicks: Bool {
        didSet { defaults.set(playsWheelClicks, forKey: Key.playsWheelClicks) }
    }

    /// Whether wheels, shelves and messages are see-through (Settings → General).
    var transparency: TransparencySetting {
        didSet { defaults.set(transparency.rawValue, forKey: Key.transparency) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var triggers: [WheelKind: NSEvent.ModifierFlags] = [:]
        for kind in WheelKind.allCases {
            let stored = NSEvent.ModifierFlags(rawValue: UInt(defaults.integer(forKey: Key.trigger(kind))))
                .intersection(TriggerKey.relevantFlags)
            triggers[kind] = stored.isEmpty ? Self.defaultTrigger(for: kind) : stored
        }
        self.triggers = triggers
        removeAfterDragOut = defaults.bool(forKey: Key.removeAfterDragOut)
        restoresShelves = defaults.object(forKey: Key.restoresShelves) as? Bool ?? true
        hidesDockedShelves = defaults.object(forKey: Key.hidesDockedShelves) as? Bool ?? true
        addsConversionResultsToShelf = defaults.object(forKey: Key.addsConversionResultsToShelf) as? Bool ?? true
        shortcuts = ShortcutAction.allCases.reduce(into: [:]) { shortcuts, action in
            shortcuts[action] = Self.decode(defaults.string(forKey: action.defaultsKey), default: action.defaultCombo)
        }
        output = OutputSettings.decode(defaults.string(forKey: Key.output))
        removesMetadataWhenSharing = defaults.bool(forKey: Key.removesMetadataWhenSharing)
        trimsVideoBeforeGIF = defaults.object(forKey: Key.trimsVideoBeforeGIF) as? Bool ?? true
        copiesConversions = defaults.bool(forKey: Key.copiesConversions)
        savesInFolderUnderDrag = defaults.bool(forKey: Key.savesInFolderUnderDrag)
        hiddenWheelFormats = HiddenWheelFormats.decode(defaults.string(forKey: Key.hiddenWheelFormats))
        hiddenWheelTools = HiddenWheelTools.decode(defaults.string(forKey: Key.hiddenWheelTools))
        transparency = defaults.string(forKey: Key.transparency).flatMap(TransparencySetting.init) ?? .system
        playsWheelClicks = defaults.bool(forKey: Key.playsWheelClicks)
        showsDockIcon = defaults.bool(forKey: Key.showsDockIcon)
        showsMenuBarIcon = defaults.object(forKey: Key.showsMenuBarIcon) as? Bool ?? true
    }

    /// Stored as JSON, or "off" when the shortcut is turned off.
    nonisolated static func encode(_ combo: KeyCombo?) -> String {
        guard let combo, let data = try? JSONEncoder().encode(combo) else { return "off" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Nothing stored (or something unreadable) means the default shortcut,
    /// which is none for all but the wheel's.
    nonisolated static func decode(_ stored: String?, default standard: KeyCombo? = .defaultOpenWheel) -> KeyCombo? {
        guard let stored else { return standard }
        guard stored != "off" else { return nil }
        guard let combo = try? JSONDecoder().decode(KeyCombo.self, from: Data(stored.utf8)), combo.isValid else {
            return standard
        }
        return combo
    }

    /// The global shortcut that opens a wheel for Finder's selection; nil is off.
    var openWheelShortcut: KeyCombo? { shortcut(for: .openWheel) }

    func shortcut(for action: ShortcutAction) -> KeyCombo? {
        shortcuts[action]
    }

    /// Stores `combo` for `action`; nil turns its shortcut off.
    func setShortcut(_ combo: KeyCombo?, for action: ShortcutAction) {
        shortcuts[action] = combo
        defaults.set(Self.encode(combo), forKey: action.defaultsKey)
    }

    /// The other shortcut that already has this combination, if any.
    func shortcut(using combo: KeyCombo, otherThan action: ShortcutAction) -> ShortcutAction? {
        ShortcutAction.allCases.first { $0 != action && shortcuts[$0]?.isSameKeys(as: combo) == true }
    }

    static func defaultTrigger(for kind: WheelKind) -> NSEvent.ModifierFlags {
        switch kind {
        case .convert: .shift
        case .tools: [.shift, .option]
        case .actions: .control
        }
    }

    func trigger(for kind: WheelKind) -> NSEvent.ModifierFlags {
        triggers[kind] ?? Self.defaultTrigger(for: kind)
    }

    func setTrigger(_ flags: NSEvent.ModifierFlags, for kind: WheelKind) {
        triggers[kind] = flags
        defaults.set(Int(flags.rawValue), forKey: Key.trigger(kind))
    }

    /// Wheels whose trigger is also used by another wheel; only one of them can open.
    var conflictingWheels: Set<WheelKind> {
        var conflicts: Set<WheelKind> = []
        for kind in WheelKind.allCases {
            for other in WheelKind.allCases where other != kind && trigger(for: other) == trigger(for: kind) {
                conflicts.insert(kind)
            }
        }
        return conflicts
    }
}

/// A modifier key that can take part in a wheel trigger.
enum TriggerKey: CaseIterable, Identifiable {
    case control, option, shift, command

    static let relevantFlags: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    var id: Self { self }

    var flag: NSEvent.ModifierFlags {
        switch self {
        case .control: .control
        case .option: .option
        case .shift: .shift
        case .command: .command
        }
    }

    var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }

    var name: String {
        switch self {
        case .control: "Control"
        case .option: "Option"
        case .shift: "Shift"
        case .command: "Command"
        }
    }

    static func describe(_ flags: NSEvent.ModifierFlags) -> String {
        allCases.filter { flags.contains($0.flag) }.map(\.symbol).joined()
    }
}
