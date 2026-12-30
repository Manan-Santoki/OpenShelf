import AppKit
import AudioToolbox
import Carbon.HIToolbox
import Testing
@testable import OpenShelf

struct WheelClickRuleTests {
    /// A highlight moving `every` so often.
    private struct Pointer {
        var rule = WheelClickRule()
        var now = ContinuousClock.now
        var every = Duration.seconds(1)

        mutating func move(to slot: Int?, isMove: Bool = true) -> Bool {
            now += every
            return rule.clicks(movingTo: slot, isMove: isMove, at: now)
        }

        mutating func moves(_ slots: [Int?]) -> [Bool] {
            var clicks: [Bool] = []
            for slot in slots { clicks.append(move(to: slot)) }
            return clicks
        }
    }

    @Test func eachDifferentWedgeClicksOnce() {
        var pointer = Pointer()
        let clicks = pointer.moves([0, 1, 1, 2, 1])
        #expect(clicks == [true, true, false, true, true])
    }

    @Test func leavingAndComingBackToTheSameWedgeIsSilent() {
        var pointer = Pointer()
        let clicks = pointer.moves([3, nil, 3, nil, 4])
        #expect(clicks == [true, false, false, false, true])
    }

    @Test func aWedgeTheWheelPicksIsSilentButRemembered() {
        var pointer = Pointer()
        let picked = pointer.move(to: 0, isMove: false)
        let clicks = pointer.moves([0, 1])
        #expect(!picked)
        #expect(clicks == [false, true])
    }

    @Test func aNewWheelStartsAfresh() {
        var pointer = Pointer()
        let first = pointer.move(to: 2)
        pointer.rule.wheelOpened()
        let second = pointer.move(to: 2)
        #expect(first && second)
    }

    /// 30 wedges in 0.3 s make a handful of clicks, spaced out.
    @Test func aQuickSweepDoesNotPileUp() {
        var pointer = Pointer(every: .milliseconds(10))
        let clicks = pointer.moves(Array(0..<30))
        #expect(clicks.indices.filter { clicks[$0] } == [0, 7, 14, 21, 28])
    }
}

@MainActor
struct WheelClickControllerTests {
    /// Counts clicks, with a clock that jumps a second at each reading.
    private final class Counter {
        var clicks = 0
        var prepared = 0
        var isOn = true
        private var now = ContinuousClock.now

        func later() -> ContinuousClock.Instant {
            now += .seconds(1)
            return now
        }
    }

    private func makeController(_ counter: Counter) -> WheelController {
        let controller = WheelController()
        controller.clickSound = WheelClickSound(
            isOn: { counter.isOn }, prepare: { counter.prepared += 1 }, play: { counter.clicks += 1 }, now: counter.later
        )
        controller.itemsProvider = { kind, _ in
            kind == .convert ? [.convert(.png), .convert(.jpg), .convert(.pdf)] : kind == .actions ? [.action(.share), .action(.copyPath)] : []
        }
        return controller
    }

