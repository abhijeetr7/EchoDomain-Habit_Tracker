// Features/Habits/HabitEditorView.swift
// Creation + editing: name, emoji icon, 24 colors, 22 card styles (17
// animated + 5 classic), goal configuration (daily/weekly/monthly/none,
// check/amount/avoid), schedule + rest days, reminder, starring.
// Everything unlocked — no feature gates.

import SwiftUI
import SwiftData

struct HabitEditorView: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let habit: Habit?          // nil → creation

    @State private var name = ""
    @State private var icon = "⭐"
    @State private var colorKey = RippleCatalog.CardColor.Teal.rawValue
    @State private var cardStyle = RippleCatalog.CardStyle.Ripple.rawValue
    @State private var goalType = GoalType.daily.rawValue
    @State private var goalKind = HabitGoalKind.check.rawValue
    @State private var targetText = "1"
    @State private var unit = ""
    @State private var weekdays: Set<Int> = []
    @State private var restDays: Set<Int> = []
    @State private var starred = false
    @State private var reminderTime = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var reminderEnabled = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Name & icon") {
                    TextField("Habit name", text: $name)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(iconChoices, id: \.self) { choice in
                                Button {
                                    icon = choice
                                } label: {
                                    Text(choice)
                                        .font(.system(size: 26))
                                        .frame(width: 46, height: 46)
                                        .background(
                                            icon == choice ? palette.accent.opacity(0.2) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 12)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12)
                                                .strokeBorder(icon == choice ? palette.accent : Color.clear)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Toggle("Star this habit", isOn: $starred)
                }

                Section("Appearance — all 24 colors, 22 styles unlocked") {
                    colorGrid
                    Picker("Card style", selection: $cardStyle) {
                        Group {
                            ForEach(RippleCatalog.CardStyle.animated) { style in
                                Text("\(style.rawValue) ✨").tag(style.rawValue)
                            }
                        }
                        Group {
                            ForEach(RippleCatalog.CardStyle.classic) { style in
                                Text(style.rawValue).tag(style.rawValue)
                            }
                        }
                    }
                }

                Section("Goal") {
                    Picker("Goal", selection: $goalType) {
                        ForEach(GoalType.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0.rawValue) }
                    }
                    if goalType != GoalType.none.rawValue {
                        Picker("Type", selection: $goalKind) {
                            Text("Check-in").tag(HabitGoalKind.check.rawValue)
                            Text("Amount").tag(HabitGoalKind.amount.rawValue)
                            Text("Avoid").tag(HabitGoalKind.avoid.rawValue)
                        }
                        if goalKind == HabitGoalKind.amount.rawValue {
                            TextField("Daily target", text: $targetText)
                                .keyboardType(.decimalPad)
                            TextField("Unit (pages, glasses, minutes…)", text: $unit)
                        }
                    }
                }

                Section("Schedule") {
                    ForEach(1...7, id: \.self) { weekday in
                        Toggle(
                            Calendar.current.veryShortWeekdaySymbols[weekday - 1],
                            isOn: Binding(
                                get: { weekdays.contains(weekday) },
                                set: { on in
                                    if on { weekdays.insert(weekday) } else { weekdays.remove(weekday) }
                                }
                            )
                        )
                    }
                }

                Section("Rest days (never break streaks)") {
                    ForEach(1...7, id: \.self) { weekday in
                        Toggle(
                            Calendar.current.veryShortWeekdaySymbols[weekday - 1],
                            isOn: Binding(
                                get: { restDays.contains(weekday) },
                                set: { on in
                                    if on { restDays.insert(weekday) } else { restDays.remove(weekday) }
                                }
                            )
                        )
                    }
                }

                Section("Reminder (optional, local only)") {
                    Toggle("Remind me", isOn: $reminderEnabled)
                    if reminderEnabled {
                        DatePicker("Time", selection: $reminderTime, displayedComponents: .hourAndMinute)
                    }
                }
            }
            .navigationTitle(habit == nil ? "New habit" : "Edit habit")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear(perform: load)
        }
    }

    private var iconChoices: [String] {
        ["⭐", "📖", "💧", "🏃", "🧘", "💪", "😴", "🥗", "✍️", "🎸", "🧠", "💰", "🌿", "☀️", "🚫", "🦷"]
    }

    private var colorGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 8), spacing: 10) {
            ForEach(RippleCatalog.CardColor.allCases, id: \.self) { color in
                Button {
                    colorKey = color.rawValue
                } label: {
                    Circle()
                        .fill(color.color)
                        .frame(width: 30, height: 30)
                        .overlay(
                            Circle().strokeBorder(
                                colorKey == color.rawValue ? palette.text : Color.clear,
                                lineWidth: 2
                            )
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func load() {
        guard let habit else { return }
        name = habit.name
        icon = habit.icon
        colorKey = habit.colorKey
        cardStyle = habit.cardStyle
        goalType = habit.goalTypeRaw
        goalKind = habit.goalKindRaw
        starred = habit.starred
        if let t = habit.dailyTarget { targetText = String(t) }
        unit = habit.unit ?? ""
        if let schedule = habit.schedule {
            weekdays = Set(schedule.weekdays)
            restDays = Set(schedule.restDays)
        }
        if let reminder = habit.reminder {
            reminderEnabled = reminder.enabled
            reminderTime = reminder.time
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }

        let target = Double(targetText)

        if let habit {
            habit.name = trimmed
            habit.icon = icon
            habit.colorKey = colorKey
            habit.cardStyle = cardStyle
            habit.goalTypeRaw = goalType
            habit.goalKindRaw = goalKind
            habit.dailyTarget = target
            habit.unit = unit.isEmpty ? nil : unit
            habit.starred = starred
            habit.updatedAt = Date()

            if let schedule = habit.schedule {
                schedule.weekdays = Array(weekdays).sorted()
                schedule.restDays = Array(restDays).sorted()
                schedule.updatedAt = Date()
            }
            if let reminder = habit.reminder {
                reminder.enabled = reminderEnabled
                reminder.time = reminderTime
            } else if reminderEnabled {
                let reminder = Reminder(habitId: habit.id, time: reminderTime)
                context.insert(reminder)
                reminder.habit = habit
            }
        } else {
            let position = (store.activeHabits().map(\.position).max() ?? -1) + 1
            let habit = Habit(
                name: trimmed, icon: icon, colorKey: colorKey,
                cardStyle: cardStyle, position: position, starred: starred,
                goalType: GoalType(rawValue: goalType) ?? .daily,
                goalKind: HabitGoalKind(rawValue: goalKind) ?? .check,
                dailyTarget: target,
                unit: unit.isEmpty ? nil : unit
            )
            context.insert(habit)

            let schedule = HabitSchedule(
                habitId: habit.id,
                weekdays: Array(weekdays).sorted(),
                restDays: Array(restDays).sorted(),
                startDateKey: DayKey.from(Date(), calendar: .current)
            )
            context.insert(schedule)
            schedule.habit = habit

            if reminderEnabled {
                let reminder = Reminder(habitId: habit.id, time: reminderTime)
                context.insert(reminder)
                reminder.habit = habit
            }
        }
        try? context.save()
        dismiss()
    }
}
