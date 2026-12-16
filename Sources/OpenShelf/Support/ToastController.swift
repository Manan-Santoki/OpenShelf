import AppKit
import Observation
import SwiftUI

/// How a progress toast shows a job that's under way: a real 0...1 fraction
/// where one can be measured, or a busy bar where it can't (an external
/// tool with no progress output, AppKit printing a whole document at once…).
enum ToastProgress: Equatable {
    case determinate(Double)
    case indeterminate
}

/// A short message shown next to the pointer: a confirmation after an action, or
/// the progress of a longer job.
struct Toast: Equatable {
    var systemImage: String
    var title: String
    var subtitle: String?
    /// Set for a job in progress; nil for a plain confirmation.
    var progress: ToastProgress?
}

@MainActor
@Observable
final class ToastModel {
    var toast: Toast?
    var isPresented = false
    @ObservationIgnored var onCancel: (() -> Void)?
}

/// Shows toasts in a small floating panel near the pointer.
@MainActor
final class ToastController {
    static let shared = ToastController()

    private let model = ToastModel()
    private lazy var panel = makePanel()
    private var hideTask: Task<Void, Never>?
    private var presentTask: Task<Void, Never>?
    private let panelSize = CGSize(width: 320, height: 112)

    /// Shows a confirmation that hides itself after `duration`.
    func show(_ toast: Toast, near location: NSPoint = NSEvent.mouseLocation, for duration: Duration = .seconds(1.8)) {
        present(toast, near: location, onCancel: nil)
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard let self, !Task.isCancelled else { return }
            hide()
        }
        announce(toast)
    }

    /// Shows a progress toast that stays until replaced or hidden. Its × button
    /// calls `onCancel`.
    func showProgress(_ toast: Toast, near location: NSPoint = NSEvent.mouseLocation, onCancel: @escaping () -> Void) {
        present(toast, near: location, onCancel: onCancel)
        announce(toast)
    }

    /// Updates the progress toast currently on screen.
    func updateProgress(_ progress: ToastProgress, subtitle: String? = nil) {
        guard var toast = model.toast, toast.progress != nil else { return }
        toast.progress = progress
        if let subtitle { toast.subtitle = subtitle }
        model.toast = toast
    }

    func hide() {
        hideTask?.cancel()
        presentTask?.cancel()
        model.isPresented = false
        model.onCancel = nil
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard let self, !Task.isCancelled else { return }
            panel.orderOut(nil)
        }
    }

    private func present(_ toast: Toast, near location: NSPoint, onCancel: (() -> Void)?) {
        hideTask?.cancel()
        presentTask?.cancel()
        let wasVisible = panel.isVisible && model.isPresented
        model.toast = toast
        model.onCancel = onCancel
        panel.ignoresMouseEvents = onCancel == nil

        // A plain toast that replaces one already showing stays where it is.
        if !wasVisible {
            // Below and to the right of the pointer, like a tooltip, kept on screen.
            var frame = NSRect(
                x: location.x + 14,
                y: location.y - panelSize.height - 14,
                width: panelSize.width,
                height: panelSize.height
            )
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(location) }) {
                frame = frame.clamped(to: screen.visibleFrame)
            }
            model.isPresented = false
            panel.setFrame(frame, display: false)
            panel.orderFrontRegardless()
            panel.layoutIfNeeded()
            presentTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(16))
                guard let self, !Task.isCancelled else { return }
                model.isPresented = true
            }
        } else {
            panel.orderFrontRegardless()
            model.isPresented = true
        }
    }

    private func announce(_ toast: Toast) {
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: [toast.title, toast.subtitle].compactMap { $0 }.joined(separator: ", ")]
        )
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true

        panel.contentView = hostingContainer(for: ToastView(model: model), size: panelSize)
        return panel
    }
}

