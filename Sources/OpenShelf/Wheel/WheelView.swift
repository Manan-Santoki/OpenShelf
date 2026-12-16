import AppKit
import SwiftUI

struct WheelView: View {
    let model: WheelModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let slots: [WheelSlot] = model.slots
        let geometry = WheelGeometry(wedgeCount: slots.count)
        let badges: [Int: String] = model.showsBadges ? WheelBadges.keys(for: slots) : [:]
        let isBloomed = model.isBloomed
        let pageAnimation: Animation = reduceMotion ? .easeOut(duration: 0.15) : .easeInOut(duration: 0.18)

        ZStack {
            // Format / action ring rendered directly above the single native NSGlassEffectView
            // managed by `NativeGlassBackdrop` in `WheelDropView` (no dark backing disc or fake
            // outer shadow, so the gaps between slices stay crystal clear like flipfile).
            ZStack {
                ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                    let isHighlighted = model.highlightedSlot == index
                    PetalView(
                        slot: slot,
                        geometry: geometry,
                        index: index,
                        page: model.page,
                        pageCount: model.pageCount,
                        isHighlighted: isHighlighted,
                        isDwelling: model.dwellingSlot == index,
                        badge: badges[index]
                    )
                    // Outer bloom wrapper: exact flipfile staggered rotational bloom
                    // (`scale(0.55) rotate(-10deg)` -> identity, 450ms cubic-bezier(0.34, 1.56, 0.64, 1), 25ms stagger).
                    .scaleEffect(isBloomed || reduceMotion ? 1 : FlipGlassTheme.bloomStartScale)
                    .rotationEffect(.degrees(isBloomed || reduceMotion ? 0 : FlipGlassTheme.bloomStartDegrees))
                    .animation(
                        FlipGlassTheme.bloomTransformAnimation(index: index, opening: isBloomed, reduceMotion: reduceMotion),
                        value: isBloomed
                    )
                    .opacity(isBloomed ? 1 : 0)
                    .animation(
                        FlipGlassTheme.bloomOpacityAnimation(index: index, opening: isBloomed, reduceMotion: reduceMotion),
                        value: isBloomed
                    )
                    // Ensure the popped active slice always draws cleanly above adjacent slices.
                    .zIndex(isHighlighted ? 10 : 0)
                }
            }
            // A different wheel gets fresh petals rather than morphing the old ones.
            .id(model.itemsID)

            // Center glass core disc (flipfile `CoreDisc`): starts at 120pt and smoothly scales
            // down to 0.86 (103.2pt) as the ring blooms, showing crisp centered title + hint + badge.
            CoreDiscView(
                title: coreTitle,
                hint: coreHint,
                badge: coreBadge,
                isOpen: isBloomed,
                isActive: model.highlighted != nil
            )
            .opacity(model.isPresented ? 1 : 0)
            .animation(.easeOut(duration: 0.18), value: model.isPresented)

