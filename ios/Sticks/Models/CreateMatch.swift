//
//  CreateMatch.swift
//  Sticks
//
//  Slice 20: shapes for the create-match flow — course search
//  (GET /courses), player suggestions (GET /players/suggest), and the
//  POST /matches body/response. All decoded tolerantly so additive
//  server changes never break older clients.
//

import Foundation

// MARK: - Courses

/// One row of GET /courses (?q= search or ?lat=&lng= nearby).
nonisolated struct CourseResult: Identifiable, Hashable {
    let id: String
    let name: String
    let city: String?
    let holes: Int
    let access: String?
    /// Present only on nearby (?lat&lng) results.
    let distanceMi: Double?
}

extension CourseResult: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, name, city, holes, access, distanceMi
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        city = try container.decodeIfPresent(String.self, forKey: .city)
        holes = try container.decodeIfPresent(Int.self, forKey: .holes) ?? 18
        access = try container.decodeIfPresent(String.self, forKey: .access)
        distanceMi = try container.decodeIfPresent(Double.self, forKey: .distanceMi)
    }
}

nonisolated struct CoursesResponse: Decodable {
    let courses: [CourseResult]
}

// MARK: - Tees

/// One tee set from GET /courses/tees?name=. Identified by name+gender
/// ("Blue · M" and "Blue · W" are distinct rows with their own ratings).
nonisolated struct CourseTee: Identifiable, Hashable {
    let name: String
    let gender: String
    let rating: Double
    let slope: Int
    let yardage: Int?
    /// True when the rating/slope are estimated, not officially rated.
    let estimated: Bool

    var id: String { "\(name)|\(gender)" }
}

extension CourseTee: Decodable {
    private enum CodingKeys: String, CodingKey {
        case name, gender, rating, slope, yardage, estimated
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        gender = try container.decodeIfPresent(String.self, forKey: .gender) ?? "M"
        rating = try container.decode(Double.self, forKey: .rating)
        slope = try container.decode(Int.self, forKey: .slope)
        yardage = try container.decodeIfPresent(Int.self, forKey: .yardage)
        estimated = try container.decodeIfPresent(Bool.self, forKey: .estimated) ?? false
    }
}

nonisolated struct CourseTeesResponse: Decodable {
    let tees: [CourseTee]
    let defaultTeeName: String?
    /// The course's handicap row when the server sends one here
    /// (additive — absent on current payloads; the create flow also
    /// checks the created round's detail).
    let strokeIndex: [Int]?

    private enum CodingKeys: String, CodingKey {
        case tees, defaultTeeName, strokeIndex
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tees = try container.decodeIfPresent([CourseTee].self, forKey: .tees) ?? []
        defaultTeeName = try container.decodeIfPresent(String.self, forKey: .defaultTeeName)
        strokeIndex = (try? container.decodeIfPresent([Int].self, forKey: .strokeIndex)) ?? nil
    }
}

// MARK: - Player suggestions

/// One row of GET /players/suggest — a recent partner (no query, carries
/// lastHandicap) or a search hit (?q=, lastHandicap null).
/// A handicap may arrive as a number or a string ("11.6") — accept
/// either rather than failing the whole suggest response.
nonisolated private func flexibleHandicapValue<K: CodingKey>(in container: KeyedDecodingContainer<K>, forKey key: K) -> Double? {
    if let value = try? container.decode(Double.self, forKey: key) {
        return value
    }
    if let text = try? container.decode(String.self, forKey: key),
       let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")) {
        return value
    }
    return nil
}

nonisolated struct PlayerSuggestion: Identifiable, Hashable {
    let userId: String
    let username: String
    let displayName: String
    let avatarUrl: String?
    let lastHandicap: Double?

    var id: String { userId }
}

extension PlayerSuggestion: Decodable {
    private enum CodingKeys: String, CodingKey {
        case userId, id, username, displayName, avatarUrl, lastHandicap
    }


    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Never throw for a malformed row: one odd partner must not
        // take down the whole response (and with it myLastHandicap).
        let fromUserId = (try? container.decodeIfPresent(String.self, forKey: .userId)) ?? nil
        let fromId = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? nil
        username = (try? container.decodeIfPresent(String.self, forKey: .username)) ?? nil ?? ""
        userId = fromUserId ?? fromId ?? username
        let name = (try? container.decodeIfPresent(String.self, forKey: .displayName)) ?? nil
        displayName = name?.isEmpty == false ? name! : username
        avatarUrl = (try? container.decodeIfPresent(String.self, forKey: .avatarUrl)) ?? nil
        lastHandicap = flexibleHandicapValue(in: container, forKey: .lastHandicap)
    }
}

