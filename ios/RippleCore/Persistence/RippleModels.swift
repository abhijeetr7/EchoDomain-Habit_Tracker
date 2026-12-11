// RippleCore/Persistence/RippleModels.swift
// All 21 core tables from spec §4.1 as SwiftData models.
// Design notes:
// - Stable UUID identifiers everywhere (cross-platform backup keys).
// - Every record stores BOTH the local calendar date (dayKey) AND the UTC
//   timestamp (spec §4.3) so timezone travel never moves history.
// - Soft deletion (deletedAt) for records that must round-trip backups.
// - Flexible config uses Codable payloads; the relational core stays normalized.

import Foundation
import SwiftData

// MARK: - Shared primitives

public typealias DayKey = String // "yyyy-MM-dd" in the user's local calendar

public enum GoalType: String, Codable {
    case daily, weekly, monthly, none
}

public enum HabitGoalKind: String, Codable {
    case check    // done / not done
    case amount   // count toward a numeric target
    case avoid    // success = day passes without the event (No Sugar, No Snooze)
}

public enum HabitStatus: String, Codable {
    case active, archived, deleted
}

// MARK: 1. habits

@Model
public final class Habit {
    @Attribute(.unique) public var id: UUID
    public var name: String
    public var icon: String                 // emoji or SF Symbol name
    public var colorKey: String             // RippleCatalog.CardColor raw value
    public var cardStyle: String            // RippleCatalog.CardStyle raw value
    public var position: Int
    public var starred: Bool
    public var statusRaw: String            // HabitStatus
    public var goalTypeRaw: String          // GoalType
    public var goalKindRaw: String          // HabitGoalKind
    public var dailyTarget: Double?
    public var unit: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var stackPosition: Int?

    @Relationship(deleteRule: .cascade, inverse: \HabitLog.habit)
    public var logs: [HabitLog] = []

    @Relationship(deleteRule: .cascade, inverse: \HabitSchedule.habit)
    public var schedule: HabitSchedule?

    @Relationship(deleteRule: .nullify, inverse: \Reminder.habit)
    public var reminder: Reminder?

    @Relationship(deleteRule: .nullify, inverse: \MoodEntry.habit)
    public var moods: [MoodEntry] = []

    public var idString: String { id.uuidString }

    public init(
        id: UUID = UUID(), name: String, icon: String, colorKey: String,
        cardStyle: String, position: Int, starred: Bool = false,
        status: HabitStatus = .active, goalType: GoalType = .daily,
        goalKind: HabitGoalKind = .check, dailyTarget: Double? = nil,
        unit: String? = nil, createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.colorKey = colorKey
        self.cardStyle = cardStyle
        self.position = position
        self.starred = starred
        self.statusRaw = status.rawValue
        self.goalTypeRaw = goalType.rawValue
        self.goalKindRaw = goalKind.rawValue
        self.dailyTarget = dailyTarget
        self.unit = unit
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }

    // Domain conveniences ----------------------------------------------------
    public var status: HabitStatus { HabitStatus(rawValue: statusRaw) ?? .active }
    public var goalType: GoalType { GoalType(rawValue: goalTypeRaw) ?? .daily }
    public var goalKind: HabitGoalKind { HabitGoalKind(rawValue: goalKindRaw) ?? .check }
    public var isActive: Bool { status == .active }
}

// MARK: 2. habit_schedules

@Model
public final class HabitSchedule {
    @Attribute(.unique) public var id: UUID
    public var habitId: UUID                  // owner
    public var weekdays: [Int]                // 1=Sun…7=Sat (Calendar weekday); empty = every day
    public var restDays: [Int]                // explicit rest weekdays — never break streaks
    public var timezoneIdentifier: String
    public var startDateKey: DayKey           // habit birthday; nothing counts before this
    public var endDateKey: DayKey?            // challenge-bounded habits
    public var updatedAt: Date

    public var habit: Habit?

    public init(
        id: UUID = UUID(), habitId: UUID, weekdays: [Int] = [],
        restDays: [Int] = [], timezoneIdentifier: String = TimeZone.current.identifier,
        startDateKey: DayKey, endDateKey: DayKey? = nil
    ) {
        self.id = id
        self.habitId = habitId
        self.weekdays = weekdays
        self.restDays = restDays
        self.timezoneIdentifier = timezoneIdentifier
        self.startDateKey = startDateKey
        self.endDateKey = endDateKey
        self.updatedAt = Date()
    }
}

// MARK: 3. habit_logs

@Model
public final class HabitLog {
    @Attribute(.unique) public var id: UUID
    public var habitId: UUID
    public var dayKey: DayKey          // user's local calendar date at completion
    public var amount: Double          // each entry is an individual record (spec §4.2)
    public var completedAt: Date       // true UTC event time
    public var note: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?        // soft delete → undo/history round-trips

