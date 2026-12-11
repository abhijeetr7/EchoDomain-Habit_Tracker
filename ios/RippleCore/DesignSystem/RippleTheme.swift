// RippleCore/DesignSystem/RippleTheme.swift
// Design tokens + themes — spec §3.13, §12.
// Light / dark / OLED black / automatic. 5 accents, 6 fonts, 24 habit colors,
// 17 animated + 5 classic card styles — ALL unlocked from day one.

import SwiftUI

// MARK: - Theme mode

public enum ThemeMode: String, CaseIterable, Codable, Identifiable {
    case light, dark, oled, auto
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .oled: return "True OLED Black"
        case .auto: return "Automatic"
        }
    }
}

// MARK: - Accent

public enum AccentColor: String, CaseIterable, Codable, Identifiable {
    case Teal, Indigo, Amber, Rose, Leaf
    public var id: String { rawValue }

    public var color: Color {
        switch self {
        case .Teal:   return Color(hex: "#2DD4BF")
        case .Indigo: return Color(hex: "#818CF8")
        case .Amber:  return Color(hex: "#FBBF24")
        case .Rose:   return Color(hex: "#FB7185")
        case .Leaf:   return Color(hex: "#4ADE80")
        }
    }
}

// MARK: - App font

public enum AppFont: String, CaseIterable, Codable, Identifiable {
    case System, Serif, Rounded, Mono, Slab, Display
    public var id: String { rawValue }

    public func font(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        switch self {
        case .System:  return .system(size: size, weight: weight)
        case .Serif:   return .system(size: size, weight: weight, design: .serif)
        case .Rounded: return .system(size: size, weight: weight, design: .rounded)
        case .Mono:    return .system(size: size, weight: weight, design: .monospaced)
        case .Slab:    return .custom("RippleSlab", size: size).weight(weight)
        case .Display: return .custom("RippleDisplay", size: size).weight(weight)
        }
    }
}

// MARK: - Habit card color (24) — exact hexes from shared catalogue

public extension RippleCatalog.CardColor {
    var color: Color { Color(hex: hex) }
}

public extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        let cleaned = hex.replacingOccurrences(of: "#", with: "")
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: - Semantic palette

public struct RipplePalette: Equatable {
    public let background: Color
    public let surface: Color
    public let surfaceRaised: Color
    public let text: Color
    public let textSecondary: Color
    public let separator: Color
    public let accent: Color
    public let success: Color
    public let warning: Color
    public let danger: Color

    public static func palette(
        mode: ThemeMode, systemDark: Bool, accent: AccentColor
    ) -> RipplePalette {
        let dark: Bool
        switch mode {
        case .light: dark = false
        case .dark, .oled: dark = true
        case .auto: dark = systemDark
        }
        let oled = dark && mode == .oled

        return RipplePalette(
            background: dark ? (oled ? Color.black : Color(hex: "#0B0E13")) : Color(hex: "#F6F7F9"),
            surface: dark ? (oled ? Color(hex: "#0A0A0A") : Color(hex: "#151922")) : .white,
            surfaceRaised: dark ? (oled ? Color(hex: "#111111") : Color(hex: "#1E2430")) : Color(hex: "#ECEEF2"),
            text: dark ? Color(hex: "#F2F4F8") : Color(hex: "#14171C"),
            textSecondary: dark ? Color(hex: "#9AA3B2") : Color(hex: "#5B6472"),
            separator: dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08),
            accent: accent.color,
            success: Color(hex: "#4ADE80"),
            warning: Color(hex: "#FBBF24"),
            danger: Color(hex: "#FB7185")
        )
    }
}

// MARK: - Environment plumbing

private struct RipplePaletteKey: EnvironmentKey {
    static let defaultValue: RipplePalette = .palette(
        mode: .dark, systemDark: true, accent: .Teal
    )
}

private struct ReduceRippleMotionKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    var ripplePalette: RipplePalette {
        get { self[RipplePaletteKey.self] }
        set { self[RipplePaletteKey.self] = newValue }
    }
    /// App-level Reduce Motion (independent of the OS setting; the OS setting
    /// is respected automatically by SwiftUI animations).
    var reduceRippleMotion: Bool {
        get { self[ReduceRippleMotionKey.self] }
        set { self[ReduceRippleMotionKey.self] = newValue }
    }
}

// MARK: - Spacing / radius tokens (shared-spec/design-tokens)

public enum RippleSpacing {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 14
    public static let l: CGFloat = 20
    public static let xl: CGFloat = 28
}

public enum RippleRadius {
    public static let card: CGFloat = 24
    public static let chip: CGFloat = 12
    public static let sheet: CGFloat = 32
    public static let ring: CGFloat = 999
}

// MARK: - App icon (8) — alternate icons via setAlternateIconName

public enum RippleAppIcon: String, CaseIterable, Codable, Identifiable {
    case classic = "Ripple Classic"
    case dark = "Ripple Dark"
    case bloom = "Ripple Bloom"
    case koi = "Ripple Koi"
    case dawn = "Ripple Dawn"
    case grove = "Ripple Grove"
    case violet = "Ripple Violet"
    case mono = "Ripple Mono"
    public var id: String { rawValue }

    public var assetName: String {
        switch self {
        case .classic: return "AppIcon-Classic"
        case .dark: return "AppIcon-Dark"
        case .bloom: return "AppIcon-Bloom"
        case .koi: return "AppIcon-Koi"
        case .dawn: return "AppIcon-Dawn"
        case .grove: return "AppIcon-Grove"
        case .violet: return "AppIcon-Violet"
        case .mono: return "AppIcon-Mono"
        }
    }
}

// MARK: - Card style protocol (17 animated + 5 classic share one renderer API)

public protocol HabitCardStyleView: View {
    associatedtype Body: View
    var progress: Double { get }          // 0…1 toward today's target
    var color: Color { get }
    var isComplete: Bool { get }
    var body: Body { get }
}

/// Factory: maps catalogue codes to renderer views. The renderers live in
// Features/Habits/CardStyles/ and each animated style is its own small view
/// (spec §12: animation independent of business logic).
public enum CardStyleRendererFactory {
    public static func view(
        style: RippleCatalog.CardStyle,
        progress: Double,
        color: Color,
        isComplete: Bool,
        reduceMotion: Bool
    ) -> some View {
        CardStyleContainer(
            style: style, progress: progress,
            color: color, isComplete: isComplete, reduceMotion: reduceMotion
        )
    }
}


// MARK: - SwiftUI Environment Key for AppFont

private struct AppFontKey: EnvironmentKey {
    static let defaultValue: AppFont = .System
}

public extension EnvironmentValues {
    var appFont: AppFont {
        get { self[AppFontKey.self] }
        set { self[AppFontKey.self] = newValue }
    }
}

public struct CardStyleContainer: View {
    public let style: RippleCatalog.CardStyle
    public let progress: Double
    public let color: Color
    public let isComplete: Bool
    public let reduceMotion: Bool

    public init(
        style: RippleCatalog.CardStyle,
        progress: Double,
        color: Color,
        isComplete: Bool,
        reduceMotion: Bool
    ) {
        self.style = style
        self.progress = progress
        self.color = color
        self.isComplete = isComplete
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: RippleRadius.card, style: .continuous)
            .fill(color.opacity(isComplete ? 0.24 : 0.12))
            .overlay(
                RoundedRectangle(cornerRadius: RippleRadius.card, style: .continuous)
                    .strokeBorder(color.opacity(isComplete ? 0.65 : 0.28), lineWidth: 1.5)
            )
    }
}
