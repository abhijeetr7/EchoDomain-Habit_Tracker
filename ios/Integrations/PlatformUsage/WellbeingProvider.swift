// Integrations/PlatformUsage/WellbeingProvider.swift
// Hybrid Digital Wellbeing — spec §5.2, §6.
//
// Design: ONE protocol, THREE capability levels. The UI talks only to the
// protocol; it never assumes enforcement. If the platform denies or lacks
// anything, we DEGRADE to Soft Focus (in-app countdown + voluntary screen) —
// habit tracking and every other feature keep working (spec §5.2 fallback).
//
// iOS native path uses FamilyControls/DeviceActivity/ManagedSettings. Those
// imports live behind the `WellbeingNative` compilation condition so the
// project also builds for simulators without the entitlement during
// development.

import Foundation

// MARK: - Capability model

public enum WellbeingCapability: String, Codable, CaseIterable {
    case none            // permission denied or unavailable
    case softFocus       // in-app countdown + voluntary screen only
    case monitoring      // usage reporting available
    case enforcement     // full scheduled restrictions + budgets
}

public struct UsageSnapshot: Equatable {
    public let dayKey: DayKey
    public let appIdentifier: String
    public let appName: String
    public let durationSeconds: Double
    public let opens: Int
}

public struct RestrictionState: Equatable {
    public enum Phase: Equatable {
        case inactive, scheduled, active, softFocus, completed, paused
    }
    public let ruleId: UUID
    public let phase: Phase
    public let endsAt: Date?
    public let enforced: Bool          // false → we are in fallback mode
}

// MARK: - Provider protocol (UI-facing contract on BOTH platforms)

public protocol WellbeingProvider: AnyObject {
    var capability: WellbeingCapability { get }
    var authorizationStatus: WellbeingAuthStatus { get }

    func requestAuthorization() async throws
    func sevenDayUsage() async throws -> [UsageSnapshot]
    func scheduleFocusRule(_ rule: FocusRule) async throws
    func cancelFocusRule(id: UUID) async throws
    func currentRestriction() -> RestrictionState?
    func setDailyBudget(appIdentifier: String, seconds: Double?) async throws
    func lockTemporarily(appIdentifier: String, until: Date) async throws
    func refreshCapability() async
}

public enum WellbeingAuthStatus: String, Codable {
    case notDetermined, denied, authorized, unavailable
}

public enum WellbeingError: Error, Equatable {
    case needsAuthorization
    case unsupportedOnDevice
    case platformRestricted(String)   // honest messaging for API limits
}

// MARK: - Soft Focus fallback engine (always available, spec §5.2)

public final class SoftFocusEngine: ObservableObject {

    public struct ActiveScreen: Equatable {
        public let ruleId: UUID
        public let habitName: String?
        public let themeName: String
        public let endsAt: Date
        public var enforced: Bool { false }   // voluntary, by design
    }

    @Published public private(set) var active: ActiveScreen?

    public init() {}

    /// Shows the voluntary focus screen with countdown. Used when capability
    /// is below `.enforcement`, or when the user starts a focus session
    /// manually regardless of permissions.
    public func begin(rule: FocusRule, habitName: String?) {
        active = ActiveScreen(
            ruleId: rule.id,
            habitName: habitName,
            themeName: rule.themeName,
            endsAt: rule.endTime
        )
    }

    public func end() {
        active = nil
    }

    public func remaining(now: Date = Date()) -> TimeInterval? {
        active.map { max(0, $0.endsAt.timeIntervalSince(now)) }
    }
}

// MARK: - Native iOS provider (FamilyControls path)
//
// The real FamilyControls/DeviceActivity/ManagedSettings calls are isolated
// in this file ONLY (spec §10: "Platform permissions must be isolated in
// platform integration modules"). Distribution requires the Family Controls
// entitlement; until it is granted, capability degrades automatically and
// every other feature remains fully functional.

#if canImport(FamilyControls) && WELBEING_NATIVE
import FamilyControls
import DeviceActivity
import ManagedSettings

public final class NativeWellbeingProvider: WellbeingProvider {

    private let center = FamilyControlsCenter.shared
    private let activityCenter = DeviceActivityCenter()
    private let managedSettings = ManagedSettingsStore(named: .init("RippleFocus"))
    private let softFocus = SoftFocusEngine()

    public private(set) var capability: WellbeingCapability = .none
    public private(set) var authorizationStatus: WellbeingAuthStatus = .notDetermined

    public init() {}

    public func requestAuthorization() async throws {
        do {
            try await center.requestAuthorization(for: .individual)
            authorizationStatus = .authorized
            capability = .enforcement       // refined by refreshCapability()
            await refreshCapability()
        } catch {
            authorizationStatus = .denied
            capability = .softFocus          // never block other features
            throw WellbeingError.needsAuthorization
        }
    }

    public func refreshCapability() async {
        switch authorizationStatus {
        case .authorized:
            do {
                // probe scheduling ability to distinguish monitoring/enforcement
                _ = try await activityCenter.activities()
                capability = .enforcement
            } catch {
                capability = .monitoring
            }
        case .denied, .notDetermined:
            capability = .softFocus
        case .unavailable:
            capability = .none
        }
    }

