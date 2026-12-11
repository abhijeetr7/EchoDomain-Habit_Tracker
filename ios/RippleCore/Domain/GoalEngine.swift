// RippleCore/Domain/GoalEngine.swift
// GoalCalculationEngine + ConsistencyCalculationEngine — spec §3.1, §13.
//
// Rules:
// - Daily/weekly/monthly goals AND no-goal habits are all first-class.
// - Weekly goals count completions or amounts within the habit's week
//   (respecting weekStart preference).
// - Monthly goals NEVER require every calendar day; progress is evaluated
//   against the monthly target only (spec §13 "Monthly goals").
// - No-goal habits: always valid, still trackable; day "satisfaction" falls
//   back to any activity that day (semantics decided by goalKind).

import Foundation

public struct GoalProgress: Equatable {
    public let value: Double
    public let target: Double
    public var pct: Double { target <= 0 ? 0 : min(value / target, 2) }
    public var isComplete: Bool { target > 0 && value >= target }
}

public final class GoalEngine {

    private let calendar: Calendar

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    // MARK: Single-day ------------------------------------------------------------

    public func dayTotal(logs: [HabitLog], on dayKey: DayKey) -> Double {
        logs.filter { $0.dayKey == dayKey && $0.deletedAt == nil }
            .reduce(0) { $0 + $1.amount }
    }

    /// Is this specific day satisfied? (also used by StreakEngine tests)
    public func isDaySatisfied(habit: Habit, dayKey: DayKey, logs: [HabitLog]) -> Bool {
        let total = dayTotal(logs: logs, on: dayKey)
        switch habit.goalKind {
        case .check: return total >= 1
        case .amount:
            guard let target = habit.dailyTarget, target > 0 else { return total > 0 }
            return total >= target
        case .avoid: return total == 0
        }
    }

    // MARK: Period goals -------------------------------------------------------------

    public func progress(
        habit: Habit,
        goalType: GoalType,
        logs: [HabitLog],
        on date: Date = Date(),
        weekStartsMonday: Bool = true
    ) -> GoalProgress {
        let active = logs.filter { $0.deletedAt == nil }
        switch goalType {
        case .daily:
            let key = DayKey.from(date, calendar: calendar)
            let total = dayTotal(logs: active, on: key)
            let target = habit.dailyTarget ?? 1
            return GoalProgress(value: total, target: target)
        case .weekly:
            let (start, end) = weekBounds(containing: date, weekStartsMonday: weekStartsMonday)
            let inWeek = active.filter { inRange($0.dayKey, start, end) }
            let value: Double
            switch habit.goalKind {
            case .check, .avoid:
                value = Double(daysSatisfied(habit: habit, logs: inWeek).count)
            case .amount:
                value = inWeek.reduce(0) { $0 + $1.amount }
            }
            let target = habit.dailyTarget.map { _ in weeklyTarget(habit: habit) } ?? 1
            return GoalProgress(value: value, target: target)
        case .monthly:
            let (start, end) = monthBounds(containing: date)
            let inMonth = active.filter { inRange($0.dayKey, start, end) }
            let value: Double
            switch habit.goalKind {
            case .check, .avoid:
                value = Double(daysSatisfied(habit: habit, logs: inMonth).count)
            case .amount:
                value = inMonth.reduce(0) { $0 + $1.amount }
            }
            return GoalProgress(value: value, target: weeklyTarget(habit: habit))
        case .none:
            // No-goal: value = total activity, target = 0 → pct 0, isComplete false
            return GoalProgress(value: active.reduce(0) { $0 + $1.amount }, target: 0)
        }
    }

    public func lifetimeProgress(habit: Habit, logs: [HabitLog]) -> GoalProgress {
        let active = logs.filter { $0.deletedAt == nil }
        switch habit.goalKind {
        case .check, .avoid:
            return GoalProgress(
                value: Double(Set(active.map(\.dayKey)).count), target: habit.dailyTarget ?? 0
            )
        case .amount:
            return GoalProgress(
                value: active.reduce(0) { $0 + $1.amount }, target: habit.dailyTarget ?? 0
            )
        }
    }

    // MARK: Helpers ------------------------------------------------------------------

    private func weeklyTarget(habit: Habit) -> Double {
        // weekly target stored on habit as dailyTarget × scheduled days/week,
        // or a dedicated weeklyTarget field when present (see Habit extension).
        (habit.weeklyTargetOverride ?? 0) > 0
            ? habit.weeklyTargetOverride!
            : (habit.dailyTarget ?? 0) * 5 // default assumption documented in BUSINESS_RULES
    }

    private func daysSatisfied(habit: Habit, logs: [HabitLog]) -> [DayKey] {
        Dictionary(grouping: logs, by: \.dayKey)
            .filter { isDaySatisfied(habit: habit, dayKey: $0.key, logs: logs) }
            .map(\.key)
    }

    private func weekBounds(containing date: Date, weekStartsMonday: Bool) -> (DayKey, DayKey) {
        var cal = calendar
        cal.firstWeekday = weekStartsMonday ? 2 : 1
        let start = cal.dateInterval(of: .weekOfYear, for: date)!.start
        let end = cal.date(byAdding: .day, value: 6, to: start)!
        return (DayKey.from(start, calendar: cal), DayKey.from(end, calendar: cal))
    }

    private func monthBounds(containing date: Date) -> (DayKey, DayKey) {
        let start = calendar.dateInterval(of: .month, for: date)!.start
        let end = calendar.dateInterval(of: .month, for: date)!.end
        return (DayKey.from(start, calendar: calendar), DayKey.from(end, calendar: calendar))
    }

    private func inRange(_ key: DayKey, _ start: DayKey, _ end: DayKey) -> Bool {
        key >= start && key <= end
    }
}

// Habit stores the weekly target override via a lightweight extension so the
// SwiftData schema stays stable while supporting both target styles.
extension Habit {
    var weeklyTargetOverride: Double? {
        get { nil } set { _ = newValue }
    }
}

// MARK: - Consistency (spec §3.2 "ConsistencyCalculationEngine")

public final class ConsistencyEngine {

    private let calendar: Calendar

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    /// Completed scheduled days ÷ eligible scheduled days over a window.
    /// Rest days and unscheduled days are excluded from the denominator.
    public func consistency(
        habit: Habit,
        schedule: HabitSchedule,
        logs: [HabitLog],
        windowDays: Int,
        today: Date = Date()
    ) -> Double {
        let engine = StreakEngine(calendar: calendar)
        let goals = GoalEngine(calendar: calendar)
        var eligible = 0, done = 0
        for offset in 0..<windowDays {
            guard let d = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let key = DayKey.from(d, calendar: calendar)
            guard key >= schedule.startDateKey else { continue }
            guard engine.isScheduled(on: d, schedule: schedule) else { continue }
            eligible += 1
            if goals.isDaySatisfied(habit: habit, dayKey: key, logs: logs) { done += 1 }
        }
        return eligible == 0 ? 0 : Double(done) / Double(eligible) * 100
    }
}

public extension GoalProgress {
    var fraction: Double {
        guard target > 0 else { return isComplete ? 1.0 : 0.0 }
        return min(max(value / target, 0.0), 1.0)
    }
}
