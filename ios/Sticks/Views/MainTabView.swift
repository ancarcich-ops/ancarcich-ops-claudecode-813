//
//  MainTabView.swift
//  Sticks
//
//  Slice 12/15: the signed-in root — a 4-tab structure (Home / Groups /
//  Stats / Settings) with a custom cream tab bar. Each tab keeps its
//  own NavigationStack alive across switches.
//
//  Slice 29: the bar is owned HERE as a bottom safe-area inset over all
//  four stacks, so it persists on pushed screens (match detail, group
//  leaderboard). It hides only while the immersive on-course GPS screen
//  is up (via TabChrome). The inset also keeps scroll content from
//  hiding behind the bar on every screen automatically.
//

import SwiftUI
import UIKit

enum SticksTab: Hashable {
    case home
    case groups
    case stats
    case settings
}

extension Notification.Name {
    /// Posted when an already-selected tab is tapped again. The tab that
    /// owns that stack pops it back to its root — the standard iOS
    /// "take me back to the top of this section" gesture.
    static let sticksPopToRoot = Notification.Name("sticksPopToRoot")

    /// Settings' REPLAY TUTORIALS — flags are already cleared; the tab
    /// root lands on Home and starts the tab tour again.
    static let sticksReplayTutorials = Notification.Name("sticksReplayTutorials")
}

extension View {
    /// Resets this tab's navigation stack when its bar button is
    /// re-tapped. Every tab stays mounted behind the others, so the
    /// note carries the tab and each stack answers only for its own.
    func popsToRoot(on tab: SticksTab, path: Binding<NavigationPath>) -> some View {
        onReceive(NotificationCenter.default.publisher(for: .sticksPopToRoot)) { note in
            guard note.userInfo?["tab"] as? SticksTab == tab,
                  !path.wrappedValue.isEmpty
            else { return }
            // Fired here rather than in the bar because only the stack
            // knows whether there was anything to pop — a buzz with no
            // movement reads as a bug.
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            path.wrappedValue = NavigationPath()
        }
    }
}

struct MainTabView: View {
    let user: User
    let session: SessionStore

    @State private var selection: SticksTab = .home

    // Slice 42: first-launch welcome — shown once after sign-in, gated
    // by this persisted flag. Settings can reset it to replay the flow.
    @AppStorage("sticks.welcomed.v1") private var welcomed: Bool = false

    // Soft update nudge — checked once per launch (see
    // UpdateCheckService); never in the screenshot-capture scenario.
    @State private var updateChecker = UpdateCheckService.shared

    private var chrome: TabChrome { .shared }

