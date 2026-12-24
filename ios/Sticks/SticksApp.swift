//
//  SticksApp.swift
//  Sticks
//

import SwiftUI

@main
struct SticksApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var session = SessionStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(session)
                .preferredColorScheme(.light)
        }
        // Auto-open the watch companion whenever this app comes forward.
        // Warm foregrounds hit the launch directly; on cold launch the
        // session isn't activated yet, so activate() kicks it off and the
        // activation callback fires the launch instead.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            WatchSessionService.shared.activate()
            // No live round session on the phone → any watch snapshot is
            // a leftover (the round was marked final while this app was
            // suspended or killed, or from another device). Clear it so
            // the watch returns to its resting state instead of showing
            // a finished round forever; opening GPS on a live round
            // sends a fresh snapshot.
            if !RoundSessionService.shared.isActive {
                WatchSessionService.shared.clear()
            }
            WatchAppLaunchService.shared.launchCompanionAppIfPossible()
        }
    }
}
