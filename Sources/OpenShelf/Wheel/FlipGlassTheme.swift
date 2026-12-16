import CoreGraphics
import SwiftUI

/// Visual tokens, exact flipfile geometry, cubic-bezier motion curves, and colour definitions
/// mirrored directly from `wcksnrdn/flipfile` (`dropTarget.ts`, `glass.ts`, `ring.css`, `core.css`,
/// `glass.css`, `base.css`, `ToastBubble.css`).
enum FlipGlassTheme {
    // MARK: - Exact Flipfile Geometry

    /// Idle core disc diameter (`CORE_SIZE = 120`).
    static let coreIdleDiameter: CGFloat = 120
    /// Core scale while ring is open (`CORE_OPEN_SCALE = 0.86` -> `103.2pt`).
    static let coreOpenScale: CGFloat = 0.86
    /// Native glass disc diameter at rest (`GLASS_IDLE = CORE_SIZE = 120`).
    static let glassIdleDiameter: CGFloat = coreIdleDiameter
    /// Native glass disc diameter when open (`GLASS_OPEN = (RING_OUTER + HOVER_POP) * 2 = 246`).
    /// Covers the entire ring including the hovered slice's outward pop-out.
    static let glassOpenDiameter: CGFloat = (WheelGeometry.outerRadius + hoverPopDistance) * 2

    /// Gap between adjacent slices (`SEGMENT_GAP = 3`).
    static let sliceGap: CGFloat = 3
    /// Machined corner rounding on each annular slice (`SEGMENT_CORNER = 7`).
    static let sliceCornerRadius: CGFloat = 7
    /// Outward radial distance the hovered slice pops along its center angle (`HOVER_POP = 5`).
    static let hoverPopDistance: CGFloat = 5
    /// Half-depth of the dark radial legibility band centered on `WheelGeometry.labelRadius` (`BAND_HALF = 14`).
    static let legibilityBandHalfWidth: CGFloat = 14

    // MARK: - Midnight Native Glass Palette

    /// Deep dark tint (`--theme-tint-rgb: 16, 18, 26`) that keeps white text crisp over any wallpaper.
    static let tintRed: Double = 16.0 / 255.0
    static let tintGreen: Double = 18.0 / 255.0
    static let tintBlue: Double = 26.0 / 255.0

    static func tintColor(opacity: Double) -> Color {
        Color(.sRGB, red: tintRed, green: tintGreen, blue: tintBlue, opacity: opacity)
    }

    /// Frost alphas over native clear glass (`look.ts` default `frost = 55`).
    static let sliceFrostOpacity: Double = 0.22
    static let navSliceFrostOpacity: Double = 0.165
    static let legibilityBandPeakOpacity: Double = 0.47
    static let labelHaloOpacity: Double = 0.54

    /// Luminous white active-slice surface & charcoal foreground text (`base.css` + `ring.css`).
    static let activeSliceTop = Color(.sRGB, red: 1.0, green: 1.0, blue: 1.0, opacity: 0.95)
    static let activeSliceBottom = Color(.sRGB, red: 223.0 / 255.0, green: 226.0 / 255.0, blue: 232.0 / 255.0, opacity: 0.85)
    static let activeForeground = Color(.sRGB, red: 28.0 / 255.0, green: 28.0 / 255.0, blue: 30.0 / 255.0, opacity: 1.0)
    static let activeGlow = Color.white.opacity(0.35)

    /// Foreground colours (`base.css`).
    static let idleForeground = Color.white.opacity(0.96)
    static let navForeground = Color.white.opacity(0.85)
    static let mutedForeground = Color(.sRGB, red: 235.0 / 255.0, green: 235.0 / 255.0, blue: 245.0 / 255.0, opacity: 0.62)

    // MARK: - Toast Bubble Palette (`ToastBubble.css`)

    static let toastBackground = Color(.sRGB, red: 28.0 / 255.0, green: 30.0 / 255.0, blue: 38.0 / 255.0, opacity: 0.92)
    static let toastRim = Color.white.opacity(0.16)
    static let toastErrorRim = Color(.sRGB, red: 1.0, green: 107.0 / 255.0, blue: 97.0 / 255.0, opacity: 0.45)
    static let toastTopHighlight = Color.white.opacity(0.18)
    static let toastShadow = Color.black.opacity(0.32)
    static let toastCornerRadius: CGFloat = 16