    public var habit: Habit?

    public init(
        id: UUID = UUID(), habitId: UUID, dayKey: DayKey,
        amount: Double = 1, completedAt: Date = Date(), note: String? = nil
    ) {
        self.id = id
        self.habitId = habitId
        self.dayKey = dayKey
        self.amount = amount
        self.completedAt = completedAt
        self.note = note
        self.createdAt = completedAt
        self.updatedAt = completedAt
    }
}

// MARK: 4. streak_states  5. streak_events (freeze ledger)

@Model
public final class StreakState {
    @Attribute(.unique) public var id: UUID
    public var habitId: UUID
    public var currentStreak: Int
    public var bestStreak: Int
    public var freezeBalance: Int          // spec §3.2: max 2 stored
    public var lastEvaluatedDayKey: DayKey? // resume point for incremental recalc
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), habitId: UUID, currentStreak: Int = 0,
        bestStreak: Int = 0, freezeBalance: Int = 0,
        lastEvaluatedDayKey: DayKey? = nil
    ) {
        self.id = id
        self.habitId = habitId
        self.currentStreak = currentStreak
        self.bestStreak = bestStreak
        self.freezeBalance = freezeBalance
        self.lastEvaluatedDayKey = lastEvaluatedDayKey
        self.updatedAt = Date()
    }
}

public enum StreakEventType: String, Codable {
    case freezeEarned, freezeConsumed, streakBroken, streakMilestone, restDayProtected
}

@Model
public final class StreakEvent {
    @Attribute(.unique) public var id: UUID
    public var habitId: UUID
    public var eventTypeRaw: String    // StreakEventType
    public var dayKey: DayKey
    public var reason: String          // human-readable ledger note
    public var createdAt: Date

    public init(
        id: UUID = UUID(), habitId: UUID, type: StreakEventType,
        dayKey: DayKey, reason: String, createdAt: Date = Date()
    ) {
        self.id = id
        self.habitId = habitId
        self.eventTypeRaw = type.rawValue
        self.dayKey = dayKey
        self.reason = reason
        self.createdAt = createdAt
    }

    public var type: StreakEventType { StreakEventType(rawValue: eventTypeRaw) ?? .streakBroken }
}

// MARK: 6. habit_stacks  7. habit_stack_items

@Model
public final class HabitStack {
    @Attribute(.unique) public var id: UUID
    public var name: String
    public var position: Int
    public var createdAt: Date
    public var updatedAt: Date

    @Relationship(deleteRule: .cascade, inverse: \HabitStackItem.stack)
    public var items: [HabitStackItem] = []

    public init(id: UUID = UUID(), name: String, position: Int) {
        self.id = id
        self.name = name
        self.position = position
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

@Model
public final class HabitStackItem {
    @Attribute(.unique) public var id: UUID
    public var stackId: UUID
    public var habitId: UUID
    public var position: Int
    public var requiresPrevious: Bool   // dependency for Up Next chaining

    public var stack: HabitStack?

    public init(
        id: UUID = UUID(), stackId: UUID, habitId: UUID,
        position: Int, requiresPrevious: Bool = true
    ) {
        self.id = id
        self.stackId = stackId
        self.habitId = habitId
        self.position = position
        self.requiresPrevious = requiresPrevious
    }
}

// MARK: 8. reminders

@Model
public final class Reminder {
    @Attribute(.unique) public var id: UUID
    public var habitId: UUID
    public var time: Date
    public var adaptive: Bool           // smart-reminder engine may adjust
    public var enabled: Bool
    public var lastSuggestedTime: Date?
    public var updatedAt: Date

    public var habit: Habit?

    public init(id: UUID = UUID(), habitId: UUID, time: Date, adaptive: Bool = false, enabled: Bool = true) {
        self.id = id
        self.habitId = habitId
        self.time = time
        self.adaptive = adaptive
        self.enabled = enabled
        self.updatedAt = Date()
    }
}

// MARK: 9. focus_sessions

@Model
public final class FocusSession {
    @Attribute(.unique) public var id: UUID
    public var habitId: UUID?
    public var sceneCode: String
    public var plannedMinutes: Double
    public var startedAt: Date
    public var endedAt: Date?
    public var endAtPlanned: Date       // end-date-based countdown (spec §3.5)
    public var completed: Bool
    public var loggedHabitLogId: UUID?  // auto habit logging link

    public init(
        id: UUID = UUID(), habitId: UUID?, sceneCode: String,
        plannedMinutes: Double, startedAt: Date = Date()
    ) {
        self.id = id
        self.habitId = habitId
        self.sceneCode = sceneCode
        self.plannedMinutes = plannedMinutes
        self.startedAt = startedAt
        self.endAtPlanned = startedAt.addingTimeInterval(plannedMinutes * 60)
        self.completed = false
    }
}

// MARK: 10. focus_rules  11. app_usage_daily  12. app_limits

@Model
public final class FocusRule {
    @Attribute(.unique) public var id: UUID
    public var habitId: UUID?
    public var name: String
    public var startTime: Date          // time-of-day, evaluated in local tz
    public var endTime: Date
    public var weekdays: [Int]
    public var appSelectionTokens: [String]   // FamilyControls/usage tokens
    public var themeName: String         // Focus Lock theme (9)
    public var enabled: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(), habitId: UUID?, name: String, startTime: Date,
        endTime: Date, weekdays: [Int] = [], appSelectionTokens: [String] = [],
        themeName: String = "Still Water", enabled: Bool = true
    ) {
        self.id = id
        self.habitId = habitId
        self.name = name
        self.startTime = startTime
        self.endTime = endTime
        self.weekdays = weekdays
        self.appSelectionTokens = appSelectionTokens
        self.themeName = themeName
        self.enabled = enabled
        self.createdAt = Date()
    }
}

@Model
public final class AppUsageDaily {
    @Attribute(.unique) public var id: UUID
    public var dayKey: DayKey
    public var appIdentifier: String     // platform token or bundle id
    public var appName: String
    public var durationSeconds: Double
    public var opens: Int
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), dayKey: DayKey, appIdentifier: String,
        appName: String, durationSeconds: Double, opens: Int
    ) {
        self.id = id
        self.dayKey = dayKey
        self.appIdentifier = appIdentifier
        self.appName = appName
        self.durationSeconds = durationSeconds
        self.opens = opens
        self.updatedAt = Date()
    }
}