            // Top pill only appears while searching or showing a transient hint so normal drag
            // keeps flipfile's pure floating-circle silhouette.
            if let search = model.search {
                SearchPill(query: search, result: model.searchResultLabel)
                    .offset(y: -(geometry.outerRadius + 26))
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else if let hint = model.hint {
                HintPill(text: PillText.shorten(hint, toFit: PillText.room, at: .tail))
                    .offset(y: -(geometry.outerRadius + 26))
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .frame(width: WheelGeometry.panelSide, height: WheelGeometry.panelSide)
        // Turning the page swaps the petals' contents in place; the wheel stays put.
        .animation(pageAnimation, value: model.page)
    }

    /// Bold title inside the core circle: hovered wedge name, or file summary / "Drop".
    private var coreTitle: String {
        if let label = model.highlighted?.label { return label }
        return model.dragSummary.isEmpty ? "Drop" : model.dragSummary
    }

    /// Muted hint line under the core title, matching flipfile's `coreText.ts`.
    private var coreHint: String {
        if let highlighted = model.highlighted {
            switch highlighted {
            case .more, .back:
                return model.wheelName != nil ? "Press Return" : "Hold to turn"
            case .item:
                return model.wheelName != nil ? "Click or Return" : "Release to apply"
            case .empty:
                return ""
            }
        }
        if model.pageCount > 1 {
            return "Page \(model.page + 1) of \(model.pageCount)"
        }
        return model.wheelName != nil ? "Pick a wedge" : "Point to choose"
    }

    /// Small pill badge below the hint (wheel name in keyboard mode, or page indicator while hovering).
    private var coreBadge: String? {
        if let name = model.wheelName {
            return PillText.shorten(name, toFit: 84, at: .tail)
        }
        if model.highlighted != nil, model.pageCount > 1 {
            return "\(model.page + 1) / \(model.pageCount)"
        }
        return nil
    }
}

/// Transient hint pill above the wheel (e.g. "Choose a wedge with the arrow keys").
private struct HintPill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: PillText.fontSize, weight: .semibold))
            .lineLimit(1)
            .contentTransition(.interpolate)
            .foregroundStyle(FlipGlassTheme.idleForeground)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background {
                Capsule()
                    .fill(FlipGlassTheme.toastBackground)
                    .overlay(
                        Capsule().strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.28), .white.opacity(0.08)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1.0
                        )
                    )
                    .shadow(color: FlipGlassTheme.toastShadow, radius: 10, y: 4)
            }
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// The search bar that appears above the wheel while typing in keyboard mode.
private struct SearchPill: View {
    let query: WheelSearchQuery
    let result: String?

    var body: some View {
        let fitted = PillText.search(query: query.text, result: result)
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(FlipGlassTheme.mutedForeground)
            if query.isEmpty {
                caret
                Text("Search tools").foregroundStyle(FlipGlassTheme.mutedForeground)
            } else {
                // The end of a long query is what was just typed.
                Text(fitted.query)
                    .foregroundStyle(FlipGlassTheme.idleForeground)
                    .padding(.horizontal, query.isAllSelected ? 2 : 0)
                    .background(query.isAllSelected ? Color.white.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 3))
                if !query.isAllSelected { caret }
            }
            if let result = fitted.result {
                Text("· \(result)")
                    .foregroundStyle(FlipGlassTheme.mutedForeground)
            }
        }
        .font(.system(size: PillText.fontSize, weight: .semibold))
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 26)
        .frame(maxWidth: WheelGeometry.panelSide - 16)
        .background {
            Capsule()
                .fill(FlipGlassTheme.toastBackground)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.38), lineWidth: 1.0))
                .shadow(color: FlipGlassTheme.toastShadow, radius: 10, y: 4)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Search \(query.text)")
    }

    private var caret: some View {
        Rectangle()
            .fill(Color.white.opacity(0.92))
            .frame(width: 1.5, height: 14)
    }
}

private struct PetalView: View {
    let slot: WheelSlot
    let geometry: WheelGeometry
    let index: Int
    let page: Int
    let pageCount: Int
    let isHighlighted: Bool
    let isDwelling: Bool
    /// The number key shown while ⌘ is held on a keyboard wheel.
    var badge: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isNavSlot: Bool {
        switch slot {
        case .more, .back: true
        case .item, .empty: false
        }
    }

