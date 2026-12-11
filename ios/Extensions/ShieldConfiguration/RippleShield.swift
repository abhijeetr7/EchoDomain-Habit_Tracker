// Extensions/ShieldConfiguration/RippleShield.swift
// Focus Lock shield — 9 themes (catalogue), calm copy, never shaming.
// ManagedSettingsUI where supported; the main app's soft-focus fallback is
// used whenever shields are unavailable (spec §5.2 boundary).

import Foundation
import ManagedSettingsUI

struct RippleShieldConfigurationExtension: ShieldConfigurationExtension {

    override func configuration(shielding application: Shield.Application) -> ShieldConfiguration {
        let theme = LockTheme.load()
        return ShieldConfiguration(
            backgroundShieldStyle: .gradient,
            backgroundColor: theme.background,
            title: ShieldConfiguration.Label(
                text: theme.title, color: theme.accent
            ),
            subtitle: ShieldConfiguration.Label(
                text: "This window is reserved for focus.",
                color: .white
            ),
            primaryButtonBackgroundColor: theme.accent,
            primaryButtonLabel: ShieldConfiguration.Label(
                text: "Back to Ripple", color: theme.background
            )
        )
    }

    override func configuration(shielding applicationGroup: Shield.ApplicationGroup) -> ShieldConfiguration {
        configuration(shielding: Shield.Application.none)
    }
}

// MARK: - Theme loader (app-group shared, mirrors the 9-theme catalogue)

struct LockTheme {
    let name: String
    let background: UIColor
    let accent: UIColor
    let title: String

    static func load() -> LockTheme {
        let key = UserDefaults(suiteName: "group.ripple.shared")?.string(forKey: "focusLockTheme")
            ?? "Still Water"
        let record = RippleShieldThemes.all.first { $0.name == key } ?? RippleShieldThemes.all[0]
        return LockTheme(
            name: record.name,
            background: UIColor(hexString: record.background),
            accent: UIColor(hexString: record.accent),
            title: "\(record.name) focus"
        )
    }
}

// Mirrors shared-spec/catalogues/lock-themes.json (verified count: 9).
// Bundled again in the extension because extensions can't reach the app bundle.
enum RippleShieldThemes {
    static let all: [(name: String, background: String, accent: String)] = [
        ("Still Water", "#0E2A33", "#2DD4BF"),
        ("Ink",         "#0A0A0F", "#E7E7EF"),
        ("Moonlit",     "#141428", "#8B93F8"),
        ("Grove",       "#0E2417", "#4ADE80"),
        ("Dawn",        "#331A0E", "#FDBA74"),
        ("Zen",         "#2A241C", "#D4A373"),
        ("Stone",       "#1C1F24", "#94A3B8"),
        ("Blossom",     "#2A1420", "#F9A8D4"),
        ("Night Sky",   "#0A0F1E", "#93C5FD"),
    ]
}

extension UIColor {
    convenience init(hexString: String) {
        var value: UInt64 = 0
        Scanner(string: hexString.replacingOccurrences(of: "#", with: "")).scanHexInt64(&value)
        self.init(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - Shield action (spec §5.2 "Shield action handling")

import ManagedSettings

struct RippleShieldActionExtension: ShieldActionExtension {
    override func handle(action: ShieldAction, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        switch action {
        case .primaryButtonPressed:
            // Returns to Ripple voluntarily; the shield stays until the
            // schedule ends or the budget resets.
            completionHandler(.close)
        @unknown default:
            completionHandler(.none)
        }
    }
}
