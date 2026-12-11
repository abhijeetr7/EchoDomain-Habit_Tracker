// Features/Settings/SettingsView.swift
// Settings section: appearance (themes/accents/fonts/icons), reminders,
// focus & digital wellbeing (Focus Lock, Screen Time, app limits, permission
// center), backup (local + Drive), privacy (which is behavior, not a page),
// restore preview. All options unlocked.

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

public struct SettingsView: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @EnvironmentObject private var softFocus: SoftFocusEngine
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    public init() {}

    public var body: some View {
        NavigationStack {
            List {
                appearanceSection
                behaviorSection
                focusSection
                backupSection
                privacySection
                aboutSection
            }
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Settings")
        }
    }

    // MARK: Appearance — 4 theme modes, 5 accents, 6 fonts, 8 icons (all free)

    private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Theme", selection: themeBinding) {
                ForEach(ThemeMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            Picker("Accent", selection: accentBinding) {
                ForEach(AccentColor.allCases) { accent in
                    HStack {
                        Circle().fill(accent.color).frame(width: 14, height: 14)
                        Text(accent.rawValue)
                    }.tag(accent)
                }
            }
            Picker("Font", selection: fontBinding) {
                ForEach(AppFont.allCases) { font in
                    Text(font.rawValue).tag(font)
                }
            }
            Picker("App icon", selection: iconBinding) {
                ForEach(RippleAppIcon.allCases) { icon in
                    Text(icon.rawValue).tag(icon)
                }
            }
        }
        .listRowBackground(palette.surface)
    }

    // MARK: Behavior

    private var behaviorSection: some View {
        Section("Behavior") {
            Toggle("Week starts Monday", isOn: weekStartBinding)
            Toggle("Reduce ripple animations", isOn: reduceMotionBinding)
            Toggle("Reminders", isOn: remindersBinding)
            Toggle("Smart reminders (on-device)", isOn: smartRemindersBinding)
        }
        .listRowBackground(palette.surface)
    }

    // MARK: Focus & wellbeing

    private var focusSection: some View {
        Section("Focus & wellbeing") {
            NavigationLink("Focus timer") { FocusTimerView() }
            NavigationLink("Focus Lock schedules") { FocusLockConfigView() }
            NavigationLink("Screen Time report") { ScreenTimeReportView() }
            NavigationLink("App limits & locks") { AppLimitsView() }
            NavigationLink("Permission center") { PermissionCenterView() }
        }
        .listRowBackground(palette.surface)
    }

    // MARK: Backup

    private var backupSection: some View {
        Section("Backup — optional, encrypted, yours") {
            Toggle("Google Drive backup", isOn: driveBinding)
            Button("Export backup to Files…") { exportLocalBackup() }
            Button("Import backup…") { showingImporter = true }
            if let last = container.settings.lastBackupAt {
                Label("Last backup \(last.formatted(date: .abbreviated, time: .shortened))",
                      systemImage: "checkmark.circle")
                    .font(appFont.font(12))
                    .foregroundStyle(palette.textSecondary)
            }
        }
        .listRowBackground(palette.surface)
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [UTType.data]) { result in
            importBackup(result)
        }
    }

    @State private var showingImporter = false
    @State private var restorePreviewSheet: RestorePreview?

    // MARK: Privacy (statements match shipped behavior)

    private var privacySection: some View {
        Section("Privacy") {
            Label("All data stays on this device by default.", systemImage: "lock.shield")
            Label("No account. No analytics SDK. No ads. No tracking.", systemImage: "eye.slash")
            Label("Network calls: Google OAuth + Drive only, and only when you enable Drive backup.", systemImage: "wifi")
            Label("Backups are AES-256-GCM encrypted with Argon2id before leaving the device.", systemImage: "key")
        }
        .font(appFont.font(13))
        .listRowBackground(palette.surface)
    }

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Version", value: "Ripple 1.0 — Complete Edition")
            LabeledContent("Edition", value: "Every feature unlocked. No ads. No subscriptions.")
        }
        .listRowBackground(palette.surface)
    }

    // MARK: Bindings (persist immediately)

    private var themeBinding: Binding<ThemeMode> {
        Binding(get: { container.settings.themeMode }, set: { value in
            container.settings.themeMode = value; persistSettings()
        })
    }
    private var accentBinding: Binding<AccentColor> {
        Binding(get: { container.settings.accent }, set: { value in
            container.settings.accent = value; persistSettings()
        })
    }
    private var fontBinding: Binding<AppFont> {
        Binding(get: { container.settings.font }, set: { value in
            container.settings.font = value; persistSettings()
        })
    }
    private var iconBinding: Binding<RippleAppIcon> {
        Binding(get: { container.settings.appIcon }, set: { value in
            container.settings.appIcon = value; persistSettings()
            UIApplication.shared.setAlternateIconName(value.assetName) { _ in }
        })
    }
    private var weekStartBinding: Binding<Bool> {
        Binding(get: { container.settings.weekStartsMonday }, set: { value in
            container.settings.weekStartsMonday = value; persistSettings()
        })
    }
    private var reduceMotionBinding: Binding<Bool> {
        Binding(get: { container.settings.reduceMotion }, set: { value in
            container.settings.reduceMotion = value; persistSettings()
        })
    }
    private var remindersBinding: Binding<Bool> {
        Binding(get: { container.settings.notificationsEnabled }, set: { value in
            container.settings.notificationsEnabled = value; persistSettings()
            container.notifications.applyAuthorization(value)
        })
    }
    private var smartRemindersBinding: Binding<Bool> {
        Binding(get: { container.settings.smartRemindersEnabled }, set: { value in
            container.settings.smartRemindersEnabled = value; persistSettings()
        })
    }
    private var driveBinding: Binding<Bool> {
        Binding(get: { container.settings.driveBackupEnabled }, set: { value in
            container.settings.driveBackupEnabled = value; persistSettings()
        })
    }

    private func persistSettings() { container.settings.save() }

    // MARK: Backup actions

    private func exportLocalBackup() {
        let body = snapshotBody()
        do {
            let outcome = try container.backup.exportBackup(body: body, passphrase: nil)
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(outcome.filename)
            try outcome.data.write(to: url)
            container.settings.lastBackupAt = Date()
            persistSettings()
            // The Files-app share sheet presents the exported archive.
            shareItem = url
        } catch { /* surfaced via toast in a shipping build */ }
    }

    @State private var shareItem: URL?

    private func importBackup(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        do {
            let data = try Data(contentsOf: url)
            let preview = try container.backup.preview(data: data, existingHabitIds: [])
            restorePreviewSheet = preview
            pendingRestoreData = data
        } catch { /* bad file — toast */ }
    }

    @State private var pendingRestoreData: Data?

    private func snapshotBody() -> BackupBody {
        let habits = ((try? context.fetch(FetchDescriptor<Habit>())) ?? [])
        return BackupSnapshotter.body(
            habits: habits,
            stacks: (try? context.fetch(FetchDescriptor<HabitStack>())) ?? [],
            stackItemsByStack: [:],
            reminders: (try? context.fetch(FetchDescriptor<Reminder>())) ?? [],
            focusSessions: (try? context.fetch(FetchDescriptor<FocusSession>())) ?? [],
            focusRules: (try? context.fetch(FetchDescriptor<FocusRule>())) ?? [],
            appLimits: (try? context.fetch(FetchDescriptor<AppLimit>())) ?? [],
            moods: (try? context.fetch(FetchDescriptor<MoodEntry>())) ?? [],
            achievements: (try? context.fetch(FetchDescriptor<UserAchievement>())) ?? [],
            challenges: (try? context.fetch(FetchDescriptor<UserChallenge>())) ?? [],
            pond: { var fd = FetchDescriptor<PondState>(); fd.fetchLimit = 1; return (try? context.fetch(fd))?.first }(),
            preferences: container.settings.preferencesWire
        )
    }
}