    var body: some View {
        let center: CGFloat = geometry.centerAngle(ofWedge: index)
        let shape = RoundedAnnularSector(
            startAngle: center - geometry.sweep / 2,
            endAngle: center + geometry.sweep / 2,
            innerRadius: geometry.innerRadius,
            outerRadius: geometry.outerRadius,
            gap: FlipGlassTheme.sliceGap,
            cornerRadius: FlipGlassTheme.sliceCornerRadius
        )
        let isCrowded: Bool = geometry.wedgeCount > 8
        let labelRadius: CGFloat = geometry.labelRadius
        let labelX: CGFloat = sin(center) * labelRadius
        let labelY: CGFloat = -cos(center) * labelRadius
        let popOffset = FlipGlassTheme.hoverPopOffset(
            angle: center,
            wedgeCount: geometry.wedgeCount,
            isHighlighted: isHighlighted,
            reduceMotion: reduceMotion
        )
        let popScale = FlipGlassTheme.hoverPopScale(
            wedgeCount: geometry.wedgeCount,
            isHighlighted: isHighlighted,
            reduceMotion: reduceMotion
        )

        ZStack {
            ZStack {
                // Idle layers stay mounted so sweeping quickly across slices cross-fades cleanly without flicker.
                shape.fill(Color.white.opacity(isNavSlot ? FlipGlassTheme.navSliceFrostOpacity : FlipGlassTheme.sliceFrostOpacity))
                    .opacity(isHighlighted ? 0 : 1)
                if !slot.isEmpty {
                    shape.fill(FlipGlassTheme.legibilityBandGradient(geometry: geometry))
                        .opacity(isHighlighted ? 0 : 1)
                }
                // Luminous white active layer (`#seg-active`).
                shape.fill(FlipGlassTheme.activeSliceGradient)
                    .opacity(isHighlighted ? 1 : 0)
                // Diagonal specular glass rim (`#seg-rim`).
                shape.stroke(FlipGlassTheme.sliceRimGradient, lineWidth: 1.0)
            }
            // A placeholder on a paged wheel's last page: there, but faint.
            .opacity(slot.isEmpty ? 0.25 : 1)
            .shadow(color: isHighlighted ? FlipGlassTheme.activeGlow : .clear, radius: 10, y: 0)
            .animation(FlipGlassTheme.highlightFillAnimation, value: isHighlighted)

            let labelWidth = geometry.horizontalLabelWidth(forWedge: index)
            PetalLabel(
                slot: slot,
                isCrowded: isCrowded,
                width: labelWidth,
                page: page,
                pageCount: pageCount,
                isHighlighted: isHighlighted,
                isDwelling: isDwelling
            )
            .frame(width: labelWidth)
            .foregroundStyle(
                isHighlighted
                    ? FlipGlassTheme.activeForeground
                    : (isNavSlot ? FlipGlassTheme.navForeground : FlipGlassTheme.idleForeground)
            )
            .shadow(color: isHighlighted ? .clear : .black.opacity(FlipGlassTheme.labelHaloOpacity), radius: 2.5)
            .shadow(color: isHighlighted ? .clear : .black.opacity(0.35), radius: 1, y: 1)
            .offset(x: labelX, y: labelY)
            // Fill the wheel so a turn swings the label around its centre.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(slot)
            .transition(pageTurnTransition)

            if let badge {
                // Near the wedge's outer, clockwise corner.
                let angle: CGFloat = center + geometry.sweep * 0.3
                let radius: CGFloat = geometry.outerRadius - 13
                Text(badge)
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(isHighlighted ? FlipGlassTheme.activeForeground : .white)
                    .frame(width: 16, height: 16)
                    .background(
                        Circle()
                            .fill(isHighlighted ? Color.black.opacity(0.14) : FlipGlassTheme.tintColor(opacity: 0.78))
                            .overlay(Circle().strokeBorder(.white.opacity(isHighlighted ? 0.3 : 0.25), lineWidth: 0.75))
                    )
                    .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        // Inner hover wrapper: pops outward immediately with flipfile's exact 250ms overshoot curve.
        .scaleEffect(popScale)
        .offset(popOffset)
        .animation(FlipGlassTheme.hoverPopAnimation(reduceMotion: reduceMotion), value: isHighlighted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.map { "\(slot.accessibilityLabel), Command \($0)" } ?? slot.accessibilityLabel)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .accessibilityHidden(slot.isEmpty)
    }

    /// The outgoing contents fade out turning a little clockwise as the new
    /// ones fade in after them; just a fade with Reduce Motion.
    private var pageTurnTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .modifier(active: Turned(degrees: -10), identity: Turned(degrees: 0))),
            removal: .opacity.combined(with: .modifier(active: Turned(degrees: 10), identity: Turned(degrees: 0)))
        )
    }
}

private struct Turned: ViewModifier {
    let degrees: Double

    func body(content: Content) -> some View {
        content.rotationEffect(.degrees(degrees))
    }
}

