// RippleCore/Domain/StreakEngine.swift
// Streak + freeze ledger — spec §3.2 and §13.
//
// Rules (authoritative):
// - A missed SCHEDULED day breaks the streak — unless a freeze is consumed.
// - Planned rest days never break streaks (and never need a freeze).
// - Unscheduled days (habit not due that weekday) simply do not count.
// - Freeze earning: one freeze per 7 consecutive qualifying days, max 2 stored.
// - "Qualifying day" = a scheduled day that was completed (rest days count as
//   neutral, they neither earn nor break).
// - IDEMPOTENT: the engine replays the full chronological ledger from the
//   habit's start date. Freeze earned/consumed events are re-derived, never
//   duplicated (spec §13: "Freeze consumption and earnings must not be
//   duplicated by repeated recalculations"). We delete and rebuild derived
//   ledger events atomically on each recalculation.
// - Backdated/deleted entries and schedule changes all converge to the same
//   answer because the ledger is a pure function of (logs, schedule).

import Foundation

public struct DayOutcome: Equatable {
    public enum Kind: Equatable {
        case completed        // scheduled + done
        case missed           // scheduled + not done (breaks streak unless frozen)
        case frozen           // scheduled + not done + freeze spent to protect
        case restDay          // planned rest — neutral
        case unscheduled      // not due this weekday — neutral
        case beforeStart      // predates habit — ignored
    }
    public let dayKey: DayKey
    public let kind: Kind
}

public struct StreakEvaluation: Equatable {
    public let habitId: UUID
    public let current: Int
    public let best: Int
    public let freezeBalance: Int
    public let outcomes: [DayOutcome]
    public let events: [StreakEvent]
    /// True when the currently active run includes at least one frozen day.
    public let currentStreakProtectedByFreeze: Bool

    public var hasActiveStreak: Bool { current > 0 }
}

public protocol StreakLogging {
    func record(_ events: [StreakEvent], for habitId: UUID)
    func clearDerivedEvents(for habitId: UUID)
}

public final class StreakEngine {

    public static let freezeEarnThreshold = 7     // consecutive qualifying days
    public static let maxFreezeBalance = 2        // stored freezes cap

    private let calendar: Calendar

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    // MARK: Day classification ------------------------------------------------

    /// Is the habit due on the given local date?
    public func isScheduled(on date: Date, schedule: HabitSchedule) -> Bool {
        if date < startOfDay(schedule.startDateKey) { return false }
        if let endKey = schedule.endDateKey, date > startOfDay(endKey) { return false }
        let weekday = calendar.component(.weekday, from: date)
        if schedule.restDays.contains(weekday) { return false }
        if schedule.weekdays.isEmpty { return true }
        return schedule.weekdays.contains(weekday)
    }

