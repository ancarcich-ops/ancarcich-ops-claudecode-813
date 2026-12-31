//
//  HoleGameSummary.swift
//  Sticks
//
//  "Your game, hole by hole" — the shot-tracking summary the website
//  Stats page shows. The mobile /stats payload carries no such
//  summary (the website computes it server-side), so the iOS Stats
//  tab aggregates it on-device from the caller's own hole-detail
//  records across their rounds: fairways (par 3s excluded), greens
//  in regulation, putts per round and per green hit, scrambling
//  (missed green, still par or better) and sand saves. Rates are
//  withheld below `minimumAttempts`, mirroring the website card:
//  a thin rate reads as "only N so far", never as a number.
//

import Foundation

nonisolated struct HoleGameSummary: Equatable {
    /// Holes with any detail recorded.
    var holesLogged = 0
    var fairwayAttempts = 0
    var fairwayHits = 0
    var girAttempts = 0
    var girHits = 0
    var puttsTotal = 0
    var puttsHoles = 0
    var puttsOnGreensTotal = 0
    var puttsOnGreensHoles = 0
    var scrambleAttempts = 0
    var scrambleSaves = 0
    var sandAttempts = 0
    var sandSaves = 0

    /// Rates under this many attempts are withheld as "only N so far".
    static let minimumAttempts = 5

    /// Aggregates hole-detail records across the caller's rounds.
    /// `matches` supplies pars and the caller's score per hole
    /// (scrambling and sand saves need both); records from rounds
    /// the caller isn't seated in are ignored by construction —
    /// hole-detail only ever returns the caller's own rows.
    static func aggregate(
        matches: [MatchSummary],
        detailsByMatch: [String: [HoleDetail]]
    ) -> HoleGameSummary? {
        var summary = HoleGameSummary()
        var sawAnyRecord = false

        for match in matches {
            guard let myId = match.myMatchPlayerId,
                  let myPlayer = match.players.first(where: { $0.id == myId }),
                  let records = detailsByMatch[match.id]
            else { continue }

            for record in records where record.hole >= 1 {
                sawAnyRecord = true
                summary.holesLogged += 1

                let index = (0 ..< max(match.holes, 0))
                    .first { match.holeNumber(at: $0) == record.hole }
                let par = index.flatMap { match.par(at: $0) }
                let score = myPlayer.scoresByHole[record.hole]
                let madePar = par != nil && score != nil && score! <= par!

                // Par 3s have no fairway; never count one even if a
                // stray record exists.
                if par != 3, let hit = record.fairwayHit {
                    summary.fairwayAttempts += 1
                    if hit { summary.fairwayHits += 1 }
                }

                if let gir = record.gir {
                    summary.girAttempts += 1
                    if gir {
                        summary.girHits += 1
                        if let putts = record.putts {
                            summary.puttsOnGreensTotal += putts
                            summary.puttsOnGreensHoles += 1
                        }
                    } else if let score, par != nil {
                        summary.scrambleAttempts += 1
                        if madePar { summary.scrambleSaves += 1 }
                    }
                }

                if let putts = record.putts {
                    summary.puttsTotal += putts
                    summary.puttsHoles += 1
                }

                if let sand = record.sandShots, sand > 0 {
                    summary.sandAttempts += 1
                    if madePar { summary.sandSaves += 1 }
                }
            }
        }

        return sawAnyRecord ? summary : nil
    }

    /// Hit rate (0...1) once there are enough attempts to mean
    /// something; nil while withheld.
    func rate(hits: Int, attempts: Int) -> Double? {
        guard attempts >= Self.minimumAttempts, attempts > 0 else { return nil }
        return Double(hits) / Double(attempts)
    }

    var puttsPerRound: Double? {
        guard puttsHoles > 0 else { return nil }
        return Double(puttsTotal) * 18.0 / Double(puttsHoles)
    }

    var puttsPerGreen: Double? {
        guard puttsOnGreensHoles > 0 else { return nil }
        return Double(puttsOnGreensTotal) / Double(puttsOnGreensHoles)
    }
}
