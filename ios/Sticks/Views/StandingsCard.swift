//
//  StandingsCard.swift
//  Sticks
//
//  Slice 13: live standings — the Overall tab (rank-ordered players
//  with win bars fed by the odds engine) plus one segmented tab per
//  side-game kind rendering the server's pre-formatted leaderboards.
//
//  Slice 57: creator-only settings affordances — a gear next to the
//  Snake/BBB record buttons and a settings button on the Stableford
//  tab (its first editor), opening the house-rule config sheets.
//
//  Slice 58: Nassau joins the settings-only games — a creator-only
//  settings button on its standings tab opens the auto-press + stake
//  editor.
//

import SwiftUI

struct StandingsCard: View {
    let detail: MatchDetail
    /// Win probabilities keyed by matchPlayerId — empty hides bars/%/trend.
    let probabilities: [String: Double]
    let sideGames: [SideGame]
    var teamConfig: TeamVsTeamConfig? = nil
    /// Slice 50: opens the per-hole event editor for event-driven games
    /// (Snake, BBB, Match press). Nil hides the button — spectators
    /// and completed rounds.
    var onRecordEvents: ((SideGame) -> Void)? = nil
    /// Slice 57: opens a game's settings editor (Stableford scale, BBB
    /// points, Snake stake) — called with the canonical game key. Nil
    /// hides the controls — non-creators and completed rounds.
    var onOpenSettings: ((String) -> Void)? = nil
    /// Slice 98: opens the Edit side games sheet from the empty state —
    /// the app adds/removes side games mid-round, so the copy no longer
    /// points at the web. Nil keeps the plain spectator copy.
    var onEditSideGames: (() -> Void)? = nil

    /// Game keys with a slice-57/58 settings editor.
    private static let configEditorKeys: Set<String> = ["STABLEFORD", "BBB", "SNAKE", "NASSAU"]

    /// Settings-only games — no event editor, so the settings button on
    /// their standings tab is the only way into their config.
    private static let settingsOnlyKeys: Set<String> = ["STABLEFORD", "NASSAU"]

    /// nil = Overall; otherwise a side-game kind.
    @State private var selectedKind: String?

    /// Empty-standings copy. Tappable when the viewer can manage the
    /// round — it opens the Edit side games sheet.
    private var emptySideGamesLabel: some View {
        HStack(spacing: 6) {
            Text("No side games on this round")
            if onEditSideGames != nil {
                Text("— add Skins, Snake and more")
                    .foregroundStyle(Color.sticksGreen)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.sticksGreen)
            } else {
                Text("— ask the round's creator to add them")
            }
        }
        .font(SticksFont.mono(10))
        .kerning(0.5)
        .foregroundStyle(onEditSideGames != nil ? Color.sticksInk : Color.sticksMuted)
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private var showsWin: Bool {
        !probabilities.isEmpty && detail.players.count > 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 16)

            if !sideGames.isEmpty {
                tabs
                    .padding(.top, 12)
            }

            Group {
                if let kind = selectedKind,
                   let game = sideGames.first(where: { $0.kind == kind }) {
                    sideGameBody(game)
                } else {
                    overallRows
                }
            }
            .padding(.top, 10)

            if sideGames.isEmpty {
                if let onEditSideGames {
                    Button(action: onEditSideGames) {
                        emptySideGamesLabel
                    }
                    .buttonStyle(.plain)
                } else {
                    emptySideGamesLabel
                }
            }