    static let statusSuccess = Color(.sRGB, red: 76.0 / 255.0, green: 217.0 / 255.0, blue: 123.0 / 255.0, opacity: 1.0)
    static let statusError = Color(.sRGB, red: 1.0, green: 107.0 / 255.0, blue: 97.0 / 255.0, opacity: 1.0)
    static let statusInfo = Color(.sRGB, red: 1.0, green: 193.0 / 255.0, blue: 69.0 / 255.0, opacity: 1.0)
    static let statusProgress = Color.white

    // MARK: - Gradients (`RingSvg.tsx` & `glass.css`)

    /// Diagonal specular rim for slices (`#seg-rim`).
    static let sliceRimGradient = LinearGradient(
        stops: [
            .init(color: .white.opacity(0.70), location: 0.0),
            .init(color: .white.opacity(0.12), location: 0.40),
            .init(color: .white.opacity(0.05), location: 0.65),
            .init(color: .white.opacity(0.35), location: 1.0),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Luminous white gradient for the hovered slice (`#seg-active`).
    static let activeSliceGradient = LinearGradient(
        colors: [activeSliceTop, activeSliceBottom],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Conic glass rim around the circular core hub (`from 315deg` in CSS -> `225°` in SwiftUI).
    static let coreRimGradient = AngularGradient(
        stops: [
            .init(color: .white.opacity(0.90), location: 0.0),
            .init(color: .white.opacity(0.14), location: 0.25),
            .init(color: .white.opacity(0.50), location: 0.50),
            .init(color: .white.opacity(0.14), location: 0.75),
            .init(color: .white.opacity(0.90), location: 1.0),
        ],
        center: .center,
        angle: .degrees(225)
    )

    /// Radial dark legibility band positioned behind labels, fading cleanly to 0 at slice rims (`#seg-band`).
    static func legibilityBandGradient(geometry: WheelGeometry) -> RadialGradient {
        let outer = max(geometry.outerRadius, 1)
        let innerStop = Double(max(0, min(1, geometry.innerRadius / outer)))
        let peakStart = Double(max(innerStop, min(1, (geometry.labelRadius - legibilityBandHalfWidth) / outer)))
        let peakEnd = Double(max(peakStart, min(1, (geometry.labelRadius + legibilityBandHalfWidth) / outer)))
        return RadialGradient(
            stops: [
                .init(color: tintColor(opacity: 0), location: innerStop),
                .init(color: tintColor(opacity: legibilityBandPeakOpacity), location: peakStart),
                .init(color: tintColor(opacity: legibilityBandPeakOpacity), location: peakEnd),
                .init(color: tintColor(opacity: 0), location: 1.0),
            ],
            center: .center,
            startRadius: 0,
            endRadius: outer
        )
    }

    // MARK: - Exact Flipfile Motion (`ring.css`, `core.css`, `glass.ts`, `ToastBubble.css`)

    /// Native glass disc grow/shrink durations (`useNativeGlass.ts`).
    static let glassGrowDuration: CFTimeInterval = 0.42
    static let glassShrinkDuration: CFTimeInterval = 0.24

    /// Per-slice stagger when blooming the wheel open (`ring.css`: `calc(var(--i) * 25ms)`).
    static let bloomStaggerSeconds: Double = 0.025
    /// Initial rotation (degrees) before slices bloom into place (`ring.css`: `rotate(-10deg)`).
    static let bloomStartDegrees: Double = -10
    /// Initial scale before slices bloom into place (`ring.css`: `scale(0.55)`).
    static let bloomStartScale: CGFloat = 0.55

    /// Exact flipfile `easeOutBack` (`glass.ts`: `1 + 2.2 * (t - 1)^3 + 1.2 * (t - 1)^2`).
    static func easeOutBack(_ t: Double) -> Double {
        let u = t - 1.0
        return 1.0 + 2.2 * u * u * u + 1.2 * u * u
    }

    /// Exact flipfile `easeInOut` (`glass.ts`).
    static func easeInOutCubic(_ t: Double) -> Double {
        t < 0.5 ? 4.0 * t * t * t : 1.0 - pow(-2.0 * t + 2.0, 3.0) / 2.0
    }

    /// Exact CSS `cubic-bezier(0.34, 1.56, 0.64, 1)` over `0.45s` + `25ms * index` stagger on open (`ring.css`),
    /// and crisp synchronized retract on close so slices finish cleanly before panel `orderOut`.
    static func bloomTransformAnimation(index: Int, opening: Bool, reduceMotion: Bool) -> Animation {
        guard !reduceMotion else { return .easeOut(duration: 0.12) }
        guard opening else { return .easeInOut(duration: 0.22) }
        return .timingCurve(0.34, 1.56, 0.64, 1.0, duration: 0.45).delay(Double(index) * bloomStaggerSeconds)
    }

    /// Opacity ramp for blooming slices (`ring.css`: `opacity 0.22s ease`).
    static func bloomOpacityAnimation(index: Int, opening: Bool, reduceMotion: Bool) -> Animation {
        guard !reduceMotion else { return .easeOut(duration: 0.12) }
        guard opening else { return .easeOut(duration: 0.16) }
        return .easeOut(duration: 0.22).delay(Double(index) * bloomStaggerSeconds)
    }

    /// Core disc scale animation (`core.css`: `0.35s cubic-bezier(0.34, 1.56, 0.64, 1)`).
    static func coreScaleAnimation(reduceMotion: Bool) -> Animation {
        guard !reduceMotion else { return .easeOut(duration: 0.12) }
        return .timingCurve(0.34, 1.56, 0.64, 1.0, duration: 0.35)
    }

    /// Instant radial hover pop-out (`ring.css`: `0.25s cubic-bezier(0.34, 1.56, 0.64, 1)`).
    static func hoverPopAnimation(reduceMotion: Bool) -> Animation {
        guard !reduceMotion else { return .easeOut(duration: 0.12) }
        return .timingCurve(0.34, 1.56, 0.64, 1.0, duration: 0.25)
    }

    /// Smooth fill & text transition (`ring.css`: `0.18s ease`).
    static let highlightFillAnimation: Animation = .easeInOut(duration: 0.18)

    /// Toast pop-in (`ToastBubble.css`: `0.2s cubic-bezier(0.2, 0.9, 0.3, 1.2)`).
    static func toastPopAnimation(reduceMotion: Bool) -> Animation {
        guard !reduceMotion else { return .easeOut(duration: 0.12) }
        return .timingCurve(0.2, 0.9, 0.3, 1.2, duration: 0.20)
    }

    /// Radial translation offset for a slice at `angle` (clockwise from 12 o'clock, SwiftUI y-down).
    /// A single 360° ring has no directional neighbour and expands symmetrically via `hoverPopScale` instead.
    static func hoverPopOffset(angle: CGFloat, wedgeCount: Int = 2, isHighlighted: Bool, reduceMotion: Bool) -> CGSize {
        guard isHighlighted, !reduceMotion, wedgeCount > 1 else { return .zero }
        return CGSize(
            width: sin(angle) * hoverPopDistance,
            height: -cos(angle) * hoverPopDistance
        )
    }

    /// Symmetric radial expansion when a wheel has only one full-circle wedge (e.g. Unzip),
    /// keeping the ring centered on the core disc instead of drifting upward.
    static func hoverPopScale(wedgeCount: Int, isHighlighted: Bool, reduceMotion: Bool) -> CGFloat {
        guard isHighlighted, !reduceMotion, wedgeCount == 1 else { return 1.0 }
        return 1.0 + (hoverPopDistance / WheelGeometry.outerRadius) * 0.85
    }
}

/// Semantic tone for floating toast bubbles, inferred from existing `Toast` values.
enum ToastTone: Equatable {
    case success
    case error
    case info
    case progress

    static func classify(_ toast: Toast) -> ToastTone {
        if toast.progress != nil { return .progress }
        switch toast.systemImage {
        case "exclamationmark.triangle", "nosign", "lock", "xmark":
            return .error
        case "info.circle", "puzzlepiece.extension":
            return .info
        default:
            if toast.title.hasPrefix("No ") || toast.title.hasPrefix("Couldn") {
                return .error
            }
            return .success
        }
    }

    var dotColor: Color {
        switch self {
        case .success: FlipGlassTheme.statusSuccess
        case .error: FlipGlassTheme.statusError
        case .info: FlipGlassTheme.statusInfo
        case .progress: FlipGlassTheme.statusProgress
        }
    }

    var rimColor: Color {
        self == .error ? FlipGlassTheme.toastErrorRim : FlipGlassTheme.toastRim
    }
}
