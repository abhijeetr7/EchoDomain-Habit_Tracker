// Ripple/AppDependencies.swift
// DependencyContainer + AppCoordinator + RippleStore — the composition root.
// MVVM: SwiftUI views observe RippleStore; domain engines stay UI-free;
// platform integrations are injected protocols, never imported by features.

import SwiftUI
import SwiftData

// MARK: - Dependency container

@MainActor
public final class DependencyContainer: ObservableObject {

    public let modelContainer: ModelContainer
    public let logging: HabitLoggingService
    public let streaks: StreakEngine
    public let goals: GoalEngine
    public let consistency: ConsistencyEngine
    public let insights: InsightsEngine
    public let gamification: GamificationEngine
    public let reminders: ReminderSuggestionEngine
    public let stacking: HabitStackingEngine
    public let focus: FocusEngine
    public let moods: MoodAnalysisEngine
    public let wrapped: WrappedGenerationEngine
    public let backup: BackupService
    public let wellbeing: WellbeingProvider
    public let notifications: RippleNotificationScheduler

    @Published public var settings: RippleSettings

    public init() throws {
        let calendar = Calendar.current

        let streakEngine = StreakEngine(calendar: calendar)
        let goalEngine = GoalEngine(calendar: calendar)

        modelContainer = try RippleDatabase.makeContainer()
        logging = HabitLoggingService(calendar: calendar, streakEngine: streakEngine)
        streaks = streakEngine
        goals = goalEngine
        consistency = ConsistencyEngine(calendar: calendar)
        insights = InsightsEngine(calendar: calendar, streakEngine: streakEngine, goalEngine: goalEngine)
        gamification = GamificationEngine(calendar: calendar)
        reminders = ReminderSuggestionEngine(calendar: calendar)
        stacking = HabitStackingEngine()
        focus = FocusEngine()
        moods = MoodAnalysisEngine()
        wrapped = WrappedGenerationEngine(calendar: calendar, insights: InsightsEngine(calendar: calendar))
        backup = BackupService()
        wellbeing = NativeWellbeingProvider()
        notifications = RippleNotificationScheduler()
        settings = RippleSettings.load()
    }

    public var mainContext: ModelContext { modelContainer.mainContext }
    public var deps: DependencyContainer { self }
}

// MARK: - User settings (UserDefaults-backed, backup-included via PreferencesWire)

public struct RippleSettings: Codable, Equatable {
    public var themeMode: ThemeMode = .dark
    public var accent: AccentColor = .Teal
    public var font: AppFont = .System
    public var appIcon: RippleAppIcon = .classic
    public var weekStartsMonday = true
    public var reduceMotion = false
    public var notificationsEnabled = true
    public var smartRemindersEnabled = true
    public var driveBackupEnabled = false     // optional, off by default (spec §7)
    public var lastBackupAt: Date?

    static let key = "ripple.settings.v1"

    public static func load() -> RippleSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(RippleSettings.self, from: data)
        else { return RippleSettings() }
        return settings
    }

    public func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    public var preferencesWire: PreferencesWire {
        PreferencesWire(
            themeMode: themeMode.rawValue,
            accentName: accent.rawValue,
            fontName: font.rawValue,
            appIconName: appIcon.rawValue,
            weekStartsMonday: weekStartsMonday,
            reduceMotion: reduceMotion,
            notificationsEnabled: notificationsEnabled,
            smartRemindersEnabled: smartRemindersEnabled
        )
    }
}

// MARK: - RippleStore (observable app state hub)

@MainActor
public final class RippleStore: ObservableObject {

    @Published public var selectedTab: AppTab = .today
    @Published public var celebrationQueue: [AchievementUnlock] = []
    @Published public var upNextBanner: StackStep?
    @Published public var lastCheckIn: CheckInResult?
    @Published public var focusLive: FocusEngine.LiveSession?

    public let deps: DependencyContainer

    public init(deps: DependencyContainer) {
        self.deps = deps
    }

    // MARK: Actions (the check-in funnel, UI-facing) -------------------------

    public func checkIn(_ habit: Habit, amount: Double = 1) {
        do {
            let result = try deps.logging.checkIn(
                habit: habit, amount: amount, context: deps.mainContext
            )
            lastCheckIn = result

            // Up Next chaining (spec §3.3): completing a stacked habit
            // promotes the next one in its stack.
            promoteUpNext(after: habit)

            // achievements + pond recompute (cheap; derived from metrics)
            recomputeGamification()

            // widgets refresh (system-budgeted)
            deps.notifications.refreshWidgets()
        } catch {
            // logging errors surface as quiet toasts in the UI layer
        }
    }

    public func undo(_ habit: Habit) {
        _ = deps.logging.undoLatest(habit: habit, context: deps.mainContext)
        recomputeGamification()
        deps.notifications.refreshWidgets()
    }