private struct ToastView: View {
    let model: ToastModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let toast = model.toast {
                if toast.progress != nil {
                    ProgressBubble(toast: toast, onCancel: model.onCancel)
                } else {
                    ConfirmationBubble(toast: toast)
                }
            }
        }
        .fixedSize()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(14)
        .scaleEffect(model.isPresented || reduceMotion ? 1 : 0.92, anchor: .topLeading)
        .animation(FlipGlassTheme.toastPopAnimation(reduceMotion: reduceMotion), value: model.isPresented)
        .opacity(model.isPresented ? 1 : 0)
        .animation(.easeOut(duration: 0.16), value: model.isPresented)
        .animation(.easeInOut(duration: 0.18), value: model.toast)
    }
}

/// Pure SwiftUI dark glass bubble matching flipfile's `ToastBubble.css` (no nested NSGlassEffectView
/// inside scaled views, so pop-in scaling never jumps or clips offside).
private struct GlassBubbleBackground: View {
    let tone: ToastTone

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FlipGlassTheme.toastCornerRadius, style: .continuous)
        ZStack {
            shape.fill(FlipGlassTheme.toastBackground)
            shape.strokeBorder(
                LinearGradient(
                    stops: [
                        .init(color: FlipGlassTheme.toastTopHighlight, location: 0.0),
                        .init(color: .clear, location: 0.22),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1.0
            )
            shape.strokeBorder(tone.rimColor, lineWidth: 1.0)
        }
        .shadow(color: FlipGlassTheme.toastShadow, radius: 11, y: 8)
    }
}

private struct StatusDot: View {
    let tone: ToastTone

    var body: some View {
        Circle()
            .fill(tone.dotColor)
            .frame(width: 7, height: 7)
            .shadow(color: tone.dotColor.opacity(0.85), radius: 4)
    }
}

private struct ConfirmationBubble: View {
    let toast: Toast

    var body: some View {
        let tone = ToastTone.classify(toast)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                StatusDot(tone: tone)
                Image(systemName: toast.systemImage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.74))
                Text(toast.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(FlipGlassTheme.idleForeground)
                    .lineLimit(1)
            }
            if let subtitle = toast.subtitle {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(FlipGlassTheme.mutedForeground)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 220, alignment: .leading)
                    .padding(.leading, 14)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(minWidth: 196, alignment: .leading)
        .background {
            GlassBubbleBackground(tone: tone)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ProgressBubble: View {
    let toast: Toast
    let onCancel: (() -> Void)?
    @State private var isHoveringClose = false

    /// The determinate fraction, or nil while busy with nothing measurable to show.
    private var fraction: Double? {
        guard case .determinate(let value) = toast.progress else { return nil }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 7) {
                StatusDot(tone: .progress)
                VStack(alignment: .leading, spacing: 1) {
                    Text(toast.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(FlipGlassTheme.idleForeground)
                        .lineLimit(1)
                    if let subtitle = toast.subtitle {
                        Text(subtitle)
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(FlipGlassTheme.mutedForeground)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    onCancel?()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(isHoveringClose ? FlipGlassTheme.idleForeground : FlipGlassTheme.mutedForeground)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.white.opacity(isHoveringClose ? 0.16 : 0.06)))
                }
                .buttonStyle(.plain)
                .onHover { isHoveringClose = $0 }
                .help("Cancel")
                .accessibilityLabel("Cancel")
            }

            GlassProgressBar(fraction: fraction)
        }
        .frame(width: 248)
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background {
            GlassBubbleBackground(tone: .progress)
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(fraction.map { "\(Int($0 * 100)) percent" } ?? "In progress")
    }
}

/// Thin luminous glass progress track matching flipfile's progress aesthetic.
private struct GlassProgressBar: View {
    let fraction: Double?
    @State private var shimmerPhase: CGFloat = -0.35
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                if let fraction {
                    Capsule()
                        .fill(Color.white.opacity(0.92))
                        .frame(width: max(4, width * min(max(fraction, 0), 1)))
                        .shadow(color: .white.opacity(0.35), radius: 3)
                        .animation(.easeOut(duration: 0.22), value: fraction)
                } else {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.2), .white.opacity(0.92), .white.opacity(0.2)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(36, width * 0.34))
                        .offset(x: shimmerPhase * width)
                        .onAppear {
                            guard !reduceMotion else { return }
                            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                                shimmerPhase = 0.66
                            }
                        }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 3.5)
    }
}
