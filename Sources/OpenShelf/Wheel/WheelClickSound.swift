import AudioToolbox
import SwiftUI

/// Decides which moves of the wheel's highlight click: one onto a different
/// wedge does, but not leaving the wheel, coming back to the same wedge, or a
/// wedge the wheel highlights by itself.
struct WheelClickRule {
    /// About as long as the click can be heard, so sweeping across many wedges
    /// ticks along instead of piling clicks on top of each other.
    static let shortestGap: Duration = .milliseconds(70)

    /// The last wedge highlighted, kept while the pointer is off the wedges.
    private var lastSlot: Int?
    private var lastClick: ContinuousClock.Instant?

    mutating func wheelOpened() {
        lastSlot = nil
    }

    /// Whether highlighting `slot` clicks. `isMove` is false when the wheel
    /// chose the wedge itself, e.g. the first one as it opens.
    mutating func clicks(movingTo slot: Int?, isMove: Bool, at now: ContinuousClock.Instant) -> Bool {
        guard let slot, slot != lastSlot else { return false }
        lastSlot = slot
        guard isMove else { return false }
        if let lastClick, now - lastClick < Self.shortestGap { return false }
        lastClick = now
        return true
    }
}

/// The optional click as the wheel's highlight moves (Settings → Wheels).
@MainActor
final class WheelClickSound {
    private var rule = WheelClickRule()
    private let isOn: () -> Bool
    private let prepare: () -> Void
    private let play: () -> Void
    private let now: () -> ContinuousClock.Instant

    init(
        isOn: @escaping () -> Bool = { Preferences.shared.playsWheelClicks },
        prepare: @escaping () -> Void = { InterfaceSound.wheelClick.prepare() },
        play: @escaping () -> Void = { InterfaceSound.wheelClick.play() },
        now: @escaping () -> ContinuousClock.Instant = { .now }
    ) {
        self.isOn = isOn
        self.prepare = prepare
        self.play = play
        self.now = now
    }

    func wheelOpened() {
        rule.wheelOpened()
        if isOn() { prepare() }
    }

    func highlightMoved(to slot: Int?, isMove: Bool) {
        guard rule.clicks(movingTo: slot, isMove: isMove, at: now()), isOn() else { return }
        play()
    }
}

/// A short sound that ships with macOS, played by the system sound server as
/// an interface sound: at the alert volume, on the output chosen for sound
/// effects, and not at all while "Play user interface sound effects" is off.
/// The server checks that setting itself for each sound, as
/// `kAudioServicesPropertyIsUISound` is on unless an app turns it off.
///
/// Everything happens on a queue of its own, so a drag never waits for audio.
final class InterfaceSound: @unchecked Sendable {
    /// The soft key tick macOS plays for Slow Keys, else Tink.
    static let wheelClick = InterfaceSound(paths: [
        "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/accessibility/Slow Keys, 1st Key Pressed.aif",
        "/System/Library/Sounds/Tink.aiff",
    ])

    /// How many may sound at once. When the server is slow to start, say while
    /// headphones wake up, the rest are dropped rather than played in a burst.
    private static let mostAtOnce = 2

    private let paths: [String]
    private let queue = DispatchQueue(label: "app.openshelf.interface-sound", qos: .userInteractive)
    // Only used on `queue`.
    private var soundID: SystemSoundID?
    private var playingCount = 0

    init(paths: [String]) {
        self.paths = paths
    }

    /// The first of the sounds this Mac has.
    var file: URL? {
        paths.first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// Loads the sound, so the first click is as prompt as the rest.
    func prepare() {
        queue.async { self.load() }
    }

    func play() {
        queue.async {
            self.load()
            guard let soundID = self.soundID, self.playingCount < Self.mostAtOnce else { return }
            self.playingCount += 1
            // Called for every attempt, even one that stays silent or fails.
            AudioServicesPlaySystemSoundWithCompletion(soundID) {
                self.queue.async { self.playingCount -= 1 }
            }
        }
    }

    private func load() {
        guard soundID == nil, let file else { return }
        var id: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(file as CFURL, &id) == kAudioServicesNoError else { return }
        soundID = id
    }
}

/// Settings → Wheels: the click's toggle.
struct WheelSoundSection: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Section {
            Toggle("Play a click when moving to another wedge", isOn: $preferences.playsWheelClicks)
        } footer: {
            Text("Follows the alert volume and interface sound effects set in System Settings → Sound.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
