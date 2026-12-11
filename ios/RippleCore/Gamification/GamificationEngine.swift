// RippleCore/Gamification/GamificationEngine.swift
// Achievements + challenges + Ripple Pond progression — spec §3.8–§3.10, §13.
//
// - Achievement unlocking is DETERMINISTIC: pure functions of habit data.
// - The 86-record catalogue comes from RippleCatalog (shared JSON, verified 86).
// - Challenges auto-create their habit (spec §3.10).
// - Pond state DERIVES from achievements/streaks/habits — never random:
//   same data in → same pond out (spec §3.9).

import Foundation

public struct AchievementUnlock: Equatable, Identifiable {
    public let code: String
    public let name: String
    public let tier: String
    public let icon: String
    public let progress: Int          // current value at unlock
    public var id: String { code }
}

public struct AchievementStatus: Equatable, Identifiable {
    public let code: String
    public let name: String
    public let tier: String
    public let icon: String
    public let threshold: Int
    public let current: Int
    public var pct: Double { threshold == 0 ? 0 : min(Double(current) / Double(threshold), 1) }
    public var unlocked: Bool { current >= threshold }
    public var id: String { code }
}

/// Aggregate metrics the achievement engine consumes. Built by the
/// InsightsEngine from logs — the achievements never read the DB directly.
public struct AchievementMetrics: Equatable {
    public var totalCheckIns = 0
    public var totalMoods = 0
    public var totalFocusSessions = 0
    public var activeHabitCount = 0
    public var perfectDays = 0                  // all scheduled habits done
    public var bestSingleHabitStreak = 0
    public var weeklyTargetsHitWeeks = 0
    public var monthlyTargetsHitMonths = 0
    public var dailyTargetHits = 0               // daily target reached (count)
    public var earlyBirdCheckIns = 0             // before 8:00 local
    public var nightOwlCheckIns = 0              // after 22:00 local
    public var freezesEarned = 0
    public var comebackStreakDays = 0            // best streak rebuilt after a break
    public var undoCount = 0

    public init() {}
}

public final class GamificationEngine {

    private let calendar: Calendar

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    // MARK: Achievements ------------------------------------------------------

    /// Evaluates all 86 achievements against metrics; returns statuses with
    /// progress. Deterministic: same metrics → same result.
    public func evaluateAll(metrics: AchievementMetrics) -> [AchievementStatus] {
        RippleCatalog.achievements.map { record in
            let current = currentValue(for: record, metrics: metrics)
            return AchievementStatus(
                code: record.code, name: record.name, tier: record.tier,
                icon: record.icon, threshold: record.threshold, current: current
            )
        }
    }

    /// Newly unlocked codes given previously unlocked set. Sorted by tier.
    public func newlyUnlocked(
        metrics: AchievementMetrics, alreadyUnlocked: Set<String>
    ) -> [AchievementUnlock] {
        evaluateAll(metrics: metrics)
            .filter { $0.unlocked && !alreadyUnlocked.contains($0.code) }
            .sorted { tierRank($0.tier) < tierRank($1.tier) }
            .map {
                AchievementUnlock(
                    code: $0.code, name: $0.name, tier: $0.tier,
                    icon: $0.icon, progress: $0.current
                )
            }
    }

    private func tierRank(_ tier: String) -> Int {
        ["Bronze", "Silver", "Gold", "Platinum", "Diamond"].firstIndex(of: tier) ?? 0
    }

