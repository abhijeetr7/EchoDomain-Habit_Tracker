// RippleCore/Backup/BackupWire.swift
// Wire records — the canonical cross-platform data contract (spec §4.3).
// These Codable structs are EXACTLY the shapes documented in
// shared-spec/schemas/*.json; Android mirrors them 1:1 in
// android/docs/DATA_CONTRACTS.md. Every record carries:
//   - UUID identifier
//   - local calendar dayKey ("yyyy-MM-dd") AND UTC timestamp
//   - timezone identifier
// so a timezone change never moves historical check-ins (spec §4.3).

import Foundation
import SwiftData

public struct HabitRecord: Codable, Equatable {
    public var id: UUID
    public var name: String
    public var icon: String
    public var colorKey: String
    public var cardStyle: String
    public var position: Int
    public var starred: Bool
    public var status: String              // active | archived | deleted
    public var goalType: String            // daily | weekly | monthly | none
    public var goalKind: String            // check | amount | avoid
    public var dailyTarget: Double?
    public var weeklyTarget: Double?
    public var unit: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var deletedAt: Date?
    public var stackPosition: Int?

    public init(habit: Habit) {
        id = habit.id; name = habit.name; icon = habit.icon
        colorKey = habit.colorKey; cardStyle = habit.cardStyle
        position = habit.position; starred = habit.starred
        status = habit.statusRaw; goalType = habit.goalTypeRaw
        goalKind = habit.goalKindRaw; dailyTarget = habit.dailyTarget
        weeklyTarget = nil; unit = habit.unit
        createdAt = habit.createdAt; updatedAt = habit.updatedAt
        deletedAt = habit.deletedAt; stackPosition = habit.stackPosition
    }
}

public struct ScheduleRecord: Codable, Equatable {
    public var id: UUID
    public var habitId: UUID
    public var weekdays: [Int]
    public var restDays: [Int]
    public var timezone: String
    public var startDateKey: String
    public var endDateKey: String?

    public init(schedule: HabitSchedule) {
        id = schedule.id; habitId = schedule.habitId
        weekdays = schedule.weekdays; restDays = schedule.restDays
        timezone = schedule.timezoneIdentifier
        startDateKey = schedule.startDateKey; endDateKey = schedule.endDateKey
    }
}

public struct HabitLogRecord: Codable, Equatable {
    public var id: UUID
    public var habitId: UUID
    public var dayKey: String            // local calendar date of completion
    public var amount: Double            // individual entry amount (spec §4.2)
    public var completedAt: Date         // true UTC event time
    public var note: String?
    public var createdAt: Date
    public var deletedAt: Date?

    public init(log: HabitLog) {
        id = log.id; habitId = log.habitId; dayKey = log.dayKey
        amount = log.amount; completedAt = log.completedAt
        note = log.note; createdAt = log.createdAt; deletedAt = log.deletedAt
    }
}

public struct StackRecord: Codable, Equatable {
    public struct Item: Codable, Equatable {
        public var id: UUID
        public var habitId: UUID
        public var position: Int
        public var requiresPrevious: Bool
    }
    public var id: UUID
    public var name: String
    public var position: Int
    public var items: [Item]

    public init(stack: HabitStack, items: [HabitStackItem]) {
        id = stack.id; name = stack.name; position = stack.position
        self.items = items
            .sorted { $0.position < $1.position }
            .map { Item(id: $0.id, habitId: $0.habitId, position: $0.position, requiresPrevious: $0.requiresPrevious) }
    }
}

public struct ReminderRecord: Codable, Equatable {
    public var id: UUID
    public var habitId: UUID
    public var time: Date                 // time-of-day anchor
    public var adaptive: Bool
    public var enabled: Bool
}

public struct FocusSessionRecord: Codable, Equatable {
    public var id: UUID
    public var habitId: UUID?
    public var sceneCode: String
    public var plannedMinutes: Double
    public var startedAt: Date
    public var endedAt: Date?
    public var completed: Bool
}

