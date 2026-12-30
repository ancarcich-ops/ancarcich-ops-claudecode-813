//
//  TeamGameViews.swift
//  Sticks
//
//  Team standings with the hole-by-hole grid, matching the web's Teams
//  card. Used on the Recap tab and in Standings.
//

import SwiftUI

/// Recap tab card: every team rule with its standings and holes.
struct TeamGamesCard: View {
    let detail: MatchDetail
    let sideGames: [SideGame]
    let config: TeamVsTeamConfig?

    private var boards: [SideGameLeaderboard] {
        sideGames.filter { $0.kind == "TEAM_VS_TEAM" }.flatMap(\.leaderboards)
    }

    var body: some View {
        if !boards.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Teams")
                    .font(SticksFont.display(18, weight: .bold))
                    .foregroundStyle(Color.sticksInk)

                ForEach(boards) { board in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(board.title.uppercased())
                            .font(SticksFont.mono(11.5, weight: .semibold))
                            .kerning(0.6)
                            .foregroundStyle(Color.sticksGreen)
                        if let subtitle = board.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(SticksFont.sans(12))
                                .foregroundStyle(Color.sticksMuted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(Array(board.rows.enumerated()), id: \.offset) { position, row in
                            TeamStandingRow(position: position + 1, row: row)
                        }
                        TeamHolesDisclosure(board: board, config: config, detail: detail)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.sticksHairline, lineWidth: 1)
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
        }
    }
}

/// Team name on its own line, score beneath — neither gets cut off.
struct TeamStandingRow: View {
    /// nil hides the number.
    var position: Int?
    let row: SideGameRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(position.map { "\($0). \(row.player)" } ?? row.player)
                .font(SticksFont.sans(14, weight: row.isLeader ? .semibold : .regular))
                .foregroundStyle(row.isLeader ? Color.sticksInk : Color.sticksMuted)
            Text(row.value)
                .font(SticksFont.mono(12.5, weight: row.isLeader ? .semibold : .regular))
                .foregroundStyle(row.isLeader ? Color.sticksGreen : Color.sticksMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// "HOLES  A 7 · B 6 · 3 ties ▾" — opens the grid.
struct TeamHolesDisclosure: View {
    let board: SideGameLeaderboard
    let config: TeamVsTeamConfig?
    let detail: MatchDetail
    @State private var isOpen = false

    var body: some View {
        if let config,
           let data = TeamGameMath.breakdown(board: board, config: config, detail: detail) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeOut(duration: 0.2)) { isOpen.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("HOLES")
                            .foregroundStyle(Color.sticksMuted)
                        Spacer(minLength: 8)
                        Text(summary(data))
                            .foregroundStyle(Color.sticksGreen)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.sticksMuted)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    .font(SticksFont.mono(11.5))
                    .frame(minHeight: 34)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Holes. \(summary(data))")
                .accessibilityHint(isOpen ? "Hides the hole by hole scores" : "Shows the hole by hole scores")

                if isOpen {
                    TeamHoleGrid(data: data, detail: detail)
                }
            }
        }
    }

    private func summary(_ data: TeamGameBreakdown) -> String {
        let ties = data.ties == 1 ? "1 tie" : "\(data.ties) ties"
        return "A \(data.teams[0].won.count) · B \(data.teams[1].won.count) · \(ties)"
    }
}

/// Names stay put; holes scroll sideways in playing order.
private struct TeamHoleGrid: View {
    let data: TeamGameBreakdown
    let detail: MatchDetail

    private let rowHeight: CGFloat = 22

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 0) {
                label("Hole")
                label("Par")
                ForEach(data.teams) { team in
                    label(team.id == 0 ? "TEAM A" : "TEAM B", faint: true)
                        .padding(.top, 8)
                    ForEach(team.players) { player in
                        label(player.name)
                    }
                    label("TOTAL", faint: true)
                }
            }
            .frame(width: 76, alignment: .leading)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(0 ..< detail.holes, id: \.self) { column($0) }
                }
            }
        }
    }

    private func label(_ text: String, faint: Bool = false) -> some View {
        Text(text)
            .font(SticksFont.mono(faint ? 9.5 : 11.5))
            .foregroundStyle(faint ? Color.sticksFaint : Color.sticksMuted)
            .lineLimit(1)
            .frame(height: rowHeight)
    }

    private func column(_ index: Int) -> some View {
        VStack(spacing: 0) {
            cell("\(detail.holeNumber(at: index))", color: .sticksFaint)
            cell("\(detail.par(at: index))", color: .sticksFaint)
            ForEach(data.teams) { team in
                cell(" ", color: .clear)
                    .padding(.top, 8)
                ForEach(team.players) { player in
                    let counted = player.counted.contains(index)
                    cell(
                        player.strokes[index].map(String.init) ?? "·",
                        color: counted ? .sticksGreen : .sticksMuted,
                        bold: counted
                    )
                }
                let won = team.won.contains(index)
                cell(
                    team.figures[index].map(String.init) ?? "·",
                    color: won ? .sticksInk : .sticksMuted,
                    bold: won
                )
                .background(
                    won ? Color.sticksGreen.opacity(0.14) : .clear,
                    in: .rect(cornerRadius: 5)
                )
                .overlay(alignment: .top) {
                    Color.sticksHairline.frame(height: 1)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func cell(_ text: String, color: Color, bold: Bool = false) -> some View {
        Text(text)
            .font(SticksFont.mono(11.5, weight: bold ? .bold : .regular))
            .foregroundStyle(color)
            .frame(width: 26, height: rowHeight)
    }
}
