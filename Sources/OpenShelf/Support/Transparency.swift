import SwiftUI

/// Whether wheels, shelves, messages and editors are see-through (Settings →
/// General). Solid, they skip the blur, which some Macs draw slowly.
enum TransparencySetting: String, CaseIterable, Sendable {
    case system
    case on
    case off

    var title: String {
        switch self {
        case .system: "Same as System"
        case .on: "Always On"
        case .off: "Always Off"
        }
    }

    /// Whether to reduce transparency; nil leaves it to macOS.
    var reducesTransparency: Bool? {
        switch self {
        case .system: nil
        case .on: false
        case .off: true
        }
    }
}

extension View {
    /// Draws the view see-through or solid, as set in Settings → General.
    /// Every window that draws a material needs this at its root.
    ///
    /// SwiftUI's materials turn into plain colours, with no blur behind them,
    /// when Reduce Transparency is on. The setting overrides what they and
    /// `\.accessibilityReduceTransparency` see; left at Same as System it
    /// changes nothing, and SwiftUI follows macOS, also as that changes.
    func followsTransparencySetting(_ preferences: Preferences = .shared) -> some View {
        modifier(TransparencySettingModifier(preferences: preferences))
    }
}

private struct TransparencySettingModifier: ViewModifier {
    let preferences: Preferences

    func body(content: Content) -> some View {
        let reduces = preferences.transparency.reducesTransparency
        content.transformEnvironment(\._accessibilityReduceTransparency) { value in
            if let reduces { value = reduces }
        }
    }
}

/// Settings → General: the transparency picker.
struct TransparencySection: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Section {
            Picker("Transparency", selection: $preferences.transparency) {
                ForEach(TransparencySetting.allCases, id: \.self) { setting in
                    Text(setting.title).tag(setting)
                }
            }
        } footer: {
            Text("Always Off gives wheels, shelves and messages solid backgrounds, which some Macs draw faster. Same as System follows “Reduce transparency” in System Settings → Accessibility.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
