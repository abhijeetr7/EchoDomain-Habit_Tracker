// RippleCore/Intents/RippleIntents.swift
// App Intents — Siri, Shortcuts, Spotlight integration (spec: widgets &
// OS integrations; "Record supported check-ins directly from widgets").
// Interactive widgets call QuickTickIntent directly; the system refreshes
// the timeline after a successful perform() (spec §8).

import Foundation
import AppIntents
import SwiftUI
import SwiftData

// MARK: - Quick Tick (one-tap logging from widgets + Siri + Shortcuts)

public struct QuickTickIntent: AppIntent {
    public static let title: LocalizedStringResource = "Check in habit"
    public static let description = IntentDescription(
        "Records one check-in for the chosen habit. Works from widgets, Siri and Shortcuts."
    )
    public static let openAppWhenRun = false

    @Parameter(title: "Habit")
    public var habit: HabitEntity

    public init() {}
    public init(habit: HabitEntity) { self.habit = habit }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let logId = try QuickTickPerformer.tick(habitId: habit.id)
        if let logId {
            // after a successful widget action the system refreshes timelines
            WidgetCenterBridge.reload()
            return .result(dialog: "Checked in. \(logId != nil ? "" : "")Keep the ripples going.")
        } else {
            return .result(dialog: "Couldn't check in — the habit may be archived.")
        }
    }
}

/// Shared perform target so the widget, watch and Siri run identical code.
public enum QuickTickPerformer {
    @MainActor
    public static func tick(habitId: UUID) -> UUID? {
        // Widgets run in-process; the app group container gives the same store.
        guard let container = try? DependencyContainer(),
              let habit = fetchHabit(id: habitId, context: container.mainContext)
        else { return nil }
        do {
            let result = try container.logging.checkIn(
                habit: habit, context: container.mainContext
            )
            container.notifications.refreshWidgets()
            return result.logId
        } catch { return nil }
    }

    @MainActor
    static func fetchHabit(id: UUID, context: ModelContext) -> Habit? {
        let descriptor = FetchDescriptor<Habit>(predicate: #Predicate { $0.id == id })
        return (try? context.fetch(descriptor))?.first
    }
}

// MARK: - Undo check-in intent

public struct UndoCheckInIntent: AppIntent {
    public static let title: LocalizedStringResource = "Undo last check-in"
    public static let description = IntentDescription("Removes the latest check-in for a habit.")
    public static let openAppWhenRun = false

    @Parameter(title: "Habit")
    public var habit: HabitEntity

    public init() {}
    public init(habit: HabitEntity) { self.habit = habit }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let container = try? DependencyContainer(),
              let habit = QuickTickPerformer.fetchHabit(id: habit.id, context: container.mainContext)
        else { return .result(dialog: "Habit not found.") }
        _ = container.logging.undoLatest(habit: habit, context: container.mainContext)
        WidgetCenterBridge.reload()
        return .result(dialog: "Last check-in removed.")
    }
}

// MARK: - Habit entity (AppEntity backed by the local store)

public struct HabitEntity: AppEntity {
    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Habit"
    public static let defaultQuery = HabitQuery()

    public let id: UUID
    public var name: String
    public var icon: String

    public struct HabitEntityView: EntityStringQuery {
        public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Habit"
        public init() {}
        @MainActor
        public func entities(for identifiers: [UUID]) async throws -> [HabitEntity] {
            identifiers.compactMap { id in
                AppEntityBridge.habit(id: id).map { HabitEntity(id: id, name: $0.name, icon: $0.icon) }
            }
        }
        @MainActor
        public func entities(matching string: String) async throws -> [HabitEntity] {
            AppEntityBridge.allHabits()
                .filter { $0.name.localizedCaseInsensitiveContains(string) }
                .map { HabitEntity(id: $0.id, name: $0.name, icon: $0.icon) }
        }
        @MainActor
        public func suggestedEntities() async throws -> [HabitEntity] {
            AppEntityBridge.allHabits()
                .map { HabitEntity(id: $0.id, name: $0.name, icon: $0.icon) }
        }
    }

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(icon) \(name)")
    }
}

