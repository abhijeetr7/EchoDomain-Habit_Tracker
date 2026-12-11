// RippleCore/Domain/ReminderSuggestionEngine.swift
// Smart reminders — spec §3.4.
//
// Deterministic, local-only estimator:
// 1. Record completion timestamps (already in HabitLog.completedAt).
// 2. Compute habitual completion time-of-day.
// 3. Require >= 5 completions before suggesting anything.
// 4. Estimate preferred reminder = median completion time minus lead margin.
// 5. Recompute as patterns change (weighted: recent completions matter more).
// 6. Manual override always wins.
// 7. Nothing ever leaves the device.

import Foundation

public struct ReminderSuggestion: Equatable {
    public let hour: Int
    public let minute: Int
    public let confidence: Double      // 0…1 — spread-based
    public let sampleCount: Int
    public var timeString: String { String(format: "%02d:%02d", hour, minute) }
}

public final class ReminderSuggestionEngine {

    public static let minimumSamples = 5
    /// Suggest the reminder slightly before the habitual time so it prompts.
    public static let leadMarginMinutes = 15
    /// Completions older than this contribute with reduced weight.
    public static let recencyWindowDays = 60

    private let calendar: Calendar

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    /// Deterministic estimate from completion timestamps.
    /// Weighted circular median: recent logs weigh double inside the window.
    public func suggest(for logs: [HabitLog], now: Date = Date()) -> ReminderSuggestion? {
        let active = logs
            .filter { $0.deletedAt == nil }
            .sorted { $0.completedAt < $1.completedAt }

        guard active.count >= Self.minimumSamples else { return nil }

        let cutoff = now.addingTimeInterval(-Double(Self.recencyWindowDays) * 86_400)
        let minutesOfDay: [(value: Int, weight: Double)] = active.map { log in
            let comps = calendar.dateComponents([.hour, .minute], from: log.completedAt)
            let value = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            let weight = log.completedAt >= cutoff ? 2.0 : 1.0
            return (value, weight)
        }

        // Circular weighted median (habits can cross midnight).
        let median = circularWeightedMedian(minutesOfDay)

        // Confidence from circular spread (mean absolute deviation, capped).
        let deviation = circularMeanDeviation(minutesOfDay, around: median)
        let confidence = max(0, min(1, 1 - deviation / 90.0))

        let suggested = (median - Self.leadMarginMinutes + 1440) % 1440
        return ReminderSuggestion(
            hour: suggested / 60,
            minute: suggested % 60,
            confidence: confidence,
            sampleCount: active.count
        )
    }

    // MARK: Circular statistics --------------------------------------------

    private func circularWeightedMedian(_ samples: [(value: Int, weight: Double)]) -> Int {
        // Pick the rotation that splits the day at the biggest gap between
        // completion times, then take the weighted median on the unwrapped
        // line. This handles both "always 21:00" and "either 22:30 or 00:30".
        let sorted = samples.map { $0.value }.sorted()
        var bestGap = -1
        var bestRotation = 0
        for i in 0..<sorted.count {
            let a = sorted[i]
            let b = sorted[(i + 1) % sorted.count]
            let gap = b > a ? b - a : b + 1440 - a
            if gap > bestGap { bestGap = gap; bestRotation = b }
        }
        let unwrapped = samples.map { ($0.value - bestRotation + 1440) % 1440 }
            .sorted()
        let totalWeight = samples.reduce(0) { $0 + $1.weight }
        // rebuild weights aligned to unwrapped values
        let pairs = samples.map {
            (value: ($0.value - bestRotation + 1440) % 1440, weight: $0.weight)
        }.sorted { $0.value < $1.value }
        var acc = 0.0
        for pair in pairs {
            acc += pair.weight
            if acc >= totalWeight / 2 {
                return (pair.value + bestRotation) % 1440
            }
        }
        return (unwrapped[unwrapped.count / 2] + bestRotation) % 1440
    }

    private func circularMeanDeviation(
        _ samples: [(value: Int, weight: Double)], around center: Int
    ) -> Double {
        let totalWeight = samples.reduce(0) { $0 + $1.weight }
        let sum = samples.reduce(0.0) { acc, s in
            let diff = abs(s.value - center)
            let circular = min(diff, 1440 - diff)
            return acc + Double(circular) * s.weight
        }
        return totalWeight == 0 ? 720 : sum / totalWeight
    }
}

// MARK: - Habit stacking — spec §3.3 (Up Next)

public struct StackStep: Equatable, Identifiable {
    public let position: Int
    public let habitId: UUID
    public let habitName: String
    public let icon: String
    public let colorKey: String
    public enum StepState { case completed, upNext, upcoming, blocked }
    public let state: StepState

    public var id: Int { position }
}

