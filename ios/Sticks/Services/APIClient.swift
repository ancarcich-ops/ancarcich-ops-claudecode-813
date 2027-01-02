//
//  APIClient.swift
//  Sticks
//
//  Thin client for the Sticks mobile API.
//  Base URL: https://sticks-golf.vercel.app/api/mobile
//  Errors come back as { "error": string } with 400/401/403/404.
//

import Foundation

/// API error carrying the server-provided message and HTTP status.
nonisolated struct APIError: Error, LocalizedError, Equatable {
    let message: String
    let statusCode: Int
    /// Machine-readable `reason` from the error body, when the server
    /// sent one ("gateway_error", "unreadable", …).
    var reason: String? = nil
    /// The raw error body for 5xx responses (it carries `detail` and
    /// `upstream` on scorecard reads) — kept for debug logging only.
    var rawBody: String? = nil

    var errorDescription: String? { message }
    var isUnauthorized: Bool { statusCode == 401 }
}

/// Body for POST /courses/stroke-index.
nonisolated struct StrokeIndexRequest: Encodable {
    let courseName: String
    let holes: Int
    let index: [Int]
    let matchId: String
}

/// Response for POST /courses/stroke-index. `message` carries
/// golfer-facing wording to show as-is; `roundProblem` explains why
/// the row didn't go onto the round (the card is still queued).
/// Decoded tolerantly — every field may be absent on older servers.
nonisolated struct StrokeIndexResponse: Decodable {
    let appliedToRound: Bool?
    let liveForEveryone: Bool?
    let message: String?
    let roundProblem: String?

    private enum CodingKeys: String, CodingKey {
        case appliedToRound, liveForEveryone, message, roundProblem
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appliedToRound = try? container.decodeIfPresent(Bool.self, forKey: .appliedToRound)
        liveForEveryone = try? container.decodeIfPresent(Bool.self, forKey: .liveForEveryone)
        message = try? container.decodeIfPresent(String.self, forKey: .message)
        roundProblem = try? container.decodeIfPresent(String.self, forKey: .roundProblem)
    }
}

nonisolated struct LoginRequest: Codable {
    let identifier: String
    let password: String
}

nonisolated struct LoginResponse: Codable {
    let token: String
    let user: User
}

/// Body for POST /auth/signup. A nil displayName is omitted entirely
/// (synthesized Encodable drops nil keys — intended here).
nonisolated struct SignupRequest: Encodable {
    let username: String
    let email: String
    let password: String
    let displayName: String?
    let phone: String?
}

nonisolated struct MeResponse: Codable {
    let user: User
}

nonisolated private struct ServerErrorBody: Codable {
    let error: String
    let reason: String?
    /// Machine-readable refusal code ("TWICE_IN_A_ROW", "HOLE_SETTLED",
    /// …) — surfaces through `APIError.reason` when no reason is sent.
    let problem: String?
}

/// Body for POST /matches/:id/hammer — one call carries the throw
/// and the answer together: the scorer records what the players
/// settled out loud. `response` is always sent by the app (the
/// two-step form exists server-side but the app does not use it).
nonisolated struct HammerRequest: Encodable {
    let action: String
    let hole: Int
    /// Nil for UNDO, which takes only the hole.
    let matchPlayerId: String?
    let response: String?
}

nonisolated struct HammerResponse: Decodable {
    let ok: Bool
    let seq: Int?
}

/// Body for POST /matches/:id/score. `strokes: null` clears the hole, so
/// nil MUST encode as an explicit JSON null (synthesized Codable would
/// drop the key entirely).
nonisolated struct ScoreRequest: Encodable {
    let matchPlayerId: String
    let hole: Int
    let strokes: Int?

    private enum CodingKeys: String, CodingKey {
        case matchPlayerId, hole, strokes
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(matchPlayerId, forKey: .matchPlayerId)
        try container.encode(hole, forKey: .hole)
        try container.encode(strokes, forKey: .strokes)
    }
}

nonisolated struct OkResponse: Decodable {
    let ok: Bool
}

/// Body for POST /me/target-index. `targetIndex: null` clears the goal,
/// so nil MUST encode as an explicit JSON null.
nonisolated struct TargetIndexRequest: Encodable {
    let targetIndex: Double?

    private enum CodingKeys: String, CodingKey {
        case targetIndex
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(targetIndex, forKey: .targetIndex)
    }
}

nonisolated struct TargetIndexResponse: Decodable {
    let ok: Bool
    let targetIndex: Double?
}

/// Body for POST /me/profile — only sent keys change server-side, so
/// nil fields must be OMITTED entirely (an empty string clears a field).
nonisolated struct UpdateProfileRequest: Encodable {
    let displayName: String?
    let ghinNumber: String?

    private enum CodingKeys: String, CodingKey {
        case displayName, ghinNumber
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let displayName {
            try container.encode(displayName, forKey: .displayName)
        }
        if let ghinNumber {
            try container.encode(ghinNumber, forKey: .ghinNumber)
        }
    }
}

/// Response for POST/DELETE /me/avatar — the new avatar URL (nil after
/// a delete).
nonisolated struct AvatarResponse: Decodable {
    let avatarUrl: String?
}

/// Body for POST /matches/:id/pars — one par per hole, 3–6 each.
nonisolated struct ParsRequest: Encodable {
    let pars: [Int]
}

nonisolated struct ParsResponse: Decodable {
    let ok: Bool
    let pars: [Int]
}

/// Body for POST /matches/:id/side-games — the FULL desired set of
/// side-game kinds (the server reconciles adds and removes).
nonisolated struct SideGamesRequest: Encodable {
    let kinds: [String]
}

nonisolated struct SideGamesResponse: Decodable {
    let ok: Bool
    let kinds: [String]
}

/// Body for POST /matches/:id/side-game-event. A nil matchPlayerId is
/// OMITTED entirely (synthesized Encodable drops nil keys — intended:
/// BBB clears an award by sending no matchPlayerId, and PRESS never
/// carries one).
nonisolated struct SideGameEventRequest: Encodable {
    let kind: String
    let hole: Int
    let matchPlayerId: String?
}

/// Body for POST /matches/:id/side-game-config — { kind, config }.
/// Generic over the config payload (TargetsConfig, WolfConfig, …).
nonisolated struct SideGameConfigRequest<C: Encodable>: Encodable {
    let kind: String
    let config: C
}

/// Response for POST /matches/:id/side-game-config — `dropped` names
/// the keys that didn't survive, which means the app sent a field the
/// server doesn't know. A bug to fix, never a warning to ignore.
nonisolated struct SideGameConfigResponse: Decodable {
    let ok: Bool
    let dropped: [String]?
}

nonisolated struct SharesResponse: Decodable {
    let shares: [RoundShare]
}

nonisolated struct ShareResponse: Decodable {
    let share: RoundShare
}