@Model
public final class AppLimit {
    @Attribute(.unique) public var id: UUID
    public var appIdentifier: String
    public var appName: String
    public var dailyBudgetSeconds: Double?
    public var lockUntil: Date?          // temporary lock
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), appIdentifier: String, appName: String,
        dailyBudgetSeconds: Double? = nil, lockUntil: Date? = nil
    ) {
        self.id = id
        self.appIdentifier = appIdentifier
        self.appName = appName
        self.dailyBudgetSeconds = dailyBudgetSeconds
        self.lockUntil = lockUntil
        self.createdAt = Date()
        self.updatedAt = Date()
    }
}

// MARK: 13. mood_entries

public enum MoodEmoji: String, Codable, CaseIterable {
    case great = "😄", good = "🙂", okay = "😐", low = "🙁", rough = "😫"

    public var score: Double { // for correlations, never causal claims (spec §3.7)
        switch self {
        case .great: return 5
        case .good: return 4
        case .okay: return 3
        case .low: return 2
        case .rough: return 1
        }
    }
}

@Model
public final class MoodEntry {
    @Attribute(.unique) public var id: UUID
    public var habitId: UUID?
    public var habitLogId: UUID?     // mood attached to a specific check-in
    public var dayKey: DayKey
    public var moodRaw: String       // MoodEmoji raw
    public var note: String
    public var createdAt: Date
    public var deletedAt: Date?

    public var habit: Habit?

    public init(
        id: UUID = UUID(), habitId: UUID?, habitLogId: UUID?,
        dayKey: DayKey, mood: MoodEmoji, note: String = ""
    ) {
        self.id = id
        self.habitId = habitId
        self.habitLogId = habitLogId
        self.dayKey = dayKey
        self.moodRaw = mood.rawValue
        self.note = note
        self.createdAt = Date()
    }

    public var mood: MoodEmoji { MoodEmoji(rawValue: moodRaw) ?? .okay }
}

// MARK: 14. achievements  15. user_achievements

@Model
public final class UserAchievement {
    @Attribute(.unique) public var id: UUID
    public var code: String          // RippleCatalog code — catalogue itself is bundled JSON
    public var unlockedAt: Date
    public var celebratedAt: Date?   // celebration animation shown
    public var progressSnapshot: Int

    public init(id: UUID = UUID(), code: String, unlockedAt: Date, progressSnapshot: Int) {
        self.id = id
        self.code = code
        self.unlockedAt = unlockedAt
        self.progressSnapshot = progressSnapshot
    }
}

// MARK: 16. challenges  17. user_challenges

public enum UserChallengeStatus: String, Codable {
    case active, completed, cancelled
}