public final class HabitStackingEngine {

    public init() {}

    /// Derives Up Next states for a stack given today's logs.
    /// The first incomplete step becomes Up Next; steps that require the
    /// previous one and follow an incomplete step are `blocked`.
    public func upNext(
        stack: HabitStack,
        items: [HabitStackItem],
        habitsById: [UUID: Habit],
        todayKey: DayKey
    ) -> [StackStep] {
        let ordered = items.sorted { $0.position < $1.position }
        var steps: [StackStep] = []
        var seenIncomplete = false

        for item in ordered {
            guard let habit = habitsById[item.habitId] else { continue }
            let doneToday = habit.logs.contains {
                $0.dayKey == todayKey && $0.deletedAt == nil
            }
            let state: StackStep.StepState
            if doneToday {
                state = .completed
            } else if !seenIncomplete {
                state = .upNext
                seenIncomplete = true
            } else if item.requiresPrevious {
                state = .blocked
            } else {
                state = .upcoming
            }
            steps.append(StackStep(
                position: item.position,
                habitId: habit.id,
                habitName: habit.name,
                icon: habit.icon,
                colorKey: habit.colorKey,
                state: state
            ))
        }
        return steps
    }

    /// The single Up Next habit, if any (drives the banner, spec §3.3).
    public func nextHabit(
        stack: HabitStack, items: [HabitStackItem],
        habitsById: [UUID: Habit], todayKey: DayKey
    ) -> Habit? {
        upNext(stack: stack, items: items, habitsById: habitsById, todayKey: todayKey)
            .first { $0.state == .upNext }
            .flatMap { habitsById[$0.habitId] }
    }
}

// MARK: - Focus session engine — spec §3.5

public enum FocusTimerEvent: Equatable {
    case started(sessionId: UUID, endsAt: Date)
    case paused(sessionId: UUID, at: Date)
    case resumed(sessionId: UUID, remaining: TimeInterval, at: Date)
    case cancelled(sessionId: UUID, at: Date)
    case completed(sessionId: UUID, at: Date, minutes: Double)
}

public final class FocusEngine {

    public static let presets: [Double] = [5, 10, 15, 20, 25, 30, 45]

    /// End-date-based countdown state. The timer NEVER assumes it runs in the
    /// background: every resume recomputes remaining time from the planned
    /// end date (spec §3.5 "reliable end-date-based countdown").
    public struct LiveSession: Equatable {
        public let id: UUID
        public let sceneCode: String
        public let plannedMinutes: Double
        public let plannedEnd: Date
        public var pausedAt: Date?
        public var accumulatedPause: TimeInterval

        public func remaining(now: Date) -> TimeInterval {
            if let pausedAt {
                return max(0, plannedEnd.timeIntervalSince(pausedAt) - accumulatedPause)
            }
            return max(0, plannedEnd.timeIntervalSince(now) - accumulatedPause)
        }
    }

    private var live: LiveSession?
    public private(set) var history: [FocusTimerEvent] = []

    public init() {}

    public func start(minutes: Double, sceneCode: String, habitId: UUID?) -> LiveSession {
        let session = LiveSession(
            id: UUID(), sceneCode: sceneCode,
            plannedMinutes: minutes, plannedEnd: Date().addingTimeInterval(minutes * 60),
            pausedAt: nil, accumulatedPause: 0
        )
        live = session
        history.append(.started(sessionId: session.id, endsAt: session.plannedEnd))
        return session
    }

    public func pause(now: Date = Date()) -> LiveSession? {
        guard var session = live, session.pausedAt == nil else { return live }
        session.pausedAt = now
        live = session
        history.append(.paused(sessionId: session.id, at: now))
        return session
    }

    public func resume(now: Date = Date()) -> LiveSession? {
        guard var session = live, let pausedAt = session.pausedAt else { return live }
        session.accumulatedPause += now.timeIntervalSince(pausedAt)
        session.pausedAt = nil
        live = session
        history.append(.resumed(
            sessionId: session.id, remaining: session.remaining(now: now), at: now
        ))
        return session
    }

    public func cancel(now: Date = Date()) -> FocusTimerEvent? {
        guard let session = live else { return nil }
        let event = FocusTimerEvent.cancelled(sessionId: session.id, at: now)
        history.append(event)
        live = nil
        return event
    }

    /// True when the session's planned end has passed → completion event.
    public func pollCompletion(now: Date = Date()) -> FocusTimerEvent? {
        guard let session = live, session.remaining(now: now) <= 0 else { return nil }
        let event = FocusTimerEvent.completed(
            sessionId: session.id, at: now, minutes: session.plannedMinutes
        )
        history.append(event)
        live = nil
        return event
    }

    public var current: LiveSession? { live }
}