    private func key(_ text: String, _ keyCode: Int) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(keyCode)
        )!
    }

    @Test func arrowsClickButOpeningSwitchingAndSearchingDoNot() {
        let counter = Counter()
        let controller = makeController(counter)
        defer { controller.endKeyboardMode(hidingWheel: true) }
        let urls = [URL(fileURLWithPath: "/tmp/a.png")]
        #expect(controller.presentForKeyboard(urls: urls, at: NSPoint(x: 400, y: 400)))
        #expect(controller.model.highlightedSlot == 0)
        #expect(counter.clicks == 0)
        #expect(counter.prepared == 1)

        #expect(controller.handleKey(key("", kVK_RightArrow)))
        #expect(counter.clicks == 1)
        #expect(controller.handleKey(key("", kVK_RightArrow)))
        #expect(counter.clicks == 2)

        // Tab shows another wheel on its first wedge; typing filters the wedges.
        #expect(controller.handleKey(key("\t", kVK_Tab)))
        #expect(controller.model.highlightedSlot == 0)
        #expect(controller.handleKey(key("", kVK_RightArrow)))
        #expect(counter.clicks == 3)
        #expect(controller.handleKey(key("p", kVK_ANSI_P)))
        #expect(controller.model.highlightedSlot == 0)
        #expect(controller.handleKey(key("\u{1B}", kVK_Escape)))
        #expect(counter.clicks == 3)

        // Opened again: silent until the highlight moves.
        #expect(controller.presentForKeyboard(urls: urls, at: NSPoint(x: 400, y: 400)))
        #expect(counter.clicks == 3)
    }

    @Test func aDragClicksOnEachWedgeItMovesOnto() throws {
        let counter = Counter()
        let controller = makeController(counter)
        let urls = [URL(fileURLWithPath: "/tmp/a.png")]
        controller.present([.convert(.png), .convert(.jpg), .convert(.pdf)], at: NSPoint(x: 400, y: 400))
        defer { controller.dismiss(after: .zero) }
        let hover = try #require(controller.dropView.onHover)

        // Opens with the pointer in the hub, then moves out.
        hover(nil, urls)
        hover(1, urls)
        hover(1, urls)
        #expect(counter.clicks == 1)
        // Off the wheel and back, then on to the next wedge.
        hover(nil, [])
        hover(1, urls)
        #expect(counter.clicks == 1)
        hover(2, urls)
        #expect(counter.clicks == 2)

        // Another wheel in its place, under a pointer that hasn't moved.
        controller.present([.action(.share), .action(.copyPath), .convert(.png)], at: NSPoint(x: 400, y: 400))
        hover(2, urls)
        #expect(controller.model.highlightedSlot == 2)
        #expect(counter.clicks == 2)
    }

    @Test func offIsSilent() throws {
        let counter = Counter()
        counter.isOn = false
        let controller = makeController(counter)
        controller.present([.convert(.png), .convert(.jpg)], at: NSPoint(x: 400, y: 400))
        defer { controller.dismiss(after: .zero) }
        let hover = try #require(controller.dropView.onHover)
        hover(nil, [])
        hover(1, [])
        #expect(controller.model.highlightedSlot == 1)
        #expect(counter.clicks == 0)
        #expect(counter.prepared == 0)
    }
}

struct WheelClickPreferenceTests {
    @MainActor
    @Test func defaultsOffAndPersists() throws {
        let suite = "OpenShelfTests.playsWheelClicks.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!Preferences(defaults: defaults).playsWheelClicks)
        Preferences(defaults: defaults).playsWheelClicks = true
        #expect(Preferences(defaults: defaults).playsWheelClicks)
    }
}

struct InterfaceSoundTests {
    /// The sound is on this Mac, short, and one the system treats as an
    /// interface sound, so it's silent when those are turned off.
    @Test func theClickShipsWithMacOSAndIsAnInterfaceSound() throws {
        let file = try #require(InterfaceSound.wheelClick.file)
        var id: SystemSoundID = 0
        // A build machine may have no sound server to load it.
        guard AudioServicesCreateSystemSoundID(file as CFURL, &id) == kAudioServicesNoError else { return }
        defer { AudioServicesDisposeSystemSoundID(id) }
        var isInterfaceSound: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        #expect(AudioServicesGetProperty(kAudioServicesPropertyIsUISound, size, &id, &size, &isInterfaceSound) == kAudioServicesNoError)
        #expect(isInterfaceSound == 1)
    }

    @Test func fallsBackWhenASoundIsMissing() {
        #expect(InterfaceSound(paths: ["/nowhere.aif", "/System/Library/Sounds/Tink.aiff"]).file?.lastPathComponent == "Tink.aiff")
        #expect(InterfaceSound(paths: ["/nowhere.aif"]).file == nil)
    }
}
