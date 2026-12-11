// Features/Habits/HabitsView.swift
// Habits section — gallery (unlimited, drag to reorder, star), creation,
// editing, calendar, stacking editor entry (spec §9 screens).

import SwiftUI
import SwiftData

public struct HabitsView: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    @State private var editing = false
    @State private var showingCreator = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if store.activeHabits().isEmpty {
                    EmptyStateCard(
                        icon: "square.grid.2x2",
                        title: "No habits yet",
                        subtitle: "Create your first — unlimited, all styles unlocked."
                    ) { showingCreator = true }
                    .padding(.top, 60)
                } else {
                    List {
                        ForEach(store.activeHabits()) { habit in
                            NavigationLink(value: habit.id) {
                                HabitRow(habit: habit, editing: editing)
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                        .onMove(perform: editing ? reorder : nil)
                        .onDelete(perform: editing ? delete : nil)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Habits")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editing ? "Done" : "Edit") { editing.toggle() }
                        .foregroundStyle(palette.accent)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingCreator = true } label: {
                        Image(systemName: "plus")
                    }
                    .foregroundStyle(palette.accent)
                }
            }
            .navigationDestination(for: UUID.self) { habitId in
                if let habit = habitById(habitId) {
                    HabitDetailView(habit: habit)
                }
            }
            .sheet(isPresented: $showingCreator) {
                HabitEditorView(habit: nil)
            }
        }
    }

    private func habitById(_ id: UUID) -> Habit? {
        store.activeHabits().first { $0.id == id } ?? archivedHabit(id)
    }

    private func archivedHabit(_ id: UUID) -> Habit? {
        let descriptor = FetchDescriptor<Habit>(predicate: #Predicate { $0.id == id })
        return (try? context.fetch(descriptor))?.first
    }

    private func reorder(_ indices: IndexSet, to destination: Int) {
        var habits = store.activeHabits()
        habits.move(fromOffsets: indices, toOffset: destination)
        for (index, habit) in habits.enumerated() {
            habit.position = index
        }
        try? context.save()
    }

    private func delete(_ indices: IndexSet) {
        let habits = store.activeHabits()
        for index in indices {
            habits[index].statusRaw = HabitStatus.deleted.rawValue
            habits[index].deletedAt = Date()
        }
        try? context.save()
    }
}

struct HabitRow: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    let habit: Habit
    let editing: Bool

    var body: some View {
        HStack(spacing: RippleSpacing.m) {
            Text(habit.icon)
                .font(.system(size: 22))
                .frame(width: 42, height: 42)
                .background(
                    (RippleCatalog.CardColor(rawValue: habit.colorKey)?.color ?? palette.accent)
                        .opacity(0.16),
                    in: RoundedRectangle(cornerRadius: 12)
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(habit.name)
                    .font(appFont.font(15, weight: .semibold))
                    .foregroundStyle(palette.text)
                HStack(spacing: 6) {
                    if habit.starred {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(hex: "#FBBF24"))
                    }
                    Text(subtitle)
                        .font(appFont.font(12))
                        .foregroundStyle(palette.textSecondary)
                }
            }
            Spacer()
            MiniWeekStrip(habit: habit)
        }
        .padding(RippleSpacing.s)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private var subtitle: String {
        let streak = habit.schedule.map { schedule in
            container.deps.streaks.evaluate(habit: habit, schedule: schedule, logs: habit.logs).current
        } ?? 0
        return "\(streak)d streak"
    }
}

/// Last-7-days strip rendered on rows + widgets (shared shape with the
/// Heatmap widget family).
struct MiniWeekStrip: View {
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette

    let habit: Habit

    var body: some View {
        let color = RippleCatalog.CardColor(rawValue: habit.colorKey)?.color ?? palette.accent
        HStack(spacing: 3) {
            ForEach(lastSevenKeys, id: \.self) { key in
                RoundedRectangle(cornerRadius: 2)
                    .fill(
                        container.deps.goals.isDaySatisfied(habit: habit, dayKey: key, logs: habit.logs)
                            ? color : palette.separator
                    )
                    .frame(width: 5, height: 16)
            }
        }
    }

    private var lastSevenKeys: [DayKey] {
        let calendar = Calendar.current
        return (0..<7).reversed().compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: Date())
                .map { DayKey.from($0, calendar: calendar) }
        }
    }
}

