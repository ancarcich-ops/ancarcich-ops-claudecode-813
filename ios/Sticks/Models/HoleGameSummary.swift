//
//  HoleGameSummary.swift
//  Sticks
//
//  GET /me/hole-detail — the career shot-tracking summary behind
//  "Your game, hole by hole". The server does all the arithmetic
//  (the website reads the same numbers), including how many attempts
//  a rate needs before it's shown: `minimumSample` is never
//  hardcoded here.
//

import Foundation

nonisolated struct HoleGameResponse: Decodable, Equatable {
    nonisolated struct RangeOption: Decodable, Equatable {
        let value: String
        let label: String
    }

    let summary: HoleGameSummary
    let minimumSample: Int
    /// The range the server actually applied, and how many rounds
    /// went into it. Nil on payloads that predate ranges.
    let range: String?
    let roundsCovered: Int?
    /// The picker's choices — built from this list, never hardcoded.
    let ranges: [RangeOption]?
}

nonisolated struct HoleGameSummary: Decodable, Equatable {
    nonisolated struct Rate: Decodable, Equatable {
        let made: Int
        let of: Int
        /// 0–100. Nil when `of` is 0 — absent, never zero.
        let pct: Double?

        /// The percentage, only once there are enough attempts.
        func shownPct(minimum: Int) -> Double? {
            guard of > 0, of >= minimum else { return nil }
            return pct
        }
    }

    nonisolated struct FairwayMisses: Decodable, Equatable {
        let left: Rate
        let right: Rate
    }

    nonisolated struct GreenMisses: Decodable, Equatable {
        let long: Rate
        let short: Rate
        let left: Rate
        let right: Rate
    }

    let holesLogged: Int
    let fairways: Rate
    let greensInRegulation: Rate
    let puttsPerRound: Double?
    let puttsPerGir: Double?
    let scrambling: Rate
    let sandSaves: Rate
    let penaltiesPerRound: Double?
    let fairwayMisses: FairwayMisses
    let greenMisses: GreenMisses
}
