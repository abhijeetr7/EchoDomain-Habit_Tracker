// Generated from shared-spec/catalogues — DO NOT EDIT BY HAND.
// Regenerate with: python3 scripts/generate_catalogues.py
// Canonical catalogue sizes (spec §3): achievements 86, challenges 10,
// animated card styles 17, classic styles 5, colors 24, focus scenes 14,
// lock themes 9, app icons 8, accents 5, fonts 6, share themes 10.
//
// Single source of truth: the bundled JSON files. Android reads the identical
// files from shared-spec/catalogues. Never hard-code catalogue contents in
// features; always go through RippleCatalog (spec §10 repository rules).

import Foundation

// MARK: - Value types

public struct AchievementRecord: Codable, Identifiable, Hashable {
    public let code, family, tier, name, description, unit, icon: String
    public let threshold: Int
    public var id: String { code }
}

public struct ChallengeRecord: Codable, Identifiable, Hashable {
    public let code, name: String
    public let durationDays: Int
    public let target: GoalTarget
    public let habitTemplate: HabitTemplateRecord
    public let description: String
    public var id: String { code }
}

public struct GoalTarget: Codable, Hashable {
    public let goalType: String   // "daily" | "weekly" | "monthly" | "none"
    public let type: String        // "check" | "amount" | "avoid"
}

public struct HabitTemplateRecord: Codable, Hashable {
    public let name: String
    public let icon: String
    public let color: String
    public let cardStyle: String
    public let goal: GoalRecord?
    public let notes: String?

    public struct GoalRecord: Codable, Hashable {
        public let goalType: String
        public let target: Double
        public let unit: String
    }
}

public struct CardStyleRecord: Codable, Hashable {
    public let code: String
    public let description: String
}

public struct ColorRecord: Codable, Hashable {
    public let name: String
    public let hex: String
}

public struct FocusSceneRecord: Codable, Hashable {
    public let code: String
    public let name: String
    public let mood: String
    public let palette: [String]
}

public struct LockThemeRecord: Codable, Hashable {
    public let name: String
    public let description: String
    public let background: String
    public let accent: String
}

public struct AppIconRecord: Codable, Hashable {
    public let name: String
    public let description: String
}

public struct AccentRecord: Codable, Hashable {
    public let name: String
    public let hex: String
}

public struct FontRecord: Codable, Hashable {
    public let name: String
    public let description: String
}

public struct ShareThemeRecord: Codable, Hashable {
    public let name: String
    public let description: String
    public let background: String
    public let foreground: String
    public let accents: [String]
}

// MARK: - Catalogue

public enum RippleCatalog {

    public enum CardStyle: String, CaseIterable, Codable {
        // 17 animated
        case Ripple, Bloom, Pulse, Wave, Drift, Shimmer, Koi, Lotus, Aurora,
             Glow, Confetti, Firefly, Tide, Mist, Ember, Snowfall, Bubbles
        // 5 classic
        case Solid, Minimal, Outline, Contrast, Badge

        public var isAnimated: Bool {
            switch self {
            case .Ripple, .Bloom, .Pulse, .Wave, .Drift, .Shimmer, .Koi, .Lotus,
                 .Aurora, .Glow, .Confetti, .Firefly, .Tide, .Mist, .Ember,
                 .Snowfall, .Bubbles:
                return true
            case .Solid, .Minimal, .Outline, .Contrast, .Badge:
                return false
            }
        }
        public static var animated: [CardStyle] { allCases.filter { $0.isAnimated } }
        public static var classic: [CardStyle] { allCases.filter { !$0.isAnimated } }
    }

    public enum CardColor: String, CaseIterable, Codable {
        case Teal, Ocean, Sky, Indigo, Violet, Orchid, Magenta, Rose, Coral,
             Amber, Lime, Leaf, Jade, Pine, Moss, Honey, Copper, Clay, Sand,
             Stone, Slate, Navy, Plum, Crimson

        public var hex: String {
            switch self {
            case .Teal:    return "#2DD4BF"
            case .Ocean:   return "#38BDF8"
            case .Sky:     return "#60A5FA"
            case .Indigo:  return "#818CF8"
            case .Violet:  return "#A78BFA"
            case .Orchid:  return "#C084FC"
            case .Magenta: return "#E879F9"
            case .Rose:    return "#FB7185"
            case .Coral:   return "#F97316"
            case .Amber:   return "#FBBF24"
            case .Lime:    return "#A3E635"
            case .Leaf:    return "#4ADE80"
            case .Jade:    return "#34D399"
            case .Pine:    return "#10B981"
            case .Moss:    return "#84CC16"
            case .Honey:   return "#EAB308"
            case .Copper:  return "#D97706"
            case .Clay:    return "#B45309"
            case .Sand:    return "#D4A373"
            case .Stone:   return "#94A3B8"
            case .Slate:   return "#64748B"
            case .Navy:    return "#3B82F6"
            case .Plum:    return "#9333EA"
            case .Crimson: return "#DC2626"
            }
        }
    }

    // MARK: Loading (bundled shared-spec JSON — same files Android consumes)

    private static func bundle(_ name: String) -> Bundle {
        Bundle.main
    }

    private static func load<T: Decodable>(_ name: String, as type: T.Type) -> T {
        guard let url = bundle(name).url(forResource: name, withExtension: "json")
              ?? Bundle(for: BundleToken.self).url(forResource: name, withExtension: "json") else {
            fatalError("Missing catalogue resource: \(name).json — regenerate with scripts/generate_catalogues.py")
        }
        do {
            return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
        } catch {
            fatalError("Corrupt catalogue \(name).json: \(error)")
        }
    }

    private final class BundleToken {}

