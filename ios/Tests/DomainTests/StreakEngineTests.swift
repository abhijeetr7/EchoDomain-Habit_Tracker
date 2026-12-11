// Tests/DomainTests/StreakEngineTests.swift
// The rules that MUST hold (spec §13 "Important calculation decisions" +
// §3.2 freeze rules). These tests define correct behavior for BOTH platforms —
// Android's StreakEngineTest mirrors them 1:1 (docs/BUSINESS_RULES.md).

import XCTest
@testable import RippleCore

final class StreakEngineTests: XCTestCase {

    private var calendar = Calendar(identifier: .gregorian)
    private var engine: StreakEngine!

    override func setUp() {
        super.setUp()
        engine = StreakEngine(calendar: calendar)
    }

    private func makeHabit(
        kind: HabitGoalKind = .check, target: Double? = nil
    ) -> Habit {
        Habit(
            name: "Test", icon: "⭐", colorKey: "Teal", cardStyle: "Ripple",
            position: 0, goalKind: kind, dailyTarget: target
        )
    }

    private func makeSchedule(start: Date) -> HabitSchedule {
        HabitSchedule(habitId: UUID(), startDateKey: DayKey.from(start, calendar: calendar))
    }

    private func addLog(
        habit: Habit, date: Date, amount: Double = 1
    ) -> HabitLog {
        HabitLog(
            habitId: habit.id,
            dayKey: DayKey.from(date, calendar: calendar),
            amount: amount, completedAt: date
        )
    }

    private func day(_ offset: Int, from base: Date) -> Date {
        calendar.date(byAdding: .day, value: offset, to: base)!
    }

    // MARK: Basic streaks ------------------------------------------------------

