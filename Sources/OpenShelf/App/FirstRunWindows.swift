import Foundation

/// When to show what OpenShelf may ask or offer by itself at launch: the tour,
/// and Sparkle's question about checking for updates.
///
/// Someone who picked Open OpenShelf Wheel in Finder while OpenShelf was closed
/// is waiting for a wheel, so when a service request opened the app the tour
/// is left for the next launch and the updater starts a little later.
@MainActor
final class FirstRunWindows {
    private let startUpdater: () -> Void
    private let showTour: () -> Void
    private var pending: Task<Void, Never>?

    init(startUpdater: @escaping () -> Void, showTour: @escaping () -> Void) {
        self.startUpdater = startUpdater
        self.showTour = showTour
    }

    /// Call once at launch.
    /// - Parameter isOrdinaryLaunch: False when macOS opened OpenShelf for
    ///   something, such as a service request. It doesn't say what for, so
    ///   the windows wait `grace` for a request before showing after all.
    func launched(isOrdinaryLaunch: Bool, grace: Duration = .seconds(5)) {
        guard !isOrdinaryLaunch else {
            startUpdater()
            showTour()
            return
        }
        after(grace) { [startUpdater, showTour] in
            startUpdater()
            showTour()
        }
    }

    /// A service request arrived. If the windows are still waiting, it's what
    /// opened the app: skip the tour, and let the updater start once there has
    /// been time to use the wheel.
    func serviceRequested(updaterDelay: Duration = .seconds(60)) {
        guard let pending else { return }
        pending.cancel()
        after(updaterDelay, startUpdater)
    }

    private func after(_ delay: Duration, _ show: @escaping () -> Void) {
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.pending = nil
            show()
        }
    }
}