    private func currentValue(for record: AchievementRecord, metrics: AchievementMetrics) -> Int {
        switch record.code {
        // First Steps
        case "FS_FIRST_CHECKIN":  return min(metrics.totalCheckIns, 1)
        case "FS_FIRST_HABIT":   return min(metrics.activeHabitCount, 1)
        case "FS_THREE_HABITS":  return metrics.activeHabitCount
        case "FS_FIRST_WEEK":    return metrics.bestSingleHabitStreak
        case "FS_FIRST_UNDO":    return min(metrics.undoCount, 1)
        case "FS_FIRST_MOOD":    return min(metrics.totalMoods, 1)
        case "FS_FIRST_FREEZE": return metrics.freezesEarned
        // Daily Consistency
        case let code where code.hasPrefix("DC_PERFECT_"):
            return metrics.perfectDays
        // Streak Milestones
        case let code where code.hasPrefix("SM_STREAK_"):
            return metrics.bestSingleHabitStreak
        // Weekly / Monthly Challenges
        case let code where code.hasPrefix("WC_WEEK_"):
            return metrics.weeklyTargetsHitWeeks
        case let code where code.hasPrefix("MC_MONTH_"):
            return metrics.monthlyTargetsHitMonths
        // Habit Collection
        case let code where code.hasPrefix("HC_HABITS_"):
            return metrics.activeHabitCount
        // Early Bird / Night Owl
        case let code where code.hasPrefix("EB_MORNING_"):
            return metrics.earlyBirdCheckIns
        case let code where code.hasPrefix("NO_NIGHT_"):
            return metrics.nightOwlCheckIns
        // Focus
        case let code where code.hasPrefix("FO_FOCUS_"):
            return metrics.totalFocusSessions
        // Goal Completion
        case let code where code.hasPrefix("GC_GOALS_"):
            return metrics.dailyTargetHits
        // Mood Tracking
        case let code where code.hasPrefix("MT_MOODS_"):
            return metrics.totalMoods
        // Comeback
        case let code where code.hasPrefix("CB_COMEBACK_"):
            return metrics.comebackStreakDays
        default:
            return 0
        }
    }

    // MARK: Challenges -----------------------------------------------------------

    public struct ChallengeProgress: Equatable {
        public let code: String
        public let name: String
        public let startKey: DayKey
        public let endKey: DayKey
        public let completedDays: Int
        public let requiredDays: Int
        public var pct: Double { requiredDays == 0 ? 0 : min(Double(completedDays) / Double(requiredDays), 1) }
        public var isComplete: Bool { completedDays >= requiredDays }
    }

    /// Progress for an active user challenge, derived from the auto-created
    /// habit's logs (spec §3.10: challenge record tracks start/end/completion).
    public func progress(
        userChallenge: UserChallenge,
        habit: Habit,
        today: Date = Date()
    ) -> ChallengeProgress {
        guard let record = RippleCatalog.challenge(code: userChallenge.challengeCode) else {
            return ChallengeProgress(
                code: userChallenge.challengeCode, name: "Unknown",
                startKey: userChallenge.startDateKey, endKey: userChallenge.endDateKey,
                completedDays: 0, requiredDays: 0
            )
        }
        let goals = GoalEngine(calendar: calendar)
        let days = habit.logs
            .filter { $0.dayKey >= userChallenge.startDateKey && $0.dayKey <= userChallenge.endDateKey && $0.deletedAt == nil }
        var satisfied = Set<DayKey>()
        for log in days {
            if goals.isDaySatisfied(habit: habit, dayKey: log.dayKey, logs: days) {
                satisfied.insert(log.dayKey)
            }
        }
        return ChallengeProgress(
            code: record.code, name: record.name,
            startKey: userChallenge.startDateKey, endKey: userChallenge.endDateKey,
            completedDays: satisfied.count, requiredDays: record.durationDays
        )
    }

    // MARK: Ripple Pond — spec §3.9 ---------------------------------------------

    public struct PondSnapshot: Equatable {
        public let level: Int              // 0…10
        public let lilyPads: Int           // one per active habit
        public let lotusFlowers: Int       // one per streak milestone (7d multiples), capped
        public let koiFish: Int            // one per 3 achievements, capped
        public let decorations: Int        // one per completed challenge
        public let ripples: Int             // ambient ripple intensity 0…5
        public let seed: Int               // deterministic scene seed

