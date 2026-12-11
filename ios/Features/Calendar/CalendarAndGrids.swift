// Features/Calendar/ContributionGrid.swift
// Monthly calendar + yearly contribution grid + heatmap cells.
// Historical corrections: tapping a past cell opens the day editor (spec §3.1).
// All grids share the same satisfaction predicate (GoalEngine.isDaySatisfied).

import SwiftUI

// MARK: - Contribution grid (heatmap card on detail + Heatmap widget family)

public struct ContributionGridView: View {
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette

    let habit: Habit
    let schedule: HabitSchedule
    @State private var selectedDay: DayKey?

    public var body: some View {
        VStack(alignment: .leading, spacing: RippleSpacing.s) {
            Text("Last 16 weeks")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: Array(repeating: GridItem(.fixed(14), spacing: 4), count: 7), spacing: 4) {
                    ForEach(lastWeeks(16).flatMap { week -> [DayKey] in week }, id: \.self) { dayKey in
                        cell(for: dayKey)
                    }
                }
                .padding(2)
            }
        }
        .padding(RippleSpacing.m)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
        .sheet(item: $selectedDay) { dayKey in
            DayEditorSheet(habit: habit, dayKey: dayKey)
        }
    }

    private func cell(for dayKey: DayKey) -> some View {
        let satisfied = container.deps.goals.isDaySatisfied(habit: habit, dayKey: dayKey, logs: habit.logs)
        let isToday = dayKey == DayKey.from(Date(), calendar: .current)
        let color = RippleCatalog.CardColor(rawValue: habit.colorKey)?.color ?? palette.accent
        let future = dayKey > DayKey.from(Date(), calendar: .current)

        return RoundedRectangle(cornerRadius: 4)
            .fill(future ? Color.clear : (satisfied ? color : palette.separator))
            .frame(width: 14, height: 14)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isToday ? palette.text : Color.clear, lineWidth: 1.2)
            )
            .onTapGesture {
                guard !future else { return }
                selectedDay = dayKey
            }
            .accessibilityLabel("\(dayKey), \(satisfied ? "completed" : "not completed")")
    }

    /// Weeks laid out Sun…Sat per column, oldest → newest (GitHub-style).
    private func lastWeeks(_ count: Int) -> [[DayKey]] {
        let calendar = Calendar.current
        let today = Date()
        let thisWeekStart = calendar.dateInterval(of: .weekOfYear, for: today)!.start
        let weeks = (0..<count).map { offset in
            let weekStart = calendar.date(byAdding: .weekOfYear, value: -(count - 1 - offset), to: thisWeekStart)!
            return (0..<7).compactMap { dayOffset in
                calendar.date(byAdding: .day, value: dayOffset, to: weekStart)
                    .map { DayKey.from($0, calendar: calendar) }
            }
        }
        return weeks
    }
}

extension DayKey: Identifiable {
    public var id: String { self }
}

// MARK: - Day editor (historical corrections — spec §13)