/// What a petal shows: an action's symbol and name, a format's name, or for
/// More and Back a symbol in a ring that fills while the pointer rests there,
/// over dots for the pages.
private struct PetalLabel: View {
    let slot: WheelSlot
    let isCrowded: Bool
    let width: CGFloat
    let page: Int
    let pageCount: Int
    let isHighlighted: Bool
    let isDwelling: Bool

    var body: some View {
        switch slot {
        case .item(let item):
            VStack(spacing: 3) {
                if let systemImage = item.systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: isCrowded ? 13 : 15, weight: .semibold))
                        .symbolRenderingMode(isHighlighted ? .monochrome : .hierarchical)
                } else if let appIconPath = item.appIconPath {
                    Image(nsImage: AppIcons.icon(forFile: appIconPath))
                        .resizable()
                        .frame(width: isCrowded ? 16 : 19, height: isCrowded ? 16 : 19)
                }
                let base = WedgeLabel.baseSize(for: item)
                Text(WedgeLabel.text(item.title))
                    .font(.system(size: WedgeLabel.fontSize(for: item.title, base: base, width: width) ?? base * WedgeLabel.minimumScale, weight: .semibold))
                    .tracking(WedgeLabel.tracking)
                    .multilineTextAlignment(.center)
                    .lineLimit(WedgeLabel.lineLimit)
                    // Only for a name WedgeLabelTests already flags.
                    .minimumScaleFactor(0.65)
            }
        case .more, .back:
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .stroke(lineWidth: 2)
                        .opacity(0.25)
                    Circle()
                        .trim(from: 0, to: isDwelling ? 1 : 0)
                        .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(isDwelling ? .linear(duration: PageTurnDwell.delaySeconds) : .easeOut(duration: 0.12), value: isDwelling)
                    if let systemImage = slot.systemImage {
                        Image(systemName: systemImage)
                            .font(.system(size: 12, weight: .bold))
                    }
                }
                .frame(width: 26, height: 26)
                PageDots(page: page, count: pageCount)
            }
        case .empty:
            EmptyView()
        }
    }
}

/// One dot per page, the current one solid.
private struct PageDots: View {
    let page: Int
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .frame(width: 4, height: 4)
                    .opacity(index == page ? 1 : 0.35)
            }
        }
    }
}

/// Flipfile's clear glass core disc (`CoreDisc.tsx` + `glass.css` `.stage.native .glass` + `core.css`).
/// Painted cleanly over the window's single `NativeGlassBackdrop` without nesting a second glass view.
private struct CoreDiscView: View {
    let title: String
    let hint: String
    let badge: String?
    let isOpen: Bool
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var titleFontSize: CGFloat {
        if title.count > 10 { return 11.5 }
        if title.count > 7 { return 13.5 }
        return 16
    }

    var body: some View {
        let size = FlipGlassTheme.coreIdleDiameter
        ZStack {
            // Clear native glass finish with subtle dark shade so white text reads over both light & dark windows.
            Circle()
                .fill(FlipGlassTheme.tintColor(opacity: 0.22))
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: .clear, location: 0.64),
                            .init(color: .white.opacity(0.10), location: 1.0),
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: size / 2
                    )
                )
            Circle()
                .fill(
                    RadialGradient(
                        colors: [.white.opacity(0.07), .clear],
                        center: UnitPoint(x: 0.30, y: 0.10),
                        startRadius: 0,
                        endRadius: size * 0.50
                    )
                )

            // Conic specular rim (`from 315deg`, 1.25px).
            Circle()
                .strokeBorder(FlipGlassTheme.coreRimGradient, lineWidth: 1.25)

            // Luminous active ring border (`core.css`: `.stage.open .core` -> 1.5px white 0.55).
            Circle()
                .strokeBorder(
                    Color.white.opacity(isActive ? 0.72 : (isOpen ? 0.55 : 0.25)),
                    lineWidth: 1.5
                )

            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: titleFontSize, weight: .semibold))
                    .foregroundStyle(FlipGlassTheme.idleForeground)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.interpolate)
                if !hint.isEmpty {
                    Text(hint)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                if let badge {
                    Text(badge)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.76))
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: 94)
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
        }
        .frame(width: size, height: size)
        .shadow(color: .white.opacity(isActive ? 0.24 : (isOpen ? 0.18 : 0)), radius: 11)
        .scaleEffect(isOpen ? FlipGlassTheme.coreOpenScale : 1.0)
        .animation(FlipGlassTheme.coreScaleAnimation(reduceMotion: reduceMotion), value: isOpen)
        .animation(FlipGlassTheme.highlightFillAnimation, value: isActive)
        .accessibilityHidden(true)
    }
}

