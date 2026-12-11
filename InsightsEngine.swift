// RippleCore/Analytics/InsightsEngine.swift
// 7-day / 30-day / yearly / lifetime analytics + Wrapped generation.
// Pure derived data — analytics cards are NEVER the source of truth (spec §4.4).

import Foundation

public struct HabitInsight: Equatable, Identifiable {
    public let habitId: UUID
    public let name: String
    public let icon: String
    public let colorKey: String
    public let window: Int               // 7, 30, 365, or Int.max for lifetime
    public let completions: Int          // satisfied day count in window
    public let scheduledDays: Int
    public let totalAmount: Double
    public let currentStreak: Int
    public let bestStreak: Int
    public let consistencyPct: Double
    public let weekdayAverages: [Double] // Sun…Sat averages
    public var id: UUID { habitId }

    public var completionRate: Double {
        scheduledDays == 0 ? 0 : Double(completions) / Double(scheduledDays) * 100
    }
}

public struct InsightsSummary: Equatable {
    public var window: Int
    public var totalCheckIns = 0
    public var perfectDays = 0
    public var scheduledDayCount = 0
    public var activeStreaks = 0
    public var habitInsights: [HabitInsight] = []
}

public final class InsightsEngine {

    private let calendar: Calendar
    private let streakEngine: StreakEngine
    private let goalEngine: GoalEngine

    public init(
        calendar: Calendar = .current,
        streakEngine: StreakEngine? = nil,
        goalEngine: GoalEngine? = nil
    ) {
        self.calendar = calendar
        self.streakEngine = streakEngine ?? StreakEngine(calendar: calendar)
        self.goalEngine = goalEngine ?? GoalEngine(calendar: calendar)
    }

    // MARK: Window summaries -------------------------------------------------

    public func summary(
        habits: [Habit],
        schedulesById: [UUID: HabitSchedule],
        windowDays: Int,               // 7, 30, 365; <=0 → lifetime
        today: Date = Date()
    ) -> InsightsSummary {
        var out = InsightsSummary(window: windowDays)
        let todayKey = DayKey.from(today, calendar: calendar)

        for habit in habits where habit.isActive {
            guard let schedule = schedulesById[habit.id] else { continue }
            let logs = habit.logs.filter { $0.deletedAt == nil }

            // window bounds
            let startKey: DayKey
            if windowDays > 0 {
                let startDate = calendar.date(
                    byAdding: .day, value: -(windowDays - 1), to: today
                )!
                startKey = DayKey.from(startDate, calendar: calendar)
            } else {
                startKey = schedule.startDateKey
            }
            let windowLogs = logs.filter { $0.dayKey >= startKey && $0.dayKey <= todayKey }

            // satisfied days within window
            var satisfied = Set<DayKey>()
            var scheduled = 0
            var cursor = max(startKey, schedule.startDateKey)
            while cursor <= todayKey {
                if let date = DayKey.date(from: cursor, calendar: calendar),
                   streakEngine.isScheduled(on: date, schedule: schedule) {
                    scheduled += 1
                    if goalEngine.isDaySatisfied(habit: habit, dayKey: cursor, logs: windowLogs) {
                        satisfied.insert(cursor)
                    }
                }
                guard let next = nextDay(after: cursor) else { break }
                cursor = next
            }

            let evaluation = streakEngine.evaluate(habit: habit, schedule: schedule, logs: logs, today: today)

            // weekday averages over the window
            var weekdaySums = [Double](repeating: 0, count: 7)
            var weekdayCounts = [Int](repeating: 0, count: 7)
            for log in windowLogs {
                if let date = DayKey.date(from: log.dayKey, calendar: calendar) {
                    let wd = calendar.component(.weekday, from: date) - 1
                    weekdaySums[wd] += log.amount
                }
            }
            if windowDays > 0 {
                for offset in 0..<windowDays {
                    if let d = calendar.date(byAdding: .day, value: -offset, to: today) {
                        let wd = calendar.component(.weekday, from: d) - 1
                        weekdayCounts[wd] += 1
                    }
                }
            }
            let weekdayAverages = zip(weekdaySums, weekdayCounts).map { sum, count in
                count == 0 ? 0 : sum / Double(count)
            }

            let insight = HabitInsight(
                habitId: habit.id, name: habit.name, icon: habit.icon,
                colorKey: habit.colorKey, window: windowDays,
                completions: satisfied.count,
                scheduledDays: scheduled,
                totalAmount: windowLogs.reduce(0) { $0 + $1.amount },
                currentStreak: evaluation.current,
                bestStreak: evaluation.best,
                consistencyPct: scheduled == 0 ? 0 : Double(satisfied.count) / Double(scheduled) * 100,
                weekdayAverages: weekdayAverages
            )
            out.habitInsights.append(insight)
            out.totalCheckIns += windowLogs.count
            if evaluation.current > 0 { out.activeStreaks += 1 }
        }

        out.scheduledDayCount = out.habitInsights.reduce(0) { $0 + $1.scheduledDays }
        return out
    }

