//
//  MatchDetail.swift
//  Sticks
//
//  Full match payload from GET /matches/:id.
//
//  Decoding notes:
//  - scoresByHole / holeGeo / hazards arrive as JSON objects with STRING
//    keys ("1": 5). They are decoded as [String: …] and converted to Int
//    keys afterward — decoding [Int: …] directly would fail because Swift's
//    Codable expects a JSON array for Int-keyed dictionaries.
//  - Every geo field can be null server-side, so all HoleGeo fields are
//    optionals and the UI must degrade gracefully.
//

import Foundation

nonisolated struct GeoPoint: Codable, Hashable {
    let lat: Double
    let lng: Double
}

nonisolated enum HazardKind: String, Codable, Hashable {
    case water = "WATER"
    case sand = "SAND"
    case oob = "OOB"
    case other = "OTHER"

    /// Tolerant decoding — unknown kinds map to `.other`.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = HazardKind(rawValue: raw) ?? .other
    }
}

nonisolated struct Hazard: Codable, Hashable {
    let kind: HazardKind
    let label: String?
    let lat: Double?
    let lng: Double?
}

/// Course wind conditions — null when unavailable.
nonisolated struct Wind: Codable, Hashable {
    let speedMph: Double
    /// Compass direction the wind blows FROM, in degrees.
    let fromDeg: Double
}

/// Per-hole GPS geometry. ANY field can be null.
nonisolated struct HoleGeo: Codable, Hashable {
    let hole: Int?
    let teeLat: Double?
    let teeLng: Double?
    let greenLat: Double?
    let greenLng: Double?
    let greenFrontLat: Double?
    let greenFrontLng: Double?
    let greenBackLat: Double?
    let greenBackLng: Double?
    let greenPolygon: [GeoPoint]?
    let fairwayPolygon: [GeoPoint]?
    let distanceYds: Double?
    let source: String?
}

/// Seated player with scores, as returned by GET /matches/:id.
nonisolated struct MatchDetailPlayer: Identifiable, Hashable {
    let id: String
    let userId: String?
    /// The member's Sticks handle — decoded tolerantly (older payloads
    /// omit it; linked seats then fall back to displayName, which the
    /// server fills with the handle when no custom name is set).
    let username: String?
    let displayName: String
    let handicap: Double?
    let seat: Int?
    let team: String?
    /// Profile photo URL — nil renders the initials bubble.
    let avatarUrl: String?
    /// Hole number → strokes (converted from the server's string keys).
    /// Mutable so score posts can update the scorecard optimistically.
    var scoresByHole: [Int: Int]
    /// Hole numbers oldest-played first. Empty when the server didn't
    /// send it; callers fall back to hole-number order, which is correct
    /// for any round starting on hole 1. A score entered since this
    /// payload was built isn't listed here — `holesInPlayOrder` appends
    /// such holes rather than dropping them.
    let scoreOrder: [Int]
    /// Server competition rank: 1-based, ties share a rank (never
    /// renumbered), 0 = unfinished. nil when the server sent none —
    /// callers then fall back to the legacy local computation.
    let rank: Int?
    /// True when another player shares this player's rank.
    let isTied: Bool
    /// Server net total (absolute strokes: gross less allowance, or
    /// gross itself in GROSS rounds) — the basis of `rank`. nil absent.
    let netTotal: Double?
}

