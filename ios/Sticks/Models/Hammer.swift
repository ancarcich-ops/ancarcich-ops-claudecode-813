//
//  Hammer.swift
//  Sticks
//
//  Hammer side game, per-hole state as the scorer's phone knows it.
//
//  The server owns the money and the refusals (POST /matches/:id/
//  hammer), but it does not send the throws back in the match
//  payload — sideGameEvents stays empty for Hammer and no other
//  field carries them (probed live). So the worth shown on the
//  hole screen is tracked here, on the scoring device, from the
//  throws this device posted. The 409s reconcile it: TWICE_IN_A_ROW
//  means the side we just tried threw last; HOLE_SETTLED means a
//  decline already ended the hole. A second device starts blank
//  and the server's refusals are the correction.
//

import Foundation

/// One hole's hammer as locally recorded: how many throws were
/// accepted (worth = 2^accepted units), who threw last, and whether
/// a decline has settled the hole at the pre-throw price.
nonisolated struct HammerHoleState: Codable, Hashable {
    var acceptedThrows: Int = 0
    var lastThrowerId: String? = nil
    var settled: Bool = false
    var settledThrowerId: String? = nil

    /// What the hole is worth now, in units. A declined throw does
    /// not raise it — the hole ends at the price BEFORE that throw.
    var multiplier: Int {
        1 << min(max(acceptedThrows, 0), 10)
    }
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

/// Device-local hammer state, keyed by match then hole. The scorer
/// keeps the card for the group, so the phone that posts the throws
/// is the phone that tracks them.
enum HammerStore {
    private static let key = "hammer.state.v1"

    private static var all: [String: [Int: HammerHoleState]] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let decoded = try? JSONDecoder().decode([String: [Int: HammerHoleState]].self, from: data)
            else { return [:] }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
    }

    static func state(matchId: String, hole: Int) -> HammerHoleState {
        all[matchId]?[hole] ?? HammerHoleState()
    }

    static func hasAny(matchId: String) -> Bool {
        !(all[matchId]?.isEmpty ?? true)
    }

    /// Records a throw the server accepted. Accepted raises the
    /// worth; declined settles the hole at the current worth.
    @discardableResult
    static func record(matchId: String, hole: Int, throwerId: String, accepted: Bool) -> HammerHoleState {
        update(matchId: matchId, hole: hole) { state in
            state.lastThrowerId = throwerId
            if accepted {
                state.acceptedThrows += 1
            } else {
                state.settled = true
                state.settledThrowerId = throwerId
            }
        }
    }

    /// TWICE_IN_A_ROW: the side we just tried is the one that threw
    /// last, whatever this device believed.
    @discardableResult
    static func noteTwice(matchId: String, hole: Int, attemptedThrowerId: String) -> HammerHoleState {
        update(matchId: matchId, hole: hole) { state in
            state.lastThrowerId = attemptedThrowerId
        }
    }

    /// HOLE_SETTLED: a decline already ended this hole elsewhere.
    @discardableResult
    static func noteSettled(matchId: String, hole: Int) -> HammerHoleState {
        update(matchId: matchId, hole: hole) { state in
            state.settled = true
        }
    }

    private static func update(
        matchId: String,
        hole: Int,
        _ mutate: (inout HammerHoleState) -> Void
    ) -> HammerHoleState {
        guard !matchId.isEmpty else { return HammerHoleState() }
        var store = all
        var state = store[matchId]?[hole] ?? HammerHoleState()
        mutate(&state)
        store[matchId, default: [:]][hole] = state
        all = store
        return state
    }
}