@Model
public final class UserChallenge {
    @Attribute(.unique) public var id: UUID
    public var challengeCode: String    // RippleCatalog code
    public var startDateKey: DayKey
    public var endDateKey: DayKey
    public var statusRaw: String        // UserChallengeStatus
    public var habitId: UUID            // auto-created habit (spec §3.10)
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), challengeCode: String, startDateKey: DayKey,
        endDateKey: DayKey, status: UserChallengeStatus = .active, habitId: UUID
    ) {
        self.id = id
        self.challengeCode = challengeCode
        self.startDateKey = startDateKey
        self.endDateKey = endDateKey
        self.statusRaw = status.rawValue
        self.habitId = habitId
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var status: UserChallengeStatus { UserChallengeStatus(rawValue: statusRaw) ?? .active }
}

// MARK: 18. pond_state

@Model
public final class PondState {
    @Attribute(.unique) public var id: UUID
    public var progressionLevel: Int       // 0…10 derived — see PondProgressionEngine
    public var lilyPadCount: Int           // one per active habit (deterministic placement)
    public var lotusCount: Int            // streak milestones
    public var koiCount: Int               // achievements
    public var decorationCount: Int        // challenges completed
    public var rippleEpoch: Int            // increments on each completion burst
    public var visualSeed: Int             // deterministic scene seed (spec §3.9)
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), progressionLevel: Int = 0, lilyPadCount: Int = 0,
        lotusCount: Int = 0, koiCount: Int = 0, decorationCount: Int = 0,
        rippleEpoch: Int = 0, visualSeed: Int = 0
    ) {
        self.id = id
        self.progressionLevel = progressionLevel
        self.lilyPadCount = lilyPadCount
        self.lotusCount = lotusCount
        self.koiCount = koiCount
        self.decorationCount = decorationCount
        self.rippleEpoch = rippleEpoch
        self.visualSeed = visualSeed
        self.updatedAt = Date()
    }
}

// MARK: 19. theme_settings (user customization)

@Model
public final class ThemeSettings {
    @Attribute(.unique) public var id: UUID
    public var themeMode: String       // "light" | "dark" | "oled" | "auto"
    public var accentName: String      // 5 accents
    public var fontName: String        // 6 fonts
    public var appIconName: String     // 8 icons
    public var updatedAt: Date

    public init(
        id: UUID = UUID(), themeMode: String = "auto",
        accentName: String = "Teal", fontName: String = "System",
        appIconName: String = "Ripple Classic"
    ) {
        self.id = id
        self.themeMode = themeMode
        self.accentName = accentName
        self.fontName = fontName
        self.appIconName = appIconName
        self.updatedAt = Date()
    }
}

// MARK: 20. widget_settings  21. backup_history

@Model
public final class WidgetSettings {
    @Attribute(.unique) public var id: UUID
    public var widgetType: String      // habits4x2 | single2x2 | streak | heatmap | quickTick
    public var configuration: [String: String]  // selected habit ids etc.
    public var updatedAt: Date

    public init(id: UUID = UUID(), widgetType: String, configuration: [String: String] = [:]) {
        self.id = id
        self.widgetType = widgetType
        self.configuration = configuration
        self.updatedAt = Date()
    }
}

@Model
public final class BackupHistory {
    @Attribute(.unique) public var id: UUID
    public var createdAt: Date
    public var checksum: String        // SHA-256 of archive payload
    public var destinationRaw: String  // "local" | "googleDrive"
    public var recordCounts: [String: Int]
    public var sizeBytes: Int
    public var schemaVersion: Int

    public init(
        id: UUID = UUID(), createdAt: Date, checksum: String,
        destination: String, recordCounts: [String: Int], sizeBytes: Int,
        schemaVersion: Int
    ) {
        self.id = id
        self.createdAt = createdAt
        self.checksum = checksum
        self.destinationRaw = destination
        self.recordCounts = recordCounts
        self.sizeBytes = sizeBytes
        self.schemaVersion = schemaVersion
    }
}

// MARK: - Model container

public enum RippleDatabase {
    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([
            Habit.self, HabitSchedule.self, HabitLog.self,
            StreakState.self, StreakEvent.self,
            HabitStack.self, HabitStackItem.self,
            Reminder.self, FocusSession.self, FocusRule.self,
            AppUsageDaily.self, AppLimit.self, MoodEntry.self,
            UserAchievement.self, UserChallenge.self, PondState.self,
            ThemeSettings.self, WidgetSettings.self, BackupHistory.self,
        ])
        let config = ModelConfiguration(
            "Ripple",
            schema: schema,
            isStoredInDatabaseOnly: false,
            allowsSave: true,
            groupContainer: .identifier("group.ripple.shared") // widgets + extensions
        )
        return try ModelContainer(for: schema, configurations: [config])
    }
}
