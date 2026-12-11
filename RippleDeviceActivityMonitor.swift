// Extensions/DeviceActivityMonitor/RippleDeviceActivityMonitor.swift
// Screen Time extension targets (spec §5.2):
//   - DeviceActivityMonitor: reacts to schedule starts/stops + budget events,
//     applies ManagedSettings shields.
//   - DeviceActivityReport: writes usage into the shared store (7-day chart).
//   - ShieldConfiguration / ShieldAction: themed lock screen (9 themes),
//     honest copy, no shaming.
// NOTE: these targets require the Family Controls + DeviceActivity
// entitlements from Apple for distribution (spec §5.2 boundary). The main
// app degrades to soft focus without them.

import Foundation
import DeviceActivity
import ManagedSettings
import UserNotifications

// MARK: - Monitor

class RippleDeviceActivityMonitor: DeviceActivityMonitor {

    private let settingsStore = ManagedSettingsStore(named: .init("RippleFocus"))

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        applyShield(reason: "Focus schedule started")
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
        settingsStore.clear.allSettings()
        notify(title: "Focus window complete",
               body: "Your scheduled focus finished. The pond is calm.")
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, for: activity)
        // Daily budget reached — shield the selection until midnight.
        applyShield(reason: "Daily app budget reached")
        notify(title: "Daily budget reached",
               body: "You hit the budget you set. It resets tomorrow.")
    }

    private func applyShield(reason: String) {
        // The selection tokens were stored by the app when the rule was saved;
        // reapply the full shield set.
        let defaults = UserDefaults(suiteName: "group.ripple.shared")
        settingsStore.shield.applicationCategories = .all()
        defaults?.set(reason, forKey: "lastShieldReason")
    }

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(
                identifier: UUID().uuidString, content: content, trigger: nil
            )
        )
    }
}

// MARK: - Report extension (writes usage rows into the shared store)

import DeviceActivityReports

struct RippleUsageReport: DeviceActivityReportExtension {

    func makeReport(configuration: RippleReportConfiguration) -> DeviceActivityReportScene {
        DeviceActivityReportScene { context in
            Text("Usage data flows into Ripple's seven-day report.")
        }
    }

    /// Raw segment writer: persists totals into the app-group store so the
    /// main app's Screen Time report can chart them offline.
    func render(context: DeviceActivityReportContext) {
        let store = UsageReportStore.shared
        for segment in context.segments {
            let dayKey = DayKey.from(segment.startDate, calendar: .current)
            store.upsert(dayKey: dayKey) { existing in
                existing ?? [:]
            }
            store.add(
                dayKey: dayKey,
                app: segment.lastestApplication ?? "unknown",
                seconds: segment.totalActivityDuration
            )
        }
    }
}

struct RippleReportConfiguration: DeviceActivityReportConfiguration {
    var includeAllDevices: Bool = false
}

/// Tiny JSON-backed store in the app-group container shared with the main app.
final class UsageReportStore {
    static let shared = UsageReportStore()
    private let url: URL?

    init() {
        url = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: "group.ripple.shared")?
            .appendingPathComponent("usage-report.json")
    }

    func upsert(dayKey: DayKey, _ mutate: (inout [String: Double]) -> Void) {
        var data = read()
        var day = data[dayKey] ?? [:]
        mutate(&day)
        data[dayKey] = day
        write(data)
    }

    func add(dayKey: DayKey, app: String, seconds: TimeInterval) {
        upsert(dayKey: dayKey) { $0[app, default: 0] += seconds }
    }

    func read() -> [DayKey: [String: Double]] {
        guard let url, let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: Double]].self, from: data))
            .map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key, $0.value) }) } ?? [:]
    }

    private func write(_ data: [DayKey: [String: Double]]) {
        guard let url,
              let encodable = try? JSONEncoder().encode(data)
        else { return }
        try? encodable.write(to: url, options: .atomic)
    }
}
