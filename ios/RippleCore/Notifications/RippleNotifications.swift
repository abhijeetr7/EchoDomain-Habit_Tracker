// RippleCore/Notifications/RippleNotifications.swift
// Local notification scheduling (reminders + focus completion) and the
// widget refresh bridge. NO remote push, NO servers, NO analytics (spec §11).
// Notification previews stay private by default (no sensitive content).

import Foundation
import UserNotifications
import WidgetKit

public final class RippleNotificationScheduler {

    public static let reminderCategory = "ripple.reminder"
    public static let focusCompleteCategory = "ripple.focus"

    private let center = UNUserNotificationCenter.current()

    public init() {}

    // MARK: Authorization (requested only when the user enables reminders)

    public func applyAuthorization(_ enabled: Bool) {
        guard enabled else {
            center.removeAllPendingNotificationRequests()
            return
        }
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    // MARK: Habit reminders

    /// Schedules one local notification per habit reminder. Identifiers are
    /// stable (habit UUID) so re-scheduling replaces cleanly.
    public func scheduleHabitReminder(habitId: UUID, name: String, time: Date) {
        let content = UNMutableNotificationContent()
        content.title = name
        content.body = "A small ripple is waiting."   // no data leakage in preview
        content.categoryIdentifier = Self.reminderCategory
        content.sound = .default

        var date = Calendar.current.dateComponents([.hour, .minute], from: time)
        date.second = 0

        let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: true)
        let request = UNNotificationRequest(
            identifier: "habit-\(habitId.uuidString)", content: content, trigger: trigger
        )
        center.add(request)
    }

    public func cancelHabitReminder(habitId: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [
            "habit-\(habitId.uuidString)"
        ])
    }

    // MARK: Focus completion (spec §3.5 "Completion notification")

    public func scheduleFocusCompletion(sessionId: UUID, endsAt: Date) {
        let content = UNMutableNotificationContent()
        content.title = "Focus complete"
        content.body = "Your session finished. Well done."
        content.categoryIdentifier = Self.focusCompleteCategory

        let interval = endsAt.timeIntervalSinceNow
        guard interval > 1 else { return }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        center.add(UNNotificationRequest(
            identifier: "focus-\(sessionId.uuidString)", content: content, trigger: trigger
        ))
    }

    public func cancelFocusCompletion(sessionId: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [
            "focus-\(sessionId.uuidString)"
        ])
    }

    // MARK: Widgets (system-budgeted refresh — never promised instant)

    public func refreshWidgets() {
        // All five families reload from the shared repository; the system
        // decides the actual refresh moment (spec §8 "Widget architecture").
        WidgetCenter.shared.reloadAllTimelines()
    }
}
