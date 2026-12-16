import CoreGraphics

/// Layout of a wheel: a hub surrounded by equal wedges, wedge 0 centred at
/// 12 o'clock and the rest following clockwise.
struct WheelGeometry {
    /// Matches flipfile's ring dimensions (`RING_OUTER = 118`, `RING_INNER = 57.6`,
    /// open core diameter `103.2`, ring diameter `236`).
    static let outerRadius: CGFloat = 118
    static let innerRadius: CGFloat = 57.6
    /// Room around the wheel for its shadow, radial hover pop-out, and the label/search pill above it.
    static let margin: CGFloat = 90
    static var panelSide: CGFloat { (outerRadius + margin) * 2 }

    var wedgeCount: Int
    var innerRadius: CGFloat = Self.innerRadius
    var outerRadius: CGFloat = Self.outerRadius

    /// Angular width of one wedge, in radians.
    var sweep: CGFloat { wedgeCount > 0 ? 2 * .pi / CGFloat(wedgeCount) : 0 }

    /// Angle of a wedge's centre, in radians clockwise from 12 o'clock.
    func centerAngle(ofWedge index: Int) -> CGFloat {
        sweep * CGFloat(index)
    }

    /// How far out a wedge's label sits. Narrow wedges are wider further out,
    /// so their labels sit a little outward.
    var labelRadius: CGFloat {
        (innerRadius + outerRadius) / 2 + (wedgeCount > 8 ? 5 : 0)
    }

    /// The width a wedge's label gets.
    var labelWidth: CGFloat { labelWidth(atRadius: labelRadius) }

    /// How wide a wedge's label can be at `radius` without reaching its
    /// neighbours: the chord across the wedge there, less the gap between wedges.
    func labelWidth(atRadius radius: CGFloat, maximum: CGFloat = 74) -> CGFloat {
        guard wedgeCount > 1 else { return maximum }
        let chord: CGFloat = 2 * radius * sin(sweep / 2)
        return max(0, min(maximum, chord - 8))
    }

    /// Horizontal width available to a wedge's label at `index`.
    /// At 12 and 6 o'clock the tangential chord is horizontal; at 3 and 9 o'clock
    /// the radial ring thickness (`outerRadius - innerRadius`) bounds horizontal text.
    func horizontalLabelWidth(forWedge index: Int) -> CGFloat {
        let tangential = min(labelWidth, 64)
        let radial = max(0, (outerRadius - innerRadius) - 12)
        let angle = centerAngle(ofWedge: index)
        let horizontalWeight = sin(angle) * sin(angle)
        return tangential * (1 - horizontalWeight) + radial * horizontalWeight
    }

    /// The wedge under `point`, or nil over the hub or outside the wheel.
    /// Both points use a y-up coordinate space (AppKit's default).
    func wedge(at point: CGPoint, center: CGPoint) -> Int? {
        guard wedgeCount > 0 else { return nil }
        let dx = point.x - center.x
        let dy = point.y - center.y
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance >= innerRadius, distance <= outerRadius else { return nil }

        var angle = atan2(dx, dy)  // clockwise from 12 o'clock in y-up space
        if angle < 0 { angle += 2 * .pi }
        return Int((angle + sweep / 2) / sweep) % wedgeCount
    }
}
