// Features/Insights/ExploreView.swift
// Explore section — Insights (7/30/365/lifetime), Achievements (86, 5 tiers),
// Challenges (10), Wrapped. All unlocked.

import SwiftUI
import SwiftData

public struct ExploreView: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { InsightsScreen() } label: {
                        row("chart.bar.xaxis", "Insights", "7-day, 30-day, yearly & lifetime analytics")
                    }
                    NavigationLink { AchievementsScreen() } label: {
                        row("rosette", "Achievements", "86 badges across five tiers")
                    }
                    NavigationLink { ChallengesScreen() } label: {
                        row("flag.checkered", "Challenges", "Ten guided programs")
                    }
                    NavigationLink { WrappedScreen() } label: {
                        row("sparkles.tv", "Wrapped", "Your year, animated — MP4 & GIF export")
                    }
                    NavigationLink { MoodJournalScreen() } label: {
                        row("face.smiling", "Mood journal", "Emoji, notes & correlations")
                    }
                }
                .listRowBackground(palette.surface)
            }
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Explore")
        }
    }

    private func row(_ icon: String, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: RippleSpacing.m) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(palette.accent)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(appFont.font(16, weight: .semibold))
                Text(subtitle).font(appFont.font(12)).foregroundStyle(palette.textSecondary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Insights screen (window switcher + cards)

public struct InsightsScreen: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    @State private var window: Int = 30   // 7 | 30 | 365 | 0 = lifetime

    public var body: some View {
        ScrollView {
            VStack(spacing: RippleSpacing.m) {
                Picker("Window", selection: $window) {
                    Text("7d").tag(7)
                    Text("30d").tag(30)
                    Text("Year").tag(365)
                    Text("All").tag(0)
                }
                .pickerStyle(.segmented)
                .padding(.top, 8)

                let summary = buildSummary()

                HStack(spacing: RippleSpacing.m) {
                    statCard("Check-ins", "\(summary.totalCheckIns)")
                    statCard("Active streaks", "\(summary.activeStreaks)")
                }

                ForEach(summary.habitInsights) { insight in
                    InsightCard(insight: insight)
                }
            }
            .padding(.horizontal, RippleSpacing.l)
            .padding(.bottom, 100)
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Insights")
    }

    private func buildSummary() -> InsightsSummary {
        let habits = store.activeHabits()
        var schedules: [UUID: HabitSchedule] = [:]
        for habit in habits { schedules[habit.id] = habit.schedule }
        return container.deps.insights.summary(
            habits: habits, schedulesById: schedules, windowDays: window
        )
    }

    private func statCard(_ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(appFont.font(22, weight: .bold))
                .foregroundStyle(palette.accent)
            Text(label)
                .font(appFont.font(12))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(RippleSpacing.m)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct InsightCard: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    let insight: HabitInsight

    var body: some View {
        VStack(alignment: .leading, spacing: RippleSpacing.s) {
            HStack {
                Text(insight.icon)
                Text(insight.name)
                    .font(appFont.font(15, weight: .semibold))
                Spacer()
                Text("\(Int(insight.consistencyPct))%")
                    .font(appFont.font(13, weight: .bold))
                    .foregroundStyle(color)
            }

            ProgressTint(value: insight.consistencyPct / 100, color: color)

            HStack {
                Label("\(insight.completions) days", systemImage: "checkmark.circle")
                Label("\(insight.currentStreak)d streak", systemImage: "flame")
                Label("best \(insight.bestStreak)d", systemImage: "trophy")
            }
            .font(appFont.font(11))
            .foregroundStyle(palette.textSecondary)
        }
        .padding(RippleSpacing.m)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
    }

    private var color: Color {
        RippleCatalog.CardColor(rawValue: insight.colorKey)?.color ?? palette.accent
    }
}

// MARK: - Achievements screen (86 records, five tiers, celebration states)

public struct AchievementsScreen: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    @State private var statuses: [AchievementStatus] = []

    public var body: some View {
        List {
            ForEach(RippleCatalog.achievementTiers, id: \.self) { tier in
                let tierStatuses = statuses.filter { $0.tier == tier }
                if !tierStatuses.isEmpty {
                    Section {
                        ForEach(tierStatuses) { status in
                            AchievementRow(status: status)
                        }
                    } header: {
                        Text("\(tier) — \(tierStatuses.count { $0.unlocked })/\(tierStatuses.count)")
                            .font(appFont.font(12, weight: .bold))
                    }
                    .listRowBackground(palette.surface)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Achievements")
        .onAppear(perform: reload)
    }

    private func reload() {
        store.recomputeGamification()
        let metrics = currentMetrics()
        statuses = container.deps.gamification.evaluateAll(metrics: metrics)
        // overlay unlocked timestamps so progress renders after restart
        let unlocked = (try? context.fetch(FetchDescriptor<UserAchievement>())) ?? []
        for status in statuses {
            if status.unlocked, !unlocked.contains(where: { $0.code == status.code }) {
                context.insert(UserAchievement(
                    code: status.code, unlockedAt: Date(), progressSnapshot: status.current
                ))
            }
        }
        try? context.save()
    }

    private func currentMetrics() -> AchievementMetrics {
        // Reuse the store's metric builder via a fresh summary.
        var metrics = AchievementMetrics()
        let habits = store.activeHabits()
        var schedules: [UUID: HabitSchedule] = [:]
        for habit in habits { schedules[habit.id] = habit.schedule }
        let summary = container.deps.insights.summary(
            habits: habits, schedulesById: schedules, windowDays: 365
        )
        metrics.totalCheckIns = summary.totalCheckIns
        metrics.activeHabitCount = habits.count
        metrics.bestSingleHabitStreak = summary.habitInsights.map(\.bestStreak).max() ?? 0
        metrics.dailyTargetHits = summary.habitInsights.reduce(0) { $0 + $1.completions }
        metrics.perfectDays = container.deps.insights.perfectDayCount(
            habits: habits, schedulesById: schedules, windowDays: 365
        )
        metrics.totalMoods = (try? context.fetch(FetchDescriptor<MoodEntry>()))?.count ?? 0
        metrics.totalFocusSessions = (try? context.fetch(
            FetchDescriptor<FocusSession>(predicate: #Predicate { $0.completed == true })
        ))?.count ?? 0
        return metrics
    }
}

struct AchievementRow: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    let status: AchievementStatus

    var body: some View {
        HStack(spacing: RippleSpacing.m) {
            Text(status.icon)
                .font(.system(size: 24))
                .grayscale(status.unlocked ? 0 : 1)
                .opacity(status.unlocked ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.name).font(appFont.font(14, weight: .semibold))
                Text("\(status.current)/\(status.threshold)")
                    .font(appFont.font(11))
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
            if status.unlocked {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(tierColor)
            } else {
                ProgressTint(value: status.pct, color: tierColor)
                    .frame(width: 60)
            }
        }
        .padding(.vertical, 2)
    }

    private var tierColor: Color {
        switch status.tier {
        case "Bronze": return Color(hex: "#B45309")
        case "Silver": return Color(hex: "#94A3B8")
        case "Gold": return Color(hex: "#FBBF24")
        case "Platinum": return Color(hex: "#67E8F9")
        default: return Color(hex: "#E879F9")
        }
    }
}

// MARK: - Challenges screen (10 programs; auto-create habit on start)

public struct ChallengesScreen: View {
    @EnvironmentObject private var store: RippleStore
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    @State private var activeCodes: Set<String> = []

    public var body: some View {
        List {
            ForEach(RippleCatalog.challenges, id: \.code) { challenge in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(challenge.habitTemplate.icon)
                            .font(.system(size: 22))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(challenge.name).font(appFont.font(15, weight: .semibold))
                            Text("\(challenge.durationDays) days · \(challenge.habitTemplate.goal?.target ?? 1) \(challenge.habitTemplate.goal?.unit ?? "")/day")
                                .font(appFont.font(12))
                                .foregroundStyle(palette.textSecondary)
                        }
                        Spacer()
                        if activeCodes.contains(challenge.code) {
                            Label("Active", systemImage: "checkmark.circle.fill")
                                .font(appFont.font(12, weight: .semibold))
                                .foregroundStyle(Color(hex: "#4ADE80"))
                        } else {
                            Button("Start") { start(challenge) }
                                .font(appFont.font(13, weight: .semibold))
                                .foregroundStyle(palette.background)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 7)
                                .background(palette.accent, in: Capsule())
                        }
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(palette.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Challenges")
        .onAppear(perform: reload)
    }

    private func start(_ challenge: ChallengeRecord) {
        // Spec §3.10: a challenge automatically creates a configured habit.
        let template = challenge.habitTemplate
        let calendar = Calendar.current
        let start = Date()
        let position = (store.activeHabits().map(\.position).max() ?? -1) + 1

        let habit = Habit(
            name: template.name, icon: template.icon,
            colorKey: template.color, cardStyle: template.cardStyle,
            position: position,
            goalType: GoalType(rawValue: template.goal?.goalType ?? "daily") ?? .daily,
            goalKind: HabitGoalKind(rawValue: challenge.target.type) ?? .check,
            dailyTarget: template.goal?.target,
            unit: template.goal?.unit
        )
        context.insert(habit)

        let endDate = calendar.date(byAdding: .day, value: challenge.durationDays, to: start)!
        let schedule = HabitSchedule(
            habitId: habit.id, weekdays: [],
            restDays: [],
            startDateKey: DayKey.from(start, calendar: calendar),
            endDateKey: DayKey.from(endDate, calendar: calendar)
        )
        context.insert(schedule)
        schedule.habit = habit

        let userChallenge = UserChallenge(
            challengeCode: challenge.code,
            startDateKey: DayKey.from(start, calendar: calendar),
            endDateKey: DayKey.from(endDate, calendar: calendar),
            habitId: habit.id
        )
        context.insert(userChallenge)
        try? context.save()
        reload()
    }

    private func reload() {
        let active = (try? context.fetch(FetchDescriptor<UserChallenge>())) ?? []
        activeCodes = Set(active.filter { $0.status == .active }.map(\.challengeCode))
    }
}
