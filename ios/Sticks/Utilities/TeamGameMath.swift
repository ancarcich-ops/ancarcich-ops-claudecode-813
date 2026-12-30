//
//  TeamGameMath.swift
//  Sticks
//
//  Hole-by-hole working for the team side games. The server only sends
//  each team's total, so — like the web — the app works out the holes.
//  A breakdown is returned ONLY when its totals equal the server's; an
//  unfamiliar rule or option shows no grid rather than a wrong one.
//

import Foundation

struct TeamGameBreakdown {
    struct Player: Identifiable {
        let id: String
        let name: String
        /// Raw strokes per round position; nil = not scored.
        let strokes: [Int?]
        /// Positions where this score was the team's ball that counted.
        let counted: Set<Int>
    }

    struct Team: Identifiable {
        let id: Int
        let players: [Player]
        /// The team's figure per position (score, points or Vegas number).
        let figures: [Int?]
        /// Positions this team took.
        let won: Set<Int>
    }

    let teams: [Team]
    let ties: Int
}

enum TeamGameMath {
    static func breakdown(
        board: SideGameLeaderboard,
        config: TeamVsTeamConfig,
        detail: MatchDetail
    ) -> TeamGameBreakdown? {
        let ruleId = board.key.replacingOccurrences(of: "TEAM_", with: "", options: .anchored)
        guard let rule = config.rules.first(where: { $0.rule == ruleId }),
              let map = config.teams,
              let first = map["0"], let second = map["1"] else { return nil }

        let sides = [first, second].map { ids in
            ids.compactMap { id in detail.players.first { $0.id == id } }
        }
        guard sides.allSatisfy({ !$0.isEmpty }) else { return nil }
        if ruleId == "VEGAS", !sides.allSatisfy({ $0.count == 2 }) { return nil }

        let usesNet = ruleId == "AGGREGATE_NET"
            || (ruleId != "SUM" && MatchDetailMath.isNetMode(detail))
        let holes = detail.holes

        func raw(_ player: MatchDetailPlayer, _ index: Int) -> Int? {
            player.scoresByHole[detail.holeNumber(at: index)]
        }
        func played(_ player: MatchDetailPlayer, _ index: Int) -> Int? {
            guard let strokes = raw(player, index) else { return nil }
            guard usesNet else { return strokes }
            return strokes - MatchDetailMath.strokesReceived(
                handicap: player.handicap ?? 0,
                at: index,
                holes: holes,
                strokeIndex: detail.strokeIndex
            )
        }
        func compare(_ a: Int, _ b: Int) -> (Int, Int) {
            a < b ? (1, 0) : (b < a ? (0, 1) : (0, 0))
        }

        var figures: [[Int?]] = [[], []]
        var won: [Set<Int>] = [[], []]
        var totals = [0, 0]
        var ties = 0

        for index in 0 ..< holes {
            let scores = sides.map { side in side.compactMap { played($0, index) }.sorted() }
            guard scores[0].count == sides[0].count, scores[1].count == sides[1].count else {
                figures[0].append(nil)
                figures[1].append(nil)
                continue
            }
            let a = scores[0], b = scores[1]
            var figure = (0, 0)
            var points = (0, 0)
            var lowerWins = true

            switch ruleId {
            case "BEST_BALL":
                figure = (a[0], b[0])
                points = figure
            case "WORST_BALL":
                figure = (a[a.count - 1], b[b.count - 1])
                points = figure
            case "SUM", "AGGREGATE_NET":
                figure = (a.reduce(0, +), b.reduce(0, +))
                points = figure
            case "HIGH_LOW", "HIGH_LOW_BALL":
                let low = compare(a[0], b[0])
                let other = ruleId == "HIGH_LOW"
                    ? compare(a.reduce(0, +), b.reduce(0, +))
                    : compare(a[a.count - 1], b[b.count - 1])
                figure = (low.0 + other.0, low.1 + other.1)
                points = figure
                lowerWins = false
            case "VEGAS":
                let par = detail.par(at: index)
                let flips = rule.vegas?.birdieFlip ?? false
                func number(_ own: [Int], _ opponent: [Int]) -> Int {
                    let flipped = flips && opponent[0] < par && own[0] >= par
                    return flipped ? own[1] * 10 + own[0] : own[0] * 10 + own[1]
                }
                figure = (number(a, b), number(b, a))
                points = (max(0, figure.1 - figure.0), max(0, figure.0 - figure.1))
            default:
                return nil
            }

            figures[0].append(figure.0)
            figures[1].append(figure.1)
            totals[0] += points.0
            totals[1] += points.1

            if figure.0 == figure.1 {
                ties += 1
            } else {
                won[(figure.0 < figure.1) == lowerWins ? 0 : 1].insert(index)
            }
        }

        // Must agree with the server, team for team.
        for (side, ids) in [first, second].enumerated() {
            guard let row = board.rows.first(where: { ids.contains($0.playerId) }),
                  let numeric = row.numeric,
                  numeric == Double(totals[side]) else { return nil }
        }

        let teams = sides.enumerated().map { side, members in
            let players = members.map { member in
                var counted: Set<Int> = []
                for index in 0 ..< holes where figures[side][index] != nil {
                    let team = members.compactMap { played($0, index) }
                    let ball: Int?
                    switch ruleId {
                    case "WORST_BALL": ball = team.max()
                    case "SUM", "AGGREGATE_NET": ball = nil
                    default: ball = team.min()
                    }
                    if let ball, played(member, index) == ball { counted.insert(index) }
                }
                return TeamGameBreakdown.Player(
                    id: member.id,
                    name: member.displayName,
                    strokes: (0 ..< holes).map { raw(member, $0) },
                    counted: counted
                )
            }
            return TeamGameBreakdown.Team(id: side, players: players, figures: figures[side], won: won[side])
        }
        return TeamGameBreakdown(teams: teams, ties: ties)
    }
}