/// Body for POST /matches/:id/shares. A nil destAddress is omitted
/// entirely (synthesized Encodable drops nil keys — intended here).
nonisolated struct CreateShareRequest: Encodable {
    let includeScores: Bool
    let destAddress: String?
    let bufferMin: Int
}

/// Body for POST /groups.
nonisolated struct CreateGroupRequest: Encodable {
    let name: String
}

/// Body for POST /groups/join.
nonisolated struct JoinGroupRequest: Encodable {
    let code: String
}

/// Body for POST /matches/:id/call. `pickedPlayerId: null` withdraws
/// the caller's crowd call, so nil MUST encode as an explicit JSON null
/// (synthesized Codable would drop the key entirely).
nonisolated struct CallRequest: Encodable {
    let pickedPlayerId: String?

    private enum CodingKeys: String, CodingKey {
        case pickedPlayerId
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(pickedPlayerId, forKey: .pickedPlayerId)
    }
}

/// Response for POST /matches/:id/call — applied straight to the local
/// odds (myCall / wagerCounts / totalCalls, plus re-blended
/// probabilities when the server includes them). A quiet refetch
/// follows so the chart/weights catch up too.
nonisolated struct CallResult: Decodable {
    let ok: Bool
    let myCall: String?
    let wagerCounts: [String: Int]
    let totalCalls: Int
    /// Re-blended win probabilities after the call — optional, older
    /// servers may omit it.
    let probabilities: [String: Double]?

    private enum CodingKeys: String, CodingKey {
        case ok, myCall, wagerCounts, totalCalls, probabilities
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? container.decode(Bool.self, forKey: .ok)) ?? false
        myCall = try? container.decode(String.self, forKey: .myCall)
        wagerCounts = (try? container.decode([String: Int].self, forKey: .wagerCounts)) ?? [:]
        totalCalls = (try? container.decode(Int.self, forKey: .totalCalls)) ?? 0
        probabilities = try? container.decode([String: Double].self, forKey: .probabilities)
    }
}

/// Body for POST /matches/:id/claim-seat — links an unlinked seat
/// (added by name, userId == null) to the caller's account.
nonisolated struct ClaimSeatRequest: Encodable {
    let matchPlayerId: String
}

/// Body for POST /matches/:id/tee (FIX TEE crowdfix).
nonisolated struct TeeRequest: Encodable {
    let hole: Int
    let lat: Double
    let lng: Double
    let accuracyYd: Int
}

/// Response for POST /matches/:id/tee. The server returns 200 with
/// `ok: false` + a human-readable `reason` when it rejects the fix
/// (accuracy worse than ±35y or a position inconsistent with the
/// scorecard distance). `reason` is shown to the user verbatim.
nonisolated struct TeeResponse: Decodable {
    let ok: Bool
    let reason: String?
}

// MARK: - Follows (slice 68)

/// A person in the follow graph — search results, requests, and the
/// following/followers lists all share this shape. Email/phone are
/// never returned by the server.
nonisolated struct FollowUser: Identifiable, Hashable {
    let id: String
    let username: String
    let displayName: String?
    let avatarUrl: String?
    let avatarSeed: String?
    let avatarVariant: String?

    /// Best display label — the custom name, else @username.
    var name: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return username
    }
}

extension FollowUser: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, username, displayName, avatarUrl, avatarSeed, avatarVariant
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        displayName = try? container.decodeIfPresent(String.self, forKey: .displayName)
        avatarUrl = try? container.decodeIfPresent(String.self, forKey: .avatarUrl)
        avatarSeed = try? container.decodeIfPresent(String.self, forKey: .avatarSeed)
        avatarVariant = try? container.decodeIfPresent(String.self, forKey: .avatarVariant)
    }
}

/// One people-search hit — a FollowUser plus my relationship to them.
nonisolated struct UserSearchResult: Identifiable, Hashable {
    let user: FollowUser
    /// "none" | "pending" | "accepted".
    let followState: String

    var id: String { user.id }
}

extension UserSearchResult: Decodable {
    private enum CodingKeys: String, CodingKey {
        case followState
    }

    init(from decoder: Decoder) throws {
        user = try FollowUser(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        followState = try container.decodeIfPresent(String.self, forKey: .followState) ?? "none"
    }
}

/// Someone asking to follow me, with when they asked.
nonisolated struct FollowRequestRow: Identifiable, Hashable {
    let user: FollowUser
    let since: Date?

    var id: String { user.id }
}

extension FollowRequestRow: Decodable {
    private enum CodingKeys: String, CodingKey {
        case user, since
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        user = try container.decode(FollowUser.self, forKey: .user)
        since = try? container.decodeIfPresent(Date.self, forKey: .since)
    }
}

/// Wraps an element decode so one malformed entry drops out of a list
/// instead of failing the whole payload.
nonisolated private struct LossyFollowElement<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) {
        value = try? T(from: decoder)
    }
}

/// GET /follows — the People screen data.
nonisolated struct FollowsResponse: Decodable {
    /// People asking to follow me (approval pending).
    let requests: [FollowRequestRow]
    /// People I follow (accepted).
    let following: [FollowUser]
    /// People who follow me (accepted).
    let followers: [FollowUser]
    /// My "public profile" toggle — anyone can follow without approval.
    let autoAcceptFollows: Bool
    /// My searchable phone (last-10 digits) — nil when unset.
    let phone: String?

    private enum CodingKeys: String, CodingKey {
        case requests, following, followers, autoAcceptFollows, phone
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lossyRequests = try container.decodeIfPresent(
            [LossyFollowElement<FollowRequestRow>].self, forKey: .requests
        ) ?? []
        requests = lossyRequests.compactMap { $0.value }
        let lossyFollowing = try container.decodeIfPresent(
            [LossyFollowElement<FollowUser>].self, forKey: .following
        ) ?? []
        following = lossyFollowing.compactMap { $0.value }
        let lossyFollowers = try container.decodeIfPresent(
            [LossyFollowElement<FollowUser>].self, forKey: .followers
        ) ?? []
        followers = lossyFollowers.compactMap { $0.value }
        autoAcceptFollows = try container.decodeIfPresent(Bool.self, forKey: .autoAcceptFollows) ?? false
        phone = try? container.decodeIfPresent(String.self, forKey: .phone)
    }
}

nonisolated private struct UserSearchResponse: Decodable {
    let users: [UserSearchResult]

    private enum CodingKeys: String, CodingKey {
        case users
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let lossy = try container.decodeIfPresent(
            [LossyFollowElement<UserSearchResult>].self, forKey: .users
        ) ?? []
        users = lossy.compactMap { $0.value }
    }
}

/// Body for POST /follows — one action per call. Nil fields are
/// OMITTED by the synthesized Encodable — intended: `request`/`unfollow`
/// carry only userId, `setAutoAccept` only `on`, `setPhone` only
/// `phone` ("" removes it).
nonisolated struct FollowActionRequest: Encodable {
    let action: String
    let userId: String?
    let on: Bool?
    let phone: String?
}