extension MatchDetailPlayer: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, userId, username, displayName, handicap, seat, team, avatarUrl
        case scoresByHole, scoreOrder
        case rank, isTied, netTotal
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        userId = try container.decodeIfPresent(String.self, forKey: .userId)
        username = (try? container.decodeIfPresent(String.self, forKey: .username)) ?? nil
        displayName = try container.decode(String.self, forKey: .displayName)
        handicap = try container.decodeIfPresent(Double.self, forKey: .handicap)
        seat = try container.decodeIfPresent(Int.self, forKey: .seat)
        avatarUrl = try container.decodeIfPresent(String.self, forKey: .avatarUrl)

        // team may be a string, a number, or null.
        if let teamString = try? container.decode(String.self, forKey: .team) {
            team = teamString
        } else if let teamInt = try? container.decode(Int.self, forKey: .team) {
            team = String(teamInt)
        } else {
            team = nil
        }

        // String keys → Int keys; null values (cleared scores) are dropped.
        let raw = try container.decodeIfPresent([String: Int?].self, forKey: .scoresByHole) ?? [:]
        var converted: [Int: Int] = [:]
        for (key, value) in raw {
            if let hole = Int(key), let strokes = value {
                converted[hole] = strokes
            }
        }
        scoresByHole = converted

        // NOT sorted — its whole value is the order the holes were played.
        scoreOrder = (try? container.decodeIfPresent([Int].self, forKey: .scoreOrder)) ?? []
        rank = try? container.decodeIfPresent(Int.self, forKey: .rank)
        isTied = (try? container.decodeIfPresent(Bool.self, forKey: .isTied)) ?? false
        netTotal = try? container.decodeIfPresent(Double.self, forKey: .netTotal)
    }
}

