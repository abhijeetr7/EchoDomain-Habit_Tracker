// Ripple/RippleApp.swift
// Application entry point + coordinator. Five-section navigation (spec §9).
// 100% of features unlocked: no paywall, no ad SDK, no account, offline-first.

import SwiftUI
import SwiftData

@main
public struct RippleApp: App {

    @StateObject private var container: DependencyContainer
    @StateObject private var store: RippleStore
    @StateObject private var softFocus = SoftFocusEngine()

    public init() {
        // Production DI graph. If the container fails to build, the app cannot
        // start meaningfully — crash early with a clear log-free message.
        let built = try? DependencyContainer()
        guard let built else {
            fatalError("Ripple: dependency container failed to initialize")
        }
        _container = StateObject(wrappedValue: built)
        _store = StateObject(wrappedValue: RippleStore(deps: built))
    }

    public var body: some Scene {
        WindowGroup {
            AppCoordinator()
                .environmentObject(container)
                .environmentObject(store)
                .environmentObject(softFocus)
                .modelContainer(container.modelContainer)
                .preferredColorScheme(colorScheme)
                .environment(\.ripplePalette, palette)
                .environment(\.reduceRippleMotion, container.settings.reduceMotion)
                .task { await container.wellbeing.refreshCapability() }
                .onAppear { applyAlternateIconIfNeeded() }
        }
    }

    private var colorScheme: ColorScheme? {
        switch container.settings.themeMode {
        case .light: return .light
        case .dark, .oled: return .dark
        case .auto: return nil   // follow system
        }
    }

    private var palette: RipplePalette {
        let systemDark = container.settings.themeMode == .auto
            ? UITraitCollection.current.userInterfaceStyle == .dark
            : true
        return .palette(
            mode: container.settings.themeMode,
            systemDark: systemDark,
            accent: container.settings.accent
        )
    }

    private func applyAlternateIconIfNeeded() {
        // 8 alternate app icons, all unlocked (spec §3.13).
        let name = container.settings.appIcon.assetName
        guard UIApplication.shared.alternateIconName != name else { return }
        UIApplication.shared.setAlternateIconName(name) { _ in }
    }
}

// MARK: - Coordinator: five-section shell + celebration overlays

public struct AppCoordinator: View {
    @EnvironmentObject private var container: DependencyContainer
    @EnvironmentObject private var store: RippleStore
    @EnvironmentObject private var softFocus: SoftFocusEngine
    @Environment(\.ripplePalette) private var palette

    @State private var celebrating: AchievementUnlock?

    public var body: some View {
        ZStack {
            TabView(selection: $store.selectedTab) {
                TodayView()
                    .tabItem { Label(AppTab.today.title, systemImage: AppTab.today.icon) }
                    .tag(AppTab.today)

                HabitsView()
                    .tabItem { Label(AppTab.habits.title, systemImage: AppTab.habits.icon) }
                    .tag(AppTab.habits)

                ExploreView()
                    .tabItem { Label(AppTab.explore.title, systemImage: AppTab.explore.icon) }
                    .tag(AppTab.explore)

                PondOverviewView()
                    .tabItem { Label(AppTab.pond.title, systemImage: AppTab.pond.icon) }
                    .tag(AppTab.pond)

                SettingsView()
                    .tabItem { Label(AppTab.settings.title, systemImage: AppTab.settings.icon) }
                    .tag(AppTab.settings)
            }
            .tint(palette.accent)

            // Up Next banner (habit stacking, spec §3.3)
            if let banner = store.upNextBanner {
                UpNextBanner(step: banner) {
                    if let habit = habitById(banner.habitId) {
                        store.checkIn(habit)
                        store.upNextBanner = nil
                    }
                } dismiss: {
                    store.upNextBanner = nil
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Soft Focus fallback screen (covers everything, voluntary)
            if let active = softFocus.active {
                SoftFocusScreen(active: active) {
                    softFocus.end()
                }
                .transition(.opacity)
                .zIndex(5)
            }

            // Achievement celebration overlay (tier-colored confetti + badge)
            if let unlock = celebrating {
                AchievementCelebrationView(unlock: unlock) {
                    celebrating = nil
                }
                .zIndex(6)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: store.upNextBanner)
        .onChange(of: store.celebrationQueue) { queue in
            guard celebrating == nil, let next = queue.first else { return }
            celebrating = next
            store.celebrationQueue.removeAll { $0.code == next.code }
        }
    }

    private func habitById(_ id: UUID) -> Habit? {
        store.activeHabits().first { $0.id == id }
    }
}
