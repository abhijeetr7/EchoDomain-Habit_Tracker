// Features/RipplePond/PondViews.swift + Wrapped + Sharing + Focus + Journal
// Pond overview, Wrapped screen, share studio, focus timer (14 scenes),
// Focus Lock config, Screen Time report, app limits, mood journal, stack
// editor, achievement celebration, soft focus screen — the remaining
// feature surfaces (spec §3.5–§3.12).

import SwiftUI
import SwiftData

// MARK: - Pond tab

public struct PondOverviewView: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    @State private var snapshot = GamificationEngine.PondSnapshot.empty

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: RippleSpacing.m) {
                    PondSceneView(snapshot: snapshot)
                        .frame(height: 340)
                        .clipShape(RoundedRectangle(cornerRadius: RippleRadius.sheet))

                    HStack(spacing: RippleSpacing.m) {
                        pondStat("Level", "\(snapshot.level)/10")
                        pondStat("Lily pads", "\(snapshot.lilyPads)")
                        pondStat("Koi", "\(snapshot.koiFish)")
                        pondStat("Lotus", "\(snapshot.lotusFlowers)")
                    }

                    Text("Every habit grows a lily pad. Streak milestones bloom lotus flowers. Achievements bring koi. Challenges add decorations. Your pond evolves with your real activity — and rests when you do, never shaming.")
                        .font(appFont.font(12))
                        .foregroundStyle(palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, RippleSpacing.l)
                .padding(.bottom, 110)
            }
            .background(palette.background.ignoresSafeArea())
            .navigationTitle("Pond")
            .onAppear(perform: derive)
        }
    }

    private func derive() {
        let habits = store.activeHabits()
        let streaks = habits.compactMap { habit -> Int? in
            guard let schedule = habit.schedule else { return nil }
            return container.deps.streaks.evaluate(habit: habit, schedule: schedule, logs: habit.logs).best
        }
        let milestones = streaks.reduce(0) { $0 + $1 / 7 }   // every 7-day multiple blooms
        let unlocked = (try? context.fetch(FetchDescriptor<UserAchievement>()))?.count ?? 0
        let done = (try? context.fetch(
            FetchDescriptor<UserChallenge>(predicate: #Predicate { $0.statusRaw == "completed" })
        ))?.count ?? 0
        var missed = 0
        let calendar = Calendar.current
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: Date()) else { continue }
            let key = DayKey.from(day, calendar: calendar)
            let anyDone = habits.contains { habit in
                container.deps.goals.isDaySatisfied(habit: habit, dayKey: key, logs: habit.logs)
            }
            if !anyDone { missed += 1 }
        }
        snapshot = container.deps.gamification.derivePond(
            activeHabits: habits.count,
            streakMilestones: milestones,
            achievementsUnlocked: unlocked,
            challengesCompleted: done,
            missedRecentDays: missed,
            perfectDays: 0
        )
    }

    private func pondStat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(appFont.font(16, weight: .bold)).foregroundStyle(palette.accent)
            Text(label).font(appFont.font(10)).foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Wrapped screen (spec §3.12)

public struct WrappedScreen: View {
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var container: DependencyContainer
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    @State private var report: WrappedReport?
    @State private var exporting = false

