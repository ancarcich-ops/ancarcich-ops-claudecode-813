//
//  Hammer.swift
//  Sticks
//
//  Hammer side game. The server owns the state: GET /matches/:id
//  carries the raw throws and the per-hole answer already worked
//  out. The app renders `hammerHoles` and derives no rules of its
//  own, so every phone on the round sees the same thing.
//

import Foundation

/// One recorded throw, served hole-then-seq.
nonisolated struct HammerThrow: Decodable, Hashable {
    let hole: Int
    let seq: Int
    let matchPlayerId: String
    /// "ACCEPTED" / "DECLINED", or nil while unanswered.
    let response: String?
}

/// The two sides, as matchPlayerIds. `source` says where they came
/// from: sides set for the hammer itself, the round's teams, or the
/// first two seats when nothing was set. `fromConfig` is true for
/// anything but the seats fallback.
nonisolated struct HammerSides: Decodable, Hashable {
    let a: [String]
    let b: [String]
    let source: String?
    let fromConfig: Bool
}

/// One hammered hole. Holes nobody hammered are absent.
nonisolated struct HammerHole: Decodable, Hashable {
    let hole: Int
    /// Units at stake right now.
    var worth: Int = 1
    /// The side that may not throw next.
    var lastThrower: Int? = nil
    /// Somebody folded; the hole is over.
    var settled: Bool = false
    /// A throw is out, unanswered.
    var pending: Bool = false
}

/// Hammer settings as saved — stake is what a hole is worth BEFORE
/// anybody doubles it; absent/0 means the board counts units.
nonisolated struct HammerConfig: Codable, Hashable {
    var stake: Double?

    private enum CodingKeys: String, CodingKey { case stake }

    init(stake: Double? = nil) { self.stake = stake }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        stake = try? container.decodeIfPresent(Double.self, forKey: .stake)
    }

    static func decode(from raw: String?) -> HammerConfig? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(HammerConfig.self, from: data)
    }
}