    var body: some View {
        ZStack {
            tabsWithBar
                .sticksReadableWidth()

            // A plain overlay (not a fullScreenCover) so the cold-launch
            // splash in ContentView still fades out ON TOP of it.
            if !welcomed {
                WelcomeView { outcome in
                    withAnimation(.easeOut(duration: 0.28)) {
                        welcomed = true
                    }
                    if outcome == .newRound {
                        selection = .home
                        NotificationCenter.default.post(name: .sticksStartNewRound, object: nil)
                    }
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }
        // Coach marks wait while the welcome is up, then the tab tour
        // runs; each tab's own tour runs the first time it's opened.
        .onAppear {
            TutorialCenter.shared.isSuspended = !welcomed || Self.isCaptureScenario
            if !Self.isCaptureScenario { requestTutorials() }
            #if DEBUG && targetEnvironment(simulator)
            // App-store capture scenario: skip the first-launch welcome
            // and hold coach marks so the replay sees real screens.
            // Compiled out of release builds.
            if Self.isCaptureScenario { welcomed = true }
            #endif
        }
        .onChange(of: welcomed) { _, isWelcomed in
            TutorialCenter.shared.isSuspended = !isWelcomed || Self.isCaptureScenario
            requestTutorials()
        }
        .task {
            if !Self.isCaptureScenario {
                await updateChecker.check()
            }
        }
        .onChange(of: selection) { _, _ in
            requestTutorials()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sticksReplayTutorials)) { _ in
            selection = .home
            requestTutorials()
        }
    }

    /// Queues the tab tour, then the current tab's tour. Seen tours and
    /// ones already queued are ignored by the center.
    private func requestTutorials() {
        guard welcomed else { return }
        let center = TutorialCenter.shared
        center.request(.tabs, steps: TutorialTours.tabs)

        let tab = selection
        let isRelevant: () -> Bool = { [tab] in
            MainTabView.currentSelection == tab
        }
        MainTabView.currentSelection = tab
        switch tab {
        case .home:
            break
        case .groups:
            center.request(.groups, isRelevant: isRelevant, steps: TutorialTours.groups)
        case .stats:
            center.request(.stats, isRelevant: isRelevant, steps: TutorialTours.stats)
        case .settings:
            center.request(.settings, isRelevant: isRelevant, steps: TutorialTours.settings)
        }
    }

    /// The selected tab, readable from a queued tour's relevance check
    /// (the closure can't see this view's @State later).
    static var currentSelection: SticksTab = .home

#if DEBUG && targetEnvironment(simulator)
    /// App-store capture scenario — read at launch, never in release.
    static let isCaptureScenario =
        UserDefaults.standard.string(forKey: "RORK_SCREENSHOT_SCENARIO") == "app-store"
#else
    /// Always off in release builds.
    static let isCaptureScenario = false
#endif

    private var tabsWithBar: some View {
        ZStack {
            MatchListView(user: user, session: session, tabSelection: $selection)
                .opacity(selection == .home ? 1 : 0)
                .allowsHitTesting(selection == .home)
                .accessibilityHidden(selection != .home)

            GroupsView(user: user, session: session, tabSelection: $selection)
                .opacity(selection == .groups ? 1 : 0)
                .allowsHitTesting(selection == .groups)
                .accessibilityHidden(selection != .groups)

            StatsView(user: user, session: session, tabSelection: $selection)
                .opacity(selection == .stats ? 1 : 0)
                .allowsHitTesting(selection == .stats)
                .accessibilityHidden(selection != .stats)

            SettingsView(user: user, session: session, tabSelection: $selection)
                .opacity(selection == .settings ? 1 : 0)
                .allowsHitTesting(selection == .settings)
                .accessibilityHidden(selection != .settings)
        }
        // The persistent bar — a safe-area inset so every screen's
        // scroll content (roots AND pushed screens) is inset above it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if !chrome.hidesTabBar, !Self.isCaptureScenario,
                   let availableVersion = updateChecker.availableVersion {
                    UpdateBannerView(
                        version: availableVersion,
                        storeURL: updateChecker.storeURL,
                        onDismiss: { updateChecker.dismiss() }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if !chrome.hidesTabBar {
                    SticksTabBar(selection: $selection)
                }
            }
            .animation(.easeOut(duration: 0.28), value: updateChecker.availableVersion)
        }
        // Slice 13: hidden tabs stay mounted, so an open GPS screen on a
        // match with NO active round would keep foreground location
        // running after switching tabs. Stop it when HOME hides; resume
        // when HOME returns with the GPS screen still visible.
        .onChange(of: selection) { oldValue, newValue in
            if oldValue == .home {
                RoundSessionService.shared.homeTabHidden()
            } else if newValue == .home {
                RoundSessionService.shared.homeTabShown()
            }
        }
        // Slice 31: the header's group switcher must be populated on
        // every tab without visiting Groups first — load here, refresh
        // on matches/groups-changed signals.
        .task {
            await GroupFilterStore.shared.load(session: session)
            // Slice 69: seed the header's follow-request badge once the
            // signed-in root appears (briefly cached in the store).
            await FollowBadgeStore.shared.refresh(session: session)
            // Slice 71: push — auto-prompt once (post-welcome), re-register
            // when already authorized, then consume any cold-launch tap.
            if welcomed {
                await PushNotificationService.shared.syncOnSignedInLaunch()
            }
            routePendingPushDeepLink()
        }
        // Slice 71: finishing the welcome flow is the moment to ask about
        // notifications — never over the welcome screen itself.
        .onChange(of: welcomed) { _, isWelcomed in
            guard isWelcomed else { return }
            Task {
                // Let the tab tour open straight after the welcome; the
                // system notification prompt waits until it's done (or
                // gives up after a few minutes if the tour never ran).
                let center = TutorialCenter.shared
                var waited = 0.0
                while !center.hasSeen(.tabs), waited < 180 {
                    try? await Task.sleep(for: .milliseconds(500))
                    waited += 0.5
                }
                try? await Task.sleep(for: .milliseconds(600))
                await PushNotificationService.shared.syncOnSignedInLaunch()
            }
        }
        // Slice 71: a notification tap while the app is up (foreground or
        // resumed from background) routes immediately.
        .onReceive(NotificationCenter.default.publisher(for: .sticksPushDeepLink)) { _ in
            routePendingPushDeepLink()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sticksMatchesDidChange)) { _ in
            Task { await GroupFilterStore.shared.load(session: session) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sticksGroupsDidChange)) { _ in
            Task { await GroupFilterStore.shared.load(session: session) }
        }
        // Slice 36: a round created from the match-detail header (or any
        // screen without a tab binding) still lands on Home, which owns
        // the push-to-new-match flow.
        .onReceive(NotificationCenter.default.publisher(for: .sticksOpenMatch)) { _ in
            selection = .home
        }
        // Slice 40: the header's Home pill on screens without a tab
        // binding (pushed match detail) pops itself, then asks us to
        // land on the Home tab.
        .onReceive(NotificationCenter.default.publisher(for: .sticksGoHome)) { _ in
            selection = .home
        }
        // The create wizard's "Start a tournament here" note — land on
        // Groups; GroupsView pushes the tournaments list itself.
        .onReceive(NotificationCenter.default.publisher(for: .sticksOpenTournaments)) { _ in
            selection = .groups
        }
    }

