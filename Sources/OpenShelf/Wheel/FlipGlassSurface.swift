import AppKit
import ObjectiveC.runtime
import QuartzCore

/// Manages a single native macOS Liquid Glass circle mounted directly underneath
/// `NSHostingView` inside `WheelDropView`:
/// - On macOS 26+, instantiates `NSGlassEffectView` (`.clear` style) dynamically via the
///   Objective-C runtime so the project still compiles cleanly against the macOS 15 SDK in CI
///   while unlocking true Liquid Glass at runtime on macOS 26+.
/// - On macOS 14–15, falls back to an always-active `NSVisualEffectView` (`.hudWindow`).
/// - Animates its diameter directly in AppKit coordinates (`120pt -> 246pt`, `easeOutBack` 420ms
///   on open; `246pt -> 120pt`, `easeInOut` 240ms on close) so native glass never fights SwiftUI
///   `scaleEffect`.
@MainActor
final class NativeGlassBackdrop {
    private let glassView: NSView
    private let usesLiquidGlass: Bool
    private weak var hostView: NSView?
    private var currentDiameter: CGFloat = FlipGlassTheme.glassIdleDiameter
    private var currentAlpha: CGFloat = 0
    private var animationTimer: Timer?

    private struct AnimationState {
        let startTime: CFTimeInterval
        let duration: CFTimeInterval
        let fromDiameter: CGFloat
        let toDiameter: CGFloat
        let fromAlpha: CGFloat
        let toAlpha: CGFloat
        let opening: Bool
    }

    private var animationState: AnimationState?

    init() {
        if let liquidGlass = Self.makeLiquidGlassView() {
            self.glassView = liquidGlass
            self.usesLiquidGlass = true
        } else {
            let effect = NSVisualEffectView(frame: .zero)
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            self.glassView = effect
            self.usesLiquidGlass = false
        }
        glassView.isHidden = true
    }

    /// Instantiates `NSGlassEffectView` with `.clear` style (rawValue `1`) when running on macOS 26+.
    private static func makeLiquidGlassView() -> NSView? {
        guard let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type else {
            return nil
        }
        let view = glassClass.init(frame: .zero)
        let setStyle = NSSelectorFromString("setStyle:")
        if view.responds(to: setStyle), let imp = class_getMethodImplementation(glassClass, setStyle) {
            typealias SetStyleIMP = @convention(c) (AnyObject, Selector, Int) -> Void
            let fn = unsafeBitCast(imp, to: SetStyleIMP.self)
            fn(view, setStyle, 1) // NSGlassEffectView.Style.clear
        }
        return view
    }

    private static func setLiquidGlassCornerRadius(_ view: NSView, radius: CGFloat) {
        let selector = NSSelectorFromString("setCornerRadius:")
        if view.responds(to: selector), let imp = class_getMethodImplementation(type(of: view), selector) {
            typealias SetRadiusIMP = @convention(c) (AnyObject, Selector, CGFloat) -> Void
            let fn = unsafeBitCast(imp, to: SetRadiusIMP.self)
            fn(view, selector, radius)
        }
    }

    func install(in container: NSView, below sibling: NSView) {
        hostView = container
        container.addSubview(glassView, positioned: .below, relativeTo: sibling)
        apply(diameter: FlipGlassTheme.glassIdleDiameter, alpha: 0)
    }

    func snapOpen() {
        stopAnimation()
        apply(diameter: FlipGlassTheme.glassOpenDiameter, alpha: 1)
    }

    func animateOpen(reduceMotion: Bool) {
        stopAnimation()
        if reduceMotion {
            apply(diameter: FlipGlassTheme.glassOpenDiameter, alpha: 1)
            return
        }
        apply(diameter: FlipGlassTheme.glassIdleDiameter, alpha: 0)
        startAnimation(
            fromDiameter: FlipGlassTheme.glassIdleDiameter,
            toDiameter: FlipGlassTheme.glassOpenDiameter,
            fromAlpha: 0,
            toAlpha: 1,
            duration: FlipGlassTheme.glassGrowDuration,
            opening: true
        )
    }