public struct FocusRuleRecord: Codable, Equatable {
    public var id: UUID
    public var habitId: UUID?
    public var name: String
    public var startTime: Date
    public var endTime: Date
    public var weekdays: [Int]
    public var appSelectionTokens: [String]
    public var themeName: String
    public var enabled: Bool
}

public struct AppLimitRecord: Codable, Equatable {
    public var id: UUID
    public var appIdentifier: String
    public var appName: String
    public var dailyBudgetSeconds: Double?
    public var lockUntil: Date?
}

public struct MoodRecord: Codable, Equatable {
    public var id: UUID
    public var habitId: UUID?
    public var habitLogId: UUID?
    public var dayKey: String
    public var mood: String              // emoji raw value
    public var note: String
    public var createdAt: Date
    public var deletedAt: Date?
}

public struct AchievementRecordWire: Codable, Equatable {
    public var id: UUID
    public var code: String               // RippleCatalog code
    public var unlockedAt: Date
    public var celebratedAt: Date?
    public var progressSnapshot: Int
}

public struct ChallengeRecordWire: Codable, Equatable {
    public var id: UUID
    public var challengeCode: String
    public var startDateKey: String
    public var endDateKey: String
    public var status: String            // active | completed | cancelled
    public var habitId: UUID
}

public struct PondWire: Codable, Equatable {
    public var id: UUID
    public var progressionLevel: Int
    public var lilyPadCount: Int
    public var lotusCount: Int
    public var koiCount: Int
    public var decorationCount: Int
    public var rippleEpoch: Int
    public var visualSeed: Int
}

public struct PreferencesWire: Codable, Equatable {
    public var themeMode: String          // light | dark | oled | auto
    public var accentName: String
    public var fontName: String
    public var appIconName: String
    public var weekStartsMonday: Bool
    public var reduceMotion: Bool
    public var notificationsEnabled: Bool
    public var smartRemindersEnabled: Bool
}

// MARK: - Snapshot builder

public enum BackupSnapshotter {

    /// Builds the full archive body from live models. Runs inside the same
    /// transaction context the caller provides so we never snapshot a
    /// half-written database (spec §7.5).
    public static func body(
        habits: [Habit],
        stacks: [HabitStack],
        stackItemsByStack: [UUID: [HabitStackItem]],
        reminders: [Reminder],
        focusSessions: [FocusSession],
        focusRules: [FocusRule],
        appLimits: [AppLimit],
        moods: [MoodEntry],
        achievements: [UserAchievement],
        challenges: [UserChallenge],
        pond: PondState?,
        preferences: PreferencesWire
    ) -> BackupBody {
        var body = BackupBody()
        body.habits = habits.map(HabitRecord.init)
        body.habitLogs = habits.flatMap { habit in
            habit.logs.map(HabitLogRecord.init)
        }
        body.schedules = habits.compactMap { habit in
            habit.schedule.map(ScheduleRecord.init)
        }
        body.stacks = stacks.map { stack in
            StackRecord(stack: stack, items: stackItemsByStack[stack.id] ?? [])
        }
        body.reminders = reminders.map {
            ReminderRecord(id: $0.id, habitId: $0.habitId, time: $0.time, adaptive: $0.adaptive, enabled: $0.enabled)
        }
        body.focusSessions = focusSessions.map {
            FocusSessionRecord(id: $0.id, habitId: $0.habitId, sceneCode: $0.sceneCode, plannedMinutes: $0.plannedMinutes, startedAt: $0.startedAt, endedAt: $0.endedAt, completed: $0.completed)
        }
        body.focusRules = focusRules.map {
            FocusRuleRecord(id: $0.id, habitId: $0.habitId, name: $0.name, startTime: $0.startTime, endTime: $0.endTime, weekdays: $0.weekdays, appSelectionTokens: $0.appSelectionTokens, themeName: $0.themeName, enabled: $0.enabled)
        }
        body.appLimits = appLimits.map {
            AppLimitRecord(id: $0.id, appIdentifier: $0.appIdentifier, appName: $0.appName, dailyBudgetSeconds: $0.dailyBudgetSeconds, lockUntil: $0.lockUntil)
        }
        body.moods = moods.map {
            MoodRecord(id: $0.id, habitId: $0.habitId, habitLogId: $0.habitLogId, dayKey: $0.dayKey, mood: $0.moodRaw, note: $0.note, createdAt: $0.createdAt, deletedAt: $0.deletedAt)
        }
        body.achievements = achievements.map {
            AchievementRecordWire(id: $0.id, code: $0.code, unlockedAt: $0.unlockedAt, celebratedAt: $0.celebratedAt, progressSnapshot: $0.progressSnapshot)
        }
        body.challenges = challenges.map {
            ChallengeRecordWire(id: $0.id, challengeCode: $0.challengeCode, startDateKey: $0.startDateKey, endDateKey: $0.endDateKey, status: $0.statusRaw, habitId: $0.habitId)
        }
        body.pondState = pond.map {
            PondWire(id: $0.id, progressionLevel: $0.progressionLevel, lilyPadCount: $0.lilyPadCount, lotusCount: $0.lotusCount, koiCount: $0.koiCount, decorationCount: $0.decorationCount, rippleEpoch: $0.rippleEpoch, visualSeed: $0.visualSeed)
        }
        body.preferences = preferences
        return body
    }
}

