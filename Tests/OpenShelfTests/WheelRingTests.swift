import AppKit
import Testing
@testable import OpenShelf

/// The ring under a wheel: resting on a section opens that wheel.
@MainActor
struct WheelRingTests {
    private let photo = URL(fileURLWithPath: "/tmp/Photo.png")
    private let convert: [WheelItem] = [.convert(.png), .convert(.jpg)]
    private let tools: [WheelItem] = [.tool(.crop), .tool(.resize), .tool(.annotate)]

    /// A point `distance` from the centre, `degrees` clockwise from 12 o'clock (y-up).
    private func point(_ degrees: CGFloat, _ distance: CGFloat) -> CGPoint {
        let angle = degrees * .pi / 180
        return CGPoint(x: sin(angle) * distance, y: cos(angle) * distance)
    }

    /// A controller showing the Convert wheel for a drag, switching as the app does.
    private func dragController(available: [WheelKind]) -> WheelController {
        let controller = WheelController()
        controller.onSwitchWheel = { [weak controller] kind, _ in
            controller?.present(kind == .tools ? tools : convert, at: .zero, kind: kind, available: available)
        }
        controller.present(convert, at: NSPoint(x: 400, y: 400), kind: .convert, available: available)
        return controller
    }

    @Test func sectionsRunLeftToRightUnderTheWheel() {
        #expect(WheelRing.kind(at: point(230, 163), center: .zero) == .convert)
        #expect(WheelRing.kind(at: point(180, 163), center: .zero) == .tools)
        #expect(WheelRing.kind(at: point(130, 163), center: .zero) == .actions)
        // Nothing beside or above the wheel, on its wedges, or far outside.
        #expect(WheelRing.kind(at: point(0, 163), center: .zero) == nil)
        #expect(WheelRing.kind(at: point(90, 163), center: .zero) == nil)
        #expect(WheelRing.kind(at: point(180, 120), center: .zero) == nil)
        #expect(WheelRing.kind(at: point(180, 200), center: .zero) == nil)
    }

    @Test func ringClearsTheWedgesAndFitsThePanel() {
        #expect(WheelRing.hitInnerRadius > WheelGeometry.outerRadius)
        #expect(WheelRing.hitOuterRadius <= WheelGeometry.panelSide / 2)
    }

    @Test func labelsNameTheKeys() {
        #expect(WheelRing.label(for: .tools, trigger: [.shift, .option]) == "⌥⇧ Tools")
        #expect(WheelRing.label(for: .actions, trigger: .control) == "⌃ Actions")
    }

    @Test func restingOnASectionOpensItsWheel() async {
        let controller = dragController(available: [.convert, .tools])
        defer { controller.dismiss(after: .zero) }
        controller.hoverRing(.tools, urls: [photo])
        // Not straight away: the pointer may only be crossing.
        #expect(controller.model.kind == .convert)
        await controller.ringTask?.value
        #expect(controller.model.kind == .tools)
        #expect(controller.model.items == tools)
    }

    @Test func crossingTheRingChangesNothing() async {
        let controller = dragController(available: [.convert, .tools])
        defer { controller.dismiss(after: .zero) }
        controller.hoverRing(.tools, urls: [photo])
        let resting = controller.ringTask
        controller.hoverRing(nil, urls: [])
        await resting?.value
        #expect(controller.model.kind == .convert)
        #expect(controller.model.hoveredKind == nil)
    }

    @Test func wheelsWithNothingToShowStayShut() async {
        let controller = dragController(available: [.convert, .actions])
        defer { controller.dismiss(after: .zero) }
        controller.hoverRing(.tools, urls: [photo])
        await controller.ringTask?.value
        #expect(controller.model.kind == .convert)
    }

    @Test func switchesAKeyboardWheelToo() {
        let controller = WheelController()
        controller.itemsProvider = { kind, _ in
            switch kind {
            case .convert: convert
            case .tools: tools
            case .actions: []
            }
        }
        #expect(controller.presentForKeyboard(urls: [photo], at: NSPoint(x: 400, y: 400)))
        defer { controller.endKeyboardMode(hidingWheel: true) }
        #expect(controller.model.availableKinds == [.convert, .tools])
        // Without waiting: a keyboard wheel closes when another test's takes the focus.
        controller.switchWheel(to: .tools, urls: [])
        #expect(controller.model.kind == .tools)
        #expect(controller.model.items == tools)
        #expect(controller.isInKeyboardMode)
    }
}