    /// Sends a tapped notification where it points: a round push lands
    /// on that match's detail (Home owns the reload-and-push flow), a
    /// follow push lands on the People screen.
    private func routePendingPushDeepLink() {
        guard let link = PushNotificationService.shared.consumePendingDeepLink() else { return }
        switch link {
        case .match(let id, let targetKey):
            var userInfo: [String: String] = ["matchId": id]
            if let targetKey {
                userInfo["targetKey"] = targetKey
            }
            NotificationCenter.default.post(
                name: .sticksOpenMatch,
                object: nil,
                userInfo: userInfo
            )
        case .people:
            selection = .settings
            NotificationCenter.default.post(name: .sticksOpenPeople, object: nil)
        }
    }
}

// MARK: - Tab bar

/// Custom bottom tab bar: panel at 94% over blur, 1pt top hairline,
/// 23pt stroke icons over DM Mono 9.5pt uppercase labels.
struct SticksTabBar: View {
    @Binding var selection: SticksTab

    var body: some View {
        HStack(spacing: 0) {
            tabButton(.home, icon: "house", label: "Home")
                .tutorialAnchor(TutorialAnchor.tabHome)
            tabButton(.groups, icon: "person.2", label: "Groups")
                .tutorialAnchor(TutorialAnchor.tabGroups)
            tabButton(.stats, icon: "chart.bar", label: "Stats")
                .tutorialAnchor(TutorialAnchor.tabStats)
            tabButton(.settings, icon: "gearshape", label: "Settings")
                .tutorialAnchor(TutorialAnchor.tabSettings)
        }
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.sticksCard.opacity(0.94)
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.sticksHairline)
                .frame(height: 1)
        }
    }

    private func tabButton(_ tab: SticksTab, icon: String, label: String) -> some View {
        let isActive = selection == tab
        return Button {
            guard selection != tab else {
                // Already here — the tap means "back to this section's
                // main page", not a no-op.
                NotificationCenter.default.post(
                    name: .sticksPopToRoot,
                    object: nil,
                    userInfo: ["tab": tab]
                )
                return
            }
            UISelectionFeedbackGenerator().selectionChanged()
            selection = tab
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .regular))
                    .frame(height: 23)

                Text(label)
                    .font(SticksFont.mono(9.5))
                    .kerning(0.95)
                    .textCase(.uppercase)
            }
            .foregroundStyle(isActive ? Color.sticksGreen : Color.sticksFaint)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

#Preview {
    MainTabView(
        user: User(id: "1", username: "tj", displayName: "Tj"),
        session: SessionStore()
    )
}