// MARK: - Restore engine (spec §7.6)

public enum RestoreStrategy: Equatable {
    case replace            // backup is the source of truth
    case intoEmpty          // new device
}

public struct RestorePreview: Equatable {
    public let manifest: BackupManifest
    public let encrypted: Bool
    public let duplicateHabitIds: Int
    public let newerLocalRecords: Int
    public let schemaMigrationNeeded: Bool
}

public final class RestoreEngine {

    /// Pre-restore preview — the UI MUST show this before restoring
    /// (spec §7.1 "Preview the backup before restoring").
    public func preview(data: Data, existingHabitIds: Set<UUID>) throws -> RestorePreview {
        let codec = BackupCodec()
        let peeked = try codec.peek(data)
        let dupes = 0 // habit ids unknown until decrypted; UI re-checks after unlock
        return RestorePreview(
            manifest: peeked.manifest,
            encrypted: peeked.encrypted,
            duplicateHabitIds: dupes,
            newerLocalRecords: 0,
            schemaMigrationNeeded: peeked.manifest.schemaVersion > 1
        )
    }

    /// Restore as replacement: never silently merges. A pre-restore snapshot
    /// is taken by the caller (BackupService) BEFORE calling this.
    public func apply(
        body: BackupBody,
        strategy: RestoreStrategy,
        in context: ModelContext,
        existingHabits: [Habit]
    ) throws {
        switch strategy {
        case .replace:
            existingHabits.forEach(context.delete)
            try context.save() // clear, then insert everything from the backup
        case .intoEmpty:
            break // nothing to clear
        }

        // habits first (relationships reference them)
        var habitById: [UUID: Habit] = [:]
        for record in body.habits {
            let habit = Habit(
                id: record.id, name: record.name, icon: record.icon,
                colorKey: record.colorKey, cardStyle: record.cardStyle,
                position: record.position, starred: record.starred,
                status: HabitStatus(rawValue: record.status) ?? .active,
                goalType: GoalType(rawValue: record.goalType) ?? .daily,
                goalKind: HabitGoalKind(rawValue: record.goalKind) ?? .check,
                dailyTarget: record.dailyTarget, unit: record.unit,
                createdAt: record.createdAt
            )
            habit.updatedAt = record.updatedAt
            habit.deletedAt = record.deletedAt
            habit.stackPosition = record.stackPosition
            context.insert(habit)
            habitById[record.id] = habit
        }
        // schedules
        for record in body.schedules {
            let schedule = HabitSchedule(
                id: record.id, habitId: record.habitId,
                weekdays: record.weekdays, restDays: record.restDays,
                timezoneIdentifier: record.timezone,
                startDateKey: record.startDateKey, endDateKey: record.endDateKey
            )
            context.insert(schedule)
            schedule.habit = habitById[record.habitId]
        }
        // logs
        for record in body.habitLogs {
            let log = HabitLog(
                id: record.id, habitId: record.habitId, dayKey: record.dayKey,
                amount: record.amount, completedAt: record.completedAt, note: record.note
            )
            log.createdAt = record.createdAt
            log.updatedAt = record.createdAt
            log.deletedAt = record.deletedAt
            context.insert(log)
            log.habit = habitById[record.habitId]
        }
        try context.save()

        // remaining entities
        for record in body.reminders {
            let r = Reminder(
                id: record.id, habitId: record.habitId, time: record.time,
                adaptive: record.adaptive, enabled: record.enabled
            )
            context.insert(r)
            r.habit = habitById[record.habitId]
        }
        for record in body.moods {
            let m = MoodEntry(
                id: record.id, habitId: record.habitId, habitLogId: record.habitLogId,
                dayKey: record.dayKey, mood: MoodEmoji(rawValue: record.mood) ?? .okay,
                note: record.note
            )
            m.createdAt = record.createdAt
            m.deletedAt = record.deletedAt
            context.insert(m)
            m.habit = record.habitId.flatMap { habitById[$0] }
        }
        for record in body.focusSessions {
            let s = FocusSession(
                id: record.id, habitId: record.habitId,
                sceneCode: record.sceneCode,
                plannedMinutes: record.plannedMinutes, startedAt: record.startedAt
            )
            s.endedAt = record.endedAt
            s.completed = record.completed
            context.insert(s)
        }
        for record in body.focusRules {
            context.insert(FocusRule(
                id: record.id, habitId: record.habitId, name: record.name,
                startTime: record.startTime, endTime: record.endTime,
                weekdays: record.weekdays,
                appSelectionTokens: record.appSelectionTokens,
                themeName: record.themeName, enabled: record.enabled
            ))
        }
        for record in body.appLimits {
            context.insert(AppLimit(
                id: record.id, appIdentifier: record.appIdentifier,
                appName: record.appName,
                dailyBudgetSeconds: record.dailyBudgetSeconds, lockUntil: record.lockUntil
            ))
        }
        for record in body.achievements {
            context.insert(UserAchievement(
                id: record.id, code: record.code, unlockedAt: record.unlockedAt,
                progressSnapshot: record.progressSnapshot
            ))
        }
        for record in body.challenges {
            context.insert(UserChallenge(
                id: record.id, challengeCode: record.challengeCode,
                startDateKey: record.startDateKey, endDateKey: record.endDateKey,
                status: UserChallengeStatus(rawValue: record.status) ?? .active,
                habitId: record.habitId
            ))
        }
        if let pond = body.pondState {
            context.insert(PondState(
                id: pond.id, progressionLevel: pond.progressionLevel,
                lilyPadCount: pond.lilyPadCount, lotusCount: pond.lotusCount,
                koiCount: pond.koiCount, decorationCount: pond.decorationCount,
                rippleEpoch: pond.rippleEpoch, visualSeed: pond.visualSeed
            ))
        }
        // stacks last (reference habits)
        for record in body.stacks {
            let stack = HabitStack(id: record.id, name: record.name, position: record.position)
            context.insert(stack)
            for item in record.items {
                context.insert(HabitStackItem(
                    id: item.id, stackId: record.id, habitId: item.habitId,
                    position: item.position, requiresPrevious: item.requiresPrevious
                ))
            }
        }
        try context.save()

        // duplicate UUID detection post-insert (spec §7.6)
        let habitIds = body.habits.map(\.id)
        guard Set(habitIds).count == habitIds.count else {
            throw BackupError.validationFailed("duplicate habit UUIDs in backup")
        }
    }
}