nonisolated struct MatchDetail: Decodable, Identifiable, Hashable {
    let id: String
    let courseName: String
    let scheduledAt: Date
    let status: MatchStatus
    let holes: Int
    let startingHole: Int
    let scoringMode: String
    let format: String
    /// Slice 92 round 3: the format as the UI should show it — BOTH for
    /// an individual round carrying the team-vs-team game, which `format`
    /// (the wire value) never says. Nil on older payloads; callers fall
    /// back to inferring BOTH from a TEAM_VS_TEAM side game.
    let uiFormat: String?
    /// The round's stored team-handicap mode (GROSS / AVG / CUSTOM) —
    /// nil unless the round is a scramble. Edit mode prefills the picker
    /// from this.
    let teamHandicapMode: String?
    /// Slice 93: the server's emoji render order — reaction rows MUST
    /// render in exactly this order. Empty on older payloads (cards fall
    /// back to Reaction.fallbackEmojiSet).
    let reactionEmoji: [String]
    /// Slice 93: tallies keyed by target — "round", or
    /// "hole:<matchPlayerId>:<hole>". Mutable so optimistic toggles
    /// reconcile in place from the POST response.
    var reactions: [String: [Reaction]]
    /// Slice 93: server-computed score highlights, already sorted —
    /// rendered as-is, never recomputed client-side.
    var highlights: [MatchHighlight]
    /// Comments by target ("round" / "hole:<matchPlayerId>:<hole>"),
    /// oldest first. NIL until the server ships
    /// docs/comments-spec.md — that absence is the rollout switch:
    /// every comments UI hides while nil, and `{}` turns it on.
    var comments: [String: [MatchComment]]?
    let isCreator: Bool
    let myMatchPlayerId: String?
    /// Slice 61: true when the caller holds no seat AND at least one seat
    /// is unlinked (userId == nil) — the server's "you can claim" signal.
    /// Decoded tolerantly; older payloads default to false.
    let canClaimSeat: Bool
    let pars: [Int]
    /// Course hole handicaps, 1 = hardest. Empty when the server has no
    /// real scorecard for this course — fall back to the even spread.
    let strokeIndex: [Int]
    var players: [MatchDetailPlayer]
    /// Slice 63 tweaks: the creator's Sticks handle + display name for
    /// the header's "created by" tap-through — nil when the payload
    /// carries none (the line simply doesn't render).
    let createdByUsername: String?
    let createdByDisplayName: String?
    /// The creator's account id (`createdBy.id`, server #667) — pins the
    /// profile link to the right account when two handles differ only
    /// by case. Nil on older payloads.
    let createdById: String?

    private enum CodingKeys: String, CodingKey {
        case id, courseName, scheduledAt, status, holes, startingHole
        case scoringMode, format, uiFormat, teamHandicapMode
        case reactionEmoji, reactions, highlights, comments
        case isCreator, myMatchPlayerId, canClaimSeat
        case pars, strokeIndex, players
        case createdByUsername, createdBy, creator
    }

    /// Nested creator shapes — `{ username, displayName }` under
    /// `createdBy` / `creator`.
    private enum CreatorKeys: String, CodingKey {
        case id, username, displayName
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        courseName = try container.decode(String.self, forKey: .courseName)
        scheduledAt = try container.decode(Date.self, forKey: .scheduledAt)
        status = try container.decode(MatchStatus.self, forKey: .status)
        holes = try container.decode(Int.self, forKey: .holes)
        startingHole = try container.decode(Int.self, forKey: .startingHole)
        scoringMode = try container.decode(String.self, forKey: .scoringMode)
        format = try container.decode(String.self, forKey: .format)
        uiFormat = try container.decodeIfPresent(String.self, forKey: .uiFormat)
        teamHandicapMode = try container.decodeIfPresent(String.self, forKey: .teamHandicapMode)
        reactionEmoji = (try? container.decodeIfPresent([String].self, forKey: .reactionEmoji)) ?? []
        reactions = (try? container.decodeIfPresent([String: [Reaction]].self, forKey: .reactions)) ?? [:]
        highlights = (try? container.decodeIfPresent([MatchHighlight].self, forKey: .highlights)) ?? []
        comments = (try? container.decodeIfPresent([String: [MatchComment]].self, forKey: .comments)) ?? nil
        isCreator = try container.decode(Bool.self, forKey: .isCreator)
        myMatchPlayerId = try container.decodeIfPresent(String.self, forKey: .myMatchPlayerId)
        canClaimSeat = (try? container.decode(Bool.self, forKey: .canClaimSeat)) ?? false
        pars = try container.decodeIfPresent([Int].self, forKey: .pars) ?? []
        strokeIndex = (try? container.decodeIfPresent([Int].self, forKey: .strokeIndex)) ?? []
        players = try container.decodeIfPresent([MatchDetailPlayer].self, forKey: .players) ?? []

        // Creator handle, decoded tolerantly across payload shapes: a
        // flat createdByUsername, a nested createdBy/creator object, or
        // a bare createdBy string. Anything absent/empty → nil.
        var creatorUsername = (try? container.decodeIfPresent(String.self, forKey: .createdByUsername)) ?? nil
        var creatorDisplayName: String? = nil
        var creatorId: String? = nil
        for key in [CodingKeys.createdBy, CodingKeys.creator] where creatorUsername == nil {
            if let nested = try? container.nestedContainer(keyedBy: CreatorKeys.self, forKey: key) {
                creatorUsername = (try? nested.decodeIfPresent(String.self, forKey: .username)) ?? nil
                creatorDisplayName = (try? nested.decodeIfPresent(String.self, forKey: .displayName)) ?? nil
                creatorId = (try? nested.decodeIfPresent(String.self, forKey: .id)) ?? nil
            } else if let flat = (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil {
                creatorUsername = flat
            }
        }
        createdByUsername = (creatorUsername?.isEmpty ?? true) ? nil : creatorUsername
        createdByDisplayName = (creatorDisplayName?.isEmpty ?? true) ? nil : creatorDisplayName
        createdById = (creatorId?.isEmpty ?? true) ? nil : creatorId
    }

    /// True when the caller holds a seat in this round — i.e. they're one
    /// of the golfers actually playing it.
    var isSeated: Bool { myMatchPlayerId != nil }

    /// Slice 93: emoji order for reaction rows — the server's when the
    /// payload carries it, the client constant otherwise.
    var emojiSet: [String] {
        reactionEmoji.isEmpty ? Reaction.fallbackEmojiSet : reactionEmoji
    }

    /// A target key's tallies — empty when the server sent none for it.
    func tallies(for key: String) -> [Reaction] {
        reactions[key] ?? []
    }

    /// True once the server ships comments (the payload carried a
    /// `comments` key, even an empty one) — the comments rollout switch.
    var commentsEnabled: Bool { comments != nil }

    /// A target key's comments, oldest first as sent.
    func comments(for key: String) -> [MatchComment] {
        comments?[key] ?? []
    }

    /// Score entry is allowed only for golfers seated in the round —
    /// creating a round without playing in it doesn't grant scoring.
    var canEnterScores: Bool { isSeated }

    /// Round management (edit details, pars, side-game settings, reopen)
    /// requires being the creator AND seated in the round.
    var canManageRound: Bool { isCreator && isSeated }

    /// Absolute hole number for scorecard column `index`, honoring
    /// startingHole with wraparound past 18 (shotgun/back-nine starts).
    func holeNumber(at index: Int) -> Int {
        ((startingHole - 1 + index) % 18) + 1
    }

    /// Par for scorecard column `index` (pars has exactly `holes` entries).
    func par(at index: Int) -> Int {
        guard pars.indices.contains(index) else { return 4 }
        return pars[index]
    }

    /// Scorecard column for an absolute hole number — nil when the hole
    /// isn't part of this round (e.g. hole 3 on a back nine).
    func roundIndex(ofHole hole: Int) -> Int? {
        (0 ..< max(holes, 0)).first { holeNumber(at: $0) == hole }
    }
}

/// One hole-bucket of odds history: every player's win probability
/// after `hole` holes have been scored. The server sends each row as
/// `{ "hole": Int, "<matchPlayerId>": Double, … }` — `hole` is decoded
/// explicitly and every remaining numeric key becomes a player entry.
nonisolated struct OddsSeriesPoint: Decodable, Hashable {
    let hole: Int
    /// matchPlayerId → win probability (0..1).
    let probabilities: [String: Double]

    private struct DynamicKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicKey.self)
        var hole = 0
        var probabilities: [String: Double] = [:]
        for key in container.allKeys {
            if key.stringValue == "hole" {
                if let intValue = try? container.decode(Int.self, forKey: key) {
                    hole = intValue
                } else if let doubleValue = try? container.decode(Double.self, forKey: key) {
                    hole = Int(doubleValue)
                }
            } else if let probability = try? container.decode(Double.self, forKey: key) {
                probabilities[key.stringValue] = probability
            }
        }
        self.hole = hole
        self.probabilities = probabilities
    }
}

