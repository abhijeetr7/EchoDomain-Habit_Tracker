// Extensions/Widgets/RippleWidgets.swift
// Five widget families (spec §8): Habits 4×2, Single Habit 2×2, Streak,
// Heatmap, Quick Tick (interactive). All share the SAME repository through
// the app group — never a second copy of habit logic. Refresh is
// system-controlled; timelines include sensible reload policies.

import WidgetKit
import SwiftUI

// MARK: - Shared timeline payload (reads app-group store)

struct WidgetHabit: Identifiable, Codable {
    let id: UUID
    let name: String
    let icon: String
    let colorHex: String
    let todayCount: Double
    let dailyTarget: Double
    let isComplete: Bool
    let streak: Int
    let weekSatisfied: [Bool]     // last 7 days, oldest first
}

enum WidgetDataStore {
    static func load() -> [WidgetHabit] {
        // The extension reads snapshots the app wrote into the app-group
        // container after each change (WidgetSnapshotWriter below). If the
        // app isn't installed/hasn't run, we render a friendly empty state.
        guard let url = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: "group.ripple.shared")?
            .appendingPathComponent("widget-snapshot.json"),
              let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? JSONDecoder().decode([WidgetHabit].self, from: data)) ?? []
    }
}

struct RippleEntry: TimelineEntry {
    let date: Date
    let habits: [WidgetHabit]
}

struct RippleProvider: TimelineProvider {
    func placeholder(in context: Context) -> RippleEntry {
        RippleEntry(date: Date(), habits: [])
    }
    func getSnapshot(in context: Context, completion: @escaping (RippleEntry) -> Void) {
        completion(RippleEntry(date: Date(), habits: WidgetDataStore.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<RippleEntry>) -> Void) {
        // Refresh policy: hourly — matches daily targets and streak midnight
        // rollover without abusing the system budget.
        let next = Calendar.current.date(byAdding: .minute, value: 60, to: Date())!
        let timeline = Timeline(
            entries: [RippleEntry(date: Date(), habits: WidgetDataStore.load())],
            policy: .after(next)
        )
        completion(timeline)
    }
}

// MARK: - 1. Habits 4×2 — multiple progress rings

struct HabitsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RippleEntry

    var body: some View {
        let habits = entry.habits.prefix(4)
        if habits.isEmpty {
            emptyState
        } else {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Array(habits)) { habit in
                    VStack(spacing: 4) {
                        ZStack {
                            Circle().stroke(Color(hex: habit.colorHex).opacity(0.2), lineWidth: 4)
                            Circle()
                                .trim(from: 0, to: fraction(habit))
                                .stroke(Color(hex: habit.colorHex), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text(habit.icon).font(.system(size: 13))
                        }
                        .frame(width: 34, height: 34)
                        Text(habit.name)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            .padding(10)
            .widgetURL(deepLink())
        }
    }

    private func fraction(_ habit: WidgetHabit) -> CGFloat {
        habit.dailyTarget <= 0 ? (habit.isComplete ? 1 : 0.5) : CGFloat(min(habit.todayCount / habit.dailyTarget, 1))
    }

    private func deepLink() -> URL { URL(string: "ripple://today")! }

    private var emptyState: some View {
        VStack(spacing: 4) {
            Text("🌊").font(.system(size: 22))
            Text("Open Ripple to plant habits")
                .font(.system(size: 11))
                .multilineTextAlignment(.center)
        }
    }
}

// MARK: - 2. Single Habit 2×2 (configurable)

struct SingleHabitEntry: TimelineEntry {
    let date: Date
    let habit: WidgetHabit?
}

struct SingleHabitProvider: IntentTimelineProvider {
    func placeholder(in context: Context) -> SingleHabitEntry {
        SingleHabitEntry(date: Date(), habit: WidgetDataStore.load().first)
    }
    func getSnapshot(for configuration: SingleHabitIntent, in context: Context, completion: @escaping (SingleHabitEntry) -> Void) {
        completion(SingleHabitEntry(date: Date(), habit: pick(configuration)))
    }
    func getTimeline(for configuration: SingleHabitIntent, in context: Context, completion: @escaping (Timeline<SingleHabitEntry>) -> Void) {
        let entry = SingleHabitEntry(date: Date(), habit: pick(configuration))
        let next = Calendar.current.date(byAdding: .minute, value: 60, to: Date())!
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
    private func pick(_ config: SingleHabitIntent) -> WidgetHabit? {
        let all = WidgetDataStore.load()
        guard let wanted = config.habit?.id else { return all.first }
        return all.first { $0.id == wanted } ?? all.first
    }
}

struct SingleHabitWidgetView: View {
    let entry: SingleHabitEntry

    var body: some View {
        if let habit = entry.habit {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(habit.icon).font(.system(size: 18))
                    Text(habit.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                }
                Spacer()
                Text(habit.isComplete ? "Done today" : "\(Int(habit.todayCount)) / \(Int(habit.dailyTarget))")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color(hex: habit.colorHex))
            }
            .padding(12)
        } else {
            Text("Choose a habit in the widget settings.")
                .font(.system(size: 11))
        }
    }
}

// MARK: - 3. Streak widget

struct StreakWidgetView: View {
    let entry: RippleEntry

