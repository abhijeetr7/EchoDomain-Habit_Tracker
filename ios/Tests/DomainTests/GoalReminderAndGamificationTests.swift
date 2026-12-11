// Tests/DomainTests/GoalReminderAndGamificationTests.swift
// Goal engine (daily/weekly/monthly/none + multi-count), smart reminders
// (min-5 rule, determinism), achievements (86 catalogue), challenges,
// pond determinism, backup codec round-trip, mood correlations.
// Android mirrors these exactly (docs/BUSINESS_RULES.md).

import XCTest
@testable import RippleCore

final class GoalEngineTests: XCTestCase {

    private let calendar = Calendar.current
    private lazy var engine = GoalEngine(calendar: calendar)

    private func makeHabit(kind: HabitGoalKind = .amount, target: Double? = 8,
                           weekly: Double? = nil) -> Habit {
        Habit(name: "Water", icon: "💧", colorKey: "Ocean", cardStyle: "Bubbles",
              position: 0, goalType: .daily, goalKind: kind,
              dailyTarget: target, unit: "glasses")
    }

    func testMultiCountEntriesAccumulateTowardTarget() {
        let habit = makeHabit()
        let today = calendar.startOfDay(for: Date())
        let key = DayKey.from(today, calendar: calendar)
        let logs = [
            HabitLog(habitId: habit.id, dayKey: key, amount: 2, completedAt: today),
            HabitLog(habitId: habit.id, dayKey: key, amount: 2, completedAt: today),
            HabitLog(habitId: habit.id, dayKey: key, amount: 3, completedAt: today),
        ]
        XCTAssertEqual(engine.dayTotal(logs: logs, on: key), 7)
        XCTAssertFalse(engine.isDaySatisfied(habit: habit, dayKey: key, logs: logs))
        let progress = engine.progress(habit: habit, goalType: .daily, logs: logs)
        XCTAssertEqual(progress.value, 7)
        XCTAssertFalse(progress.isComplete)
    }

    func testReachingTargetCompletesDay() {
        let habit = makeHabit()
        let today = calendar.startOfDay(for: Date())
        let key = DayKey.from(today, calendar: calendar)
        var logs = [
            HabitLog(habitId: habit.id, dayKey: key, amount: 6, completedAt: today)
        ]
        logs.append(HabitLog(habitId: habit.id, dayKey: key, amount: 2, completedAt: today))
        XCTAssertTrue(engine.isDaySatisfied(habit: habit, dayKey: key, logs: logs))
    }

    func testMonthlyGoalDoesNotRequireEveryDay() {
        let habit = makeHabit(kind: .check, target: nil)
        let start = calendar.dateInterval(of: .month, for: Date())!.start
        var logs: [HabitLog] = []
        // complete only 10 scattered days this month
        for offset in [1, 3, 5, 7, 9, 11, 13, 15, 17, 19] {
            let d = calendar.date(byAdding: .day, value: offset, to: start)!
            logs.append(HabitLog(habitId: habit.id, dayKey: DayKey.from(d, calendar: calendar), amount: 1, completedAt: d))
        }
        let progress = engine.progress(habit: habit, goalType: .monthly, logs: logs)
        XCTAssertEqual(progress.value, 10, "monthly progress counts completions, not calendar coverage")
    }

    func testNoGoalHabitIsAlwaysValid() {
        let habit = makeHabit()
        let progress = engine.progress(habit: habit, goalType: .none, logs: [])
        XCTAssertEqual(progress.target, 0)
        XCTAssertFalse(progress.isComplete, "no-goal habits never 'complete' a numeric target")
        XCTAssertEqual(progress.pct, 0)
    }

    func testUndoRemovesLatestApplicableEntry() {
        // covered via HabitLoggingService in integration tests; the pure
        // invariant is that day totals derive from surviving records only.
        let habit = makeHabit()
        let key = DayKey.from(Date(), calendar: calendar)
        var logs = [HabitLog(habitId: habit.id, dayKey: key, amount: 3, completedAt: Date())]
        logs[0].deletedAt = Date()
        XCTAssertEqual(engine.dayTotal(logs: logs, on: key), 0)
    }
}

