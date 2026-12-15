import AppKit
import OSLog

/// Shows the system share picker (Messages, Mail, AirDrop, Notes, …) for files
/// at the pointer, for the Actions wheel's Share wedge.
///
/// The picker needs a view to point at, and the wheel's panel is gone by the
/// time a wedge runs, so it's anchored to a tiny invisible panel of its own
/// at the pointer. It waits for the mouse button to come up first: a drop is
/// still finishing when the wedge runs, and Return on a wheel shown mid-drag
/// runs the wedge while the files are still being dragged, so a picker shown
/// at once would open under a held button and catch the drop.
@MainActor
final class SharePicker: NSObject {
    static let shared = SharePicker()

    private static let log = Logger(subsystem: "app.openshelf.OpenShelf", category: "Share")

    /// How long to wait for a held mouse button before giving up.
    private static let releaseTimeout: Duration = .seconds(60)

    private var waitTask: Task<Void, Never>?
    private var anchorPanel: NSPanel?
    private var picker: NSSharingServicePicker?

    func show(_ urls: [URL]) {
        afterMouseUp { [weak self] in self?.present(urls, at: NSEvent.mouseLocation) }
    }

    /// Opens AirDrop's device list for `urls` without the picker (Tools → AirDrop).
    func airDrop(_ urls: [URL]) {
        afterMouseUp { [weak self] in
            guard let self else { return }
            guard let service = NSSharingService(named: .sendViaAirDrop) else {
                Self.log.error("AirDrop: no sharing service")
                ToastController.shared.show(Toast(systemImage: "exclamationmark.triangle", title: "AirDrop isn’t available", subtitle: "Turn on Wi-Fi and Bluetooth"), for: .seconds(3))
                return
            }
            // `canPerform` only advises; AirDrop reports a real failure to the delegate.
            let canPerform = service.canPerform(withItems: urls)
            Self.log.info("AirDrop: \(urls.count) files, canPerform \(canPerform), \(urls.map(\.absoluteString).joined(separator: " "), privacy: .private)")
            service.delegate = self
            NSApp.activate()
            service.perform(withItems: urls)
        }
    }

    private func afterMouseUp(_ action: @escaping @MainActor () -> Void) {
        waitTask?.cancel()
        waitTask = Task {
            let clock = ContinuousClock()
            let deadline = clock.now + Self.releaseTimeout
            // Always lets the current drop or key event finish first.
            repeat {
                try? await Task.sleep(for: .milliseconds(30))
                if Task.isCancelled || clock.now > deadline { return }
            } while NSEvent.pressedMouseButtons & 1 != 0
            action()
        }
    }

    private func present(_ urls: [URL], at location: NSPoint) {
        anchorPanel?.orderOut(nil)
        let panel = NSPanel(
            contentRect: NSRect(x: location.x - 1, y: location.y - 1, width: 2, height: 2),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.orderFrontRegardless()
        anchorPanel = panel

        let picker = NSSharingServicePicker(items: urls)
        picker.delegate = self
        self.picker = picker
        guard let anchor = panel.contentView else { return }
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    /// Hides the anchor. It and the picker are kept until the next Share, as
    /// the picker is still running the chosen service when it reports back.
    private func closeAnchor() {
        anchorPanel?.orderOut(nil)
    }

    /// What to say when a service couldn't share the files; nil when the user
    /// just cancelled its window.
    nonisolated static func failureToast(for error: Error, serviceTitle: String) -> Toast? {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == NSUserCancelledError { return nil }
        return Toast(systemImage: "exclamationmark.triangle", title: "Couldn’t share with \(serviceTitle)", subtitle: error.localizedDescription)
    }
}

extension SharePicker: @preconcurrency NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> (any NSSharingServiceDelegate)? {
        self
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        closeAnchor()
        // The service's own window (a Messages or Mail compose window, the
        // AirDrop browser) should come to the front, not open behind the app
        // the files were dragged from.
        if service != nil { NSApp.activate() }
    }

    /// No source window: the anchor is gone, so services open in a window of
    /// their own rather than as a sheet on it.
    func sharingService(_ sharingService: NSSharingService, sourceWindowForShareItems items: [Any], sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? {
        nil
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        if let toast = Self.failureToast(for: error, serviceTitle: sharingService.title) {
            ToastController.shared.show(toast, for: .seconds(3))
        }
    }
}
