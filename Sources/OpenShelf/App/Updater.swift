import AppKit
import Observation
import Sparkle

/// In-app updates via Sparkle. The feed is `appcast.xml` on the repository's
/// `appcast` branch (see `SUFeedURL` in Info.plist), and every update must
/// be signed with the project's EdDSA key (`SUPublicEDKey`).
///
/// Sparkle asks on the second launch whether to check automatically; the choice
/// can be changed in Settings. A background check that finds an update doesn't
/// interrupt: the menu-bar icon turns blue and the menu offers the update.
@MainActor
@Observable
final class Updater: NSObject {
    static let shared = Updater()

    /// The version a check found and that hasn't been installed or skipped yet.
    private(set) var availableVersion: String?

    @ObservationIgnored private var controller: SPUStandardUpdaterController!
    @ObservationIgnored private var isStarted = false

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    }

    /// For Settings. Sparkle's settings want a started updater.
    var updater: SPUUpdater {
        start()
        return controller.updater
    }

    /// Starts the updater at launch, so scheduled checks run and Sparkle can
    /// ask about them (see `FirstRunWindows`).
    func start() {
        guard !isStarted else { return }
        isStarted = true
        controller.startUpdater()
    }

    /// Checks now, or shows the update a background check already found.
    func checkForUpdates() {
        start()
        NSApp.activate()
        controller.checkForUpdates(nil)
    }
}

extension Updater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        availableVersion = item.displayVersionString
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        availableVersion = nil
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        // "Remind Me Later" keeps the reminder; skipping the version clears it.
        if choice == .skip {
            availableVersion = nil
        }
    }
}

extension Updater: @preconcurrency SPUStandardUserDriverDelegate {
    /// Lets Sparkle hand scheduled updates to the gentle reminder below
    /// instead of interrupting in this menu-bar app.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Background checks only show Sparkle's window when OpenShelf is already
    /// in front; otherwise the icon and menu say an update is waiting.
    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        // A menu-bar app isn't frontmost, so bring Sparkle's window forward.
        if handleShowingUpdate {
            NSApp.activate()
        } else {
            availableVersion = update.displayVersionString
        }
    }
}