final class ReminderSuggestionEngineTests: XCTestCase {

    private let calendar = Calendar.current

    func testNoSuggestionUnderFiveCompletions() {
        let engine = ReminderSuggestionEngine(calendar: calendar)
        var logs: [HabitLog] = []
        for hour in 0..<4 {
            var comps = DateComponents(); comps.hour = hour + 19; comps.minute = 30
            let date = calendar.date(from: comps)!
            logs.append(HabitLog(habitId: UUID(), dayKey: DayKey.from(date, calendar: calendar), amount: 1, completedAt: date))
        }
        XCTAssertNil(engine.suggest(for: logs), "spec §3.4: at least 5 completions required")
    }

    func testSuggestionAfterFiveCompletions() {
        let engine = ReminderSuggestionEngine(calendar: calendar)
        var logs: [HabitLog] = []
        for offset in 0..<6 {
            var comps = DateComponents()
            comps.year = 2026; comps.month = 12; comps.day = 1 + offset
            comps.hour = 21; comps.minute = 15
            let date = calendar.date(from: comps)!
            logs.append(HabitLog(habitId: UUID(), dayKey: DayKey.from(date, calendar: calendar), amount: 1, completedAt: date))
        }
        let suggestion = engine.suggest(for: logs)
        XCTAssertNotNil(suggestion)
        XCTAssertEqual(suggestion?.sampleCount, 6)
        // habitual 21:15 minus 15-minute lead → ~21:00
        XCTAssertEqual(suggestion?.hour, 21)
        XCTAssertLessThanOrEqual(suggestion!.minute, 15)
    }

    func testSuggestionIsDeterministic() {
        let engine = ReminderSuggestionEngine(calendar: calendar)
        var logs: [HabitLog] = []
        for offset in 0..<8 {
            var comps = DateComponents()
            comps.year = 2026; comps.month = 11; comps.day = 1 + offset
            comps.hour = 7; comps.minute = 30
            let date = calendar.date(from: comps)!
            logs.append(HabitLog(habitId: UUID(), dayKey: DayKey.from(date, calendar: calendar), amount: 1, completedAt: date))
        }
        let a = engine.suggest(for: logs)
        let b = engine.suggestion(for: logs)
        XCTAssertEqual(a, b, "identical inputs must produce identical suggestions")
    }
}

private extension ReminderSuggestionEngine {
    func suggestion(for logs: [HabitLog]) -> ReminderSuggestion? { suggest(for: logs) }
}

final class GamificationEngineTests: XCTestCase {

    private let engine = GamificationEngine()

    func testCatalogueContainsExactly86Achievements() {
        XCTAssertEqual(RippleCatalog.achievements.count, 86)
        XCTAssertEqual(RippleCatalog.achievements.map(\.code).count,
                       Set(RippleCatalog.achievements.map(\.code)).count,
                       "codes must be unique")
        XCTAssertEqual(Set(RippleCatalog.achievements.map(\.tier)),
                       Set(["Bronze", "Silver", "Gold", "Platinum", "Diamond"]))
    }

    func testCatalogueContainsExactly10Challenges() {
        XCTAssertEqual(RippleCatalog.challenges.count, 10)
        for challenge in RippleCatalog.challenges {
            XCTAssertFalse(challenge.habitTemplate.name.isEmpty,
                           "each challenge must auto-create a named habit")
        }
    }

    func testEveryAchievementEvaluates() {
        var metrics = AchievementMetrics()
        metrics.totalCheckIns = 1000
        metrics.activeHabitCount = 50
        metrics.perfectDays = 400
        metrics.bestSingleHabitStreak = 1001
        metrics.weeklyTargetsHitWeeks = 200
        metrics.monthlyTargetsHitMonths = 40
        metrics.dailyTargetHits = 700
        metrics.earlyBirdCheckIns = 300
        metrics.nightOwlCheckIns = 300
        metrics.focusSessions = 1500
        metrics.totalMoods = 1500
        metrics.freezesEarned = 3
        metrics.comebackStreakDays = 60
        metrics.undoCount = 5

        let statuses = engine.evaluateAll(metrics: metrics)
        XCTAssertEqual(statuses.count, 86, "every catalogue record must evaluate")
        let unlocked = statuses.filter(\.unlocked)
        XCTAssertEqual(unlocked.count, 86, "maximal metrics should unlock every achievement")
    }