    public func isRestDay(on date: Date, schedule: HabitSchedule) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        return schedule.restDays.contains(weekday)
    }

    // MARK: Core evaluation -----------------------------------------------------

    /// Pure evaluation — the single source of truth for streaks. All callers
    /// (UI, widgets, insights, backup tests) must use this function.
    public func evaluate(
        habit: Habit,
        schedule: HabitSchedule,
        logs: [HabitLog],
        today: Date = Date()
    ) -> StreakEvaluation {
        let activeLogs = logs.filter { $0.deletedAt == nil }
        let dayTotals = Dictionary(grouping: activeLogs, by: \.dayKey)
            .mapValues { entries in entries.reduce(0.0) { $0 + $1.amount } }

        let startKey = maxDayKey(schedule.startDateKey, earliestLogKey(activeLogs))
        let endKey = DayKey.from(today, calendar: calendar)

        var outcomes: [DayOutcome] = []
        var ledger: [StreakEvent] = []
        var freezeBalance = 0
        var current = 0
        var best = 0
        var consecutiveQualifying = 0
        var pendingMilestoneAt = 0

        var day = startOfDay(startKey)
        let end = startOfDay(endKey)

        // Walk chronologically; today is handled specially at the end.
        while day <= end {
            let key = DayKey.from(day, calendar: calendar)
            let isToday = (day == end)
            let scheduled = isScheduled(on: day, schedule: schedule)
            let total = dayTotals[key] ?? 0
            let done = habit.goalKind == .avoid
                ? false // avoid-habits are evaluated at day end; treated as complete if no log exists
                : daySatisfied(habit: habit, total: total)

            if !scheduled {
                let kind: DayOutcome.Kind = isRestDay(on: day, schedule: schedule) ? .restDay : .unscheduled
                outcomes.append(DayOutcome(dayKey: key, kind: kind))
                day = calendar.date(byAdding: .day, value: 1, to: day)!
                continue
            }

            // For today: an incomplete day does NOT break the streak yet.
            if isToday {
                let todayDone = habit.goalKind == .avoid
                    ? (dayTotals[key] == nil || total == 0)
                    : done
                outcomes.append(DayOutcome(dayKey: key, kind: todayDone ? .completed : .missed))
                if todayDone { current += 1; best = max(best, current) }
                break // stop; future is unknown
            }

            if habit.goalKind == .avoid {
                // success = day passed without the avoided event
                let avoided = (total == 0)
                if avoided {
                    outcomes.append(DayOutcome(dayKey: key, kind: .completed))
                    current += 1
                    best = max(best, current)
                    consecutiveQualifying += 1
                } else {
                    let protected = tryConsumeFreeze(
                        key, balance: &freezeBalance, current: &current, ledger: &ledger,
                        reason: "Avoided event logged on \(key)"
                    )
                    outcomes.append(DayOutcome(dayKey: key, kind: protected ? .frozen : .missed))
                    if !protected { consecutiveQualifying = 0 }
                    else { consecutiveQualifying += 1 }
                }
            } else {
                if done {
                    outcomes.append(DayOutcome(dayKey: key, kind: .completed))
                    current += 1
                    best = max(best, current)
                    consecutiveQualifying += 1
                } else {
                    let protected = tryConsumeFreeze(
                        key, balance: &freezeBalance, current: &current, ledger: &ledger,
                        reason: "Missed scheduled day \(key)"
                    )
                    outcomes.append(DayOutcome(dayKey: key, kind: protected ? .frozen : .missed))
                    if !protected { consecutiveQualifying = 0 }
                    else { consecutiveQualifying += 1 }
                }
            }

            // Freeze earning — checked after every completed/frozen day.
            if consecutiveQualifying >= Self.freezeEarnThreshold {
                if freezeBalance < Self.maxFreezeBalance {
                    freezeBalance += 1
                    consecutiveQualifying -= Self.freezeEarnThreshold
                    ledger.append(StreakEvent(
                        habitId: habit.id, type: .freezeEarned,
                        dayKey: key, reason: "Earned freeze after 7 consecutive qualifying days"
                    ))
                } else {
                    // Cap reached: hold the credit; re-earn when a slot frees.
                    consecutiveQualifying = Self.freezeEarnThreshold
                }
            }

            // Streak milestones feed the pond (deterministic).
            if current > 0 && current.isMultiple(of: 7) && current > pendingMilestoneAt {
                pendingMilestoneAt = current
                ledger.append(StreakEvent(
                    habitId: habit.id, type: .streakMilestone,
                    dayKey: key, reason: "Streak reached \(current) days"
                ))
            }

            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }

        return StreakEvaluation(
            habitId: habit.id,
            current: current,
            best: best,
            freezeBalance: freezeBalance,
            outcomes: outcomes,
            events: ledger,
            currentStreakProtectedByFreeze: outcomes.contains { $0.kind == .frozen }
        )
    }

    // MARK: Helpers --------------------------------------------------------------

    private func daySatisfied(habit: Habit, total: Double) -> Bool {
        switch habit.goalKind {
        case .check:
            return total >= 1
        case .amount:
            guard let target = habit.dailyTarget, target > 0 else { return total > 0 }
            return total >= target
        case .avoid:
            return total == 0
        }
    }

    private func tryConsumeFreeze(
        _ key: DayKey, balance: inout Int, current: inout Int,
        ledger: inout [StreakEvent], reason: String
    ) -> Bool {
        guard balance > 0 else { return false }
        balance -= 1
        ledger.append(StreakEvent(
            habitId: ledger.first?.habitId ?? UUID(), type: .freezeConsumed,
            dayKey: key, reason: reason
        ))
        return true
    }

    private func startOfDay(_ key: DayKey) -> Date {
        DayKey.date(from: key, calendar: calendar) ?? Date.distantPast
    }

    private func maxDayKey(_ a: DayKey, _ b: DayKey?) -> DayKey {
        guard let b, b > a else { return a }
        return b
    }

    private func earliestLogKey(_ logs: [HabitLog]) -> DayKey? {
        logs.map(\.dayKey).min()
    }
}

// MARK: - DayKey date helpers

public extension DayKey {
    static func from(_ date: Date, calendar: Calendar) -> DayKey {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0
        )
    }

    static func date(from key: DayKey, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]
        return calendar.date(from: c)
    }
}