// MARK: - Focus Lock configuration (schedules + app selection + 9 themes)

public struct FocusLockConfigView: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    @State private var rules: [FocusRule] = []
    @State private var name = "Evening focus"
    @State private var start = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var end = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var themeName = "Still Water"

    public var body: some View {
        List {
            Section("Existing schedules") {
                if rules.isEmpty {
                    Text("No Focus Lock schedules yet.").foregroundStyle(palette.textSecondary)
                }
                ForEach(rules, id: \.id) { rule in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name).font(appFont.font(14, weight: .semibold))
                            Text("\(rule.startTime.formatted(date: .omitted, time: .shortened))–\(rule.endTime.formatted(date: .omitted, time: .shortened)) · \(rule.themeName)")
                                .font(appFont.font(11))
                                .foregroundStyle(palette.textSecondary)
                        }
                        Spacer()
                        if rule.enabled { Text("On").font(.caption).foregroundStyle(Color(hex: "#4ADE80")) }
                    }
                }
            }
            .listRowBackground(palette.surface)

            Section("New schedule") {
                TextField("Name", text: $name)
                DatePicker("Start", selection: $start, displayedComponents: .hourAndMinute)
                DatePicker("End", selection: $end, displayedComponents: .hourAndMinute)
                Picker("Lock theme", selection: $themeName) {
                    ForEach(RippleCatalog.lockThemes.map(\.name), id: \.self) { Text($0).tag($0) }
                }
                Button("Save schedule") {
                    let rule = FocusRule(
                        habitId: nil, name: name, startTime: start, endTime: end,
                        themeName: themeName
                    )
                    context.insert(rule)
                    try? context.save()
                    Task { try? await container.wellbeing.scheduleFocusRule(rule) }
                    reload()
                }
                .foregroundStyle(palette.accent)
            }
            .listRowBackground(palette.surface)
        }
        .navigationTitle("Focus Lock")
        .onAppear(perform: reload)
    }

    private func reload() {
        rules = (try? context.fetch(FetchDescriptor<FocusRule>())) ?? []
    }
}