/// Response for POST /follows — `state` present for `request`
/// ("pending", or "accepted" when the target auto-accepts), `phone`
/// present for `setPhone`.
nonisolated struct FollowActionResponse: Decodable {
    let ok: Bool
    let state: String?
    let phone: String?

    private enum CodingKeys: String, CodingKey {
        case ok, state, phone
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? container.decode(Bool.self, forKey: .ok)) ?? false
        state = try? container.decodeIfPresent(String.self, forKey: .state)
        phone = try? container.decodeIfPresent(String.self, forKey: .phone)
    }
}

// MARK: - Remote push (slice 71)

/// Body for POST /me/push-token — upserts this device's APNs token.
nonisolated struct PushTokenRequest: Encodable {
    let token: String
    let platform: String
    let environment: String
    let appVersion: String?
}

nonisolated struct PushPrefsResponse: Decodable {
    let prefs: PushPrefs

    private enum CodingKeys: String, CodingKey {
        case prefs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        prefs = try container.decodeIfPresent(PushPrefs.self, forKey: .prefs) ?? PushPrefs()
    }
}

/// Body for POST /matches/:id/alerts — the caller's per-round alert
/// override ("default" | "all" | "mute").
nonisolated struct RoundAlertModeRequest: Encodable {
    let mode: String
}

/// Response for GET/POST /matches/:id/alerts. A missing/unknown mode
/// decodes as `.standard` (no override).
nonisolated struct RoundAlertModeResponse: Decodable {
    let mode: RoundAlertMode

    private enum CodingKeys: String, CodingKey {
        case mode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? container.decodeIfPresent(RoundAlertMode.self, forKey: .mode)) ?? .standard
    }
}