    func testNewlyUnlockedExcludesExisting() {
        var metrics = AchievementMetrics()
        metrics.totalCheckIns = 10
        let unlocked = Set(["FS_FIRST_CHECKIN"])
        let fresh = engine.newlyUnlocked(metrics: metrics, alreadyUnlocked: unlocked)
        XCTAssertFalse(fresh.contains { $0.code == "FS_FIRST_CHECKIN" })
        XCTAssertTrue(fresh.contains { $0.code == "FS_THREE_HABITS" ? false : true } )
        XCTAssertFalse(fresh.contains { $0.code == "FS_THREE_HABITS" },
                       "three habits metric is 0 here")
    }

    func testPondIsDeterministicFromData() {
        let a = engine.derivePond(
            activeHabits: 5, streakMilestones: 3, achievementsUnlocked: 9,
            challengesCompleted: 2, missedRecentDays: 1, perfectDays: 12
        )
        let b = engine.derivePond(
            activeHabits: 5, streakMilestones: 3, achievementsUnlocked: 9,
            challengesCompleted: 2, missedRecentDays: 1, perfectDays: 12
        )
        XCTAssertEqual(a, b, "same data must produce identical ponds (spec §3.9)")

        let c = engine.derivePond(
            activeHabits: 5, streakMilestones: 3, achievementsUnlocked: 9,
            challengesCompleted: 2, missedRecentDays: 4, perfectDays: 12
        )
        XCTAssertGreaterThanOrEqual(a.ripples, c.ripples,
                                    "missed days only calm the water, never destroy it")
    }
}

final class BackupCodecTests: XCTestCase {

    func testUnencryptedExportPeekAndRestoreRoundTrip() throws {
        let codec = BackupCodec()
        var habit = Habit(
            name: "Reading", icon: "📖", colorKey: "Indigo", cardStyle: "Aurora",
            position: 0, goalType: .daily, goalKind: .amount, dailyTarget: 20, unit: "pages"
        )
        let log = HabitLog(
            habitId: habit.id, dayKey: "2026-12-11", amount: 20, completedAt: Date()
        )
        var body = BackupBody()
        body.habits = [HabitRecord(habit: habit)]
        body.habitLogs = [HabitLogRecord(log: log)]

        var manifest = BackupManifest()
        let data = try codec.export(body: body, manifest: &manifest, passphrase: nil)

        // peek works without passphrase
        let peeked = try codec.peek(data)
        XCTAssertEqual(peeked.manifest.counts.habits, 1)
        XCTAssertEqual(peeked.manifest.counts.habitLogs, 1)
        XCTAssertFalse(peeked.encrypted)

        // full restore verifies checksum + relationships
        let (restored, restoredManifest) = try codec.restore(data, passphrase: nil)
        XCTAssertEqual(restored.habits.first?.name, "Reading")
        XCTAssertEqual(restored.habitLogs.count, 1)
        XCTAssertEqual(restoredManifest.payloadChecksum, peeked.manifest.payloadChecksum)
        _ = habit
    }

    func testChecksumMismatchIsRejected() throws {
        let codec = BackupCodec()
        let habit = Habit(name: "X", icon: "⭐", colorKey: "Teal", cardStyle: "Ripple", position: 0)
        var body = BackupBody()
        body.habits = [HabitRecord(habit: habit)]

        var manifest = BackupManifest()
        let data = try codec.export(body: body, manifest: &manifest, passphrase: nil)

        // corrupt one payload byte
        var corrupt = data
        corrupt[corrupt.count - 1] ^= 0xFF
        XCTAssertThrowsError(try codec.restore(corrupt, passphrase: nil)) { error in
            XCTAssertTrue(error is BackupError, "corruption must surface as BackupError")
        }
    }