/// Win probabilities keyed by matchPlayerId (0..1). Absent or empty
/// when the server has no live odds for the match.
///
/// Slice 41 adds the Market fields — blend weights, crowd call counts,
/// projected nets, the caller's own call and the open/closed flag. All
/// decode leniently: older payloads simply omit them.
nonisolated struct MatchOdds: Decodable, Hashable {
    /// Mutable so POST /call responses that carry re-blended
    /// probabilities apply without a full refetch.
    var probabilities: [String: Double]
    /// Hole-bucketed win-probability history — nil pre-round / when the
    /// server sends none. Decoding is lenient: a malformed series never
    /// fails the match payload.
    let series: [OddsSeriesPoint]?
    /// Blend weights ("model" / "crowd" / "live") — nil on older payloads.
    let weights: [String: Double]?
    /// Crowd "calls" per matchPlayerId. Mutable so POST /call responses
    /// apply without a full refetch.
    var wagerCounts: [String: Int]
    /// Projected net per matchPlayerId — a player is absent early in the
    /// round (server sends null); null values are dropped on decode.
    let projNet: [String: Double]
    var totalCalls: Int
    /// The caller's current call — nil when they haven't called anyone.
    var myCall: String?
    /// False once the match is COMPLETED — the market is closed.
    let open: Bool

    private enum CodingKeys: String, CodingKey {
        case probabilities, series, weights, wagerCounts, projNet, totalCalls, myCall, open
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        probabilities = (try? container.decode([String: Double].self, forKey: .probabilities)) ?? [:]
        series = try? container.decode([OddsSeriesPoint].self, forKey: .series)
        weights = try? container.decode([String: Double].self, forKey: .weights)
        wagerCounts = (try? container.decode([String: Int].self, forKey: .wagerCounts)) ?? [:]
        let rawProjNet = (try? container.decode([String: Double?].self, forKey: .projNet)) ?? [:]
        projNet = rawProjNet.compactMapValues { $0 }
        totalCalls = (try? container.decode(Int.self, forKey: .totalCalls)) ?? 0
        myCall = try? container.decode(String.self, forKey: .myCall)
        open = (try? container.decode(Bool.self, forKey: .open)) ?? true
    }
}

