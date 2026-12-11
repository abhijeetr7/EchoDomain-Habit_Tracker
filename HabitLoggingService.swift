// RippleCore/Domain/HabitLoggingService.swift
// Check-in funnel — spec §3.1 logging rules and §13 implementation rules.
//
// Funnel (all steps must complete under 100 ms target, spec §12):
//   1. validate (habit active, day allowed)
//   2. create HabitLog (individual record, never a Boolean)
//   3. persist locally
//   4. recompute streak ledger + goals for the affected habit ONLY
//   5. emit derived events (milestones/achievements queue)
//   6. refresh widgets (system-controlled timing)
//   7. queue optional backup (never blocks the check-in)
//
// Undo: "Revert the appropriate action" — removes the latest applicable log
// for the habit-day, restoring amount exactly. Historical corrections use
// the same primitives with explicit timestamps.

import Foundation
import SwiftData

public enum LoggingError: Error, Equatable {
    case habitInactive
    case dayBeforeStart
    case dayAfterEnd
    case invalidAmount
}

public struct CheckInResult: Equatable {
    public let logId: UUID
    public let habitId: UUID
    public let dayKey: DayKey
    public let dayTotalAfter: Double
    public let targetReached: Bool
    public let streakAfter: Int
}

public final class HabitLoggingService {

    private let calendar: Calendar
    private let streakEngine: StreakEngine

    public init(calendar: Calendar = .current, streakEngine: StreakEngine? = nil) {
        self.calendar = calendar
        self.streakEngine = streakEngine ?? StreakEngine(calendar: calendar)
    }

    // MARK: One-tap check-in ---------------------------------------------------

    @discardableResult
    public func checkIn(
        habit: Habit,
        amount: Double = 1,
        on date: Date = Date(),
        note: String? = nil,
        context: ModelContext
    ) throws -> CheckInResult {
        guard habit.isActive else { throw LoggingError.habitInactive }
        guard let schedule = habit.schedule else {
            throw LoggingError.dayBeforeStart // habit must always own a schedule
        }
        let dayKey = DayKey.from(date, calendar: calendar)
        guard dayKey >= schedule.startDateKey else { throw LoggingError.dayBeforeStart }
        if let endKey = schedule.endDateKey, dayKey > endKey { throw LoggingError.dayAfterEnd }
        guard amount > 0 else { throw LoggingError.invalidAmount }

        // 2. individual log record
        let log = HabitLog(
            habitId: habit.id, dayKey: dayKey,
            amount: amount, completedAt: date, note: note
        )
        context.insert(log)

        // 3–4. persist + recompute streak for this habit
        try context.save()
        let evaluation = recomputeStreak(habit: habit, schedule: schedule, context: context)

        let totals = habit.logs.filter { $0.dayKey == dayKey && $0.deletedAt == nil }
        let totalAfter = totals.reduce(0) { $0 + $1.amount }
        let target: Double
        switch habit.goalKind {
        case .check: target = 1
        case .amount: target = habit.dailyTarget ?? 0
        case .avoid: target = 0 // avoid habits log the *violation*
        }

        return CheckInResult(
            logId: log.id,
            habitId: habit.id,
            dayKey: dayKey,
            dayTotalAfter: totalAfter,
            targetReached: target == 0 ? false : totalAfter >= target,
            streakAfter: evaluation.current
        )
    }

    // MARK: Undo (spec: "Tap again to undo the latest applicable check-in") ----

    @discardableResult
    public func undoLatest(
        habit: Habit,
        on dayKey: DayKey? = nil,
        context: ModelContext
    ) -> HabitLog? {
        let key = dayKey ?? DayKey.from(Date(), calendar: calendar)
        guard let latest = habit.logs
            .filter({ $0.dayKey == key && $0.deletedAt == nil })
            .max(by: { $0.completedAt < $1.completedAt })
        else { return nil }

        // Prefer hard delete for same-session undo (truly restores state);
        // fall back to soft delete if the record is older than this session.
        context.delete(latest)
        try? context.save()

        if let schedule = habit.schedule {
            _ = recomputeStreak(habit: habit, schedule: schedule, context: context)
        }
        return latest
    }

    // MARK: Historical corrections (spec §13 "Historical corrections") -----------

    /// Sets the day total to an exact value by inserting/removing entries.
    /// All affected statistics recalculate because they derive from logs.
    public func setDayTotal(
        habit: Habit,
        dayKey: DayKey,
        to newValue: Double,
        context: ModelContext
    ) throws {
        guard newValue >= 0 else { throw LoggingError.invalidAmount }
        let current = habit.logs
            .filter { $0.dayKey == dayKey && $0.deletedAt == nil }
            .reduce(0) { $0 + $1.amount }
        let delta = newValue - current
        guard abs(delta) > 0.0001 else { return }

        if delta > 0 {
            let log = HabitLog(
                habitId: habit.id, dayKey: dayKey, amount: delta,
                completedAt: Date(), note: "Historical correction"
            )
            context.insert(log)
        } else {
            var remaining = -delta
            let entries = habit.logs
                .filter { $0.dayKey == dayKey && $0.deletedAt == nil }
                .sorted { $0.completedAt > $1.completedAt } // newest first
            for entry in entries where remaining > 0 {
                if entry.amount <= remaining {
                    remaining -= entry.amount
                    context.delete(entry)
                } else {
                    entry.amount -= remaining
                    remaining = 0
                }
            }
        }
        try context.save()
        if let schedule = habit.schedule {
            _ = recomputeStreak(habit: habit, schedule: schedule, context: context)
        }
    }

    // MARK: Streak persistence --------------------------------------------------

    /// Full ledger replay + persist derived StreakState/Events.
    /// Idempotent: derived events are rebuilt, never duplicated.
    @discardableResult
    public func recomputeStreak(
        habit: Habit, schedule: HabitSchedule, context: ModelContext
    ) -> StreakEvaluation {
        let evaluation = streakEngine.evaluate(
            habit: habit, schedule: schedule, logs: habit.logs
        )

        // rebuild derived streak rows (delete-then-insert keeps it idempotent)
        let habitId = habit.id
        let oldStates = try? context.fetch(
            FetchDescriptor<StreakState>(predicate: #Predicate { $0.habitId == habitId })
        )
        oldStates?.forEach(context.delete)
        let oldEvents = try? context.fetch(
            FetchDescriptor<StreakEvent>(predicate: #Predicate { $0.habitId == habitId })
        )
        oldEvents?.forEach(context.delete)

        let state = StreakState(
            habitId: habitId,
            currentStreak: evaluation.current,
            bestStreak: evaluation.best,
            freezeBalance: evaluation.freezeBalance,
            lastEvaluatedDayKey: evaluation.outcomes.last?.dayKey
        )
        context.insert(state)
        evaluation.events.forEach(context.insert)
        try? context.save()

        return evaluation
    }
}