    /// Perfect day = every scheduled habit satisfied that day.
    public func perfectDayCount(
        habits: [Habit],
        schedulesById: [UUID: HabitSchedule],
        windowDays: Int,
        today: Date = Date()
    ) -> Int {
        let todayKey = DayKey.from(today, calendar: calendar)
        var perfect = 0

        let windows = habits.filter { $0.isActive }.compactMap { habit -> (Set<DayKey>, Int)? in
            guard let schedule = schedulesById[habit.id] else { return nil }
            let logs = habit.logs.filter { $0.deletedAt == nil }
            guard windowDays > 0 else { return nil }
            let startDate = calendar.date(byAdding: .day, value: -(windowDays - 1), to: today)!
            let startKey = DayKey.from(startDate, calendar: calendar)
            var satisfied = Set<DayKey>()
            var cursor = max(startKey, schedule.startDateKey)
            while cursor <= todayKey {
                if let date = DayKey.date(from: cursor, calendar: calendar),
                   streakEngine.isScheduled(on: date, schedule: schedule),
                   goalEngine.isDaySatisfied(habit: habit, dayKey: cursor, logs: logs) {
                    satisfied.insert(cursor)
                }
                cursor = nextDay(after: cursor) ?? ""
                if cursor.isEmpty { break }
            }
            return (satisfied, 0)
        }

        guard !windows.isEmpty else { return 0 }
        let size = windows.count
        var counts: [DayKey: Int] = [:]
        for (satisfied, _) in windows {
            for day in satisfied { counts[day, default: 0] += 1 }
        }
        for (_, count) in counts where count == size { perfect += 1 }
        return perfect
    }

    private func nextDay(after key: DayKey) -> DayKey? {
        guard let date = DayKey.date(from: key, calendar: calendar),
              let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
        return DayKey.from(next, calendar: calendar)
    }
}

// MARK: - Wrapped — spec §3.12 (annual report data; rendering lives in Features)

public struct WrappedReport: Codable, Equatable {
    public struct HabitHighlight: Codable, Equatable {
        public let name: String
        public let icon: String
        public let colorKey: String
        public let completions: Int
        public let bestStreak: Int
    }

    public let year: Int
    public let totalCompletions: Int
    public let totalCheckIns: Int
    public let bestStreak: Int
    public let mostConsistentHabit: String?
    public let perfectDays: Int
    public let focusSessions: Int
    public let focusMinutes: Int
    public let achievementsUnlocked: Int
    public let challengesCompleted: Int
    public let moodOverview: [String: Int]        // emoji → count
    public let topHabits: [HabitHighlight]
    public let generatedAt: Date
}

public final class WrappedGenerationEngine {

    private let calendar: Calendar
    private let insights: InsightsEngine

    public init(calendar: Calendar = .current, insights: InsightsEngine? = nil) {
        self.calendar = calendar
        self.insights = insights ?? InsightsEngine(calendar: calendar)
    }

    public func generate(
        year: Int,
        habits: [Habit],
        schedulesById: [UUID: HabitSchedule],
        focusSessions: [FocusSession],
        moods: [MoodEntry],
        unlockedAchievements: [UserAchievement],
        completedChallenges: [UserChallenge],
        today: Date = Date()
    ) -> WrappedReport {
        // Year window in local calendar days.
        let yearStart = calendar.dateInterval(of: .year, for: today)!.start
        // Compute a date that lies inside the requested year.
        var inYear = today
        if calendar.component(.year, from: today) != year {
            var comps = DateComponents()
            comps.year = year; comps.month = 6; comps.day = 15
            inYear = calendar.date(from: comps) ?? today
            _ = yearStart
        }

        let summary = insights.summary(
            habits: habits, schedulesById: schedulesById,
            windowDays: 365, today: inYear
        )

        let highlights = summary.habitInsights
            .sorted { $0.completions > $1.completions }
            .prefix(5)
            .map {
                WrappedReport.HabitHighlight(
                    name: $0.name, icon: $0.icon, colorKey: $0.colorKey,
                    completions: $0.completions, bestStreak: $0.bestStreak
                )
            }

        let moodCounts = Dictionary(grouping: moods.filter { $0.deletedAt == nil }, by: \.moodRaw)
            .mapValues(\.count)

        let focusInYear = focusSessions.filter { $0.completed }

        return WrappedReport(
            year: year,
            totalCompletions: summary.habitInsights.reduce(0) { $0 + $1.completions },
            totalCheckIns: summary.totalCheckIns,
            bestStreak: summary.habitInsights.map(\.bestStreak).max() ?? 0,
            mostConsistentHabit: summary.habitInsights
                .max(by: { $0.consistencyPct < $1.consistencyPct })?.name,
            perfectDays: insights.perfectDayCount(
                habits: habits, schedulesById: schedulesById, windowDays: 365, today: inYear
            ),
            focusSessions: focusInYear.count,
            focusMinutes: Int(focusInYear.reduce(0) { $0 + $1.plannedMinutes }),
            achievementsUnlocked: unlockedAchievements.count,
            challengesCompleted: completedChallenges.count { $0.status == .completed },
            moodOverview: moodCounts,
            topHabits: Array(highlights),
            generatedAt: today
        )
    }
}