    public func toggleMood(_ habit: Habit, mood: MoodEmoji, note: String = "") {
        let entry = MoodEntry(
            habitId: habit.id, habitLogId: habit.logs.last?.id,
            dayKey: DayKey.from(Date(), calendar: .current), mood: mood, note: note
        )
        deps.mainContext.insert(entry)
        try? deps.mainContext.save()
        recomputeGamification()
    }

    // MARK: Derived helpers ---------------------------------------------------

    public func activeHabits() -> [Habit] {
        let descriptor = FetchDescriptor<Habit>(
            predicate: #Predicate { $0.statusRaw == "active" },
            sortBy: [SortDescriptor(\.position)]
        )
        return (try? deps.mainContext.fetch(descriptor)) ?? []
    }

    public func recomputeGamification() {
        let metrics = buildMetrics()
        let unlocked = Set(
            ((try? deps.mainContext.fetch(FetchDescriptor<UserAchievement>())) ?? [])
                .map(\.code)
        )
        let fresh = deps.gamification.newlyUnlocked(metrics: metrics, alreadyUnlocked: unlocked)
        guard !fresh.isEmpty else { return }
        for unlock in fresh {
            deps.mainContext.insert(UserAchievement(
                code: unlock.code, unlockedAt: Date(), progressSnapshot: unlock.progress
            ))
        }
        try? deps.mainContext.save()
        celebrationQueue.append(contentsOf: fresh)   // drives celebration overlays
    }

    private func promoteUpNext(after habit: Habit) {
        // find stacks containing this habit; recompute banner for the earliest
        let stacks = (try? deps.mainContext.fetch(FetchDescriptor<HabitStack>())) ?? []
        let todayKey = DayKey.from(Date(), calendar: .current)
        var habitsById: [UUID: Habit] = [:]
        for h in activeHabits() { habitsById[h.id] = h }

        for stack in stacks {
            let items = ((try? deps.mainContext.fetch(
                let targetStackId = stack.id
                let fd = FetchDescriptor<HabitStackItem>(
                    predicate: #Predicate<HabitStackItem> { $0.stackId == targetStackId }
                )
            )) ?? []).sorted { $0.position < $1.position }

            guard items.contains(where: { $0.habitId == habit.id }) else { continue }
            let steps = deps.stacking.upNext(
                stack: stack, items: items, habitsById: habitsById, todayKey: todayKey
            )
            upNextBanner = steps.first { $0.state == .upNext && $0.habitId != habit.id }
            if upNextBanner != nil { return }
        }
    }

    private func buildMetrics() -> AchievementMetrics {
        var metrics = AchievementMetrics()
        let habits = activeHabits()
        var schedules: [UUID: HabitSchedule] = [:]
        for habit in habits { schedules[habit.id] = habit.schedule }

        let summaries = deps.insights.summary(
            habits: habits, schedulesById: schedules, windowDays: 365
        )
        metrics.totalCheckIns = summaries.totalCheckIns
        metrics.activeHabitCount = habits.count
        metrics.perfectDays = deps.insights.perfectDayCount(
            habits: habits, schedulesById: schedules, windowDays: 365
        )
        metrics.bestSingleHabitStreak = summaries.habitInsights.map(\.bestStreak).max() ?? 0
        metrics.dailyTargetHits = summaries.habitInsights.reduce(0) { $0 + $1.completions }

        // time-of-day based metrics from raw logs
        let calendar = Calendar.current
        for habit in habits {
            for log in habit.logs where log.deletedAt == nil {
                let hour = calendar.component(.hour, from: log.completedAt)
                if hour < 8 { metrics.earlyBirdCheckIns += 1 }
                if hour >= 22 { metrics.nightOwlCheckIns += 1 }
            }
        }

        metrics.totalMoods = (try? deps.mainContext.fetch(FetchDescriptor<MoodEntry>()))?.count ?? 0
        metrics.totalFocusSessions = (try? deps.mainContext.fetch(
            FetchDescriptor<FocusSession>(predicate: #Predicate { $0.completed == true })
        ))?.count ?? 0
        metrics.freezesEarned = (try? deps.mainContext.fetch(
            FetchDescriptor<StreakEvent>(predicate: #Predicate { $0.eventTypeRaw == "freezeEarned" })
        ))?.count ?? 0
        metrics.undoCount = UserDefaults.standard.integer(forKey: "ripple.undoCount")

        return metrics
    }
}

// MARK: - Navigation

public enum AppTab: String, CaseIterable, Identifiable {
    case today, habits, explore, pond, settings
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: return "Today"
        case .habits: return "Habits"
        case .explore: return "Explore"
        case .pond: return "Pond"
        case .settings: return "Settings"
        }
    }

    public var icon: String {
        switch self {
        case .today: return "drop.circle"
        case .habits: return "square.grid.2x2"
        case .explore: return "chart.bar.xaxis"
        case .pond: return "leaf"
        case .settings: return "gearshape"
        }
    }
}