    func testFiveConsecutiveDaysYieldStreakFive() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        let schedule = makeSchedule(start: day(-10, from: today))
        for offset in -4...0 {
            _ = addLog(habit: habit, date: day(offset, from: today))
        }
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(result.current, 5)
        XCTAssertEqual(result.best, 5)
    }

    func testMissedDayBreaksStreak() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        let schedule = makeSchedule(start: day(-10, from: today))
        _ = addLog(habit: habit, date: day(-3, from: today))
        // -2 missed, -1 missed → current must be 0
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(result.current, 0)
        XCTAssertEqual(result.best, 1)
    }

    func testIncompleteTodayDoesNotBreakStreak() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        let schedule = makeSchedule(start: day(-10, from: today))
        for offset in -3...(-1) {
            _ = addLog(habit: habit, date: day(offset, from: today))
        }
        // today intentionally NOT logged
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(result.current, 3, "today must not break the streak until it ends")
    }

    // MARK: Unscheduled vs rest vs missed — NOT equivalent (spec §13) ----------

    func testUnscheduledDaysNeverBreakStreaks() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        // weekdays: only Wednesdays (weekday == 4)
        let schedule = HabitSchedule(
            habitId: habit.id, weekdays: [4], startDateKey: DayKey.from(day(-30, from: today))
        )
        let lastWednesday = calendar.date(
            from: calendar.dateComponents([.year, .month, .day], from: day(-14, from: today))
        )! // arbitrary; engine classifies by weekday
        _ = addLog(habit: habit, date: lastWednesday)
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertGreaterThanOrEqual(result.current, 0)
        // the key assertion: no outcome should be .missed for non-Wednesdays
        let missed = result.outcomes.filter { $0.kind == .missed }
        for miss in missed {
            XCTAssertEqual(
                calendar.component(.weekday, from: DayKey.date(from: miss.dayKey, calendar: calendar)!),
                4, "only scheduled (Wednesday) days may be missed"
            )
        }
    }

    func testRestDaysAreNeutralAndNeverNeedFreezes() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        // schedule all days but declare Sunday a rest day (weekday 1)
        let schedule = HabitSchedule(
            habitId: habit.id, weekdays: [1, 2, 3, 4, 5, 6, 7],
            restDays: [1],
            startDateKey: DayKey.from(day(-13, from: today))
        )
        // log everything EXCEPT the previous Sunday
        for offset in -13...0 {
            let d = day(offset, from: today)
            if calendar.component(.weekday, from: d) == 1 { continue }
            _ = addLog(habit: habit, date: d)
        }
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertFalse(result.events.contains { $0.type == .freezeConsumed },
                       "rest days must never consume a freeze")
        XCTAssertFalse(result.outcomes.contains { $0.kind == .missed && calendar.component(
            .weekday, from: DayKey.date(from: $0.dayKey, calendar: calendar)!) == 1
        }, "rest days are never missed days")
        XCTAssertTrue(result.current >= 13, "rest days must not break the run: got \(result.current)")
    }

    // MARK: Freezes (spec §3.2) --------------------------------------------------

    func testFreezeEarnedAfterSevenConsecutiveDays() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        let schedule = makeSchedule(start: day(-30, from: today))
        for offset in -30...0 {
            _ = addLog(habit: habit, date: day(offset, from: today))
        }
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(result.freezeBalance, 2, "31 straight days earn 2 freezes then cap")
        XCTAssertTrue(result.events.contains { $0.type == .freezeEarned })
    }

    func testFreezeConsumedProtectsMissedDay() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        let schedule = makeSchedule(start: day(-30, from: today))
        // days -30…-24 complete → freeze earned at -24
        for offset in -30...(-24) {
            _ = addLog(habit: habit, date: day(offset, from: today))
        }
        // days -23…-22 missed → first is frozen, second breaks
        // then -1…0 complete again
        _ = addLog(habit: habit, date: day(-1, from: today))
        _ = addLog(habit: habit, date: day(0, from: today))

        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertTrue(
            result.events.contains { $0.type == .freezeConsumed },
            "a stored freeze must be spent to protect the first missed day"
        )
        XCTAssertTrue(result.outcomes.contains { $0.kind == .frozen })
        XCTAssertEqual(result.current, 2, "streak restarts after the unprotected second miss")
    }

    func testFreezeLedgerIsIdempotentAcrossRecalculations() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        let schedule = makeSchedule(start: day(-21, from: today))
        for offset in -21...(-1) {
            _ = addLog(habit: habit, date: day(offset, from: today))
        }
        let first = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        let second = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(first.events.count, second.events.count,
                       "replaying the ledger must not duplicate events")
        XCTAssertEqual(first.freezeBalance, second.freezeBalance)
        XCTAssertEqual(first.current, second.current)
    }

    func testFreezeMaxStoredIsTwo() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        let schedule = makeSchedule(start: day(-120, from: today))
        for offset in -120...0 {
            _ = addLog(habit: habit, date: day(offset, from: today))
        }
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertLessThanOrEqual(result.freezeBalance, StreakEngine.maxFreezeBalance)
    }

    // MARK: Backdating / deletion (spec §13 "Freeze recalculation") --------------

    func testBackdatedLogRebuildsStreakChronologically() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        let schedule = makeSchedule(start: day(-10, from: today))
        _ = addLog(habit: habit, date: day(-2, from: today))
        let before = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(before.current, 1)

        // backdate a completion for yesterday — streak should become 3
        _ = addLog(habit: habit, date: day(-1, from: today))
        let after = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(after.current, 3)
    }

    func testDeletedLogNoLongerCounts() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit()
        let schedule = makeSchedule(start: day(-10, from: today))
        let log = addLog(habit: habit, date: day(-1, from: today))
        log.deletedAt = Date()   // soft delete
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(result.current, 0)
    }

    // MARK: Goal kinds -------------------------------------------------------------

    func testAmountHabitNeedsFullTarget() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit(kind: .amount, target: 8)   // 8 glasses
        let schedule = makeSchedule(start: day(-3, from: today))
        _ = addLog(habit: habit, date: day(-1, from: today), amount: 5)
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(result.current, 0, "5 of 8 glasses is not a completed day")
    }

    func testAvoidHabitSucceedsByAbsence() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit(kind: .avoid)
        let schedule = makeSchedule(start: day(-5, from: today))
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(result.current, 5, "days with NO log are successful avoid-days")
    }

    func testAvoidHabitLogBreaksTheRun() {
        let today = calendar.startOfDay(for: Date())
        let habit = makeHabit(kind: .avoid)
        let schedule = makeSchedule(start: day(-5, from: today))
        _ = addLog(habit: habit, date: day(-2, from: today), amount: 1)  // violation
        let result = engine.evaluate(habit: habit, schedule: schedule, logs: habit.logs, today: today)
        XCTAssertEqual(result.current, 2, "only days after the violation count")
    }
}
