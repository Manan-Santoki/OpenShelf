/// The wheels that can be summoned during a drag.
enum WheelKind: CaseIterable, Hashable {
    case convert
    case tools
    case actions

    var title: String {
        switch self {
        case .convert: "Convert wheel"
        case .tools: "Tools wheel"
        case .actions: "Actions wheel"
        }
    }
}

/// An entry on the Actions wheel.
enum FileAction: CaseIterable {
    case newShelf
    case addToShelf
    /// The system share picker: Messages, Mail, AirDrop, Notes and the rest.
    case share
    case copy
    case move
    case copyPath
    case terminal

    var title: String {
        switch self {
        case .newShelf: "Shelf"
        case .addToShelf: "Add to Shelf"
        case .share: "Share"
        case .copy: "Copy"
        case .move: "Move"
        case .copyPath: "Copy Path"
        case .terminal: "Terminal"
        }
    }

    var systemImage: String {
        switch self {
        case .newShelf: "tray.and.arrow.down"
        case .addToShelf: "tray.full"
        case .share: "square.and.arrow.up"
        case .copy: "doc.on.doc"
        case .move: "folder"
        case .copyPath: "link"
        case .terminal: "terminal"
        }
    }

    /// The Actions wheel's wedges, clockwise from 12 o'clock. Add to Shelf
    /// only appears while a shelf exists. The list stays within one page
    /// (`WheelPaging.slotCount`) so no action hides behind More mid-drag.
    static func wheelActions(hasShelves: Bool) -> [FileAction] {
        allCases.filter { $0 != .addToShelf || hasShelves }
    }
}

/// What dropping on a wedge does.
enum WheelCommand: Hashable {
    case action(FileAction)
    case convert(OutputFormat)
    case tool(FileTool)
    /// Images cut into this many horizontal strips (Split's own wheel).
    case splitImage(parts: Int)
}

/// One wedge on a wheel.
struct WheelItem: Identifiable, Hashable, Sendable {
    let command: WheelCommand
    let title: String
    /// Text-only wedges (output formats) show a larger label instead of an icon.
    let systemImage: String?
    /// The app that saves this format (Pages, Numbers, Keynote), whose icon
    /// the wedge shows above its label.
    var appIconPath: String? = nil
    /// Resting on this wedge opens a wheel of these instead (Split's 2, 4, 6, 8).
    var subItems: [WheelItem] = []

    var id: WheelCommand { command }

    static func action(_ action: FileAction) -> WheelItem {
        WheelItem(command: .action(action), title: action.title, systemImage: action.systemImage)
    }

    static func convert(_ format: OutputFormat) -> WheelItem {
        WheelItem(command: .convert(format), title: format.title, systemImage: nil, appIconPath: format.iWorkFormat?.installedAppURL?.path)
    }

    static func tool(_ tool: FileTool) -> WheelItem {
        var item = WheelItem(command: .tool(tool), title: tool.title, systemImage: tool.systemImage)
        if tool == .splitImage {
            item.subItems = ImageSplit.partChoices.map {
                WheelItem(command: .splitImage(parts: $0), title: "\($0)", systemImage: nil)
            }
        }
        return item
    }
}