/// One row of a side-game leaderboard. `value` is pre-formatted by the
/// server and displayed verbatim.
nonisolated struct SideGameRow: Decodable, Hashable {
    let playerId: String
    let player: String
    let value: String
    let numeric: Double?
    let isLeader: Bool

    private enum CodingKeys: String, CodingKey {
        case playerId, player, value, numeric, isLeader
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        playerId = (try? container.decode(String.self, forKey: .playerId)) ?? ""
        player = (try? container.decode(String.self, forKey: .player)) ?? ""
        value = (try? container.decode(String.self, forKey: .value)) ?? "—"
        numeric = try? container.decode(Double.self, forKey: .numeric)
        isLeader = (try? container.decode(Bool.self, forKey: .isLeader)) ?? false
    }
}

nonisolated struct SideGameLeaderboard: Decodable, Hashable, Identifiable {
    let key: String
    let kind: String
    let title: String
    let subtitle: String?
    let rows: [SideGameRow]

    var id: String { key.isEmpty ? title : key }

    private enum CodingKeys: String, CodingKey {
        case key, kind, title, subtitle, rows
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? container.decode(String.self, forKey: .key)) ?? ""
        kind = (try? container.decode(String.self, forKey: .kind)) ?? ""
        title = (try? container.decode(String.self, forKey: .title)) ?? ""
        subtitle = try? container.decode(String.self, forKey: .subtitle)
        rows = (try? container.decode([SideGameRow].self, forKey: .rows)) ?? []
    }
}

/// A side game attached to the match — SKINS, NASSAU, WOLF, etc. — with
/// its pre-computed leaderboards.
nonisolated struct SideGame: Decodable, Hashable, Identifiable {
    let kind: String
    let leaderboards: [SideGameLeaderboard]

    var id: String { kind }

    private enum CodingKeys: String, CodingKey { case kind, leaderboards }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? container.decode(String.self, forKey: .kind)) ?? ""
        leaderboards = (try? container.decode([SideGameLeaderboard].self, forKey: .leaderboards)) ?? []
    }
}

/// One recorded event for an event-driven side game — a Snake 3-putt
/// (THREE_PUTT + matchPlayerId), a BBB award (BINGO/BANGO/BONGO +
/// matchPlayerId) or a Match press (PRESS, no player). Lenient decode:
/// malformed fields fall back to empty/zero so one bad event never
/// drops the whole list.
nonisolated struct SideGameEvent: Hashable {
    let gameKind: String
    let hole: Int
    let kind: String
    let matchPlayerId: String?
}

extension SideGameEvent: Decodable {
    private enum CodingKeys: String, CodingKey {
        case gameKind, hole, kind, matchPlayerId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        gameKind = (try? container.decode(String.self, forKey: .gameKind)) ?? ""
        hole = (try? container.decode(Int.self, forKey: .hole)) ?? 0
        kind = (try? container.decode(String.self, forKey: .kind)) ?? ""
        matchPlayerId = try? container.decode(String.self, forKey: .matchPlayerId)
    }
}

/// One market's cumulative-per-hole series row. `values[matchPlayerId]`
/// is that player's running total through `hole`. The server sends each
/// row as `{ "hole": Int, "<matchPlayerId>": Double, … }` — `hole` is
/// decoded explicitly and every remaining numeric key becomes a player
/// entry (same dynamic-key shape as OddsSeriesPoint).
nonisolated struct SideGameSeriesRow: Decodable, Hashable {
    let hole: Int
    /// matchPlayerId → cumulative value through this hole.
    let values: [String: Double]

    private struct DynamicKey: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicKey.self)
        var hole = 0
        var values: [String: Double] = [:]
        for key in container.allKeys {
            if key.stringValue == "hole" {
                if let intValue = try? container.decode(Int.self, forKey: key) {
                    hole = intValue
                } else if let doubleValue = try? container.decode(Double.self, forKey: key) {
                    hole = Int(doubleValue)
                }
            } else if let value = try? container.decode(Double.self, forKey: key) {
                values[key.stringValue] = value
            }
        }
        self.hole = hole
        self.values = values
    }
}

nonisolated struct SideGameSeriesSet: Decodable, Hashable {
    let rows: [SideGameSeriesRow]

    private enum CodingKeys: String, CodingKey { case rows }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rows = (try? container.decode([SideGameSeriesRow].self, forKey: .rows)) ?? []
    }
}

