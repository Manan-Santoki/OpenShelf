import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

/// Records global shortcuts for Settings → Wheels, one at a time.
@MainActor
@Observable
final class ShortcutRecording {
    static let shared = ShortcutRecording()

    /// The shortcut being recorded, if any.
    private(set) var recording: ShortcutAction?
    /// Why the last combination tried for a shortcut didn't work.
    private(set) var problems: [ShortcutAction: String] = [:]

    @ObservationIgnored private let preferences: Preferences
    /// Registers these shortcuts in place of any others, and returns the ones
    /// macOS refused.
    @ObservationIgnored private let register: ([ShortcutAction: KeyCombo]) -> Set<ShortcutAction>
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var resignKeyObserver: (any NSObjectProtocol)?

    init(
        preferences: Preferences = .shared,
        register: @escaping ([ShortcutAction: KeyCombo]) -> Set<ShortcutAction> = { GlobalHotKeys.shared.register($0) }
    ) {
        self.preferences = preferences
        self.register = register
    }

    func start(_ action: ShortcutAction) {
        stop()
        problems = [:]
        recording = action
        // Pause every shortcut, so that pressing one here is recorded (or
        // refused as taken) instead of opening a wheel or hiding shelves.
        _ = register([:])
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                self?.keyPressed(KeyCombo(event: event))
            }
            return nil
        }
        // Going elsewhere mid-recording must not leave the shortcuts paused.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    /// Ends recording, keeping the combination as it is, and turns the
    /// shortcuts back on.
    func stop() {
        guard let action = recording else { return }
        recording = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
        resignKeyObserver = nil
        problems[action] = nil
        registerAll(changed: action)
    }

    /// A key pressed while recording: Esc stops, a usable combination is
    /// taken, and anything else says why not and keeps recording.
    func keyPressed(_ combo: KeyCombo) {
        guard let action = recording else { return }
        if Int(combo.keyCode) == kVK_Escape {
            stop()
        } else if !combo.isValid {
            problems[action] = "Include ⌃, ⌥ or ⌘ in the shortcut."
        } else if let other = preferences.shortcut(using: combo, otherThan: action) {
            problems[action] = other.conflictMessage(for: combo)
        } else {
            preferences.setShortcut(combo, for: action)
            stop()
        }
    }

    /// Sets a combination without recording it: the default one, or nil for off.
    func set(_ combo: KeyCombo?, for action: ShortcutAction) {
        stop()
        problems = [:]
        if let combo, let other = preferences.shortcut(using: combo, otherThan: action) {
            problems[action] = other.conflictMessage(for: combo)
            return
        }
        preferences.setShortcut(combo, for: action)
        registerAll(changed: action)
    }

    private func registerAll(changed action: ShortcutAction) {
        if register(preferences.shortcuts).contains(action) {
            problems[action] = "Another app already uses that shortcut."
        }
    }
}

/// A Settings row for one global shortcut: click the button, then press a key
/// with ⌃, ⌥ or ⌘.
struct ShortcutRow: View {
    let action: ShortcutAction
    var preferences = Preferences.shared
    var recorder = ShortcutRecording.shared

    var body: some View {
        LabeledContent(action.title) {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 6) {
                    Button(isRecording ? "Type a shortcut…" : (combo?.displayString ?? "Off")) {
                        isRecording ? recorder.stop() : recorder.start(action)
                    }
                    .help("Click, then press a key together with ⌃, ⌥ or ⌘. Esc cancels.")
                    .accessibilityLabel(isRecording ? "Recording shortcut" : "Shortcut \(combo?.displayString ?? "off")")
                    if let standard = action.defaultCombo, combo != standard {
                        Button("Default") { recorder.set(standard, for: action) }
                    }
                    if combo != nil {
                        Button("Turn Off") { recorder.set(nil, for: action) }
                    }
                }
                if let problem = recorder.problems[action] {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .onDisappear { if isRecording { recorder.stop() } }
    }

    private var combo: KeyCombo? { preferences.shortcut(for: action) }
    private var isRecording: Bool { recorder.recording == action }
}
