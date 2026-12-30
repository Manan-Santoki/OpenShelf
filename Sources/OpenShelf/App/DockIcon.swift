import AppKit

/// OpenShelf's optional place in the Dock (Settings → General, off at first).
/// Files dropped on the icon open a wheel; see `AppDelegate.application(_:open:)`.
///
/// Info.plist's LSUIElement keeps every launch out of the Dock until this adds
/// the icon, so it never flashes up for people who have it off. Its
/// CFBundleDocumentTypes is what makes the Dock accept files: any kind, with
/// a handler rank of None so OpenShelf stays out of Finder's Open With menu
/// and never becomes the app a file opens with.
@MainActor
enum DockIcon {
    static func policy(shown: Bool) -> NSApplication.ActivationPolicy {
        shown ? .regular : .accessory
    }

    static func apply(shown: Bool) {
        guard NSApp.activationPolicy() != policy(shown: shown) else { return }
        NSApp.setActivationPolicy(policy(shown: shown))
    }
}