    private struct AchievementFile: Codable { let version, total: Int; let tiers, families: [String]; let achievements: [AchievementRecord] }
    private struct ChallengeFile: Codable { let version, total: Int; let challenges: [ChallengeRecord] }
    private struct CardStyleFile: Codable { let version: Int; let animated, classic: [CardStyleRecord] }
    private struct ColorFile: Codable { let version, total: Int; let colors: [ColorRecord] }
    private struct SceneFile: Codable { let version, total: Int; let scenes: [FocusSceneRecord] }
    private struct LockFile: Codable { let version, total: Int; let themes: [LockThemeRecord] }
    private struct IconFile: Codable { let version, total: Int; let icons: [AppIconRecord] }
    private struct AccentFile: Codable { let version, total: Int; let accents: [AccentRecord] }
    private struct FontFile: Codable { let version, total: Int; let fonts: [FontRecord] }
    private struct ShareFile: Codable { let version, total: Int; let themes: [ShareThemeRecord] }

    // MARK: Cached accessors

    public static let achievements: [AchievementRecord] = {
        let f = load("achievements", as: AchievementFile.self)
        assert(f.total == 86 && f.achievements.count == 86, "achievement catalogue must contain exactly 86 records")
        return f.achievements
    }()

    public static let achievementTiers: [String] = ["Bronze", "Silver", "Gold", "Platinum", "Diamond"]
    public static let achievementFamilies: [String] = [
        "First Steps", "Daily Consistency", "Streak Milestones", "Weekly Challenges",
        "Monthly Challenges", "Habit Collection", "Early Bird", "Night Owl",
        "Focus Sessions", "Goal Completion", "Mood Tracking", "Comeback Milestones",
    ]

    public static let challenges: [ChallengeRecord] = {
        let f = load("challenges", as: ChallengeFile.self)
        assert(f.total == 10 && f.challenges.count == 10, "challenge catalogue must contain exactly 10 records")
        return f.challenges
    }()

    public static let cardStyleRecords: [CardStyleRecord] = {
        let f = load("card-styles", as: CardStyleFile.self)
        assert(f.animated.count == 17 && f.classic.count == 5, "card style catalogue must be 17 animated + 5 classic")
        return f.animated + f.classic
    }()

    public static let colorRecords: [ColorRecord] = {
        let f = load("colors", as: ColorFile.self)
        assert(f.total == 24 && f.colors.count == 24, "color catalogue must contain exactly 24 records")
        return f.colors
    }()

    public static let focusScenes: [FocusSceneRecord] = {
        let f = load("focus-scenes", as: SceneFile.self)
        assert(f.total == 14 && f.scenes.count == 14, "focus scene catalogue must contain exactly 14 records")
        return f.scenes
    }()

    public static let lockThemes: [LockThemeRecord] = {
        let f = load("lock-themes", as: LockFile.self)
        assert(f.total == 9, "lock theme catalogue must contain exactly 9 records")
        return f.themes
    }()

    public static let appIcons: [AppIconRecord] = {
        let f = load("app-icons", as: IconFile.self)
        assert(f.total == 8, "app icon catalogue must contain exactly 8 records")
        return f.icons
    }()

    public static let accents: [AccentRecord] = {
        let f = load("accents", as: AccentFile.self)
        assert(f.total == 5, "accent catalogue must contain exactly 5 records")
        return f.accents
    }()

    public static let fonts: [FontRecord] = {
        let f = load("fonts", as: FontFile.self)
        assert(f.total == 6, "font catalogue must contain exactly 6 records")
        return f.fonts
    }()

    public static let shareThemes: [ShareThemeRecord] = {
        let f = load("share-themes", as: ShareFile.self)
        assert(f.total == 10, "share theme catalogue must contain exactly 10 records")
        return f.themes
    }()

    // MARK: Lookups

    public static func achievement(code: String) -> AchievementRecord? {
        achievements.first { $0.code == code }
    }

    public static func challenge(code: String) -> ChallengeRecord? {
        challenges.first { $0.code == code }
    }

    public static func focusScene(code: String) -> FocusSceneRecord? {
        focusScenes.first { $0.code == code }
    }
}

// MARK: - Habit creation from challenge (spec §13: challenges auto-create habits)

public struct HabitSpec {
    public struct GoalSpec {
        public let goalType: GoalType
        public let target: Double
        public let unit: String
        public init(goalType: GoalType, target: Double, unit: String) {
            self.goalType = goalType
            self.target = target
            self.unit = unit
        }
    }
    public let name: String
    public let icon: String
    public let colorKey: String
    public let cardStyle: String
    public let goal: GoalSpec
    public let startDate: Date
    public let endDate: Date?
    public init(name: String, icon: String, colorKey: String, cardStyle: String, goal: GoalSpec, startDate: Date, endDate: Date?) {
        self.name = name
        self.icon = icon
        self.colorKey = colorKey
        self.cardStyle = cardStyle
        self.goal = goal
        self.startDate = startDate
        self.endDate = endDate
    }
}

public extension ChallengeRecord {
    /// Builds a fully configured habit from the challenge template, with a
    /// schedule covering the challenge duration and the target goal.
    func makeHabitSpec(start: Date, calendar: Calendar = .current) -> HabitSpec {
        HabitSpec(
            name: habitTemplate.name,
            icon: habitTemplate.icon,
            colorKey: habitTemplate.color,
            cardStyle: habitTemplate.cardStyle,
            goal: .init(
                goalType: GoalType(rawValue: habitTemplate.goal?.goalType ?? "daily") ?? .daily,
                target: habitTemplate.goal?.target ?? 1,
                unit: habitTemplate.goal?.unit ?? ""
            ),
            startDate: start,
            endDate: calendar.date(byAdding: .day, value: durationDays, to: start)
        )
    }
}