            Color.clear.frame(height: 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Standings")
                .font(SticksFont.display(13, weight: .bold))
                .foregroundStyle(Color.sticksInk)

            Spacer()

            if !probabilities.isEmpty, detail.status != .completed {
                HStack(spacing: 5) {
                    RepricingDot()
                    Text("REPRICING")
                        .font(SticksFont.mono(10))
                        .kerning(1)
                }
                .foregroundStyle(Color.sticksGreen)
            }
        }
    }

    // MARK: - Tabs

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                tabChip(label: "Overall", kind: nil)
                ForEach(sideGames) { game in
                    tabChip(label: MatchDetailMath.kindLabel(game.kind), kind: game.kind)
                }
            }
            .padding(.horizontal, 16)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.sticksHairline)
                .frame(height: 1)
        }
    }

    private func tabChip(label: String, kind: String?) -> some View {
        let isActive = selectedKind == kind
        return Button {
            guard selectedKind != kind else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.easeOut(duration: 0.15)) { selectedKind = kind }
        } label: {
            VStack(spacing: 6) {
                Text(label)
                    .font(SticksFont.mono(11))
                    .foregroundStyle(isActive ? Color.sticksInk : Color.sticksMuted)
                Rectangle()
                    .fill(isActive ? Color.sticksGreen : .clear)
                    .frame(height: 2)
            }
            .fixedSize()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }

    // MARK: - Overall rows

    private var overallRows: some View {
        let ranked = MatchDetailMath.rankedPlayers(in: detail)
        let leaderIds = leaderIds(ranked: ranked)

        return VStack(spacing: 0) {
            ForEach(Array(ranked.enumerated()), id: \.element.id) { position, player in
                if position > 0 {
                    Rectangle()
                        .fill(Color.sticksHairline)
                        .frame(height: 1)
                        .padding(.horizontal, 16)
                }
                overallRow(player, isLeader: leaderIds.contains(player.id))
            }
        }
    }

    /// The current leader(s): rank-1 players with at least one score.
    /// Server rank when sent (a tie leads jointly); legacy metric else.
    private func leaderIds(ranked: [MatchDetailPlayer]) -> Set<String> {
        let scored = ranked.filter { MatchDetailMath.holesPlayed(for: $0, in: detail) > 0 }
        return Set(MatchDetailMath.winners(in: detail).map(\.id)).intersection(Set(scored.map(\.id)))
    }

    /// Linked seats push the member's read-only profile; unlinked guest
    /// seats render the plain row.
    @ViewBuilder
    private func overallRow(_ player: MatchDetailPlayer, isLeader: Bool) -> some View {
        if let destination = player.profileDestination {
            NavigationLink(value: destination) {
                overallRowBody(player, isLeader: isLeader)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(player.displayName). Opens their profile")
        } else {
            overallRowBody(player, isLeader: isLeader)
        }
    }

    private func overallRowBody(_ player: MatchDetailPlayer, isLeader: Bool) -> some View {
        let isMe = player.id == detail.myMatchPlayerId
        let toPar = MatchDetailMath.grossToPar(for: player, in: detail)
        let probability = probabilities[player.id]

        return HStack(spacing: 8) {
            StandingsAvatar(player: player)

            Text(player.displayName)
                .font(SticksFont.sans(13, weight: .semibold))
                .foregroundStyle(Color.sticksInk)
                .lineLimit(1)

            if isLeader {
                if MatchDetailMath.isEffectivelyTied(player, in: detail) {
                    TieChip()
                } else {
                    LeadChip()
                }
            }

            Spacer(minLength: 8)

            Text(MatchDetailMath.toParLabel(toPar))
                .font(SticksFont.display(13, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(toParColor(toPar))

            if showsWin {
                WinBar(
                    probability: probability,
                    fill: isMe
                        ? Color(red: 74 / 255, green: 96 / 255, blue: 122 / 255)
                        : .sticksGreen
                )

                Text(percentText(probability))
                    .font(SticksFont.display(12, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(Color.sticksInk)
                    .frame(width: 34, alignment: .trailing)

                trendGlyph(probability)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(isMe ? Color.sticksGreen.opacity(0.05) : .clear)
    }

    private func toParColor(_ diff: Int?) -> Color {
        guard let diff, diff != 0 else { return .sticksMuted }
        return diff < 0 ? .sticksGreen : .sticksError
    }

    private func percentText(_ probability: Double?) -> String {
        guard let probability else { return "—" }
        return "\(Int((probability * 100).rounded()))%"
    }

    /// ▲ accent (p ≥ .40), — faint (≥ .20), ▼ danger.
    private func trendGlyph(_ probability: Double?) -> some View {
        let p = probability ?? 0
        let (glyph, color): (String, Color) = p >= 0.40
            ? ("▲", .sticksGreen)
            : (p >= 0.20 ? ("—", .sticksFaint) : ("▼", .sticksError))
        return Text(glyph)
            .font(SticksFont.mono(11))
            .foregroundStyle(color)
    }

    // MARK: - Side-game tabs

    @ViewBuilder
    private func sideGameBody(_ game: SideGame) -> some View {
        let key = MatchDetailMath.eventGameKey(game.kind)
        VStack(alignment: .leading, spacing: 14) {
            if MatchDetailMath.hasNativeEditor(game.kind), let onRecordEvents {
                HStack(spacing: 8) {
                    recordEventsButton(game: game, open: onRecordEvents)
                    if let onOpenSettings, Self.configEditorKeys.contains(key) {
                        settingsChip(kind: key, open: onOpenSettings)
                    }
                }
            } else if Self.settingsOnlyKeys.contains(key), let onOpenSettings {
                // Stableford/Nassau have no event editor — the settings
                // button on their standings section is the way in
                // (Stableford's scale; Nassau's auto-press + stake).
                settingsOnlyButton(kind: key, open: onOpenSettings)
            }
            ForEach(game.leaderboards) { board in
                leaderboardSection(board)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    /// Compact gear square next to Snake/BBB's RECORD EVENTS button.
    private func settingsChip(kind: String, open: @escaping (String) -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            open(kind)
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.sticksGreen)
                .frame(width: 44, height: 40)
                .background(Color.sticksGreen.opacity(0.08))
                .clipShape(.rect(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.sticksGreen.opacity(0.35), lineWidth: 1)
                )
                .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("\(MatchDetailMath.kindLabel(kind)) settings")
    }

    /// Full-width settings entry on a settings-only game's tab
    /// (Stableford, Nassau) — same visual weight as the record-events
    /// button on the other games.
    private func settingsOnlyButton(kind: String, open: @escaping (String) -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            open(kind)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(kind == "NASSAU" ? "PRESS & STAKE SETTINGS" : "SCORING SETTINGS")
                    .font(SticksFont.mono(10.5))
                    .kerning(1)
                Spacer(minLength: 8)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(Color.sticksGreen)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .frame(maxWidth: .infinity)
            .background(Color.sticksGreen.opacity(0.08))
            .clipShape(.rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.sticksGreen.opacity(0.35), lineWidth: 1)
            )
            .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("\(MatchDetailMath.kindLabel(kind)) settings")
    }

    /// Event-driven games fill from per-hole taps, not the scorecard —
    /// this is the way in. Config-only Targets gets a settings variant.
    private func recordEventsButton(game: SideGame, open: @escaping (SideGame) -> Void) -> some View {
        let isConfigOnly = MatchDetailMath.eventGameKey(game.kind) == "TARGETS"
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            open(game)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isConfigOnly ? "gearshape.fill" : "plus.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text(isConfigOnly ? "GAME SETTINGS" : "RECORD EVENTS")
                    .font(SticksFont.mono(10.5))
                    .kerning(1)
                Spacer(minLength: 8)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(Color.sticksGreen)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .frame(maxWidth: .infinity)
            .background(Color.sticksGreen.opacity(0.08))
            .clipShape(.rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.sticksGreen.opacity(0.35), lineWidth: 1)
            )
            .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(
            MatchDetailMath.eventGameKey(game.kind) == "TARGETS"
                ? "\(MatchDetailMath.kindLabel(game.kind)) settings"
                : "Record \(MatchDetailMath.kindLabel(game.kind)) events"
        )
    }

    private func leaderboardSection(_ board: SideGameLeaderboard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(board.title)
                    .font(SticksFont.sans(13, weight: .semibold))
                    .foregroundStyle(Color.sticksInk)
                if let subtitle = board.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(SticksFont.sans(12))
                        .foregroundStyle(Color.sticksMuted)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(board.rows.enumerated()), id: \.offset) { position, row in
                    if position > 0 {
                        Rectangle()
                            .fill(Color.sticksHairline)
                            .frame(height: 1)
                    }
                    if board.kind == "TEAM_VS_TEAM" {
                        TeamStandingRow(row: row)
                            .padding(.vertical, 8)
                    } else {
                        leaderboardRow(row)
                    }
                }
            }

            if board.kind == "TEAM_VS_TEAM" {
                TeamHolesDisclosure(board: board, config: teamConfig, detail: detail)
            }
        }
    }

    /// Rows whose playerId resolves to a linked seat push the member's
    /// profile — team/press rows (no playerId) stay plain.
    @ViewBuilder
    private func leaderboardRow(_ row: SideGameRow) -> some View {
        if let destination = seatedPlayer(for: row)?.profileDestination {
            NavigationLink(value: destination) {
                leaderboardRowBody(row)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.player). Opens their profile")
        } else {
            leaderboardRowBody(row)
        }
    }

    private func seatedPlayer(for row: SideGameRow) -> MatchDetailPlayer? {
        guard !row.playerId.isEmpty else { return nil }
        return detail.players.first { $0.id == row.playerId }
    }

    private func leaderboardRowBody(_ row: SideGameRow) -> some View {
        HStack(spacing: 8) {
            Text(row.player)
                .font(SticksFont.sans(13))
                .foregroundStyle(Color.sticksInk)
                .lineLimit(1)

            if row.isLeader {
                LeadChip()
            }

            Spacer(minLength: 8)

            // Pre-formatted by the server — displayed verbatim.
            Text(row.value)
                .font(SticksFont.mono(13))
                .monospacedDigit()
                .foregroundStyle(Color.sticksInk)
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Pieces

/// 18pt avatar — profile photo when avatarUrl is set, else an initials
/// bubble on the player's seat color.
private struct StandingsAvatar: View {
    let player: MatchDetailPlayer

    var body: some View {
        Group {
            if let urlString = player.avatarUrl, let url = URL(string: urlString) {
                RemoteAvatarImage(url: url) {
                    initialsBubble
                }
            } else {
                initialsBubble
            }
        }
        .frame(width: 18, height: 18)
        .clipShape(.circle)
    }

    private var initialsBubble: some View {
        Text(initials)
            .font(SticksFont.label(7, weight: .bold))
            .foregroundStyle(Color.sticksCream)
            .frame(width: 18, height: 18)
            .background(MatchCardMath.seatColor(player.seat))
    }

    private var initials: String {
        let parts = player.displayName.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first.map(String.init) }
        return letters.isEmpty ? "?" : letters.joined().uppercased()
    }
}

/// Gold "Tie" chip on a jointly-leading player's row.
private struct TieChip: View {
    var body: some View {
        Text("Tie")
            .font(SticksFont.mono(8))
            .kerning(0.8)
            .foregroundStyle(Color.sticksGold)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.sticksGold.opacity(0.1))
            .clipShape(.capsule)
            .overlay(
                Capsule().stroke(Color.sticksGold.opacity(0.3), lineWidth: 1)
            )
    }
}

/// Gold "LEAD" chip on the current leader's row.
private struct LeadChip: View {
    var body: some View {
        Text("LEAD")
            .font(SticksFont.mono(8))
            .kerning(0.8)
            .foregroundStyle(Color.sticksGold)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.sticksGold.opacity(0.1))
            .clipShape(.capsule)
            .overlay(
                Capsule().stroke(Color.sticksGold.opacity(0.3), lineWidth: 1)
            )
    }
}

/// 7pt win-probability bar — panel2 track with a hairline border; the
/// fill width is the probability with a 2% floor.
private struct WinBar: View {
    let probability: Double?
    let fill: Color

    private let width: CGFloat = 54

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3.5)
                .fill(Color.sticksPanel2)
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5)
                        .stroke(Color.sticksHairline, lineWidth: 1)
                )

            if let probability {
                RoundedRectangle(cornerRadius: 3.5)
                    .fill(fill)
                    .frame(width: width * max(min(probability, 1), 0.02))
                    .animation(.easeOut(duration: 0.35), value: probability)
            }
        }
        .frame(width: width, height: 7)
    }
}

/// Pulsing accent dot for the REPRICING badge.
private struct RepricingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    var body: some View {
        Circle()
            .fill(Color.sticksGreen)
            .frame(width: 5, height: 5)
            .opacity(isPulsing ? 0.35 : 1)
            .task {
                // Pulse a few times on appear, then hold at full opacity:
                // an endless animation never lets the UI go idle, which
                // churns accessibility tooling and motion-sensitive users.
                guard !reduceMotion else { return }
                for _ in 0..<6 {
                    withAnimation(.easeInOut(duration: 0.9)) { isPulsing.toggle() }
                    try? await Task.sleep(nanoseconds: 900_000_000)
                }
            }
            // Decorative — hidden from VoiceOver.
            .accessibilityHidden(true)
    }
}