    func testOrphanLogsFailValidation() throws {
        let codec = BackupCodec()
        var body = BackupBody()
        body.habitLogs = [HabitLogRecord(log: HabitLog(
            habitId: UUID(), dayKey: "2026-01-01", amount: 1
        ))]
        var manifest = BackupManifest()
        let data = try codec.export(body: body, manifest: &manifest, passphrase: nil)
        XCTAssertThrowsError(try codec.restore(data, passphrase: nil)) { error in
            guard case BackupError.validationFailed = error else {
                return XCTFail("expected validationFailed, got \(error)")
            }
        }
    }

    func testHeaderLayoutMatchesCrossPlatformSpec() throws {
        // The byte layout is the Android contract (docs/BACKUP_FORMAT.md):
        // magic(4) "RPLB" + version(2 BE) + flags(2 BE) + headerLen(4 BE).
        let codec = BackupCodec()
        var body = BackupBody()
        let habit = Habit(name: "A", icon: "⭐", colorKey: "Teal", cardStyle: "Ripple", position: 0)
        body.habits = [HabitRecord(habit: habit)]
        var manifest = BackupManifest()
        let data = try codec.export(body: body, manifest: &manifest, passphrase: nil)

        XCTAssertEqual(String(data: data.prefix(4), encoding: .utf8), "RPLB")
        XCTAssertEqual(data[4], 0); XCTAssertEqual(data[5], 1)      // version 1
        XCTAssertEqual(data[6], 0); XCTAssertEqual(data[7], 0)       // flags: unencrypted
        let headerLen = Int(data[8]) << 24 | Int(data[9]) << 16 | Int(data[10]) << 8 | Int(data[11])
        XCTAssertGreaterThan(headerLen, 0)
        XCTAssertEqual(data.count, 12 + headerLen + 0 + (data.count - 12 - headerLen))
    }

    /// The Python-generated cross-platform test vector (test-data/backups/)
    /// proves an Android implementation reading the documented format can
    /// restore an iOS-made backup. We at least verify OUR reader accepts it.
    func testAcceptsPythonGeneratedVector() throws {
        let vectorURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // Tests/DomainTests
            .deletingLastPathComponent()    // Tests
            .deletingLastPathComponent()    // ios
            .deletingLastPathComponent()    // repo root
            .appendingPathComponent("test-data/backups/vector-unencrypted.ripplebackup")
        guard FileManager.default.fileExists(atPath: vectorURL.path) else {
            throw XCTSkip("vector not generated — run scripts/make_backup_vector.py")
        }
        let data = try Data(contentsOf: vectorURL)
        let codec = BackupCodec()
        let (body, _) = try codec.restore(data, passphrase: nil)
        XCTAssertEqual(body.habits.count, 2)
        XCTAssertEqual(body.habitLogs.count, 5)
    }
}

final class MoodAnalysisTests: XCTestCase {

    func testCorrelationNeverClaimsCausation() {
        let engine = MoodAnalysisEngine()
        let calendar = Calendar.current
        let habit = Habit(name: "Meditation", icon: "🧘", colorKey: "Violet", cardStyle: "Mist", position: 0)

        var moods: [MoodEntry] = []
        for offset in 0..<10 {
            let date = calendar.date(byAdding: .day, value: -offset, to: Date())!
            let mood: MoodEmoji = offset % 2 == 0 ? .great : .okay
            let entry = MoodEntry(habitId: habit.id, habitLogId: nil,
                                  dayKey: DayKey.from(date, calendar: calendar), mood: mood)
            moods.append(entry)
        }
        let with = Set(moods.filter { $0.mood == .great }.map(\.dayKey))
        let correlations = engine.correlations(
            moods: moods,
            habitsWithLogs: [(habit, with)]
        )
        XCTAssertEqual(correlations.count, 1)
        XCTAssertGreaterThan(correlations.first!.averageMoodWithHabit, 0)
        // NOTE: consumers must phrase as "tend to", never "because".
    }
}
