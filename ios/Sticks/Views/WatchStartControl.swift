//
//  WatchStartControl.swift
//  Sticks
//
//  "Start on Apple Watch" on the round screen — starts the same round
//  session the GPS screen does (background location, Live Activity,
//  watch snapshot) without opening the map, then brings the watch app
//  forward. Only shown to a seated player with SticksWatch installed.
//  Once a round is live the button goes away — the watch already has
//  the snapshot (application context syncs even with the watch app
//  closed) — leaving just the GPS note and Stop link.
//

import SwiftUI
import UIKit

struct WatchStartControl: View {
    let detail: MatchDetail
    let viewModel: MatchDetailViewModel
    let session: SessionStore

    private var rounds: RoundSessionService { .shared }
    private var isLive: Bool { rounds.activeMatchId == detail.id }

    var body: some View {
        if detail.myMatchPlayerId != nil, WatchAppLaunchService.shared.isWatchAvailable {
            VStack(spacing: 8) {
                if !isLive {
                    startButton
                }
                caption
            }
        }
    }

    private var startButton: some View {
        Button(action: start) {
            HStack(spacing: 8) {
                Image(systemName: "applewatch")
                    .font(.system(size: 16, weight: .semibold))
                Text("Start on Apple Watch")
                    .font(SticksFont.sans(16, weight: .semibold))
            }
            .foregroundStyle(Color.sticksGreen)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.sticksGreen, lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
    }

    @ViewBuilder
    private var caption: some View {
        if rounds.location.isDenied {
            Button("Location is off, so the watch shows distances from the tee. Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .modifier(CaptionStyle())
        } else if isLive {
            VStack(spacing: 6) {
                Text("This round is running on your iPhone's GPS. Keep your iPhone with you.")
                    .modifier(CaptionStyle())
                Button("Stop GPS and watch") { rounds.endRound() }
                    .font(SticksFont.sans(13, weight: .semibold))
                    .foregroundStyle(Color.sticksGreen)
            }
        } else {
            Text("Play from your wrist. Your iPhone's GPS stays on until you finish the round, so keep it with you.")
                .modifier(CaptionStyle())
        }
    }

    private struct CaptionStyle: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(SticksFont.sans(12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private func start() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        // Start on the first hole the player hasn't scored.
        let scores = detail.players.first { $0.id == detail.myMatchPlayerId }?.scoresByHole ?? [:]
        let holeIndex = (0 ..< detail.holes).first { scores[detail.holeNumber(at: $0)] == nil } ?? 0
        rounds.beginRound(viewModel: viewModel, holeIndex: holeIndex, session: session)
        // Asks for location permission the first time.
        rounds.location.start()
        WatchAppLaunchService.shared.launchCompanionAppIfPossible(userInitiated: true)
    }
}