/// All side-game chart series for the match (slice 71). Absent games —
/// not enabled on the round, or ineligible (Nassau needs 18 holes,
/// Sixes needs 18 holes + 4 players) — decode to nil.
nonisolated struct SideGameSeries: Decodable, Hashable {
    let stableford: SideGameSeriesSet?
    let skins: SideGameSeriesSet?
    let nassauF9: SideGameSeriesSet?
    let nassauB9: SideGameSeriesSet?
    let nassauTotal: SideGameSeriesSet?
    let bbb: SideGameSeriesSet?
    let snake: SideGameSeriesSet?
    let wolf: SideGameSeriesSet?
    let match: SideGameSeriesSet?
    let sixes: SideGameSeriesSet?
}

nonisolated struct MatchDetailResponse: Decodable {
    var match: MatchDetail
    /// Keyed by absolute hole number (converted from string keys).
    let holeGeo: [Int: HoleGeo]
    /// Keyed by absolute hole number; holes without hazards are absent.
    let hazards: [Int: [Hazard]]
    /// Wind conditions — nil when the server has none.
    let wind: Wind?
    /// Live win odds — nil/empty when the server has none (solo rounds).
    /// Mutable so POST /call responses apply to the market in place.
    var odds: MatchOdds?
    /// Side games with pre-computed leaderboards — empty when none.
    let sideGames: [SideGame]
    /// Slice 50: current events for the event-driven games (Snake, BBB,
    /// Match press) — empty when none. Mutable so a confirmed POST
    /// applies optimistically before the quiet refetch lands.
    var sideGameEvents: [SideGameEvent]
    /// Raw per-game config JSON strings keyed by game kind (Wolf uses
    /// this in a later slice) — empty when none.
    let sideGameConfigs: [String: String]
    /// Slice 71: cumulative-per-hole chart series for each enabled side
    /// game — nil on older servers or when the round has none. Decoded
    /// leniently so malformed data never breaks the screen.
    let sideGameSeries: SideGameSeries?
    /// Hammer throws and per-hole state — empty when none.
    let hammerThrows: [HammerThrow]
    let hammerHoles: [HammerHole]
    /// Hammer sides — nil on servers that do not send them yet.
    let hammerSides: HammerSides?

    private enum CodingKeys: String, CodingKey {
        case hammerThrows, hammerHoles, hammerSides
        case match, holeGeo, hazards, wind, odds, sideGames, sideGameEvents, sideGameConfigs
        case sideGameSeries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        match = try container.decode(MatchDetail.self, forKey: .match)

        // uniquingKeysWith: keys like "1" and "01" both map to 1 —
        // Dictionary(uniqueKeysWithValues:) would trap on that.
        let rawGeo = try container.decodeIfPresent([String: HoleGeo].self, forKey: .holeGeo) ?? [:]
        holeGeo = Dictionary(rawGeo.compactMap { key, value in
            Int(key).map { ($0, value) }
        }, uniquingKeysWith: { first, _ in first })

        let rawHazards = try container.decodeIfPresent([String: [Hazard]].self, forKey: .hazards) ?? [:]
        hazards = Dictionary(rawHazards.compactMap { key, value in
            Int(key).map { ($0, value) }
        }, uniquingKeysWith: { first, _ in first })

        wind = try container.decodeIfPresent(Wind.self, forKey: .wind)
        odds = try? container.decode(MatchOdds.self, forKey: .odds)
        sideGames = (try? container.decode([SideGame].self, forKey: .sideGames)) ?? []
        sideGameEvents = (try? container.decode([SideGameEvent].self, forKey: .sideGameEvents)) ?? []
        sideGameConfigs = (try? container.decode([String: String].self, forKey: .sideGameConfigs)) ?? [:]
        sideGameSeries = try? container.decode(SideGameSeries.self, forKey: .sideGameSeries)
        hammerThrows = (try? container.decode([HammerThrow].self, forKey: .hammerThrows)) ?? []
        hammerHoles = (try? container.decode([HammerHole].self, forKey: .hammerHoles)) ?? []
        hammerSides = try? container.decode(HammerSides.self, forKey: .hammerSides)
    }
}