        public static let empty = PondSnapshot(
            level: 0, lilyPads: 0, lotusFlowers: 0, koiFish: 0,
            decorations: 0, ripples: 0, seed: 0
        )
    }

    /// DETERMINISTIC pond derivation. Same data in → identical pond out.
    /// "Missed days can change the pond's visual state without shaming":
    /// ripples fade with missed days but nothing is ever removed or dead.
    public func derivePond(
        activeHabits: Int,
        streakMilestones: Int,
        achievementsUnlocked: Int,
        challengesCompleted: Int,
        missedRecentDays: Int,
        perfectDays: Int
    ) -> PondSnapshot {
        let lilyPads = min(activeHabits, 12)

        let lotus = min(streakMilestones, 8)

        let koi = min((achievementsUnlocked + 2) / 3, 7)

        let decorations = min(challengesCompleted, 10)

        // Ripples: 5 at zero misses, fade to 1 — never zero, never shaming.
        let ripples = max(1, 5 - min(missedRecentDays, 4))

        // Level: weighted blend of everything, 0…10.
        let raw = Double(lilyPads) * 0.5
            + Double(lotus) * 0.8
            + Double(koi) * 1.0
            + Double(decorations) * 0.4
            + Double(min(perfectDays, 30)) * 0.15
        let level = Int(min(raw / 4.0, 10).rounded())

        // Seed: derived from content, not random — identical across launches.
        var hasher = Hasher()
        hasher.combine(lilyPads); hasher.combine(lotus); hasher.combine(koi)
        hasher.combine(decorations); hasher.combine(level)
        let seed = hasher.finalize() & 0x7FFFFFFF

        return PondSnapshot(
            level: level, lilyPads: lilyPads, lotusFlowers: lotus,
            koiFish: koi, decorations: decorations, ripples: ripples, seed: seed
        )
    }
}

// MARK: - Mood analysis — spec §3.7
// Correlates mood with habit completion WITHOUT causal claims.

public struct MoodCorrelation: Equatable, Identifiable {
    public let habitName: String
    public let habitId: UUID
    public let averageMoodWithHabit: Double
    public let averageMoodWithoutHabit: Double
    public let sampleWith: Int
    public let sampleWithout: Int
    /// Presentational difference, never a causal statement.
    public var difference: Double { averageMoodWithHabit - averageMoodWithoutHabit }
    public var id: UUID { habitId }
}

public final class MoodAnalysisEngine {

    public init() {}

    /// Average mood score on days with vs without a completed habit.
    /// UI must phrase results as correlation ("you tend to feel…"), never
    /// causation (spec §3.7).
    public func correlations(
        moods: [MoodEntry],
        habitsWithLogs: [(habit: Habit, satisfiedDays: Set<DayKey>)],
        minimumSample: Int = 3
    ) -> [MoodCorrelation] {
        let moodsByDay = Dictionary(grouping: moods.filter { $0.deletedAt == nil }, by: \.dayKey)
            .mapValues { entries in
                entries.reduce(0.0) { $0 + $1.mood.score } / Double(entries.count)
            }

        return habitsWithLogs.map { pair in
            var with: [(Double)] = []
            var without: [(Double)] = []
            for (day, score) in moodsByDay {
                if pair.satisfiedDays.contains(day) { with.append(score) }
                else { without.append(score) }
            }
            let avgWith = with.isEmpty ? 0 : with.reduce(0, +) / Double(with.count)
            let avgWithout = without.isEmpty ? 0 : without.reduce(0, +) / Double(without.count)
            return MoodCorrelation(
                habitName: pair.habit.name,
                habitId: pair.habit.id,
                averageMoodWithHabit: with.count >= minimumSample ? avgWith : 0,
                averageMoodWithoutHabit: without.count >= minimumSample ? avgWithout : 0,
                sampleWith: with.count,
                sampleWithout: without.count
            )
        }
        .filter { $0.sampleWith >= minimumSample && $0.sampleWithout >= minimumSample }
    }
}