/// A ring segment with rounded corners and straight sides that leave a gap of
/// constant width to its neighbours. Angles are in radians, clockwise from 12 o'clock.
struct RoundedAnnularSector: Shape {
    var startAngle: CGFloat
    var endAngle: CGFloat
    var innerRadius: CGFloat
    var outerRadius: CGFloat
    var gap: CGFloat
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        // A single-wedge wheel spans the full 360° with no neighbours: draw a seamless annular
        // ring (outer + inner circles with opposite winding) rather than a split seam at 6 o'clock.
        if endAngle - startAngle >= 2 * .pi - 0.001 {
            var path = Path()
            path.addArc(center: center, radius: outerRadius, startAngle: .zero, endAngle: .radians(2 * .pi), clockwise: false)
            path.closeSubpath()
            path.move(to: CGPoint(x: center.x + innerRadius, y: center.y))
            path.addArc(center: center, radius: innerRadius, startAngle: .radians(2 * .pi), endAngle: .zero, clockwise: true)
            path.closeSubpath()
            return path
        }

        let halfGap = gap / 2
        let radius = min(cornerRadius, (outerRadius - innerRadius) / 2)

        func point(_ distance: CGFloat, _ angle: CGFloat) -> CGPoint {
            CGPoint(x: center.x + distance * sin(angle), y: center.y - distance * cos(angle))
        }
        // Angle of each straight side at a given distance, offset so the gap stays parallel.
        func startSide(_ distance: CGFloat) -> CGFloat { startAngle + asin(min(halfGap / distance, 1)) }
        func endSide(_ distance: CGFloat) -> CGFloat { endAngle - asin(min(halfGap / distance, 1)) }
        // SwiftUI arc angles start at 3 o'clock and grow clockwise on screen.
        func arcAngle(_ angle: CGFloat) -> Angle { .radians(Double(angle) - .pi / 2) }

        let outerSpan = endSide(outerRadius) - startSide(outerRadius)
        let innerSpan = endSide(innerRadius) - startSide(innerRadius)
        let outerInset = min(radius / outerRadius, outerSpan / 2)
        let innerInset = min(radius / innerRadius, innerSpan / 2)

        var path = Path()
        path.move(to: point(outerRadius - radius, startSide(outerRadius - radius)))
        path.addQuadCurve(
            to: point(outerRadius, startSide(outerRadius) + outerInset),
            control: point(outerRadius, startSide(outerRadius))
        )
        path.addArc(
            center: center, radius: outerRadius,
            startAngle: arcAngle(startSide(outerRadius) + outerInset),
            endAngle: arcAngle(endSide(outerRadius) - outerInset),
            clockwise: false
        )
        path.addQuadCurve(
            to: point(outerRadius - radius, endSide(outerRadius - radius)),
            control: point(outerRadius, endSide(outerRadius))
        )
        path.addLine(to: point(innerRadius + radius, endSide(innerRadius + radius)))
        path.addQuadCurve(
            to: point(innerRadius, endSide(innerRadius) - innerInset),
            control: point(innerRadius, endSide(innerRadius))
        )
        path.addArc(
            center: center, radius: innerRadius,
            startAngle: arcAngle(endSide(innerRadius) - innerInset),
            endAngle: arcAngle(startSide(innerRadius) + innerInset),
            clockwise: true
        )
        path.addQuadCurve(
            to: point(innerRadius + radius, startSide(innerRadius + radius)),
            control: point(innerRadius, startSide(innerRadius))
        )
        path.closeSubpath()
        return path
    }
}

/// App icons for wedges, read once per app.
@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(forFile path: String) -> NSImage {
        if let icon = cache[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache[path] = icon
        return icon
    }
}
