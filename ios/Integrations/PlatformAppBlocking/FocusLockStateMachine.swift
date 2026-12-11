// Integrations/PlatformAppBlocking/FocusLockStateMachine.swift
// Focus Lock state machine — spec §6.1. Persisted states so a restart or
// device reboot never yields an inconsistent session status.
//
//   Inactive ── schedule configured ──▶ Scheduled
//   Scheduled ── start reached ──▶ Active (enforcement available)
//   Scheduled/Active ── enforcement unavailable ──▶ SoftFocus (fallback)
//   Active/SoftFocus ── end reached ──▶ Completed
//   Active/SoftFocus ── user pauses ──▶ Paused ── resume ──▶ back
//
// "Restricted" is the enforcement-applied sub-state of Active.

import Foundation

public enum FocusLockPhase: String, Codable, CaseIterable {
    case inactive, scheduled, active, restricted, softFocus, completed, paused
}

public struct FocusLockState: Codable, Equatable {
    public let ruleId: UUID
    public let phase: FocusLockPhase
    public let startedAt: Date?
    public let endsAt: Date?
    public let pausedAt: Date?
    public let enforced: Bool          // false → voluntary soft focus
    public let updatedAt: Date
}

public final class FocusLockStateMachine {

    private let calendar: Calendar

    public init(calendar: Calendar = .current) { self.calendar = calendar }

    /// Pure transition evaluation — persistence happens in the store layer.
    public func evaluate(
        rule: FocusRule,
        now: Date = Date(),
        enforcementAvailable: Bool,
        paused: Bool
    ) -> FocusLockState {
        let inWindow = isInsideWindow(rule, now: now)
        let weekday = calendar.component(.weekday, from: now)
        let dayApplies = rule.weekdays.isEmpty || rule.weekdays.contains(weekday)

        // window ended since the last evaluation → completed
        if !inWindow || !dayApplies {
            return FocusLockState(
                ruleId: rule.id, phase: rule.enabled ? .completed : .inactive,
                startedAt: nil, endsAt: nil, pausedAt: nil,
                enforced: false, updatedAt: now
            )
        }

        if paused {
            return FocusLockState(
                ruleId: rule.id, phase: .paused,
                startedAt: nil, endsAt: endTimeToday(rule, now: now), pausedAt: now,
                enforced: false, updatedAt: now
            )
        }

        let ends = endTimeToday(rule, now: now)
        if rule.enabled {
            let phase: FocusLockPhase = enforcementAvailable ? .active : .softFocus
            return FocusLockState(
                ruleId: rule.id, phase: phase,
                startedAt: startTimeToday(rule, now: now), endsAt: ends,
                pausedAt: nil,
                enforced: enforcementAvailable, updatedAt: now
            )
        }
        return FocusLockState(
            ruleId: rule.id, phase: .scheduled,
            startedAt: nil, endsAt: ends, pausedAt: nil,
            enforced: false, updatedAt: now
        )
    }

    // MARK: Window math (time-of-day across midnight windows) -------------

    private func isInsideWindow(_ rule: FocusRule, now: Date) -> Bool {
        let start = minutes(rule.startTime)
        let end = minutes(rule.endTime)
        let current = minutes(now)
        if start <= end {
            return current >= start && current < end
        } else {
            // overnight window (e.g. 22:00–06:00)
            return current >= start || current < end
        }
    }

    private func startTimeToday(_ rule: FocusRule, now: Date) -> Date? {
        date(atMinutes: minutes(rule.startTime), around: now)
    }
    private func endTimeToday(_ rule: FocusRule, now: Date) -> Date? {
        let endMin = minutes(rule.endTime)
        let startMin = minutes(rule.startTime)
        let base = endMin <= startMin ? calendar.date(byAdding: .day, value: 1, to: now)! : now
        return date(atMinutes: endMin, around: base)
    }

    private func minutes(_ date: Date) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private func date(atMinutes minutes: Int, around reference: Date) -> Date? {
        var comps = DateComponents()
        comps.hour = minutes / 60
        comps.minute = minutes % 60
        let dayStart = calendar.startOfDay(for: reference)
        return calendar.date(byAdding: comps, to: dayStart)
    }
}