    var body: some View {
        let best = entry.habits.max { $0.streak < $1.streak }
        if let habit = best, habit.streak > 0 {
            VStack(spacing: 2) {
                Text(habit.icon)
                Text("\(habit.streak)")
                    .font(.system(size: 28, weight: .heavy))
                    .foregroundStyle(Color(hex: habit.colorHex))
                Text("day streak")
                    .font(.system(size: 11))
            }
        } else {
            VStack(spacing: 4) {
                Text("🌊")
                Text("Start a streak")
                    .font(.system(size: 11))
            }
        }
    }
}

// MARK: - 4. Heatmap widget

struct HeatmapWidgetView: View {
    let entry: RippleEntry

    var body: some View {
        let columns = Array(repeating: GridItem(.fixed(8), spacing: 2), count: 7)
        VStack(alignment: .leading, spacing: 4) {
            if let habit = entry.habits.first {
                HStack {
                    Text(habit.icon)
                    Text(habit.name).font(.system(size: 11, weight: .semibold))
                }
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(habit.weekSatisfied, id: \.self) { done in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(done ? Color(hex: habit.colorHex) : Color.gray.opacity(0.25))
                            .frame(width: 8, height: 8)
                    }
                }
            } else {
                Text("No data yet").font(.system(size: 11))
            }
        }
        .padding(10)
    }
}

// MARK: - 5. Quick Tick — INTERACTIVE one-tap logging (App Intent button)

struct QuickTickWidgetView: View {
    let entry: RippleEntry

    var body: some View {
        VStack(spacing: 6) {
            ForEach(entry.habits.prefix(3)) { habit in
                Button(intent: QuickTickIntent(habit: HabitEntity(id: habit.id, name: habit.name, icon: habit.icon))) {
                    HStack {
                        Text(habit.icon)
                        Text(habit.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer()
                        Image(systemName: habit.isComplete ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(Color(hex: habit.colorHex))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(hex: habit.colorHex).opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(8)
    }
}

// MARK: - Widget bundle (families registered)

@main
struct RippleWidgetBundle: WidgetBundle {
    var body: some Widget {
        HabitsWidget()       // 4×2 list of rings
        SingleHabitWidget()  // 2×2 configurable
        StreakWidget()       // systemSmall streak
        HeatmapWidget()      // systemSmall heatmap
        QuickTickWidget()    // interactive one-tap logging
    }
}

struct HabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ripple.habits", provider: RippleProvider()) { entry in
            HabitsWidgetView(entry: entry)
        }
        .configurationDisplayName("Habits")
        .description("Progress rings for your habits.")
        .supportedFamilies([.systemMedium])
    }
}

struct SingleHabitWidget: Widget {
    var body: some WidgetConfiguration {
        IntentConfiguration(
            kind: "ripple.singleHabit",
            intent: SingleHabitIntent.self,
            provider: SingleHabitProvider()
        ) { entry in
            SingleHabitWidgetView(entry: entry)
        }
        .configurationDisplayName("Single Habit")
        .description("One habit's progress at a glance.")
        .supportedFamilies([.systemSmall])
    }
}

struct StreakWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ripple.streak", provider: RippleProvider()) { entry in
            StreakWidgetView(entry: entry)
        }
        .configurationDisplayName("Streak")
        .description("Your longest current streak.")
        .supportedFamilies([.systemSmall, .systemInline])
    }
}

