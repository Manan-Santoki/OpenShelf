import SwiftUI

@main
struct OpenShelfApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Bindable private var preferences = Preferences.shared

    var body: some Scene {
        MenuBarExtra(isInserted: $preferences.showsMenuBarIcon) {
            if let version = Updater.shared.availableVersion {
                Button {
                    Updater.shared.checkForUpdates()
                } label: {
                    Label("Update to Version \(version)…", systemImage: "arrow.down.circle.fill")
                }
                Divider()
            }
            Button("New Shelf") { appDelegate.shelves.newShelf() }
                .keyboardShortcut("n")
            Button(appDelegate.shelves.areHidden ? "Show Shelves" : "Hide Shelves") { appDelegate.shelves.toggleHidden() }
                .globalShortcut(.toggleShelves)
                .disabled(!appDelegate.shelves.hasShelves)
            Button("Close All Shelves") { appDelegate.shelves.closeAll() }
                .disabled(!appDelegate.shelves.hasShelves)
            if appDelegate.shelves.hasShelves {
                Section("Open Shelves") {
                    ForEach(appDelegate.shelves.openShelves) { shelf in
                        Button(shelf.summary) { appDelegate.shelves.show(shelf) }
                    }
                }
            }
            Divider()
            Button("Open Wheel for Selection") { appDelegate.openWheelForSelection() }
                .globalShortcut(.openWheel)
            Button(RepeatConversion.shared.menuTitle) { appDelegate.repeatLastConversion() }
                .globalShortcut(.repeatConversion)
                .disabled(RepeatConversion.shared.last == nil)
            Button("Take the Tour…") { TourWindowController.present() }
            Button("Settings…") { SettingsWindowController.shared.show() }
                .keyboardShortcut(",")
            Button("Check for Updates…") { Updater.shared.checkForUpdates() }
            Button("About OpenShelf") { AboutPanel.show() }
            Divider()
            Button("Quit OpenShelf") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(nsImage: Updater.shared.availableVersion == nil ? MenuBarIcon.image : MenuBarIcon.updateAvailableImage)
        }
        // The menu bar's own menus, seen when OpenShelf is in the Dock.
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About OpenShelf") { AboutPanel.show() }
                Button("Check for Updates…") { Updater.shared.checkForUpdates() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { SettingsWindowController.shared.show() }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .help) {
                Link("OpenShelf Help", destination: AboutPanel.source)
            }
        }
    }
}

private extension View {
    /// Shows `action`'s global shortcut next to a menu item, when it's on and
    /// can be expressed.
    @MainActor @ViewBuilder
    func globalShortcut(_ action: ShortcutAction) -> some View {
        if let combo = Preferences.shared.shortcut(for: action), let key = combo.keyEquivalent {
            keyboardShortcut(key, modifiers: combo.eventModifiers)
        } else {
            self
        }
    }
}