nonisolated struct APIClient {
    static let shared = APIClient()

    private let baseURL = URL(string: "https://sticks-golf.vercel.app/api/mobile")!
    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init(session: URLSession = .shared) {
        self.session = session
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            guard let date = APIClient.parseISO8601(raw) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unrecognized date format: \(raw)"
                )
            }
            return date
        }
    }

    /// Parses ISO-8601 timestamps with or without fractional seconds.
    private static func parseISO8601(_ string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }

    // MARK: - Endpoints

    /// POST /auth/login
    func login(identifier: String, password: String) async throws -> LoginResponse {
        var request = makeRequest(path: "auth/login", method: "POST")
        request.httpBody = try encoder.encode(LoginRequest(identifier: identifier, password: password))
        return try await perform(request)
    }

    /// POST /auth/signup — creates an account and returns the same
    /// { token, user } shape as /auth/login, so success flows straight
    /// into the signed-in state. 400s carry server messages (taken
    /// username, existing email, weak password) shown verbatim.
    func signup(
        username: String,
        email: String,
        password: String,
        displayName: String?,
        phone: String? = nil
    ) async throws -> LoginResponse {
        var request = makeRequest(path: "auth/signup", method: "POST")
        request.httpBody = try encoder.encode(
            SignupRequest(username: username, email: email, password: password, displayName: displayName, phone: phone)
        )
        return try await perform(request)
    }

    /// GET /me — validates the stored token on launch.
    func me(token: String) async throws -> MeResponse {
        let request = makeRequest(path: "me", method: "GET", token: token)
        return try await perform(request)
    }

    /// GET /matches — the caller's matches, most recent first (max 50).
    /// `group` scopes the feed server-side (cross-group visibility):
    /// nil/absent → the default feed (public + your groups + rounds
    /// involving your groups' members), "public" → ungrouped rounds
    /// only, a group id → rounds posted to that group OR involving any
    /// of its members. The client can't replicate this filter locally.
    func matches(group: String? = nil, token: String) async throws -> MatchesResponse {
        let items = group.map { [URLQueryItem(name: "group", value: $0)] } ?? []
        let request = makeRequest(path: "matches", method: "GET", queryItems: items, token: token)
        return try await perform(request)
    }

    /// GET /matches/:id — full match detail with scorecard, geo, hazards.
    func matchDetail(id: String, token: String) async throws -> MatchDetailResponse {
        let request = makeRequest(path: "matches/\(id)", method: "GET", token: token)
        return try await perform(request)
    }

    /// POST /matches/:id/score — saves (or clears, with nil) a hole score.
    func postScore(matchId: String, matchPlayerId: String, hole: Int, strokes: Int?, token: String) async throws {
        var request = makeRequest(path: "matches/\(matchId)/score", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            ScoreRequest(matchPlayerId: matchPlayerId, hole: hole, strokes: strokes)
        )
        let _: OkResponse = try await perform(request)
    }

    /// POST /matches/:id/reactions — toggles the caller's reaction on
    /// the round (no target fields) or a scored hole (matchPlayerId +
    /// hole TOGETHER — the server 400s a hole without a player). The
    /// response carries the target's FULL post-toggle tally, so callers
    /// reconcile instead of counting locally.
    func toggleReaction(
        matchId: String,
        emoji: String,
        matchPlayerId: String? = nil,
        hole: Int? = nil,
        token: String
    ) async throws -> ReactionToggleResponse {
        var request = makeRequest(path: "matches/\(matchId)/reactions", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            ReactionRequest(emoji: emoji, matchPlayerId: matchPlayerId, hole: hole)
        )
        return try await perform(request)
    }

    /// GET /matches/:id/reactions?target=… — one target's tallies WITH
    /// the reactors (the who-reacted sheet). Target is "round" or
    /// "hole:<matchPlayerId>:<hole>"; users arrive newest-first. Backed
    /// by docs/reactions-who-reacted-spec.md.
    func reactionUsers(
        matchId: String,
        targetKey: String,
        token: String
    ) async throws -> ReactionWhoResponse {
        let request = makeRequest(
            path: "matches/\(matchId)/reactions",
            method: "GET",
            queryItems: [URLQueryItem(name: "target", value: targetKey)],
            token: token
        )
        return try await perform(request)
    }

    /// POST /matches/:id/comments — adds the caller's comment to the
    /// round (no target fields) or a scored hole (matchPlayerId + hole
    /// TOGETHER, like reactions). The response carries the target's
    /// FULL post-write list, oldest first, so callers reconcile.
    /// Backed by docs/comments-spec.md.
    func postComment(
        matchId: String,
        text: String,
        matchPlayerId: String? = nil,
        hole: Int? = nil,
        token: String
    ) async throws -> CommentListResponse {
        var request = makeRequest(path: "matches/\(matchId)/comments", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            CommentRequest(text: text, matchPlayerId: matchPlayerId, hole: hole)
        )
        return try await perform(request)
    }

    /// DELETE /matches/:id/comments/:commentId — removes the caller's
    /// own comment (the round's creator may delete any). The response
    /// carries the target's remaining list, oldest first.
    func deleteComment(
        matchId: String,
        commentId: String,
        token: String
    ) async throws -> CommentListResponse {
        let request = makeRequest(path: "matches/\(matchId)/comments/\(commentId)", method: "DELETE", token: token)
        return try await perform(request)
    }

    /// POST /matches/:id/complete — marks the round finished. No body;
    /// idempotent, so re-posting on an already-completed match is safe.
    func postComplete(matchId: String, token: String) async throws {
        let request = makeRequest(path: "matches/\(matchId)/complete", method: "POST", token: token)
        let _: OkResponse = try await perform(request)
    }

    /// POST /matches/:id/reopen — reverts a COMPLETED round so scoring
    /// can resume (IN_PROGRESS, or UPCOMING if no scores). Creator-only;
    /// a 403 carries a server message shown verbatim.
    func postReopen(matchId: String, token: String) async throws {
        let request = makeRequest(path: "matches/\(matchId)/reopen", method: "POST", token: token)
        let _: OkResponse = try await perform(request)
    }

    /// POST /matches/:id/pars — creator-only par overrides (3–6 per
    /// hole, any status). 400/403 carry server messages shown verbatim.
    func setPars(matchId: String, pars: [Int], token: String) async throws -> [Int] {
        var request = makeRequest(path: "matches/\(matchId)/pars", method: "POST", token: token)
        request.httpBody = try encoder.encode(ParsRequest(pars: pars))
        let response: ParsResponse = try await perform(request)
        return response.pars
    }

    /// POST /matches/:id/side-games — replaces the match's side games
    /// with the full desired set of kinds. Creator-only; 400/403 carry
    /// server messages shown verbatim.
    func setSideGames(matchId: String, kinds: [String], token: String) async throws -> [String] {
        var request = makeRequest(path: "matches/\(matchId)/side-games", method: "POST", token: token)
        request.httpBody = try encoder.encode(SideGamesRequest(kinds: kinds))
        let response: SideGamesResponse = try await perform(request)
        return response.kinds
    }

    /// GET /matches/:id/side-games — the server-driven games picker:
    /// which games exist, their blurbs, what's on, and eligibility
    /// (editable/reason gate the whole screen; locked marks the
    /// team-vs-team row that can't be turned off). Slice 99.
    func sideGamesPicker(matchId: String, token: String) async throws -> SideGamesPicker {
        let request = makeRequest(path: "matches/\(matchId)/side-games", method: "GET", token: token)
        return try await perform(request)
    }

    /// POST /matches/:id/scoring — round scoring mid-round (slice 100):
    /// scoring mode, posted group, and per-player handicaps by
    /// matchPlayerId. Creator-only, refused once the round is final.
    /// Every field optional — send only what changed. Reconcile against
    /// the response: the server drops an unrecognised mode and falls an
    /// unknown group back to public.
    func setRoundScoring(matchId: String, body: ScoringUpdate, token: String) async throws -> ScoringResponse {
        var request = makeRequest(path: "matches/\(matchId)/scoring", method: "POST", token: token)
        request.httpBody = try encoder.encode(body)
        return try await perform(request)
    }

    /// POST /matches/:id/side-game-event — records one event for an
    /// event-driven side game: THREE_PUTT toggles a Snake 3-putt,
    /// BINGO/BANGO/BONGO assign (or clear, with nil matchPlayerId) a BBB
    /// award, PRESS toggles a Match press. Creator + seated players
    /// only; 400s (game not enabled, round final) carry server messages
    /// shown verbatim.
    func recordSideGameEvent(matchId: String, kind: String, hole: Int, matchPlayerId: String?, token: String) async throws {
        var request = makeRequest(path: "matches/\(matchId)/side-game-event", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            SideGameEventRequest(kind: kind, hole: hole, matchPlayerId: matchPlayerId)
        )
        let _: OkResponse = try await perform(request)
    }

    /// POST /matches/:id/hammer — records one hammer throw WITH its
    /// answer ("ACCEPTED" / "DECLINED") for the hole being played.
    /// 409 refusals carry a `problem` code and a plain `error` the
    /// caller shows as-is (TWICE_IN_A_ROW, HOLE_SETTLED, …).
    func recordHammer(matchId: String, hole: Int, matchPlayerId: String, response: String, token: String) async throws {
        var request = makeRequest(path: "matches/\(matchId)/hammer", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            HammerRequest(action: "THROW", hole: hole, matchPlayerId: matchPlayerId, response: response)
        )
        let _: HammerResponse = try await perform(request)
    }

    /// POST /matches/:id/hammer {action: "UNDO"} — removes the last
    /// throw on the hole, settled or not. 409 NOTHING_TO_UNDO.
    func undoHammer(matchId: String, hole: Int, token: String) async throws {
        var request = makeRequest(path: "matches/\(matchId)/hammer", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            HammerRequest(action: "UNDO", hole: hole, matchPlayerId: nil, response: nil)
        )
        let _: HammerResponse = try await perform(request)
    }

    /// POST /matches/:id/side-game-config — saves a game's settings
    /// (Targets stat/target/ante, Wolf rotation/push rule). Creator-only;
    /// 400/403 carry server messages shown verbatim. Returns the keys
    /// the server dropped — non-empty means the app sent an unknown
    /// field name and the setting silently did nothing.
    func setSideGameConfig<C: Encodable>(matchId: String, kind: String, config: C, token: String) async throws -> [String] {
        var request = makeRequest(path: "matches/\(matchId)/side-game-config", method: "POST", token: token)
        request.httpBody = try encoder.encode(SideGameConfigRequest(kind: kind, config: config))
        let response: SideGameConfigResponse = try await perform(request)
        return response.dropped ?? []
    }

    /// GET /matches/:id/recap — the post-round recap, server-computed.
    /// 404 when nothing is scored yet (no entry point should exist);
    /// 403 when the caller can't see the round.
    func recap(matchId: String, token: String) async throws -> RoundRecap {
        let request = makeRequest(path: "matches/\(matchId)/recap", method: "GET", token: token)
        return try await perform(request)
    }

    /// GET /matches/:id/shares — the caller's live share links for a round.
    func listShares(matchId: String, token: String) async throws -> [RoundShare] {
        let request = makeRequest(path: "matches/\(matchId)/shares", method: "GET", token: token)
        let response: SharesResponse = try await perform(request)
        return response.shares
    }

    /// POST /matches/:id/shares — creates a live share link.
    func createShare(
        matchId: String,
        includeScores: Bool,
        destAddress: String?,
        bufferMin: Int,
        token: String
    ) async throws -> RoundShare {
        var request = makeRequest(path: "matches/\(matchId)/shares", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            CreateShareRequest(includeScores: includeScores, destAddress: destAddress, bufferMin: bufferMin)
        )
        let response: ShareResponse = try await perform(request)
        return response.share
    }

    /// DELETE /shares/:id — stops (revokes) a live share link.
    func deleteShare(shareId: String, token: String) async throws {
        let request = makeRequest(path: "shares/\(shareId)", method: "DELETE", token: token)
        let _: OkResponse = try await perform(request)
    }

    /// POST /matches/:id/call — places (or withdraws, with nil) the
    /// caller's crowd call on a player. One call per user; 400 when the
    /// market is closed, with the server message shown verbatim.
    func placeCall(matchId: String, pickedPlayerId: String?, token: String) async throws -> CallResult {
        var request = makeRequest(path: "matches/\(matchId)/call", method: "POST", token: token)
        request.httpBody = try encoder.encode(CallRequest(pickedPlayerId: pickedPlayerId))
        return try await perform(request)
    }

    /// POST /matches/:id/claim-seat — links an unlinked seat to the
    /// caller. The seat keeps its display name; only the account link
    /// changes. 400/403 carry server messages (already seated / already
    /// claimed / not a member / not in round) shown verbatim.
    func claimSeat(matchId: String, matchPlayerId: String, token: String) async throws {
        var request = makeRequest(path: "matches/\(matchId)/claim-seat", method: "POST", token: token)
        request.httpBody = try encoder.encode(ClaimSeatRequest(matchPlayerId: matchPlayerId))
        let _: OkResponse = try await perform(request)
    }

    /// POST /matches/:id/tee — crowdfix the tee position from live GPS.
    func postTee(matchId: String, hole: Int, lat: Double, lng: Double, accuracyYd: Int, token: String) async throws -> TeeResponse {
        var request = makeRequest(path: "matches/\(matchId)/tee", method: "POST", token: token)
        request.httpBody = try encoder.encode(TeeRequest(hole: hole, lat: lat, lng: lng, accuracyYd: accuracyYd))
        return try await perform(request)
    }

    /// GET /groups — the caller's groups.
    func groups(token: String) async throws -> GroupsResponse {
        let request = makeRequest(path: "groups", method: "GET", token: token)
        return try await perform(request)
    }

    /// POST /groups — creates a group and returns it (with invite code).
    func createGroup(name: String, token: String) async throws -> GroupResponse {
        var request = makeRequest(path: "groups", method: "POST", token: token)
        request.httpBody = try encoder.encode(CreateGroupRequest(name: name))
        return try await perform(request)
    }

    /// POST /groups/join — joins via invite code. A 404 carries the
    /// server's error message, shown to the user verbatim.
    func joinGroup(code: String, token: String) async throws -> GroupResponse {
        var request = makeRequest(path: "groups/join", method: "POST", token: token)
        request.httpBody = try encoder.encode(JoinGroupRequest(code: code))
        return try await perform(request)
    }

    /// GET /tournaments — the caller's tournaments, newest first.
    func tournaments(token: String) async throws -> TournamentsResponse {
        let request = makeRequest(path: "tournaments", method: "GET", token: token)
        return try await perform(request)
    }

    /// GET /formats — the scoring-format registry, grouped by side
    /// size. Drives the create-tournament picker; never hard-code a
    /// copy of this list in the app.
    func formats(token: String) async throws -> FormatsResponse {
        let request = makeRequest(path: "formats", method: "GET", token: token)
        return try await perform(request)
    }

    /// GET /round-options — the new-round form's labels, blurbs and
    /// rules (player counts, formats, scoring modes, team handicap
    /// modes, team rules). Slice 92: the app builds its Round step from
    /// this instead of hard-coding, so it always matches the website.
    func roundOptions(token: String) async throws -> RoundOptionsResponse {
        let request = makeRequest(path: "round-options", method: "GET", token: token)
        return try await perform(request)
    }

    /// GET /round-templates — the signed-in player's saved round setups,
    /// newest first in the server's order (never re-sorted locally).
    /// Capped at 8, matching the web. Slice 94.
    func roundTemplates(token: String) async throws -> [RoundTemplate] {
        let request = makeRequest(path: "round-templates", method: "GET", token: token)
        let response: RoundTemplatesResponse = try await perform(request)
        return Array(response.templates.prefix(8))
    }

    /// GET /tournaments/:id — full tournament detail with rounds,
    /// roster, cumulative leaderboard, and win odds. 403/404 carry
    /// server messages shown verbatim.
    func tournamentDetail(id: String, token: String) async throws -> TournamentDetailResponse {
        let request = makeRequest(path: "tournaments/\(id)", method: "GET", token: token)
        return try await perform(request)
    }

    /// POST /tournaments — creates a tournament and returns its id +
    /// invite code. 400s carry server messages shown verbatim.
    func createTournament(_ body: CreateTournamentRequest, token: String) async throws -> CreateTournamentResponse {
        var request = makeRequest(path: "tournaments", method: "POST", token: token)
        request.httpBody = try encoder.encode(body)
        return try await perform(request)
    }

    /// POST /tournaments/join — joins via invite code (+ optional
    /// handicap). A 404 carries the server's bad-code message, shown
    /// to the user verbatim.
    func joinTournament(code: String, handicap: Double?, token: String) async throws -> JoinTournamentResponse {
        var request = makeRequest(path: "tournaments/join", method: "POST", token: token)
        request.httpBody = try encoder.encode(JoinTournamentRequest(code: code, handicap: handicap))
        return try await perform(request)
    }

    /// POST /tournaments/:id/teams — forms ONE side from the given
    /// roster entry ids. Refusals (403 creator-only, 400 wrong count /
    /// already seated) carry the server's message verbatim.
    func formTeam(tournamentId: String, playerIds: [String], token: String) async throws -> TournamentMutationResponse {
        var request = makeRequest(path: "tournaments/\(tournamentId)/teams", method: "POST", token: token)
        request.httpBody = try encoder.encode(FormTeamRequest(playerIds: playerIds))
        return try await perform(request)
    }

    /// POST /tournaments/:id/teams/auto — seat everyone the server
    /// can, honouring mutual partner requests. Returns the counts.
    func autoSeatTeams(tournamentId: String, token: String) async throws -> AutoSeatResponse {
        let request = makeRequest(path: "tournaments/\(tournamentId)/teams/auto", method: "POST", token: token)
        return try await perform(request)
    }

    /// DELETE /tournaments/:id/teams/:team — disband one side; its
    /// players return to unassigned.
    func disbandTeam(tournamentId: String, team: Int, token: String) async throws -> TournamentMutationResponse {
        let request = makeRequest(path: "tournaments/\(tournamentId)/teams/\(team)", method: "DELETE", token: token)
        return try await perform(request)
    }

    /// PATCH /tournaments/:id/roster/:playerId — sets the ROSTER
    /// handicap (seeds rounds created from now on; never rewrites an
    /// existing round — those carry their own, deliberately). Pass
    /// `clear: true` to send `null`; never send 0 for "don't know" —
    /// a scratch player and an unknown player are different things.
    func setRosterHandicap(
        tournamentId: String,
        playerId: String,
        handicap: Double,
        token: String
    ) async throws -> TournamentMutationResponse {
        var request = makeRequest(
            path: "tournaments/\(tournamentId)/roster/\(playerId)", method: "PATCH", token: token
        )
        request.httpBody = try encoder.encode(HandicapPatchBody(handicap: handicap))
        return try await perform(request)
    }

    /// Same route with `clear: true` — the body carries `"handicap": null`
    /// (explicitly encoded, not omitted).
    func clearRosterHandicap(
        tournamentId: String,
        playerId: String,
        token: String
    ) async throws -> TournamentMutationResponse {
        var request = makeRequest(
            path: "tournaments/\(tournamentId)/roster/\(playerId)", method: "PATCH", token: token
        )
        request.httpBody = Data("{\"handicap\":null}".utf8)
        return try await perform(request)
    }

    /// DELETE /tournaments/:id/roster/:playerId — removes the entry.
    func removeRosterPlayer(
        tournamentId: String,
        playerId: String,
        token: String
    ) async throws -> TournamentMutationResponse {
        let request = makeRequest(
            path: "tournaments/\(tournamentId)/roster/\(playerId)", method: "DELETE", token: token
        )
        return try await perform(request)
    }

    /// PATCH /tournaments/:id — open / close sign-ups.
    func setSignupsOpen(tournamentId: String, open: Bool, token: String) async throws -> TournamentMutationResponse {
        var request = makeRequest(path: "tournaments/\(tournamentId)", method: "PATCH", token: token)
        request.httpBody = try encoder.encode(SignupsPatchBody(signupsOpen: open))
        return try await perform(request)
    }

    /// PATCH /tournaments/:id — call the event (status COMPLETED).
    func completeTournament(tournamentId: String, token: String) async throws -> TournamentMutationResponse {
        var request = makeRequest(path: "tournaments/\(tournamentId)", method: "PATCH", token: token)
        request.httpBody = Data("{\"status\":\"COMPLETED\"}".utf8)
        return try await perform(request)
    }

    /// DELETE /tournaments/:id — removes the tournament, its roster,
    /// its rounds and their scores. Not undoable.
    func deleteTournament(tournamentId: String, token: String) async throws -> TournamentMutationResponse {
        let request = makeRequest(path: "tournaments/\(tournamentId)", method: "DELETE", token: token)
        return try await perform(request)
    }

    /// PATCH /tournaments/:id/me — the caller's own entry. Nil fields
    /// are left untouched (synthesized Encodable omits them).
    func patchMyEntry(
        tournamentId: String,
        handicap: Double?,
        partnerName: String?,
        token: String
    ) async throws -> TournamentMutationResponse {
        var request = makeRequest(path: "tournaments/\(tournamentId)/me", method: "PATCH", token: token)
        request.httpBody = try encoder.encode(
            MyEntryPatchBody(handicap: handicap, partnerName: partnerName)
        )
        return try await perform(request)
    }

    /// GET /stats — the caller's personal stats + handicap baselines.
    /// 404 means nothing is logged yet (shown as an empty state).
    func stats(token: String) async throws -> StatsResponse {
        let request = makeRequest(path: "stats", method: "GET", token: token)
        return try await perform(request)
    }

    /// GET /users/:username/stats — another member's read-only stats.
    /// Same envelope as /stats plus `isSelf` (true when the username
    /// resolves to the caller). The server nulls ghin/targetIndex and
    /// forces createdByMe false. 404 when the name has no account.
    /// The raw username is passed to appendingPathComponent, which
    /// percent-encodes it (pre-encoding here would double-encode).
    /// Since server #667 the path segment may also be an account id —
    /// unambiguous where usernames can collide by case.
    func userStats(username: String, token: String) async throws -> StatsResponse {
        let request = makeRequest(path: "users/\(username)/stats", method: "GET", token: token)
        return try await perform(request)
    }

    /// GET /users/search?q= — open people search. Fuzzy on
    /// username/display-name, exact on email/phone (the server never
    /// returns either).
    func searchUsers(q: String, token: String) async throws -> [UserSearchResult] {
        let request = makeRequest(
            path: "users/search",
            method: "GET",
            queryItems: [URLQueryItem(name: "q", value: q)],
            token: token
        )
        let response: UserSearchResponse = try await perform(request)
        return response.users
    }

    /// GET /follows — my requests / following / followers plus the
    /// auto-accept toggle and searchable phone.
    func getFollows(token: String) async throws -> FollowsResponse {
        let request = makeRequest(path: "follows", method: "GET", token: token)
        return try await perform(request)
    }

    /// POST /follows — one follow action per call: `request` /
    /// `unfollow` / `accept` / `decline` (with userId), `setAutoAccept`
    /// (with on), `setPhone` (with phone; "" removes). 400s carry
    /// server messages shown verbatim.
    @discardableResult
    func followAction(
        _ action: String,
        userId: String? = nil,
        on: Bool? = nil,
        phone: String? = nil,
        token: String
    ) async throws -> FollowActionResponse {
        var request = makeRequest(path: "follows", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            FollowActionRequest(action: action, userId: userId, on: on, phone: phone)
        )
        return try await perform(request)
    }

    /// GET /me/profile — the caller's editable profile.
    func profile(token: String) async throws -> ProfileResponse {
        let request = makeRequest(path: "me/profile", method: "GET", token: token)
        return try await perform(request)
    }

    /// POST /me/profile — updates only the keys provided (nil = untouched,
    /// empty string = cleared). 400s carry server messages shown verbatim.
    func updateProfile(displayName: String? = nil, ghinNumber: String? = nil, token: String) async throws -> ProfileResponse {
        var request = makeRequest(path: "me/profile", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            UpdateProfileRequest(displayName: displayName, ghinNumber: ghinNumber)
        )
        return try await perform(request)
    }

    /// POST /me/avatar — uploads raw JPEG bytes (max 4 MB, downscaled
    /// client-side). 400/503 carry server messages shown verbatim.
    func uploadAvatar(jpegData: Data, token: String) async throws -> AvatarResponse {
        var request = makeRequest(path: "me/avatar", method: "POST", token: token)
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = jpegData
        request.timeoutInterval = 60
        return try await perform(request)
    }

    /// POST /imports/scorecard — the server reads one scorecard
    /// screenshot (raw JPEG) and returns its holes, pars and scores.
    /// Errors (400/413/422/429/503) carry golfer-facing messages shown
    /// verbatim. Spec: docs/scorecard-import-spec.md.
    func importScorecard(jpegData: Data, token: String) async throws -> ScorecardImportResponse {
        var request = makeRequest(path: "imports/scorecard", method: "POST", token: token)
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = jpegData
        // A read takes ~55 s on a paper card, and the server may retry a
        // transient upstream failure once internally — 60 s cut off reads
        // the server was about to return successfully.
        request.timeoutInterval = 180
        return try await perform(request)
    }

    /// POST /courses/stroke-index — queues a photographed card's
    /// handicap row for the course and, with `matchId`, applies it to
    /// that round when the server allows (no scores yet, sender plays
    /// in it, card matches the round). `liveForEveryone` stays false —
    /// the row is checked before it goes live for other golfers.
    /// 422 not_a_ranking: the row wasn't a complete ranking — never
    /// send a partial one. 429: rate limited (20/hour per user).
    func submitStrokeIndex(
        courseName: String,
        holes: Int,
        index: [Int],
        matchId: String,
        token: String
    ) async throws -> StrokeIndexResponse {
        var request = makeRequest(path: "courses/stroke-index", method: "POST", token: token)
        request.httpBody = try encoder.encode(StrokeIndexRequest(
            courseName: courseName, holes: holes, index: index, matchId: matchId
        ))
        request.timeoutInterval = 60
        return try await perform(request)
    }

    /// DELETE /me/avatar — removes the photo; the profile falls back to
    /// the initials bubble.
    func deleteAvatar(token: String) async throws {
        let request = makeRequest(path: "me/avatar", method: "DELETE", token: token)
        let _: AvatarResponse = try await perform(request)
    }

    /// POST /me/target-index — sets (or clears, with nil) the player's
    /// index goal.
    func setTargetIndex(_ targetIndex: Double?, token: String) async throws -> TargetIndexResponse {
        var request = makeRequest(path: "me/target-index", method: "POST", token: token)
        request.httpBody = try encoder.encode(TargetIndexRequest(targetIndex: targetIndex))
        return try await perform(request)
    }

    /// DELETE /me — permanently deletes the caller's account and its
    /// data server-side. The token is invalidated; callers must sign
    /// out locally on success. The response body shape is not relied
    /// on — any 2xx counts as deleted.
    func deleteAccount(token: String) async throws {
        let request = makeRequest(path: "me", method: "DELETE", token: token)
        try await performExpectingSuccess(request)
    }

    /// DELETE /matches/:id — removes a round. 403 (non-creator) carries
    /// a server message shown verbatim.
    func deleteMatch(id: String, token: String) async throws {
        let request = makeRequest(path: "matches/\(id)", method: "DELETE", token: token)
        let _: OkResponse = try await perform(request)
    }

    /// DELETE /matches/:id/my-scores — removes only the caller's scores
    /// from a round; other players keep theirs. 403 (not a player)
    /// carries a server message shown verbatim.
    func removeMyScores(matchId: String, token: String) async throws {
        let request = makeRequest(path: "matches/\(matchId)/my-scores", method: "DELETE", token: token)
        let _: OkResponse = try await perform(request)
    }

    /// GET /groups/:id/leaderboard — group standings, champions, course
    /// records and streaks. 403 (not a member) and 404 (unknown group)
    /// carry server messages shown verbatim.
    func groupLeaderboard(groupId: String, token: String) async throws -> GroupLeaderboardResponse {
        let request = makeRequest(path: "groups/\(groupId)/leaderboard", method: "GET", token: token)
        return try await perform(request)
    }

    /// GET /groups/:id/members — the group's full roster (owner
    /// first, then by join date). Caller must be a member; 403/404
    /// carry server messages shown verbatim.
    func groupMembers(groupId: String, token: String) async throws -> GroupMembersResponse {
        let request = makeRequest(path: "groups/\(groupId)/members", method: "GET", token: token)
        return try await perform(request)
    }

    /// GET /courses?q= — course search by name. Pass the device's fix
    /// when one is known: the server computes distanceMi only for
    /// requests carrying lat/lng, so without it every row's badge is
    /// blank no matter how far the course is.
    func searchCourses(
        query: String,
        lat: Double? = nil,
        lng: Double? = nil,
        token: String
    ) async throws -> CoursesResponse {
        var items = [URLQueryItem(name: "q", value: query)]
        if let lat, let lng {
            items.append(URLQueryItem(name: "lat", value: String(lat)))
            items.append(URLQueryItem(name: "lng", value: String(lng)))
        }
        let request = makeRequest(
            path: "courses",
            method: "GET",
            queryItems: items,
            token: token
        )
        return try await perform(request)
    }

    /// GET /courses?lat=&lng= — nearest courses first, with distanceMi.
    func nearbyCourses(lat: Double, lng: Double, token: String) async throws -> CoursesResponse {
        let request = makeRequest(
            path: "courses",
            method: "GET",
            queryItems: [
                URLQueryItem(name: "lat", value: String(lat)),
                URLQueryItem(name: "lng", value: String(lng)),
            ],
            token: token
        )
        return try await perform(request)
    }

    /// GET /courses/tees?name= — the rated tee sets for a course plus
    /// its default tee name. An empty tees array means the course has no
    /// rating yet — the create flow hides the picker entirely.
    func courseTees(name: String, token: String) async throws -> CourseTeesResponse {
        let request = makeRequest(
            path: "courses/tees",
            method: "GET",
            queryItems: [URLQueryItem(name: "name", value: name)],
            token: token
        )
        return try await perform(request)
    }

    /// GET /players/suggest — recent partners (nil query, carries
    /// lastHandicap + myLastHandicap) or a name search (?q=).
    func suggestPlayers(query: String?, token: String) async throws -> PlayerSuggestResponse {
        let items = query.map { [URLQueryItem(name: "q", value: $0)] } ?? []
        let request = makeRequest(path: "players/suggest", method: "GET", queryItems: items, token: token)
        return try await perform(request)
    }

    /// POST /matches — creates a round. 400/403 carry server messages
    /// shown verbatim.
    func createMatch(_ body: CreateMatchRequest, token: String) async throws -> CreateMatchResponse {
        var request = makeRequest(path: "matches", method: "POST", token: token)
        request.httpBody = try encoder.encode(body)
        return try await perform(request)
    }

    /// PATCH /matches/:id — creator-only edit of an UPCOMING round with
    /// no scores logged; same body shape as POST /matches. 400 (edit
    /// window closed) and 403 carry server messages shown verbatim.
    func updateMatch(id: String, _ body: CreateMatchRequest, token: String) async throws -> CreateMatchResponse {
        var request = makeRequest(path: "matches/\(id)", method: "PATCH", token: token)
        request.httpBody = try encoder.encode(body)
        return try await perform(request)
    }

    // MARK: - Remote push (slice 71)

    /// POST /me/push-token — registers (or re-registers) this device's
    /// APNs token for the signed-in user. Idempotent upsert keyed on
    /// the token value.
    func registerPushToken(deviceToken: String, environment: String, appVersion: String?, token: String) async throws {
        var request = makeRequest(path: "me/push-token", method: "POST", token: token)
        request.httpBody = try encoder.encode(
            PushTokenRequest(
                token: deviceToken,
                platform: "ios",
                environment: environment,
                appVersion: appVersion
            )
        )
        let _: OkResponse = try await perform(request)
    }

    /// DELETE /me/push-token/:token — removes this device's token on
    /// sign-out so a signed-out device never gets someone's pushes.
    func unregisterPushToken(deviceToken: String, token: String) async throws {
        let request = makeRequest(path: "me/push-token/\(deviceToken)", method: "DELETE", token: token)
        let _: OkResponse = try await perform(request)
    }

    /// GET /me/push-prefs — the caller's server-side notification
    /// category toggles (the server uses these to gate fanout).
    func pushPrefs(token: String) async throws -> PushPrefs {
        let request = makeRequest(path: "me/push-prefs", method: "GET", token: token)
        let response: PushPrefsResponse = try await perform(request)
        return response.prefs
    }

    /// POST /me/push-prefs — replaces the caller's notification
    /// category toggles with the full desired set.
    func setPushPrefs(_ prefs: PushPrefs, token: String) async throws {
        var request = makeRequest(path: "me/push-prefs", method: "POST", token: token)
        request.httpBody = try encoder.encode(prefs)
        let _: OkResponse = try await perform(request)
    }

    /// GET /me/display-prefs — the account's display choices (slice 96).
    /// `showReactions` decides what's ON SCREEN; the push toggle in
    /// /me/push-prefs decides whether the phone buzzes. Two separate
    /// switches on purpose.
    func displayPrefs(token: String) async throws -> DisplayPrefsResponse {
        let request = makeRequest(path: "me/display-prefs", method: "GET", token: token)
        return try await perform(request)
    }

    /// POST /me/display-prefs — a partial post: the server leaves any
    /// key not sent exactly as it was, and only a real boolean counts
    /// (a string "false" is ignored rather than read as truthy).
    func setDisplayPrefs(showReactions: Bool, token: String) async throws -> DisplayPrefsResponse {
        var request = makeRequest(path: "me/display-prefs", method: "POST", token: token)
        request.httpBody = try encoder.encode(DisplayPrefsUpdate(showReactions: showReactions))
        return try await perform(request)
    }

    /// POST /me/display-prefs — turns per-hole detail tracking on/off.
    /// Partial like `setDisplayPrefs(showReactions:)`: only the one key
    /// the caller owns is sent.
    func setDisplayPrefs(logHoleDetail: Bool, token: String) async throws -> DisplayPrefsResponse {
        var request = makeRequest(path: "me/display-prefs", method: "POST", token: token)
        request.httpBody = try encoder.encode(DisplayPrefsUpdate(logHoleDetail: logHoleDetail))
        return try await perform(request)
    }

    /// GET /matches/:id/hole-detail — the caller's OWN recorded detail
    /// for this round (first person; nobody else's is ever returned).
    func holeGame(token: String, range: String? = nil) async throws -> HoleGameResponse {
        let request = makeRequest(
            path: "me/hole-detail", method: "GET",
            queryItems: range.map { [URLQueryItem(name: "range", value: $0)] } ?? [],
            token: token
        )
        return try await perform(request)
    }

    /// GET /matches/:id/hole-detail — the caller's rows for one round.
    func holeDetail(matchId: String, token: String) async throws -> [HoleDetail] {
        let request = makeRequest(path: "matches/\(matchId)/hole-detail", method: "GET", token: token)
        let response: HoleDetailListResponse = try await perform(request)
        return response.holes
    }

    /// POST /matches/:id/hole-detail — upserts the caller's detail for
    /// the given holes. Keys left out of a hole leave the stored value
    /// as it is; an explicit null clears it.
    func saveHoleDetail(matchId: String, holes: [HoleDetailUpdate], token: String) async throws {
        var request = makeRequest(path: "matches/\(matchId)/hole-detail", method: "POST", token: token)
        request.httpBody = try encoder.encode(HoleDetailSaveRequest(holes: holes))
        let _: OkResponse = try await perform(request)
    }

    /// GET /matches/:id/alerts — the caller's per-round alert override.
    func roundAlertMode(matchId: String, token: String) async throws -> RoundAlertMode {
        let request = makeRequest(path: "matches/\(matchId)/alerts", method: "GET", token: token)
        let response: RoundAlertModeResponse = try await perform(request)
        return response.mode
    }

    /// POST /matches/:id/alerts — turns alerts for one round on
    /// ("all"), off ("mute"), or back to the account default.
    func setRoundAlertMode(_ mode: RoundAlertMode, matchId: String, token: String) async throws {
        var request = makeRequest(path: "matches/\(matchId)/alerts", method: "POST", token: token)
        request.httpBody = try encoder.encode(RoundAlertModeRequest(mode: mode.rawValue))
        let _: OkResponse = try await perform(request)
    }

    // MARK: - Plumbing

    private func makeRequest(
        path: String,
        method: String,
        queryItems: [URLQueryItem] = [],
        token: String? = nil
    ) -> URLRequest {
        var url = baseURL.appendingPathComponent(path)
        if !queryItems.isEmpty,
           var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = queryItems
            url = components.url ?? url
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Like `perform`, but treats any 2xx as success without decoding
    /// the body — for endpoints whose response shape we don't depend on.
    private func performExpectingSuccess(_ request: URLRequest) async throws {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError(message: "Can't reach Sticks. Check your connection and try again.", statusCode: -1)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError(message: "Unexpected response from the server.", statusCode: -1)
        }

        guard (200 ..< 300).contains(http.statusCode) else {
            let body = try? decoder.decode(ServerErrorBody.self, from: data)
            let message = body?.error ?? "Something went wrong (\(http.statusCode))."
            throw APIError(
                message: message,
                statusCode: http.statusCode,
                reason: body?.reason ?? body?.problem,
                rawBody: http.statusCode >= 500 ? String(data: data.prefix(4000), encoding: .utf8) : nil
            )
        }
    }

    private func perform<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError(message: "Can't reach Sticks. Check your connection and try again.", statusCode: -1)
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError(message: "Unexpected response from the server.", statusCode: -1)
        }

        guard (200 ..< 300).contains(http.statusCode) else {
            let body = try? decoder.decode(ServerErrorBody.self, from: data)
            let message = body?.error ?? "Something went wrong (\(http.statusCode))."
            throw APIError(
                message: message,
                statusCode: http.statusCode,
                reason: body?.reason ?? body?.problem,
                rawBody: http.statusCode >= 500 ? String(data: data.prefix(4000), encoding: .utf8) : nil
            )
        }

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            print("[API] Decoding failed for \(request.url?.path ?? "?"): \(error)")
            throw APIError(message: "Couldn't read the server response.", statusCode: http.statusCode)
        }
    }
}