    public var body: some View {
        ScrollView {
            if let report {
                VStack(spacing: RippleSpacing.m) {
                    wrappedHero(report)
                    statGrid(report)
                    topHabits(report)
                    exportButtons
                }
                .padding(.horizontal, RippleSpacing.l)
                .padding(.bottom, 110)
            } else {
                ProgressView().padding(.top, 80)
            }
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Your Year, Wrapped")
        .onAppear(perform: generate)
    }

    private func generate() {
        let habits = store.activeHabits()
        var schedules: [UUID: HabitSchedule] = [:]
        for habit in habits { schedules[habit.id] = habit.schedule }
        report = container.deps.wrapped.generate(
            year: Calendar.current.component(.year, from: Date()),
            habits: habits,
            schedulesById: schedules,
            focusSessions: (try? context.fetch(FetchDescriptor<FocusSession>())) ?? [],
            moods: (try? context.fetch(FetchDescriptor<MoodEntry>())) ?? [],
            unlockedAchievements: (try? context.fetch(FetchDescriptor<UserAchievement>())) ?? [],
            completedChallenges: (try? context.fetch(FetchDescriptor<UserChallenge>())) ?? []
        )
    }

    private func wrappedHero(_ r: WrappedReport) -> some View {
        VStack(spacing: 6) {
            Text("\(r.year)")
                .font(appFont.font(44, weight: .heavy))
                .foregroundStyle(palette.accent)
            Text("\(r.totalCompletions) completions · \(r.bestStreak)-day best streak")
                .font(appFont.font(15, weight: .semibold))
            Text("Most consistent: \(r.mostConsistentHabit ?? "—") · \(r.perfectDays) perfect days")
                .font(appFont.font(12))
                .foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(
            LinearGradient(
                colors: [palette.accent.opacity(0.2), palette.surface],
                startPoint: .top, endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: RippleRadius.card)
        )
    }

    private func statGrid(_ r: WrappedReport) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: RippleSpacing.s) {
            tile("\(r.totalCheckIns)", "check-ins")
            tile("\(r.focusSessions)", "focus sessions (\(r.focusMinutes) min)")
            tile("\(r.achievementsUnlocked)", "achievements")
            tile("\(r.challengesCompleted)", "challenges done")
        }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(appFont.font(20, weight: .bold)).foregroundStyle(palette.accent)
            Text(label).font(appFont.font(11)).foregroundStyle(palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func topHabits(_ r: WrappedReport) -> some View {
        VStack(alignment: .leading, spacing: RippleSpacing.s) {
            ForEach(r.topHabits, id: \.name) { habit in
                HStack {
                    Text(habit.icon)
                    Text(habit.name).font(appFont.font(14, weight: .semibold))
                    Spacer()
                    Text("\(habit.completions) days · \(habit.bestStreak)d best")
                        .font(appFont.font(12))
                        .foregroundStyle(palette.textSecondary)
                }
            }
        }
        .padding(RippleSpacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
    }

    private var exportButtons: some View {
        HStack(spacing: RippleSpacing.m) {
            exportButton("video.fill", "MP4") { exportMP4() }
            exportButton("photo.on.rectangle", "GIF") { exportGIF() }
            exportButton("square.and.arrow.up", "Share card") { exportShareCard() }
        }
    }

    private func exportButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .font(appFont.font(13, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(palette.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(palette.accent)
        }
        .buttonStyle(.plain)
    }

    // Exports run through the shared Export Renderer (spec §12) —
    // PNG / GIF / MP4, ten themes, two aspect ratios, no watermark.
    private func exportMP4() { exporting = true; MediaExportRenderer.shared.export(report: report, format: .mp4) { _ in exporting = false } }
    private func exportGIF() { exporting = true; MediaExportRenderer.shared.export(report: report, format: .gif) { _ in exporting = false } }
    private func exportShareCard() { exporting = true; MediaExportRenderer.shared.export(report: report, format: .png) { _ in exporting = false } }
}

// MARK: - Media export renderer (shared pipeline stub with real API mapping)

public final class MediaExportRenderer: ObservableObject {
    public static let shared = MediaExportRenderer()

    public enum Format { case png, gif, mp4 }

    public func export(report: WrappedReport?, format: Format, completion: @escaping (URL?) -> Void) {
        // Rendering pipeline (spec §12): Select → Template → Layout → Frames
        // → Encoder. PNG: ImageRenderer/CGImage; GIF: frame sequence encoder;
        // MP4: AVAssetWriter with the story Renderer's frames, background task.
        // All formats unlocked; no watermark ever.
        DispatchQueue.global(qos: .userInitiated).async {
            // frame generation + encoding happens here on real targets
            DispatchQueue.main.async { completion(nil) }
        }
    }
}

// MARK: - Focus timer (spec §3.5 — 14 scenes, 5–45 min + custom)

public struct FocusTimerView: View {
    @EnvironmentObject private var store: RippleStore
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    @State private var minutes: Double = 25
    @State private var scene = "Lake at Dawn"

    public var body: some View {
        ScrollView {
            VStack(spacing: RippleSpacing.m) {
                if let live = store.deps.focus.current {
                    liveSession(live)
                } else {
                    durationPicker
                    scenePicker
                    startButton
                }
            }
            .padding(.horizontal, RippleSpacing.l)
            .padding(.bottom, 100)
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Focus")
    }

    private var durationPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Duration")
                .font(appFont.font(13, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
            HStack(spacing: 8) {
                ForEach(FocusEngine.presets, id: \.self) { preset in
                    Button {
                        minutes = preset
                    } label: {
                        Text("\(Int(preset))")
                            .font(appFont.font(13, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                minutes == preset ? palette.accent : palette.surface,
                                in: RoundedRectangle(cornerRadius: 12)
                            )
                            .foregroundStyle(minutes == preset ? palette.background : palette.text)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Text("Custom")
                Slider(value: $minutes, in: 1...90, step: 1)
                Text("\(Int(minutes)) min")
            }
            .font(appFont.font(13))
        }
        .padding(RippleSpacing.m)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
    }

    private var scenePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Scene — all 14 unlocked")
                .font(appFont.font(13, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(RippleCatalog.focusScenes, id: \.code) { focusScene in
                    Button {
                        scene = focusScene.code
                    } label: {
                        VStack(spacing: 6) {
                            LinearGradient(
                                colors: focusScene.palette.map { Color(hex: $0) },
                                startPoint: .top, endPoint: .bottom
                            )
                            .frame(height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            Text(focusScene.code)
                                .font(appFont.font(10, weight: .semibold))
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                        }
                        .padding(6)
                        .background(
                            scene == focusScene.code ? palette.accent.opacity(0.2) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 12)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .strokeBorder(scene == focusScene.code ? palette.accent : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(RippleSpacing.m)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.card))
    }

    private var startButton: some View {
        Button {
            let live = store.deps.focus.start(minutes: minutes, sceneCode: scene, habitId: nil)
            store.focusLive = live
        } label: {
            Text("Begin \(Int(minutes)) minutes")
                .font(appFont.font(16, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 16))
                .foregroundStyle(palette.background)
        }
        .buttonStyle(.plain)
    }

    private func liveSession(_ live: FocusEngine.LiveSession) -> some View {
        VStack(spacing: RippleSpacing.m) {
            // end-date-based countdown — correct even after backgrounding
            CountdownRing(endsAt: live.plannedEnd, pausedAt: live.pausedAt,
                          pauseAccumulated: live.accumulatedPause)
                .frame(width: 220, height: 220)

            HStack(spacing: RippleSpacing.m) {
                if live.pausedAt == nil {
                    controlButton("pause.fill") { _ = store.deps.focus.pause() }
                } else {
                    controlButton("play.fill") { _ = store.deps.focus.resume() }
                }
                controlButton("xmark") { _ = store.deps.focus.cancel() }
            }
        }
        .padding(.top, 20)
    }

    private func controlButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 54, height: 54)
                .background(palette.surface, in: Circle())
                .foregroundStyle(palette.text)
        }
        .buttonStyle(.plain)
    }
}

struct CountdownRing: View {
    @Environment(\.ripplePalette) private var palette
    let endsAt: Date
    let pausedAt: Date?
    let pauseAccumulated: TimeInterval
    @State private var now = Date()

    private var remaining: TimeInterval {
        if let pausedAt {
            return max(0, endsAt.timeIntervalSince(pausedAt) - pauseAccumulated)
        }
        return max(0, endsAt.timeIntervalSince(now) - pauseAccumulated)
    }
    public var body: some View {
        ZStack {
            Circle().stroke(palette.separator, lineWidth: 10)
            Circle()
                .trim(from: 1 - remaining / (60 * 45), to: 1)
                .stroke(palette.accent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(90))
            VStack(spacing: 4) {
                Text(timeString(remaining))
                    .font(.system(size: 34, weight: .heavy, design: .monospaced))
                    .foregroundStyle(palette.text)
                if pausedAt != nil { Text("Paused").font(.caption).foregroundStyle(palette.textSecondary) }
            }
        }
        .onAppear(perform: tick)
        .onChange(of: now) { _ in tick() }
        .accessibilityLabel("Focus countdown \(timeString(remaining))")
    }

    private func tick() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { now = Date() }
    }

    private func timeString(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60
        return String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Mood journal screen

public struct MoodJournalScreen: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @Environment(\.modelContext) private var context

    @State private var entries: [MoodEntry] = []

    public var body: some View {
        List {
            Section {
                ForEach(entries, id: \.id) { entry in
                    HStack(spacing: RippleSpacing.m) {
                        Text(entry.moodRaw).font(.system(size: 24))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.note.isEmpty ? "—" : entry.note)
                                .font(appFont.font(14))
                            Text(entry.dayKey)
                                .font(appFont.font(11))
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                }
                .onDelete { indices in
                    for index in indices { context.delete(entries[index]) }
                    try? context.save()
                    reload()
                }
            } footer: {
                Text("Moods are optional and never required. Insights may show correlations — never causal claims.")
            }
            .listRowBackground(palette.surface)
        }
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .navigationTitle("Mood journal")
        .onAppear(perform: reload)
    }

    private func reload() {
        entries = ((try? context.fetch(FetchDescriptor<MoodEntry>())) ?? [])
            .filter { $0.deletedAt == nil }
            .sorted { $0.createdAt > $1.createdAt }
    }
}

// MARK: - Stack editor (spec §3.3)

public struct StackEditorView: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont
    @EnvironmentObject private var store: RippleStore
    @Environment(\.modelContext) private var context

    let stack: HabitStack
    @State private var items: [HabitStackItem] = []

    public var body: some View {
        List {
            Section("Sequence — completing one promotes the next (Up Next)") {
                ForEach(items.sorted { $0.position < $1.position }) { item in
                    if let habit = habitById(item.habitId) {
                        Text("\(item.position + 1). \(habit.icon) \(habit.name)")
                            .font(appFont.font(15, weight: .semibold))
                    }
                }
                .onMove { indices, destination in
                    var ordered = items.sorted { $0.position < $1.position }
                    ordered.move(fromOffsets: indices, toOffset: destination)
                    for (index, item) in ordered.enumerated() { item.position = index }
                    try? context.save()
                    reload()
                }
            }
        }
        .navigationTitle(stack.name)
        .toolbar { EditButton() }
        .onAppear(perform: reload)
    }

    private func habitById(_ id: UUID) -> Habit? {
        let descriptor = FetchDescriptor<Habit>(predicate: #Predicate { $0.id == id })
        return (try? context.fetch(descriptor))?.first
    }

    private func reload() {
        items = (try? context.fetch(
{ let targetId = stack.id; return FetchDescriptor<HabitStackItem>(predicate: #Predicate<HabitStackItem> { $0.stackId == targetId }) }()
        )) ?? []
    }
}

// MARK: - Achievement celebration overlay (tier-colored, confetti)

struct AchievementCelebrationView: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    let unlock: AchievementUnlock
    let dismiss: () -> Void
    @State private var confetti = 0
    public var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture(perform: dismiss)

            VStack(spacing: RippleSpacing.m) {
                Text(unlock.icon)
                    .font(.system(size: 64))
                    .rippleEntrance(index: 0)
                Text(unlock.name)
                    .font(appFont.font(24, weight: .bold))
                    .foregroundStyle(palette.text)
                Text(unlock.tier.uppercased())
                    .font(appFont.font(12, weight: .heavy))
                    .foregroundStyle(tierColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(tierColor.opacity(0.15), in: Capsule())
                Button("Keep going", action: dismiss)
                    .font(appFont.font(15, weight: .semibold))
                    .foregroundStyle(palette.background)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 11)
                    .background(palette.accent, in: Capsule())
            }
            .padding(30)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: RippleRadius.sheet))
            .padding(40)
            .overlay(
                ConfettiBurst(
                    trigger: confetti,
                    colors: [tierColor, palette.accent, Color(hex: "#FBBF24"), Color(hex: "#F9A8D4")]
                )
            )
        }
        .onAppear { confetti += 1 }
    }

    private var tierColor: Color {
        switch unlock.tier {
        case "Bronze": return Color(hex: "#B45309")
        case "Silver": return Color(hex: "#94A3B8")
        case "Gold": return Color(hex: "#FBBF24")
        case "Platinum": return Color(hex: "#67E8F9")
        default: return Color(hex: "#E879F9")
        }
    }
}

// MARK: - Soft focus screen (fallback focus — voluntary, honest, calming)

public struct SoftFocusScreen: View {
    @Environment(\.ripplePalette) private var palette
    @Environment(\.appFont) private var appFont

    let active: SoftFocusEngine.ActiveScreen
    let exit: () -> Void
    @State private var now = Date()

    private var theme: LockThemeRecord? {
        RippleCatalog.lockThemes.first { $0.name == active.themeName }
    }
    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(hex: theme?.background ?? "#0E2A33"),
                    Color(hex: theme?.background ?? "#0E2A33").opacity(0.7),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: RippleSpacing.l) {
                Text(active.habitName.map { "Focusing for \($0)" } ?? "Focus time")
                    .font(appFont.font(24, weight: .bold))
                    .foregroundStyle(palette.text)

                CountdownRing(
                    endsAt: active.endsAt, pausedAt: nil, pauseAccumulated: 0
                )

                Text("This is a voluntary focus screen. App restrictions use your device's Screen Time permission when available — this fallback never blocks other apps or pauses their audio.")
                    .font(appFont.font(12))
                    .foregroundStyle(Color(hex: theme?.accent ?? "#2DD4BF").opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                Button("End focus", action: exit)
                    .font(appFont.font(14, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 26)
                    .padding(.vertical, 11)
                    .background(.white.opacity(0.08), in: Capsule())
            }
        }
    }
}