struct HeatmapWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ripple.heatmap", provider: RippleProvider()) { entry in
            HeatmapWidgetView(entry: entry)
        }
        .configurationDisplayName("Heatmap")
        .description("Last seven days of activity.")
        .supportedFamilies([.systemSmall])
    }
}

struct QuickTickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ripple.quicktick", provider: RippleProvider()) { entry in
            QuickTickWidgetView(entry: entry)
        }
        .configurationDisplayName("Quick Tick")
        .description("Tap a habit to check in instantly.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Configuration intent (Single Habit 2×2)

struct SingleHabitIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Choose habit"
    static var description = IntentDescription? = nil

    @Parameter(title: "Habit")
    var habit: RippleHabitAppEntity?
}

// Widget-target AppEntity (extension-safe: decodes from snapshot, no store IO)
struct RippleHabitAppEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Habit"
    static let defaultQuery = RippleHabitQuery()

    let id: UUID
    let name: String
    let icon: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(icon) \(name)")
    }
}

struct RippleHabitQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [RippleHabitAppEntity] {
        WidgetDataStore.load()
            .filter { identifiers.contains($0.id) }
            .map { RippleHabitAppEntity(id: $0.id, name: $0.name, icon: $0.icon) }
    }
    func suggestedEntities() async throws -> [RippleHabitAppEntity] {
        WidgetDataStore.load()
            .map { RippleHabitAppEntity(id: $0.id, name: $0.name, icon: $0.icon) }
    }
}

// MARK: - Snapshot writer (app side — writes the shared payload)

/// Lives in the app target; referenced by DependencyContainer. After any
/// check-in, the app serializes the five-widget payload into the group store.
public enum WidgetSnapshotWriter {
    @MainActor
    public static func write(habits: [Habit], goals: GoalEngine, streaks: StreakEngine) {
        let calendar = Calendar.current
        let payload: [WidgetHabit] = habits.map { habit in
            let progress = goals.progress(habit: habit, goalType: .daily, logs: habit.logs)
            let streak = habit.schedule.map {
                streaks.evaluate(habit: habit, schedule: $0, logs: habit.logs).current
            } ?? 0
            let week = (0..<7).reversed().map { offset in
                calendar.date(byAdding: .day, value: -offset, to: Date())
                    .map { goals.isDaySatisfied(habit: habit, dayKey: DayKey.from($0, calendar: calendar), logs: habit.logs) }
                    ?? false
            }
            return WidgetHabit(
                id: habit.id, name: habit.name, icon: habit.icon,
                colorHex: RippleCatalog.CardColor(rawValue: habit.colorKey)?.hex ?? "#2DD4BF",
                todayCount: progress.value, dailyTarget: progress.target,
                isComplete: progress.isComplete,
                streak: streak, weekSatisfied: week
            )
        }
        guard let url = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: "group.ripple.shared")?
            .appendingPathComponent("widget-snapshot.json"),
              let data = try? JSONEncoder().encode(payload)
        else { return }
        try? data.write(to: url, options: .atomic)
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}