// MARK: - Habit detail (calendar + stats + goals + stacking + reminders)

public struct HabitDetailView: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    let habit: Habit
    @State private var showEditor = false

    public var body: some View {
        ScrollView {
            VStack(spacing: RippleSpacing.m) {
                if let schedule = habit.schedule {
                    streakCard(schedule)
                    ContributionGridView(habit: habit, schedule: schedule)   // heatmap
                    goalCard(schedule)
                    reminderCard
                    stackCard
                }
            }
            .padding(.horizontal, RippleSpacing.l)
            .padding(.bottom, 100)
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("\(habit.icon) \(habit.name)")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit") { showEditor = true }
                    .foregroundStyle(palette.accent)
            }
        }
        .sheet(isPresented: $showEditor) { HabitEditorView(habit: habit) }
    }

    private func streakCard(_ schedule: HabitSchedule) -> some View {
        let evaluation = container.deps.streaks.evaluate(
            habit: habit, schedule: schedule, logs: habit.logs
        )
        return HStack(spacing: RippleSpacing.m) {
            statCell("Current", "\(evaluation.current)", palette.accent)
            statCell("Best", "\(evaluation.best)", Color(hex: "#FBBF24"))
            statCell("Freezes", "\(evaluation.freezeBalance)", Color(hex: "#67E8F9"))
            statCell("Consistency", "\(Int(container.deps.consistency.consistency(habit: habit, schedule: schedule, logs: habit.logs, windowDays: 30)))%", Color(hex: "#4ADE80"))
        }
        .padding(RippleSpacing.m)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
    }

    private func statCell(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(appFont.font(19, weight: .bold)).foregroundStyle(color)
            Text(label).font(appFont.font(11)).foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func goalCard(_ schedule: HabitSchedule) -> some View {
        VStack(alignment: .leading, spacing: RippleSpacing.s) {
            Text("Goals")
                .font(appFont.font(14, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
            ForEach([GoalType.daily, .weekly, .monthly], id: \.self) { type in
                let progress = container.deps.goals.progress(
                    habit: habit, goalType: type, logs: habit.logs,
                    weekStartsMonday: container.settings.weekStartsMonday
                )
                HStack {
                    Text(type.rawValue.capitalized)
                        .font(appFont.font(13))
                        .foregroundStyle(palette.text)
                    Spacer()
                    Text("\(Int(progress.value)) / \(Int(progress.target))")
                        .font(appFont.font(13, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                }
                ProgressTint(value: progress.fraction, color: palette.accent)
            }
        }
        .padding(RippleSpacing.m)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
    }

    @ViewBuilder
    private var reminderCard: some View {
        let logs = habit.logs.filter { $0.deletedAt == nil }
        if container.settings.smartRemindersEnabled,
           let suggestion = container.deps.reminders.suggest(for: logs) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Suggested reminder \(suggestion.timeString)", systemImage: "clock.badge")
                    .font(appFont.font(14, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text("Based on \(suggestion.sampleCount) local check-ins. Adaptive suggestions can be turned off anytime.")
                    .font(appFont.font(12))
                    .foregroundStyle(palette.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(RippleSpacing.m)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
        }
    }

    @ViewBuilder
    private var stackCard: some View {
        let stacks = (try? context.fetch(FetchDescriptor<HabitStack>())) ?? []
        if let stack = stacks.first(where: { s in
            let targetStackId = s.id
            let fd = FetchDescriptor<HabitStackItem>(predicate: #Predicate<HabitStackItem> { $0.stackId == targetStackId })
            let items = (try? context.fetch(fd)) ?? []
            return items.contains { $0.habitId == habit.id }
        }) {
            NavigationLink {
                StackEditorView(stack: stack)
            } label: {
                Label("Part of “\(stack.name)”", systemImage: "link")
                    .font(appFont.font(14, weight: .semibold))
                    .foregroundStyle(palette.accent)
            }
            .padding(RippleSpacing.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
        }
    }
}

struct ProgressTint: View {
    @Environment(\.ripplePalette) private var palette
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.separator)
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * CGFloat(min(value, 1)))
            }
        }
        .frame(height: 6)
    }
}