nonisolated struct PlayerSuggestResponse: Decodable {
    let players: [PlayerSuggestion]
    /// The caller's own most recent handicap — present only on the
    /// no-query (recent partners) call.
    let myLastHandicap: Double?

    private enum CodingKeys: String, CodingKey {
        case players, myLastHandicap
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        players = try container.decodeIfPresent([PlayerSuggestion].self, forKey: .players) ?? []
        myLastHandicap = flexibleHandicapValue(in: container, forKey: .myLastHandicap)
    }
}

// MARK: - POST /matches

/// One seat in the POST /matches body. `userId` present = a linked
/// Sticks account; absent = a guest seat. `teeName`/`teeGender` lock the
/// round's differential to the tee played — omitted when the course has
/// no rated tees (the server falls back to the course default).
/// Synthesized encoding drops nil keys (encodeIfPresent), which is
/// exactly what the server expects. `team` (0 or 1) is sent only for
/// SCRAMBLE/BOTH rounds — omitted for INDIVIDUAL.
nonisolated struct CreateMatchPlayer: Encodable {
    let displayName: String
    let handicap: Double
    let userId: String?
    let teeName: String?
    let teeGender: String?
    let team: Int?
}

/// Body for POST /matches (and PATCH /matches/:id, which requires the
/// full body). `scheduledAt` is the tee time as an ISO 8601 string
/// (slice 45 — defaults to "now" in the wizard). Optional keys
/// (sideGames, sideGameConfigs, groupId, tournamentId) are dropped
/// when nil.
/// `format` is INDIVIDUAL / SCRAMBLE / BOTH — BOTH makes the server
/// spin up the team match itself (never send TEAM_VS_TEAM as a side
/// game). `tournamentId` (slice 55) binds the new round to a
/// tournament — roundNumber auto-increments server-side.
/// One entry in the body's `teamRules`: either the legacy bare rule id
/// (never wipes what's stored) or the rule with its options FLAT — the
/// server nests Vegas's own fields under "vegas" on store (verified
/// live: {"rule":"VEGAS","stake":0.25,"birdieFlip":true,...} stores as
/// {"rule":"VEGAS","stake":0.25,"vegas":{"birdieFlip":true,...}}).
nonisolated enum TeamRulePost: Encodable, Hashable {
    case id(String)
    case rule(String, options: [String: SideGameConfigValue])

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .id(let rule):
            var container = encoder.singleValueContainer()
            try container.encode(rule)
        case .rule(let rule, let options):
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(rule, forKey: Key(stringValue: "rule")!)
            for (key, value) in options.sorted(by: { $0.key < $1.key }) {
                try container.encode(value, forKey: Key(stringValue: key)!)
            }
        }
    }
}

nonisolated struct CreateMatchRequest: Encodable {
    let courseName: String
    let holes: Int
    let startingHole: Int
    let scheduledAt: String
    let scoringMode: String
    let format: String
    let players: [CreateMatchPlayer]
    let sideGames: [String]?
    let groupId: String?
    let tournamentId: String?
    /// Slice 92 round 2: the server persists both now. Team handicap
    /// rides only on a Teams (scramble) round — on Individual and Team
    /// the round's net/gross/custom scoring already sets it. Rules ride
    /// only on Individual and Team.
    let teamHandicapMode: String?
    /// Bare rule ids (legacy shape) or rules carrying their flat
    /// options. Empty is never sent — absence never wipes stored rules.
    let teamRules: [TeamRulePost]?
    /// Each picked game's settings, keyed by kind — POST /matches only
    /// (validated like side-game-config; kinds not enabled are ignored).
    /// Edits still post per game after PATCH.
    var sideGameConfigs: [String: [String: SideGameConfigValue]]? = nil
}

nonisolated struct CreatedMatch: Decodable {
    let id: String
}

nonisolated struct CreateMatchResponse: Decodable {
    let match: CreatedMatch
}