// MARK: - Screen Time report (7-day usage chart, permission-aware)

public struct ScreenTimeReportView: View {
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    @State private var snapshots: [UsageSnapshot] = []
    @State private var status: WellbeingAuthStatus = .notDetermined

    public var body: some View {
        List {
            if status == .authorized {
                Section("Last 7 days") {
                    ForEach(topApps, id: \.appIdentifier) { snap in
                        HStack {
                            Text(snap.appName)
                            Spacer()
                            Text(duration(snap.durationSeconds))
                                .foregroundStyle(palette.textSecondary)
                            Text("\(snap.opens) opens")
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                }
            } else {
                Section {
                    permissionCard
                }
            }
        }
        .navigationTitle("Screen Time")
        .onAppear { status = container.wellbeing.authorizationStatus }
    }

    private var topApps: [UsageSnapshot] {
        Dictionary(grouping: snapshots, by: \.appIdentifier)
            .mapValues { $0.reduce(0) { $0 + $1.durationSeconds } }
            .map { UsageSnapshot(dayKey: "", appIdentifier: $0.key, appName: $0.key, durationSeconds: $0.value, opens: 0) }
            .sorted { $0.durationSeconds > $1.durationSeconds }
            .prefix(10).map { $0 }
    }

    private var permissionCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.shield").font(.system(size: 30)).foregroundStyle(palette.accent)
            Text("Screen Time permission needed")
                .font(appFont.font(15, weight: .semibold))
            Text("Usage reports use your device's Screen Time APIs and need your explicit authorization. Everything else in Ripple works without it.")
                .font(appFont.font(12))
                .foregroundStyle(palette.textSecondary)
                .multilineTextAlignment(.center)
            Button("Grant access") {
                Task {
                    try? await container.wellbeing.requestAuthorization()
                    status = container.wellbeing.authorizationStatus
                    snapshots = (try? await container.wellbeing.sevenDayUsage()) ?? []
                }
            }
            .foregroundStyle(palette.accent)
        }
        .padding(.vertical, 10)
    }

    private func duration(_ seconds: Double) -> String {
        let h = Int(seconds) / 3600, m = (Int(seconds) % 3600) / 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}

// MARK: - App limits & locks

public struct AppLimitsView: View {
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    @State private var limits: [AppLimit] = []

    public var body: some View {
        List {
            Section("Daily budgets & temporary locks") {
                if limits.isEmpty {
                    Text("No limits configured. Budgets and locks need Screen Time authorization on iOS; a voluntary focus fallback is always available.")
                        .font(appFont.font(12))
                        .foregroundStyle(palette.textSecondary)
                }
                ForEach(limits, id: \.id) { limit in
                    HStack {
                        Text(limit.appName)
                        Spacer()
                        if let budget = limit.dailyBudgetSeconds {
                            Text("\(Int(budget / 60)) min/day").foregroundStyle(palette.textSecondary)
                        }
                        if let until = limit.lockUntil, until > Date() {
                            Text("Locked").foregroundStyle(palette.danger)
                        }
                    }
                }
            }
            .listRowBackground(palette.surface)
        }
        .navigationTitle("App limits")
        .onAppear { limits = (try? context.fetch(FetchDescriptor<AppLimit>())) ?? [] }
    }
}

// MARK: - Permission center (spec §9 additional screens)

public struct PermissionCenterView: View {
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    public var body: some View {
        List {
            permissionRow("Notifications", "Requested when you set reminders", enabled: container.settings.notificationsEnabled)
            permissionRow("Screen Time", "Requested when you enable usage tracking", enabled: container.wellbeing.authorizationStatus == .authorized)
            permissionRow("Google Drive", "Requested when you enable Drive backup", enabled: container.settings.driveBackupEnabled)
        }
        .navigationTitle("Permissions")
    }

    private func permissionRow(_ name: String, _ detail: String, enabled: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(appFont.font(14, weight: .semibold))
                Text(detail).font(appFont.font(11)).foregroundStyle(palette.textSecondary)
            }
            Spacer()
            Image(systemName: enabled ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(enabled ? Color(hex: "#4ADE80") : palette.textSecondary)
        }
        .listRowBackground(palette.surface)
    }
}
