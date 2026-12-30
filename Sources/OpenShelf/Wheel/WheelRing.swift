import AppKit
import SwiftUI

/// The ring under a wheel: a section for each wheel, labelled with the keys
/// that open it. Resting a drag on a section switches to that wheel, so one
/// trigger is enough to reach them all.
enum WheelRing {
    /// The band drawn, just outside the wheel's glass rim.
    static let innerRadius: CGFloat = 149
    static let outerRadius: CGFloat = 177
    /// The band that takes the pointer: a little wider than the one drawn.
    static let hitInnerRadius: CGFloat = 145
    static let hitOuterRadius: CGFloat = 190
    /// Angular width of one section, in radians.
    static let sweep: CGFloat = 50 * .pi / 180
    /// The wheels from left to right.
    static let kinds = WheelCycle.order

    /// How long the pointer rests on a section before its wheel opens, so
    /// crossing the ring on the way out of the wheel doesn't switch it.
    static let delay: Duration = .milliseconds(150)

    /// Angle of a section's centre, in radians clockwise from 12 o'clock. The
    /// ring is centred on 6 o'clock, so the angles fall from left to right.
    static func centerAngle(of kind: WheelKind) -> CGFloat {
        let index = CGFloat(kinds.firstIndex(of: kind) ?? 0)
        return .pi + (CGFloat(kinds.count - 1) / 2 - index) * sweep
    }

    /// The section under `point`, or nil off the ring. Both points use a y-up
    /// coordinate space, like `WheelGeometry.wedge(at:center:)`.
    static func kind(at point: CGPoint, center: CGPoint) -> WheelKind? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance >= hitInnerRadius, distance <= hitOuterRadius else { return nil }
        var angle = atan2(dx, dy)
        if angle < 0 { angle += 2 * .pi }
        return kinds.first { abs(angle - centerAngle(of: $0)) <= sweep / 2 }
    }

    /// A section's label, e.g. "⇧⌥ Tools".
    static func label(for kind: WheelKind, trigger: NSEvent.ModifierFlags) -> String {
        "\(TriggerKey.describe(trigger)) \(kind.shortTitle)"
    }
}

/// Draws the ring, with the wheel that's showing lit up and the wheels that
/// have nothing for the dragged files dimmed.
struct WheelRingView: View {
    let current: WheelKind
    let available: Set<WheelKind>
    let hovered: WheelKind?

    var body: some View {
        ZStack {
            ForEach(WheelRing.kinds, id: \.self) { kind in
                RingSection(
                    kind: kind,
                    label: WheelRing.label(for: kind, trigger: Preferences.shared.trigger(for: kind)),
                    isCurrent: kind == current,
                    isHovered: kind == hovered
                )
                .opacity(available.contains(kind) ? 1 : 0.4)
            }
        }
    }
}

private struct RingSection: View {
    let kind: WheelKind
    let label: String
    let isCurrent: Bool
    let isHovered: Bool

    var body: some View {
        let center = WheelRing.centerAngle(of: kind)
        let shape = RoundedAnnularSector(
            startAngle: center - WheelRing.sweep / 2,
            endAngle: center + WheelRing.sweep / 2,
            innerRadius: WheelRing.innerRadius,
            outerRadius: WheelRing.outerRadius,
            gap: 6,
            cornerRadius: 9
        )
        ZStack {
            shape.fill(.regularMaterial)
            if isCurrent {
                shape.fill(Color.accentColor.opacity(0.9))
            } else if isHovered {
                shape.fill(Color.accentColor.opacity(0.4))
            }
            shape.stroke(.white.opacity(isCurrent || isHovered ? 0.55 : 0.4), lineWidth: 0.8)
            ArcText(text: label, angle: center, radius: (WheelRing.innerRadius + WheelRing.outerRadius) / 2)
                .foregroundStyle(isCurrent ? Color.white : Color.primary.opacity(0.85))
        }
        .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.title)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// Text along the bottom of a circle, reading left to right with its letters
/// standing up from the outside.
private struct ArcText: View {
    let text: String
    /// Where the middle of the text sits, in radians clockwise from 12 o'clock.
    let angle: CGFloat
    let radius: CGFloat

    private static let fontSize: CGFloat = 12.5
    private static let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)

    var body: some View {
        ZStack {
            ForEach(Array(letters.enumerated()), id: \.offset) { _, letter in
                Text(letter.text)
                    .font(.system(size: Self.fontSize, weight: .semibold))
                    .fixedSize()
                    .rotationEffect(.radians(Double(letter.angle) - .pi))
                    .offset(x: sin(letter.angle) * radius, y: -cos(letter.angle) * radius)
            }
        }
    }

    private var letters: [(text: String, angle: CGFloat)] {
        let widths = text.map { (String($0) as NSString).size(withAttributes: [.font: Self.font]).width }
        var x = -widths.reduce(0, +) / 2
        return zip(text, widths).map { character, width in
            defer { x += width }
            return (String(character), angle - (x + width / 2) / radius)
        }
    }
}