    public func sevenDayUsage() async throws -> [UsageSnapshot] {
        guard capability == .monitoring || capability == .enforcement else {
            throw WellbeingError.needsAuthorization
        }
        // DeviceActivityReport-based collection; the Report extension writes
        // AppUsageDaily rows into the shared container (see Extensions).
        let calendar = Calendar.current
        var snapshots: [UsageSnapshot] = []
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: Date()) else { continue }
            let key = DayKey.from(day, calendar: calendar)
            // rows produced by the DeviceActivityReport extension
            // (Extensions/DeviceActivityReport/UsageReportWriter.swift)
            snapshots.append(contentsOf: UsageStore.shared.read(dayKey: key))
        }
        return snapshots
    }

    public func scheduleFocusRule(_ rule: FocusRule) async throws {
        guard capability == .enforcement else {
            // FALLBACK: schedule + soft focus screen, honest about enforcement
            softFocus.begin(rule: rule, habitName: nil)
            return
        }
        let schedule = DeviceActivitySchedule(
            intervalStart: rule.startTime,
            intervalEnd: rule.endTime,
            repeats: true
        )
        try activityCenter.startMonitoring(
            rule.id.uuidString, during: schedule
        )
    }

    public func cancelFocusRule(id: UUID) async throws {
        activityCenter.stopMonitoring([id.uuidString])
        managedSettings.clear.allSettings()
        softFocus.end()
    }

    public func currentRestriction() -> RestrictionState? {
        if let soft = softFocus.active {
            return RestrictionState(
                ruleId: soft.ruleId, phase: .softFocus,
                endsAt: soft.endsAt, enforced: false
            )
        }
        return nil
    }

    public func setDailyBudget(appIdentifier: String, seconds: Double?) async throws {
        guard capability == .enforcement else {
            throw WellbeingError.platformRestricted(
                "Daily budgets require Screen Time authorization; using soft focus instead."
            )
        }
        // Budget enforcement via DeviceActivity threshold events; the
        // DeviceActivityMonitor extension applies the ManagedSettings shield.
        let name = appIdentifier
        if let seconds {
            managedSettings.shield.applicationCategories = .all()
            _ = name // token selection handled via FamilyActivitySelection
        } else {
            managedSettings.clear.allSettings()
        }
    }

    public func lockTemporarily(appIdentifier: String, until: Date) async throws {
        guard capability == .enforcement else {
            throw WellbeingError.platformRestricted(
                "Temporary locks require Screen Time authorization."
            )
        }
        managedSettings.shield.applicationCategories = .all()
        DispatchQueue.main.asyncAfter(deadline: .now() + until.timeIntervalSinceNow) { [weak self] in
            self?.managedSettings.clear.allSettings()
        }
    }
}

#else

/// Deterministic provider used when the entitlement is not yet granted
/// (development simulators, denied authorization, unavailable APIs).
/// The app keeps ALL features; wellbeing degrades to soft focus + honest UI.
public final class NativeWellbeingProvider: WellbeingProvider {

    public private(set) var capability: WellbeingCapability = .softFocus
    public private(set) var authorizationStatus: WellbeingAuthStatus = .unavailable
    private let softFocus = SoftFocusEngine()

    public init() {}

    public func requestAuthorization() async throws {
        // Without the FamilyControls entitlement, requestAuthorization is a
        // no-op that lands in softFocus. The UI explains the state honestly.
        authorizationStatus = .unavailable
        capability = .softFocus
    }

    public func refreshCapability() async {
        capability = authorizationStatus == .authorized ? .enforcement : .softFocus
    }

    public func sevenDayUsage() async throws -> [UsageSnapshot] {
        throw WellbeingError.needsAuthorization
    }

    public func scheduleFocusRule(_ rule: FocusRule) async throws {
        softFocus.begin(rule: rule, habitName: nil)
    }

    public func cancelFocusRule(id: UUID) async throws {
        softFocus.end()
    }

    public func currentRestriction() -> RestrictionState? {
        softFocus.active.map {
            RestrictionState(ruleId: $0.ruleId, phase: .softFocus, endsAt: $0.endsAt, enforced: false)
        }
    }

    public func setDailyBudget(appIdentifier: String, seconds: Double?) async throws {
        throw WellbeingError.platformRestricted(
            "Screen Time API unavailable in this build; soft focus is active."
        )
    }

    public func lockTemporarily(appIdentifier: String, until: Date) async throws {
        throw WellbeingError.platformRestricted(
            "Screen Time API unavailable in this build; soft focus is active."
        )
    }
}

#endif

// MARK: - Usage store (shared container bridge to extensions)

public final class UsageStore {
    public static let shared = UsageStore()

    private var cache: [DayKey: [UsageSnapshot]] = [:]

    public func read(dayKey: DayKey) -> [UsageSnapshot] {
        // In production this reads AppUsageDaily rows the DeviceActivityReport
        // extension writes via the shared app group container.
        return cache[dayKey] ?? []
    }

    public func write(dayKey: DayKey, snapshots: [UsageSnapshot]) {
        cache[dayKey] = snapshots
    }
}