struct DayEditorSheet: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let habit: Habit
    let dayKey: DayKey

    @State private var entries: [HabitLog] = []

    var body: some View {
        NavigationStack {
            List {
                if habit.goalKind == .amount {
                    Section("Day total") {
                        Text("\(Int(container.deps.goals.dayTotal(logs: habit.logs, on: dayKey))) \(habit.unit ?? "")")
                            .font(appFont.font(24, weight: .bold))
                        Stepper(
                            "Add \(Int(habit.dailyTarget ?? 1)) \(habit.unit ?? "units")",
                            onIncrement: {
                                try? container.deps.logging.checkIn(
                                    habit: habit,
                                    amount: habit.dailyTarget ?? 1,
                                    on: DayKey.date(from: dayKey, calendar: .current) ?? Date(),
                                    note: "Historical correction",
                                    context: context
                                )
                                reload()
                            },
                            onDecrement: {}
                        )
                    }
                } else {
                    Section {
                        Button("Check in for this day") {
                            try? container.deps.logging.checkIn(
                                habit: habit,
                                on: DayKey.date(from: dayKey, calendar: .current) ?? Date(),
                                context: context
                            )
                            reload()
                        }
                    }
                }

                Section("Entries") {
                    if entries.isEmpty {
                        Text("No entries on this day.")
                            .foregroundStyle(palette.textSecondary)
                    }
                    ForEach(entries, id: \.id) { entry in
                        HStack {
                            Text(entry.amount == entry.amount.rounded()
                                ? "\(Int(entry.amount))"
                                : String(format: "%.2f", entry.amount))
                                .font(appFont.font(15, weight: .semibold))
                            Spacer()
                            Text(entry.completedAt.formatted(date: .omitted, time: .shortened))
                                .font(appFont.font(12))
                                .foregroundStyle(palette.textSecondary)
                            Button(role: .destructive) {
                                context.delete(entry)
                                try? context.save()
                                if let schedule = habit.schedule {
                                    _ = container.deps.logging.recomputeStreak(
                                        habit: habit, schedule: schedule, context: context
                                    )
                                }
                                reload()
                            } label: {
                                Image(systemName: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle(dayKey)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .onAppear(perform: reload)
    }

    private func reload() {
        entries = habit.logs
            .filter { $0.dayKey == dayKey && $0.deletedAt == nil }
            .sorted { $0.completedAt < $1.completedAt }
    }
}

// MARK: - Monthly calendar (Habits → Calendar screen)

public struct CalendarView: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    @State private var monthAnchor = Date()

    public var body: some View {
        ScrollView {
            VStack(spacing: RippleSpacing.m) {
                monthNavigator
                monthGrid
            }
            .padding(.horizontal, RippleSpacing.l)
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Calendar")
    }

    private var monthNavigator: some View {
        HStack {
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                .foregroundStyle(palette.accent)
            Spacer()
            Text(monthAnchor.formatted(.dateTime.year().month(.wide)))
                .font(appFont.font(17, weight: .semibold))
            Spacer()
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                .foregroundStyle(palette.accent)
        }
        .padding(.horizontal, 4)
    }

    private func shiftMonth(_ delta: Int) {
        if let next = Calendar.current.date(byAdding: .month, value: delta, to: monthAnchor) {
            monthAnchor = next
        }
    }

    private var monthGrid: some View {
        let calendar = Calendar.current
        let habits = store.activeHabits()
        let days = calendar.range(of: .day, in: .month, for: monthAnchor)!

        return VStack(spacing: RippleSpacing.xs) {
            HStack {
                ForEach(calendar.veryShortWeekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .font(appFont.font(11, weight: .semibold))
                        .foregroundStyle(palette.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(0..<firstWeekdayOffset, id: \.self) { _ in Color.clear.frame(height: 38) }
                ForEach(days, id: \.self) { day in
                    let date = calendar.date(
                        bySetting: .day, value: day, of: monthAnchor
                    ) ?? monthAnchor
                    let key = DayKey.from(date, calendar: calendar)

                    VStack(spacing: 3) {
                        Text("\(day)")
                            .font(appFont.font(12, weight: .medium))
                            .foregroundStyle(
                                key == DayKey.from(Date(), calendar: calendar)
                                    ? palette.accent : palette.text
                            )
                        HStack(spacing: 2) {
                            ForEach(habits.prefix(4), id: \.id) { habit in
                                Circle()
                                    .fill(
                                        container.deps.goals.isDaySatisfied(habit: habit, dayKey: key, logs: habit.logs)
                                            ? RippleCatalog.CardColor(rawValue: habit.colorKey)?.color ?? palette.accent
                                            : Color.clear
                                    )
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .frame(height: 6)
                    }
                    .frame(height: 38)
                }
            }
        }
        .padding(RippleSpacing.m)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
    }

    private var firstWeekdayOffset: Int {
        let calendar = Calendar.current
        let first = calendar.dateInterval(of: .month, for: monthAnchor)!.start
        return calendar.component(.weekday, from: first) - 1
    }
}