    func animateClose(reduceMotion: Bool) {
        stopAnimation()
        if reduceMotion {
            apply(diameter: FlipGlassTheme.glassIdleDiameter, alpha: 0)
            return
        }
        startAnimation(
            fromDiameter: currentDiameter,
            toDiameter: FlipGlassTheme.glassIdleDiameter,
            fromAlpha: currentAlpha,
            toAlpha: 0,
            duration: FlipGlassTheme.glassShrinkDuration,
            opening: false
        )
    }

    func hideImmediately() {
        stopAnimation()
        apply(diameter: FlipGlassTheme.glassIdleDiameter, alpha: 0)
    }

    private func startAnimation(
        fromDiameter: CGFloat,
        toDiameter: CGFloat,
        fromAlpha: CGFloat,
        toAlpha: CGFloat,
        duration: CFTimeInterval,
        opening: Bool
    ) {
        animationState = AnimationState(
            startTime: CACurrentMediaTime(),
            duration: duration,
            fromDiameter: fromDiameter,
            toDiameter: toDiameter,
            fromAlpha: fromAlpha,
            toAlpha: toAlpha,
            opening: opening
        )
        // Drive smooth frame updates in `.common` run loop modes so animation runs during drags.
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stepAnimation()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func stepAnimation() {
        guard let state = animationState else {
            stopAnimation()
            return
        }
        let elapsed = CACurrentMediaTime() - state.startTime
        let t = min(1.0, max(0.0, elapsed / state.duration))
        let eased = state.opening ? FlipGlassTheme.easeOutBack(t) : FlipGlassTheme.easeInOutCubic(t)
        let diameter = state.fromDiameter + (state.toDiameter - state.fromDiameter) * CGFloat(eased)
        let alphaProgress = state.opening ? min(1.0, t / 0.28) : t
        let alpha = state.fromAlpha + (state.toAlpha - state.fromAlpha) * CGFloat(alphaProgress)
        apply(diameter: diameter, alpha: alpha)
        if t >= 1.0 {
            stopAnimation()
        }
    }

    private func stopAnimation() {
        animationTimer?.invalidate()
        animationTimer = nil
        animationState = nil
    }

    private func apply(diameter: CGFloat, alpha: CGFloat) {
        currentDiameter = diameter
        currentAlpha = alpha
        guard let hostView else { return }
        let clampedDiameter = max(0, diameter)
        let bounds = hostView.bounds
        let frame = NSRect(
            x: bounds.midX - clampedDiameter / 2,
            y: bounds.midY - clampedDiameter / 2,
            width: clampedDiameter,
            height: clampedDiameter
        )
        glassView.frame = frame
        let radius = clampedDiameter / 2
        if usesLiquidGlass {
            Self.setLiquidGlassCornerRadius(glassView, radius: radius)
        } else {
            glassView.wantsLayer = true
            glassView.layer?.cornerRadius = radius
            glassView.layer?.masksToBounds = true
        }
        glassView.alphaValue = alpha
        glassView.isHidden = clampedDiameter <= 0.5 || alpha <= 0.005
    }
}

/// Keeps Liquid Glass looking active inside non-activating floating panels (such as
/// `WheelPanel` during a Finder file drag), mirroring flipfile's `keep_active_look`.
///
/// Only installs methods on a dedicated `NSWindow` subclass, never on `NSWindow` itself,
/// and silently no-ops if a private AppKit selector is absent on the running OS.
@MainActor
enum WindowActiveAppearance {
    private static var patchedClasses: Set<ObjectIdentifier> = []

    static func preserveActiveLook(for windowClass: AnyClass) {
        guard windowClass !== NSWindow.self, windowClass !== NSPanel.self else { return }
        let id = ObjectIdentifier(windowClass)
        guard patchedClasses.insert(id).inserted else { return }

        let selectors = [
            NSSelectorFromString("_hasActiveAppearance"),
            NSSelectorFromString("_hasActiveAppearanceIgnoringKeyFocus"),
        ]
        let imp = imp_implementationWithBlock({ (_: AnyObject) -> ObjCBool in true } as @convention(block) (AnyObject) -> ObjCBool)
        for selector in selectors {
            guard let method = class_getInstanceMethod(NSWindow.self, selector),
                  let types = method_getTypeEncoding(method) else { continue }
            _ = class_addMethod(windowClass, selector, imp, types)
        }
    }
}