public struct HabitQuery: EntityQuery {
    public init() {}

    @MainActor
    public func entities(for identifiers: [UUID]) async throws -> [HabitEntity] {
        identifiers.compactMap { id in
            AppEntityBridge.habit(id: id).map { HabitEntity(id: id, name: $0.name, icon: $0.icon) }
        }
    }

    @MainActor
    public func suggestedEntities() async throws -> [HabitEntity] {
        AppEntityBridge.allHabits().map { HabitEntity(id: $0.id, name: $0.name, icon: $0.icon) }
    }

    @MainActor
    public func entities(matching string: String) async throws -> [HabitEntity] {
        AppEntityBridge.allHabits()
            .filter { $0.name.localizedCaseInsensitiveContains(string) }
            .map { HabitEntity(id: $0.id, name: $0.name, icon: $0.icon) }
    }
}

/// Reads habits through the app-group store for the extension process.
public enum AppEntityBridge {
    @MainActor
    public static func allHabits() -> [(id: UUID, name: String, icon: String)] {
        guard let container = try? DependencyContainer() else { return [] }
        let descriptor = FetchDescriptor<Habit>(
            predicate: #Predicate { $0.statusRaw == "active" },
            sortBy: [SortDescriptor(\.position)]
        )
        return ((try? container.mainContext.fetch(descriptor)) ?? [])
            .map { ($0.id, $0.name, $0.icon) }
    }

    @MainActor
    public static func habit(id: UUID) -> (id: UUID, name: String, icon: String)? {
        guard let container = try? DependencyContainer(),
              let habit = QuickTickPerformer.fetchHabit(id: id, context: container.mainContext)
        else { return nil }
        return (habit.id, habit.name, habit.icon)
    }
}

// WidgetCenter lives in WidgetKit; bridged so RippleCore stays UI-free.
public enum WidgetCenterBridge {
    public static func reload() {
        WidgetKitRelay.reload()
    }
}

#if canImport(WidgetKit)
import WidgetKit
enum WidgetKitRelay {
    static func reload() { WidgetCenter.shared.reloadAllTimelines() }
}
#else
enum WidgetKitRelay {
    static func reload() {}
}
#endif

// MARK: - Spotlight (CoreSpotlight indexing of habits)

import CoreSpotlight
import MobileCoreServices

public enum SpotlightIndexer {
    public static func index(habit: Habit) {
        let attributes = CSSearchableItemAttributeSet(contentType: .item)
        attributes.title = "\(habit.icon) \(habit.name)"
        attributes.contentDescription = "Ripple habit — check in from Spotlight."
        attributes.keywords = ["habit", habit.name, "Ripple", "streak"]

        let item = CSSearchableItem(
            uniqueIdentifier: "ripple.habit.\(habit.id.uuidString)",
            domainIdentifier: "ripple.habits",
            attributeSet: attributes
        )
        CSSearchableIndex.default().indexSearchableItems([item])
    }

    public static func remove(habit: Habit) {
        CSSearchableIndex.default().deleteSearchableItems(
            withIdentifiers: ["ripple.habit.\(habit.id.uuidString)"]
        )
    }

    /// Deep-link resolver: Spotlight taps navigate to the habit's detail.
    public static func habitId(fromIdentifier identifier: String) -> UUID? {
        guard identifier.hasPrefix("ripple.habit.") else { return nil }
        return UUID(uuidString: String(identifier.dropFirst("ripple.habit.".count)))
    }
}

// MARK: - App Shortcuts (zero-setup Siri phrases)

public struct RippleShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenTodayIntent(),
            phrases: [
                "Open \(.applicationName)",
                "Check my habits in \(.applicationName)",
            ],
            shortTitle: "Today",
            systemImageName: "drop.circle"
        )
    }
}

public struct OpenTodayIntent: AppIntent {
    public static let title: LocalizedStringResource = "Open Ripple"
    public static let description = IntentDescription("Opens Ripple on the Today dashboard.")
    public static let openAppWhenRun = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .openRippleToday, object: nil)
        return .result()
    }
}

public extension Notification.Name {
    static let openRippleToday = Notification.Name("ripple.openToday")
}
