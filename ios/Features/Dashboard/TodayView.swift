// Features/Dashboard/TodayView.swift
// The Today dashboard — spec §9: greeting, hero cards (streak, weekly target),
// today's habits with one-tap rings, quick journal mood row, Up Next stack.

import SwiftUI
import SwiftData

public struct TodayView: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.modelContext) private var context

    @State private var rippleTriggers: [UUID: Int] = [:]
    @State private var confettiTrigger = 0

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: RippleSpacing.m) {
                    header
                    heroCards
                    todaysHabits
                    quickMoodRow
                }
                .padding(.horizontal, RippleSpacing.l)
                .padding(.bottom, 120)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle(greeting)
        }
    }

    // MARK: Header ---------------------------------------------------------

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning."
        case 12..<18: return "Good afternoon."
        default: return "Good evening."
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Small actions make a difference.")
                .font(container.settings.font.font(15, weight: .medium))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .rippleEntrance(index: 0)
    }

    // MARK: Hero cards (streak + weekly target) --------------------------------

    private var heroCards: some View {
        let habits = store.activeHabits()
        let best = habits.compactMap { habit -> Int? in
            guard let schedule = habit.schedule else { return nil }
            return store.deps.streaks.evaluate(
                habit: habit, schedule: schedule, logs: habit.logs
            ).current
        }.max() ?? 0

        return HStack(spacing: RippleSpacing.m) {
            HeroCard(
                title: "Best streak",
                value: "\(best)",
                unit: best == 1 ? "day" : "days",
                icon: "flame.fill",
                color: palette.accent
            )
            .rippleEntrance(index: 1)

            if let first = habits.first(where: { $0.goalType == .weekly }),
               let schedule = first.schedule {
                let progress = store.deps.goals.progress(
                    habit: first, goalType: .weekly, logs: first.logs,
                    weekStartsMonday: container.settings.weekStartsMonday
                )
                HeroCard(
                    title: first.name,
                    value: progress.value == progress.value.rounded()
                        ? "\(Int(progress.value))"
                        : String(format: "%.1f", progress.value),
                    unit: "of \(Int(progress.target)) weekly target",
                    icon: "target",
                    color: RippleCatalog.CardColor(rawValue: first.colorKey)?.color ?? palette.accent
                )
                .rippleEntrance(index: 2)
            }
        }
    }

    // MARK: Today's habits ------------------------------------------------------

    @ViewBuilder
    private var todaysHabits: some View {
        let habits = store.activeHabits()
        let todayKey = DayKey.from(Date(), calendar: .current)

        Section {
            if habits.isEmpty {
                EmptyStateCard(
                    icon: "drop",
                    title: "Plant your first habit",
                    subtitle: "Unlimited habits, every feature unlocked."
                ) {
                    store.selectedTab = .habits
                }
                .rippleEntrance(index: 1)
            } else {
                VStack(spacing: RippleSpacing.s) {
                    ForEach(Array(habits.enumerated()), id: \.element.id) { index, habit in
                        HabitCardView(habit: habit, todayKey: todayKey)
                            .rippleEntrance(index: index + 1)
                    }
                }
            }
        } header: {
            HStack {
                Text("Today's habits")
                    .font(container.settings.font.font(17, weight: .semibold))
                    .foregroundStyle(palette.text)
                Spacer()
                Button("View all") { store.selectedTab = .habits }
                    .font(container.settings.font.font(14, weight: .medium))
                    .foregroundStyle(palette.accent)
            }
        }
    }

    // MARK: Mood quick row ---------------------------------------------------------

    private var quickMoodRow: some View {
        VStack(alignment: .leading, spacing: RippleSpacing.s) {
            Text("How did today feel?")
                .font(container.settings.font.font(14, weight: .semibold))
                .foregroundStyle(palette.textSecondary)

            HStack(spacing: RippleSpacing.m) {
                ForEach(MoodEmoji.allCases, id: \.self) { mood in
                    Button {
                        if let habit = store.activeHabits().first {
                            store.toggleMood(habit, mood: mood)
                        }
                    } label: {
                        Text(mood.rawValue)
                            .font(.system(size: 26))
                            .padding(8)
                            .background(palette.surface, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(RippleSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
        .rippleEntrance(index: 8)
    }
}

// MARK: - Sub-views ------------------------------------------------------------

struct HeroCard: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    let title: String
    let value: String
    let unit: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(title)
                    .font(appFont.font(13, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(appFont.font(32, weight: .bold))
                .foregroundStyle(color)
            Text(unit)
                .font(appFont.font(12, weight: .medium))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RippleSpacing.m)
        .background(
            LinearGradient(
                colors: [color.opacity(0.16), color.opacity(0.05)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: RippleRadius.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RippleRadius.card)
                .strokeBorder(color.opacity(0.25))
        )
    }
}

struct EmptyStateCard: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    let icon: String
    let title: String
    let subtitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: RippleSpacing.s) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundStyle(palette.accent)
            Text(title)
                .font(appFont.font(17, weight: .semibold))
                .foregroundStyle(palette.text)
            Text(subtitle)
                .font(appFont.font(13))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
            Button("Get started", action: action)
                .font(appFont.font(15, weight: .semibold))
                .foregroundStyle(palette.background)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(palette.accent, in: Capsule())
        }
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
    }
}

// MARK: Habit card with tap-to-log ring (spec §3.1 logging rules)

struct HabitCardView: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    let habit: Habit
    let todayKey: DayKey
    @State private var rippleTrigger = 0
    @State private var isComplete = false

    var body: some View {
        let progress = todayProgress
        let color = RippleCatalog.CardColor(rawValue: habit.colorKey)?.color ?? palette.accent

        HStack(spacing: RippleSpacing.m) {
            // Tap the ring to record progress (spec §3.1)
            Button {
                if isComplete {
                    store.undo(habit)
                    isComplete = false
                } else {
                    rippleTrigger += 1
                    store.checkIn(habit)
                    isComplete = progress.isComplete
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(palette.separator, lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: progress.fraction)
                        .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if isComplete {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(color)
                    } else {
                        Text("\(Int(progress.fraction * 100))")
                            .font(appFont.font(11, weight: .bold))
                            .foregroundStyle(color)
                    }
                }
                .frame(width: 44, height: 44)
                .overlay(
                    RippleBurst(trigger: $rippleTrigger, color: color)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(habit.name) progress \(Int(progress.fraction * 100)) percent. Tap to check in.")

            VStack(alignment: .leading, spacing: 2) {
                Text(habit.name)
                    .font(appFont.font(16, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(subtitle)
                    .font(appFont.font(12))
                    .foregroundStyle(palette.textSecondary)
            }
            Spacer()
            NavigationLink(value: habit.id) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(RippleSpacing.m)
        .background(
            LinearGradient(
                colors: [color.opacity(0.12), palette.surface],
                startPoint: .top, endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: RippleRadius.card)
        )
        .onAppear { isComplete = progress.isComplete }
    }

    private var todayProgress: (done: Int, total: Int) {
        container.deps.goals.progress(
            habit: habit, goalType: .daily, logs: habit.logs
        )
    }

    private var subtitle: String {
        let progress = todayProgress
        if habit.goalKind == .amount, let unit = habit.unit {
            return "\(Int(progress.value)) / \(Int(progress.target)) \(unit)"
        }
        if isComplete { return "Done today" }
        return "Tap the ring to check in"
    }
}

// MARK: Up Next banner (spec §3.3)

struct UpNextBanner: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    let step: StackStep
    let checkIn: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: RippleSpacing.m) {
                Text(step.icon)
                    .font(.system(size: 24))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Up Next")
                        .font(appFont.font(11, weight: .bold))
                        .foregroundStyle(palette.accent)
                    Text(step.habitName)
                        .font(appFont.font(15, weight: .semibold))
                        .foregroundStyle(palette.text)
                }
                Spacer()
                Button("Check in", action: checkIn)
                    .font(appFont.font(14, weight: .semibold))
                    .foregroundStyle(palette.background)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(palette.accent, in: Capsule())
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                }
            }
            .padding(.horizontal, RippleSpacing.l)
            .padding(.vertical, RippleSpacing.m)
        }
        .background(
            palette.surfaceRaised.opacity(0.98),
            in: RoundedRectangle(cornerRadius: RippleRadius.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RippleRadius.card)
                .strokeBorder(palette.accent.opacity(0.4))
        )
        .padding(.horizontal, RippleSpacing.l)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 6)
    }
}
