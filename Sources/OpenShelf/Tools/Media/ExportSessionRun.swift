@preconcurrency import AVFoundation
import Foundation

/// Runs an `AVAssetExportSession` at most once and lets the task running it
/// cancel it from any thread.
///
/// AVFoundation raises an Objective-C exception, which ends the app, when a
/// session is told to export after it has been cancelled ("Cannot call
/// exportAsynchronouslyWithCompletionHandler: more than once"). The obvious
/// `withTaskCancellationHandler { exportAsynchronously } onCancel: { cancelExport() }`
/// does exactly that when the task is already cancelled: Swift runs the cancel
/// handler first, then the body. Here starting and cancelling share a lock, so
/// the session starts only if nothing has cancelled it, is cancelled only once
/// it has started, and is never started twice.
final class ExportSessionRun: @unchecked Sendable {
    private enum State {
        case ready, started, cancelled
    }

    let session: AVAssetExportSession
    private let lock = NSLock()
    private var state = State.ready

    init(_ session: AVAssetExportSession) {
        self.session = session
    }

    /// How far the export has got, from 0 to 1.
    var progress: Double { Double(session.progress) }

    /// Starts the export and returns when it ends; cancelling the task cancels
    /// it. Returns whether it started: false when it was cancelled first, or
    /// has already run.
    @discardableResult
    func run() async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                lock.lock()
                guard state == .ready else {
                    lock.unlock()
                    continuation.resume(returning: false)
                    return
                }
                state = .started
                // Started while holding the lock, so a cancel either comes first
                // (and this never starts) or sees it already started.
                session.exportAsynchronously { continuation.resume(returning: true) }
                lock.unlock()
            }
        } onCancel: {
            cancel()
        }
    }

    /// Cancels the export if it's running, or stops it from starting if it
    /// hasn't yet. Safe to call from any thread, any number of times.
    func cancel() {
        let isStarted = lock.withLock {
            switch state {
            case .ready:
                state = .cancelled
                return false
            case .started:
                return true
            case .cancelled:
                return false
            }
        }
        // `exportAsynchronously` has returned by now (it's called under the
        // lock); there's nothing to cancel once the export has ended.
        guard isStarted else { return }
        switch session.status {
        case .completed, .failed, .cancelled: return
        default: session.cancelExport()
        }
    }
}
