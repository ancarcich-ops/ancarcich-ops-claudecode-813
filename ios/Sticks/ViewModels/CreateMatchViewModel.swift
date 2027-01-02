//
//  CreateMatchViewModel.swift
//  Sticks
//
//  Slice 20: state for the create-match flow — course search (name +
//  one-shot "near me" fix), the seat list with player suggestions,
//  side-game toggles, group picker, and the POST /matches submit.
//

import CoreLocation
import Foundation
import Observation

/// Everything the create form needs to reopen as slice 27's EDIT MODE —
/// the loaded match, its side-game kinds, and the group it was posted to
/// (carried on the summary, not the detail).
struct MatchEditContext {
    let detail: MatchDetail
    let sideGameKinds: [String]
    let groupId: String?
    /// Slice 92 round 2: raw per-game config JSON keyed by kind — the
    /// team-vs-team entry prefills the rules picker in edit mode.
    let sideGameConfigs: [String: String]
}

@Observable
final class CreateMatchViewModel {
    /// One seat in the players list. `userId` present = linked Sticks
    /// account (from a suggestion pick); absent = a guest seat.
    struct Seat: Identifiable, Equatable {
        let id: UUID
        var name: String
        var handicapText: String
        var userId: String?
        var username: String?
        var avatarUrl: String?
        let isMe: Bool
        /// The chosen tee's id (CourseTee.id) — nil until tees load or
        /// when the course has no rated tees.
        var teeId: String?
        /// Team assignment for SCRAMBLE/BOTH — 0 = Team A, 1 = Team B.
        /// Ignored for INDIVIDUAL rounds.
        var team: Int = 0
    }

    // MARK: Course

    var courseQuery = ""
    private(set) var courseResults: [CourseResult] = []
    private(set) var isSearchingCourses = false
    var selectedCourse: CourseResult? {
        didSet {
            guard oldValue?.name != selectedCourse?.name else { return }
            // Clearing the course (CHANGE) reopens the search group.
            if selectedCourse == nil { openRoundGroup = 0 }
            teesTask?.cancel()
            tees = []
            defaultTeeName = nil
            courseStrokeIndexFromTees = nil
            for index in seats.indices { seats[index].teeId = nil }
            // A different course is a different scorecard — don't carry a
            // shotgun hole over to it.
            resetStartTee()
        }
    }
    private(set) var isLocating = false
    /// Set when a "Near me" attempt couldn't get a fix — degrade to name search.
    private(set) var nearMeFailed = false
    /// Last successful nearby fetch — restored whenever the search box
    /// empties so the step never goes blank after a cleared query.
    private var nearbyCache: [CourseResult] = []
    /// The most recent location fix, kept so text searches can carry
    /// lat/lng — without it the server returns every course's
    /// distanceMi as null and the mileage badges all go blank.
    private var lastFix: CLLocationCoordinate2D?
    /// The silent open-of-flow nearby load runs at most once.
    private var didAutoLoadNearby = false

    // MARK: Guided reveal (slice 45)

    /// Web-parity progressive reveal on the Round step. `roundStage` is
    /// the furthest answered group (0 course → 1 tee & holes → 2 format
    /// → 3 all answered); `openRoundGroup` is the group currently
    /// expanded (nil = everything collapsed to chips).
    private(set) var roundStage = 0
    var openRoundGroup: Int? = 0

    // MARK: Setup

    var holes = 18 {
        didSet {
            guard holes != oldValue else { return }
            if holes == 18 {
                startsOnBack = false
            }
            // Nassau and Sixes are 18-hole only — the server rejects
            // them on a nine.
            sanitizeSideGames()
            // A nine answers the tee question with Front/Back, so the
            // 18-hole picker resets rather than carrying a stale hole.
            resetStartTee()
        }
    }
    var startsOnBack = false
    /// Gross by default — too many golfers were round-creating past the
    /// Net chip without knowing what handicap allowance would do to
    /// their card. Net is one tap away; Gross is what the scoreboard
    /// says.
    var scoringMode = "GROSS"
    /// Slice 92: how a TEAM's score is handicapped — GROSS (no
    /// allowance), AVG (mean of members' handicaps) or CUSTOM (the
    /// group sets each side's allowance). Asked on Teams only. Slice 92
    /// round 2: the round payload never echoes the stored mode, so edit
    /// mode cannot prefill it — `teamHandicapTouched` guards the PATCH,
    /// sending nothing rather than silently resetting a custom mode to
    /// Gross when the picker was never touched.
    var teamHandicap = "GROSS" {
        didSet { teamHandicapTouched = true }
    }
    private(set) var teamHandicapTouched = false
    /// Slice 92 round 4: Teams asks WHICH team game — a true scramble
    /// (one ball per side) or one of the team-vs-team rules played as
    /// the round's whole competition. "SCRAMBLE" is the default. A
    /// non-scramble game posts as BOTH with that single rule: the
    /// server runs the team game only off a BOTH round (verified live —
    /// it silently drops teamRules on SCRAMBLE).
    var teamsGame = "SCRAMBLE"
    /// The round's tee time — maps to the create body's `scheduledAt`.
    /// Defaults to now, matching the web's starting state (slice 45).
    var teeTime: Date = .now
    /// Game format — INDIVIDUAL (all-vs-all), SCRAMBLE (one ball per
    /// team), or BOTH (individual + a team match on top). Slice 39.
    /// Slice 92: the stored enum is a wire value — the picker shows the
    /// server's labels (Individual / Teams / Individual and Team), and
    /// formats the chosen player count can't play aren't offered.
    var format = "INDIVIDUAL" {
        didSet {
            guard format != oldValue else { return }
            // The rule that catches people: team rules compare two
            // balls per side, and a SCRAMBLE records one ball per team
            // — none of them can be computed there. Switching to (or
            // through) Scramble clears them rather than carrying them
            // silently into a round that scores nothing.
            if format == "SCRAMBLE" {
                teamRules.removeAll()
                teamsGame = "SCRAMBLE"
            } else if format == "BOTH", teamRules.isEmpty {
                // Both needs at least one rule to score the team game.
                teamRules.insert(Self.bestBallRule)
            }
        }
    }

    /// Slice 92: the Round step's copy — labels, blurbs and rules from
    /// GET /round-options. Falls back to a bundled mirror of the live
    /// payload when the fetch fails, so the form is never blank.
    private(set) var roundOptions: RoundOptionsResponse = .fallback

    /// Slice 94: the signed-in player's saved round setups, newest
    /// first (server-ordered, capped at 8). An empty list renders
    /// nothing at all — no header, no empty-state copy.
    private(set) var roundTemplates: [RoundTemplate] = []

    /// Formats the current player count can actually play, in server
    /// order. A format below its minPlayers is HIDDEN, not disabled —
    /// the website's behavior. The current selection always stays in
    /// the list (edit mode can hold a format the party has since
    /// outgrown; dropping the players falls back to Individual).
    var availableFormats: [RoundFormatOption] {
        var options = roundOptions.roundFormats
            .filter { $0.minPlayers <= max(seats.count, 1) }
        if !options.contains(where: { $0.id == format }),
           let current = roundOptions.format(id: format) {
            options.append(current)
        }
        return options
    }

    /// The chosen format's payload — nil for an unknown id.
    var selectedFormatOption: RoundFormatOption? { roundOptions.format(id: format) }

    /// Every served team rule — including Vegas, whose options the app
    /// now renders inline. The offline fallback list stands in only
    /// when GET /round-options never loaded.
    var teamRuleChoices: [TeamRuleChoice] {
        let choices = roundOptions.teamRules
        return choices.isEmpty
            ? CreateMatchViewModel.teamRuleOptions.map {
                TeamRuleChoice(
                    id: $0.key,
                    label: $0.label,
                    blurb: $0.blurb,
                    needsTwoBalls: true,
                    hasOptions: false
                )
            }
            : choices
    }

    /// The kind string a team rule's settings fields use in the shared
    /// settingValue/setSetting store — namespaced so a rule id can
    /// never collide with a side-game kind.
    static func teamRuleSettingKind(_ ruleId: String) -> String {
        teamRuleKindPrefix + ruleId
    }
    static let teamRuleKindPrefix = "TEAM_RULE:"


    /// The rule seeded when Both turns on with none picked.
    static let bestBallRule = "BEST_BALL"

    // MARK: Starting tee (slice 80)

    /// Which of the three starting-tee buttons reads as active.
    enum StartTeeOption: Hashable {
        case hole1, hole10, custom
    }

    /// The hole an 18-hole round tees off from. Nearly every round goes
    /// off 1 or 10; a shotgun start can be any hole. Unused on a nine,
    /// which derives its start from `startsOnBack`.
    private(set) var startingHole = 1

    /// Whether the 1–18 list is revealed. Tracked separately from the
    /// hole itself because "Custom → hole 1" is a real, expressible
    /// state: deriving openness from the value alone would collapse the
    /// list the moment it read 1, making that choice impossible.
    private(set) var startTeeCustom = false

    var startTeeSelection: StartTeeOption {
        if startTeeCustom { return .custom }
        return startingHole == 10 ? .hole10 : .hole1
    }

    /// The control only makes sense on a full 18.
    var showsStartTeePicker: Bool { holes == 18 }

    /// The hole the round actually tees off from — the picker's value on
    /// an 18, or the nine's Front/Back choice. This is what gets sent.
    var effectiveStartingHole: Int {
        guard holes == 18 else { return startsOnBack ? 10 : 1 }
        return (1 ... 18).contains(startingHole) ? startingHole : 1
    }

    /// Tapping Custom opens the list and KEEPS the current hole — it's a
    /// disclosure, not a reset.
    func selectStartTee(_ option: StartTeeOption) {
        switch option {
        case .hole1:
            startingHole = 1
            startTeeCustom = false
        case .hole10:
            startingHole = 10
            startTeeCustom = false
        case .custom:
            startTeeCustom = true
        }
    }

    func setStartingHole(_ hole: Int) {
        guard (1 ... 18).contains(hole) else { return }
        startingHole = hole
    }

    private func resetStartTee() {
        startingHole = 1
        startTeeCustom = false
    }

    /// Single web-parity holes control — Full 18 / Front 9 / Back 9
    /// (Back 9 = 9 holes starting on hole 10).
    enum HolesChoice: Hashable {
        case full18, front9, back9
    }

    var holesChoice: HolesChoice {
        get {
            if holes == 18 { return .full18 }
            return startsOnBack ? .back9 : .front9
        }
        set {
            switch newValue {
            case .full18:
                holes = 18
                startsOnBack = false
            case .front9:
                holes = 9
                startsOnBack = false
            case .back9:
                holes = 9
                startsOnBack = true
            }
        }
    }

    // MARK: Tees

    /// Rated tee sets for the selected course. Empty = no rating yet —
    /// the picker is hidden and players post without teeName.
    private(set) var tees: [CourseTee] = []
    private(set) var defaultTeeName: String?
    /// The course's handicap row when the tees payload carries one
    /// (nil on current servers) — lets the post-create prompt skip
    /// courses that already have real hole handicaps.
    private(set) var courseStrokeIndexFromTees: [Int]?
    private var teesTask: Task<Void, Never>?

    // MARK: Players

    var seats: [Seat] = []
    private(set) var recentPartners: [PlayerSuggestion] = []
    private(set) var playerResults: [PlayerSuggestion] = []
    private(set) var isSearchingPlayers = false
    private(set) var myLastHandicap: Double?
    /// The caller's current Sticks index (the profile's computed
    /// index — "STICKS INDEX" in Settings). This is the default for
    /// the "you" seat, ahead of last-played or a saved setup's value.
    private(set) var myCurrentIndex: Double?

    // MARK: Side games / group

    var sideGames: Set<String> = []
    /// Settings the user changed on the create step, keyed by game kind
    /// then by the served setting key. Only touched fields live here —
    /// untouched ones fall through to the stored config (edit mode) and
    /// then the served default, so a server default change is never
    /// frozen in by the app.
    private(set) var sideGameDrafts: [String: [String: SideGameConfigValue]] = [:]
    /// Edit mode only: each game's stored config, parsed from the
    /// round's raw sideGameConfigs JSON.
    private var storedSideGameConfigs: [String: [String: SideGameConfigValue]] = [:]
    /// Team-vs-team scoring rules, keyed exactly as the server names
    /// them. Defaults to Best Ball; edit mode prefills the round's
    /// stored rules. The create gate still demands ≥1 on Both.
    private(set) var teamRules: Set<String> = ["BEST_BALL"]
    /// The picked team rules' settings (stake, Vegas's birdie flip and
    /// doubling holes), keyed by rule id then served key — the same
    /// draft/baseline/default layering as the side games.
    private(set) var teamRuleDrafts: [String: [String: SideGameConfigValue]] = [:]
    /// Edit mode only: each rule's stored options, parsed from the
    /// TEAM_VS_TEAM game's config so an edit never wipes a stake.
    private var storedTeamRuleConfigs: [String: [String: SideGameConfigValue]] = [:]
    private(set) var groups: [SticksGroup] = []
    var selectedGroupId: String?

    // MARK: Submit

    private(set) var isCreating = false
    private(set) var createError: String?
    /// True when the round saved but a side-game settings POST didn't.
    private(set) var settingsSaveFailed = false

    /// Set = the form is editing an existing round (PATCH on submit)
    /// instead of creating one (POST).
    private(set) var editingMatchId: String?

    /// Set = the new round binds to this tournament as its next round
    /// (slice 55) — sent as `tournamentId` in the POST /matches body.
    private let tournamentId: String?

    private let api: APIClient
    private let locationProvider = OneShotLocationProvider()
    private var courseSearchTask: Task<Void, Never>?
    private var playerSearchTask: Task<Void, Never>?

    init(
        api: APIClient = .shared,
        editing: MatchEditContext? = nil,
        user: User? = nil,
        tournamentId: String? = nil
    ) {
        self.api = api
        self.tournamentId = tournamentId
        guard let editing, let user else { return }
        // Property observers don't fire during init, so these seeds never
        // trip the course-change/holes-change resets.
        let detail = editing.detail
        editingMatchId = detail.id
        selectedCourse = CourseResult(
            id: detail.courseName,
            name: detail.courseName,
            city: nil,
            holes: detail.holes,
            access: nil,
            distanceMi: nil
        )
        holes = detail.holes
        startsOnBack = detail.holes == 9 && detail.startingHole == 10
        // Prefill the tee, and OPEN Custom when the hole is neither 1 nor
        // 10 — otherwise the control would light "Hole 1" while actually
        // holding 7, which is the picker lying about its own value.
        if detail.holes == 18 {
            startingHole = (1 ... 18).contains(detail.startingHole) ? detail.startingHole : 1
            startTeeCustom = startingHole != 1 && startingHole != 10
        }
        scoringMode = detail.scoringMode
        let kinds = Set(editing.sideGameKinds.map { MatchDetailMath.eventGameKey($0) })
        let knownFormats = ["INDIVIDUAL", "SCRAMBLE", "BOTH"]
        // Slice 92 round 3: uiFormat says what the picker should show —
        // BOTH for an individual round carrying the team-vs-team game,
        // which the wire `format` never says. Older payloads omit it;
        // fall back to inferring BOTH from the side-game kinds.
        let detailFormat = detail.format.uppercased()
        let resolved = knownFormats.contains(detailFormat) ? detailFormat : "INDIVIDUAL"
        if let ui = detail.uiFormat?.uppercased(), knownFormats.contains(ui) {
            format = ui
        } else {
            format = resolved == "INDIVIDUAL" && kinds.contains(Self.teamVsTeam) ? "BOTH" : resolved
        }
        sideGames = kinds
        for (kind, raw) in editing.sideGameConfigs {
            if let config = try? JSONDecoder().decode([String: SideGameConfigValue].self, from: Data(raw.utf8)) {
                storedSideGameConfigs[kind] = config
            }
        }
        // Prefill the stored team rules so edit mode shows what's live
        // on the round — and the "pick at least one" gate doesn't force
        // a re-pick of rules that are already running. (Init assignments
        // don't trip property observers, so this never marks the
        // handicap picker as touched.)
        if let raw = editing.sideGameConfigs[Self.teamVsTeam],
           let config = TeamVsTeamConfig.decode(from: raw) {
            let ids = Set(config.ruleIds)
            if !ids.isEmpty { teamRules = ids }
            // Each stored rule's options (stake, Vegas fields) come
            // back flat here, so an edit shows and re-posts exactly
            // what's live instead of wiping it with a bare id.
            for rule in config.rules {
                var stored: [String: SideGameConfigValue] = [:]
                if let stake = rule.stake { stored["stake"] = .number(stake) }
                if let flip = rule.vegas?.birdieFlip { stored["birdieFlip"] = .flag(flip) }
                if let holes = rule.vegas?.doubleHoles { stored["doubleHoles"] = .text(holes) }
                storedTeamRuleConfigs[rule.rule] = stored
            }
        }
        // The stored team-handicap mode now echoes on the round (nil
        // unless it's a scramble) — prefill the picker from it, falling
        // back to the team game's config for rounds saved before the
        // echo shipped. Init assignments never mark the picker touched.
        if let echoed = detail.teamHandicapMode {
            teamHandicap = echoed
        } else if let raw = editing.sideGameConfigs[Self.teamVsTeam],
                  let config = TeamVsTeamConfig.decode(from: raw),
                  let handicap = config.handicap {
            teamHandicap = handicap
        }
        selectedGroupId = editing.groupId
        teeTime = detail.scheduledAt
        // Edit mode opens with everything answered — all chips, like
        // the web's roundStep = 3.
        roundStage = 3
        openRoundGroup = nil
        seats = detail.players
            .sorted { ($0.seat ?? Int.max, $0.id) < ($1.seat ?? Int.max, $1.id) }
            .map { player in
                Seat(
                    id: UUID(),
                    name: player.displayName,
                    handicapText: Self.formatHandicap(player.handicap ?? 0),
                    userId: player.userId,
                    username: nil,
                    avatarUrl: nil,
                    isMe: player.userId == user.id,
                    // Tees re-default from the course's tee list once it
                    // loads (pre-filling the exact prior tee is optional).
                    teeId: nil,
                    team: Self.teamIndex(player.team)
                )
            }
    }

    var isEditing: Bool { editingMatchId != nil }

    /// Location permission hard-denied — hide the "Near me" button entirely.
    var isLocationDenied: Bool { locationProvider.isDenied }

    var canAddSeat: Bool { seats.count < 8 }

    // MARK: Teams (slice 39)

    /// SCRAMBLE and BOTH seat players onto Team A / Team B — and so
    /// does an INDIVIDUAL round carrying the team-vs-team side game,
    /// which is the same thing said a different way.
    var usesTeams: Bool {
        format != "INDIVIDUAL" || sideGames.contains(Self.teamVsTeam)
    }

    var teamACount: Int { seats.filter { $0.team != 1 }.count }
    var teamBCount: Int { seats.filter { $0.team == 1 }.count }

    /// Team formats need both teams non-empty; INDIVIDUAL always passes.
    var teamsAreValid: Bool {
        !usesTeams || (teamACount > 0 && teamBCount > 0)
    }

    /// Slice 92: a round whose team game is live (the Both format, or
    /// the team-vs-team game toggled on an individual round) scores
    /// through its rules — with none picked there's nothing to score,
    /// so Create stays gated until one is checked. (Scramble never
    /// carries rules — one ball per team — so it always passes.)
    var teamRulesAreValid: Bool {
        guard format == "BOTH" || (format == "INDIVIDUAL" && sideGames.contains(Self.teamVsTeam))
        else { return true }
        return !teamRules.isEmpty
    }

    func setTeam(seatId: UUID, team: Int) {
        guard let index = seats.firstIndex(where: { $0.id == seatId }) else { return }
        seats[index].team = team == 1 ? 1 : 0
    }

    /// 1–8 seats and every seat has a name plus a parseable handicap —
    /// the Players step's gate (slice 32).
    var seatsAreValid: Bool {
        guard (1 ... 8).contains(seats.count) else { return false }
        return seats.allSatisfy { seat in
            !seat.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && Self.parseHandicap(seat.handicapText) != nil
        }
    }

    /// Course chosen + every seat has a name and a parseable handicap
    /// (+ both teams filled when the format uses teams, + at least one
    /// team rule on an Individual-and-Team round).
    var canCreate: Bool {
        selectedCourse != nil && !isCreating && seatsAreValid && teamsAreValid
            && teamRulesAreValid
    }

    // MARK: - Bootstrap

    /// Seeds seat 1 with the signed-in user, then loads recent partners
    /// (for myLastHandicap prefill) and the caller's groups in parallel.
    /// In edit mode the seats arrive pre-filled and the course's tees
    /// are fetched straight away.
    func bootstrap(user: User, session: SessionStore) async {
        if seats.isEmpty {
            seats = [Seat(
                id: UUID(),
                name: user.displayName,
                handicapText: "0",
                userId: user.id,
                username: user.username,
                avatarUrl: nil,
                isMe: true,
                teeId: nil
            )]
            // Web default: Twosome — seat 2 arrives empty, ready to name.
            if !isEditing { addSeat() }
        }
        if isEditing, let course = selectedCourse, tees.isEmpty {
            loadTees(for: course.name, session: session)
        }
        guard let token = session.token else { return }

        async let suggest = try? api.suggestPlayers(query: nil, token: token)
        async let groupList = try? api.groups(token: token)
        // Slice 92: the Round step's labels and rules — server-owned so
        // the app matches the website. Failure keeps the bundled mirror.
        async let options = try? api.roundOptions(token: token)
        // Slice 94: the player's saved round setups. Create mode only —
        // edit mode never shows template chips. A failed or empty fetch
        // leaves the list empty, which the Round step renders as nothing.
        async let templates: [RoundTemplate]? = isEditing ? nil : try? api.roundTemplates(token: token)
        // The account's current Sticks index — fetched alongside the
        // rest so the "you" seat can default to it (see below).
        async let profileFetch: ProfileResponse? = isEditing ? nil : try? api.profile(token: token)

        if let response = await suggest {
            recentPartners = response.players
            myLastHandicap = response.myLastHandicap
        }
        if let response = await profileFetch {
            myCurrentIndex = response.profile.computedIndex
        }
        // The "you" seat defaults to the current Sticks index linked
        // to the account — NOT the handicap from the last round
        // played. Last-played is only the fallback when the profile
        // has no computed index yet ("pending" in Settings). Edit
        // mode keeps the round's own stored handicaps, untouched.
        if !isEditing,
           let handicap = myCurrentIndex ?? myLastHandicap,
           let index = seats.firstIndex(where: { $0.isMe }),
           seats[index].handicapText == "0" {
            seats[index].handicapText = Self.formatHandicap(handicap)
        }
        if let response = await groupList {
            groups = response.groups
        }
        if let response = await options, !response.roundFormats.isEmpty {
            roundOptions = response
            // The fetched registry may gate the held format differently
            // than the fallback did — re-check the selection.
            enforceFormatValidity()
        }
        if let list = await templates, !list.isEmpty {
            roundTemplates = list
        }
    }

    // MARK: - Course search

    /// Debounced GET /courses?q=. Clearing the query clears results.
    func searchCourses(session: SessionStore) {
        courseSearchTask?.cancel()
        nearMeFailed = false
        let query = courseQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            // Cleared/short query → fall back to the nearby list if we
            // have one, so the step isn't left blank.
            courseResults = nearbyCache
            isSearchingCourses = false
            return
        }
        isSearchingCourses = true
        courseSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let token = session.token else { return }
            do {
                // Send the last location fix along — the server computes
                // distanceMi only for requests carrying lat/lng, and a
                // blank badge on every searched row reads as missing
                // data rather than "far away".
                let response = try await api.searchCourses(
                    query: query,
                    lat: lastFix?.latitude,
                    lng: lastFix?.longitude,
                    token: token
                )
                guard !Task.isCancelled else { return }
                courseResults = response.courses
            } catch {
                guard !Task.isCancelled else { return }
                courseResults = []
            }
            isSearchingCourses = false
        }
    }

    /// One CoreLocation fix → GET /courses?lat&lng, nearest first.
    /// Degrades to name search (nearMeFailed) when no fix is available.
    func findNearby(session: SessionStore) async {
        guard !isLocating else { return }
        isLocating = true
        nearMeFailed = false
        defer { isLocating = false }

        guard let coordinate = await locationProvider.requestFix() else {
            nearMeFailed = true
            return
        }
        lastFix = coordinate
        guard let token = session.token else { return }
        do {
            let response = try await api.nearbyCourses(
                lat: coordinate.latitude,
                lng: coordinate.longitude,
                token: token
            )
            courseResults = response.courses
            nearbyCache = response.courses
            if response.courses.isEmpty { nearMeFailed = true }
        } catch {
            nearMeFailed = true
        }
    }

    /// Silent "near me" that runs when the flow opens, so the course
    /// step starts pre-filled instead of blank. Skips edit mode and
    /// denied permission, and never surfaces an error — any failure
    /// just leaves the list empty for manual search.
    func autoLoadNearby(session: SessionStore) async {
        guard !didAutoLoadNearby,
              !isEditing,
              selectedCourse == nil,
              courseQuery.isEmpty,
              courseResults.isEmpty,
              !locationProvider.isDenied,
              !isLocating
        else { return }
        didAutoLoadNearby = true
        isLocating = true
        defer { isLocating = false }

        guard let coordinate = await locationProvider.requestFix(),
              let token = session.token else { return }
        lastFix = coordinate
        guard let response = try? await api.nearbyCourses(
            lat: coordinate.latitude,
            lng: coordinate.longitude,
            token: token
        ), !response.courses.isEmpty else { return }

        nearbyCache = response.courses
        // Don't clobber anything the user typed or picked while locating.
        guard selectedCourse == nil, courseQuery.isEmpty else { return }
        courseResults = response.courses
    }

    func selectCourse(_ course: CourseResult, session: SessionStore) {
        selectedCourse = course
        courseQuery = ""
        courseResults = []
        nearMeFailed = false
        loadTees(for: course.name, session: session)
        // The web's auto-reveal: picking a course immediately collapses
        // it to a chip and opens Tee & holes.
        advanceRound(from: 0)
    }

    // MARK: - Guided reveal (slice 45)

    /// Marks `group` answered and opens the next unanswered one — or
    /// collapses everything once all three are done. Re-continuing a
    /// reopened, already-answered group just re-collapses it.
    func advanceRound(from group: Int) {
        if roundStage < group + 1 { roundStage = group + 1 }
        openRoundGroup = roundStage >= 3 ? nil : min(roundStage, 2)
    }

    /// Tapping a collapsed chip re-opens that group (web's StepChip).
    func reopenRoundGroup(_ group: Int) {
        openRoundGroup = group
    }

    // MARK: - Templates (slice 94)

    /// A template is a pre-fill, not a commitment: every answer it
    /// carries goes into the form and all groups collapse to chips —
    /// the user can still edit anything before creating. Order matters
    /// here: the course and holes setters both reset the shotgun tee,
    /// so the starting hole is applied LAST.
    func applyTemplate(_ template: RoundTemplate, session: SessionStore) {
        guard !isEditing else { return }

        if let name = template.courseName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            selectedCourse = CourseResult(
                id: name,
                name: name,
                city: nil,
                holes: template.holes ?? 18,
                access: nil,
                distanceMi: nil
            )
            loadTees(for: name, session: session)
        }

        if let holes = template.holes, holes == 9 || holes == 18 {
            holesChoice = holes == 9 ? .front9 : .full18
        }

        if let mode = template.scoringMode?.uppercased(),
           mode == "NET" || mode == "GROSS" || mode == "CUSTOM" {
            scoringMode = mode
        }

        if let count = template.playerCount, count >= 1 {
            setPlayerCount(min(count, 8))
        }

        // The handicap is a string on the wire — set it verbatim on my
        // seat rather than round-tripping it through a number.
        if let handicap = template.handicap?.trimmingCharacters(in: .whitespacesAndNewlines),
           !handicap.isEmpty,
           let index = seats.firstIndex(where: { $0.isMe }) {
            seats[index].handicapText = handicap
        }
        // A saved setup's handicap is the index as it was when the
        // setup was saved — the account's current Sticks index
        // always wins for the "you" seat. (Bootstrap awaits the
        // profile before the template chips appear, so the current
        // index is known by the time a template can be tapped.)
        if let current = myCurrentIndex,
           let index = seats.firstIndex(where: { $0.isMe }) {
            seats[index].handicapText = Self.formatHandicap(current)
        }

        // Named side games apply directly (sanitized against the now-
        // current holes and party); a bare sideGameCount is summary
        // copy only — the form never guesses WHICH games were meant.
        if let kinds = template.sideGames?.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }),
           !kinds.isEmpty {
            let known = Set(availableSideGames.map(\.kind))
            let wanted = Set(kinds).intersection(known)
            if !wanted.isEmpty {
                sideGames = wanted
                if wanted.contains(Self.teamVsTeam) {
                    if seats.count < 2, canAddSeat { addSeat() }
                    seedTeamsIfNeeded()
                }
                sanitizeSideGames()
            }
        }

        // Any hole 1–18 — a shotgun template teeing off 7 lands as 7,
        // never clamped to the Hole 1 / Hole 10 presets. Custom opens
        // for anything the presets don't cover, so the picker tells
        // the truth about its own value.
        if let hole = template.startingHole, (1 ... 18).contains(hole) {
            startingHole = hole
            startTeeCustom = holes == 18 && hole != 1 && hole != 10
        }

        if let date = template.scheduledAt {
            teeTime = date
        }

        // Everything the template touches is answered — collapse to
        // chips like the web's roundStep 3.
        roundStage = 3
        openRoundGroup = nil
    }

    // MARK: - Tees

    /// GET /courses/tees for the selected course, cached for the flow
    /// (the didSet on selectedCourse clears it when the course changes).
    /// A failed fetch leaves tees empty — the picker simply stays hidden
    /// and the round posts without teeName (server falls back).
    private func loadTees(for courseName: String, session: SessionStore) {
        teesTask?.cancel()
        guard let token = session.token else { return }
        teesTask = Task {
            let response = try? await api.courseTees(name: courseName, token: token)
            guard !Task.isCancelled, selectedCourse?.name == courseName else { return }
            tees = response?.tees ?? []
            defaultTeeName = response?.defaultTeeName
            courseStrokeIndexFromTees = response?.strokeIndex
            applyDefaultTees()
        }
    }

    /// The seed selection: defaultTeeName's men's option, degrading to
    /// any tee of that name, any men's tee, then the first tee.
    private func defaultTee() -> CourseTee? {
        if let name = defaultTeeName {
            if let tee = tees.first(where: { $0.name == name && $0.gender == "M" }) { return tee }
            if let tee = tees.first(where: { $0.name == name }) { return tee }
        }
        return tees.first(where: { $0.gender == "M" }) ?? tees.first
    }

    /// Points every seat without a valid selection at the default tee.
    private func applyDefaultTees() {
        guard !tees.isEmpty, let fallback = defaultTee() else { return }
        for index in seats.indices {
            let current = seats[index].teeId
            if current == nil || !tees.contains(where: { $0.id == current }) {
                seats[index].teeId = fallback.id
            }
        }
    }

    func tee(withId id: String?) -> CourseTee? {
        guard let id else { return nil }
        return tees.first { $0.id == id }
    }

    func setTee(seatId: UUID, teeId: String) {
        guard let index = seats.firstIndex(where: { $0.id == seatId }) else { return }
        seats[index].teeId = teeId
    }

    // MARK: - Players

    /// Debounced GET /players/suggest?q=. Empty query clears results —
    /// the view falls back to recent partners.
    func searchPlayers(query: String, session: SessionStore) {
        playerSearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            playerResults = []
            isSearchingPlayers = false
            return
        }
        isSearchingPlayers = true
        playerSearchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let token = session.token else { return }
            do {
                let response = try await api.suggestPlayers(query: trimmed, token: token)
                guard !Task.isCancelled else { return }
                playerResults = response.players
            } catch {
                guard !Task.isCancelled else { return }
                playerResults = []
            }
            isSearchingPlayers = false
        }
    }

    /// Suggestions for a seat: search results while typing, recent
    /// partners otherwise — minus anyone already seated.
    func suggestions(forQuery query: String) -> [PlayerSuggestion] {
        let seated = Set(seats.compactMap(\.userId))
        let pool = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? recentPartners
            : playerResults
        return pool.filter { !seated.contains($0.userId) }
    }

    func addSeat() {
        guard canAddSeat else { return }
        defer { sanitizeSideGames() }
        seats.append(Seat(
            id: UUID(),
            name: "",
            handicapText: "0",
            userId: nil,
            username: nil,
            avatarUrl: nil,
            isMe: false,
            teeId: defaultTee()?.id
        ))
    }

    /// Round-step player-count chips (Solo / Twosome / Threesome /
    /// Foursome+). Grows with empty guest seats, shrinks from the bottom
    /// (never removes the "me" seat). Foursome+ is a floor: asking for 4
    /// when the party is already 4–8 is a no-op, so re-tapping the
    /// preset never drops added seats.
    func setPlayerCount(_ count: Int) {
        if count == 4, seats.count >= 4 { return }
        let target = min(max(count, 1), 8)
        while seats.count < target, canAddSeat {
            addSeat()
        }
        while seats.count > target {
            guard let index = seats.lastIndex(where: { !$0.isMe }) else { break }
            seats.remove(at: index)
        }
        enforceFormatValidity()
        sanitizeSideGames()
    }

    func removeSeat(id: UUID) {
        seats.removeAll { $0.id == id && !$0.isMe }
        enforceFormatValidity()
        sanitizeSideGames()
    }

    /// A format whose minPlayers outgrew the party can't stay selected
    /// — a team format needs four, so dropping below four falls back to
    /// Individual rather than leaving something unplayable on screen.
    private func enforceFormatValidity() {
        if let option = roundOptions.format(id: format),
           option.minPlayers > max(seats.count, 1), format != "INDIVIDUAL" {
            format = "INDIVIDUAL"
        }
    }

    /// Links a seat to a suggestion — carries the userId and prefills
    /// the handicap when the suggestion knows one.
    func link(seatId: UUID, to suggestion: PlayerSuggestion) {
        guard let index = seats.firstIndex(where: { $0.id == seatId }) else { return }
        seats[index].name = suggestion.displayName
        seats[index].userId = suggestion.userId
        seats[index].username = suggestion.username
        seats[index].avatarUrl = suggestion.avatarUrl
        if let handicap = suggestion.lastHandicap {
            seats[index].handicapText = Self.formatHandicap(handicap)
        }
        playerResults = []
    }

    /// Hand-editing a linked seat's name makes it a guest again.
    func unlinkIfEdited(seatId: UUID) {
        guard let index = seats.firstIndex(where: { $0.id == seatId }),
              seats[index].userId != nil, !seats[index].isMe else { return }
        seats[index].userId = nil
        seats[index].username = nil
        seats[index].avatarUrl = nil
    }

    /// Steps a seat's handicap by ±1 (blank steps from 0), clamped ±54.
    func stepHandicap(seatId: UUID, by delta: Double) {
        guard let index = seats.firstIndex(where: { $0.id == seatId }) else { return }
        let current = Self.parseHandicap(seats[index].handicapText) ?? 0
        let next = min(max(current + delta, -54), 54)
        seats[index].handicapText = Self.formatHandicap(next)
    }

    // MARK: - Side games (slice 82)

    /// One selectable side game. Labels and blurbs match the web's
    /// new-round form so two people looking at the same round read the
    /// same description of it.
    struct SideGameOption: Hashable {
        let kind: String
        let label: String
        let blurb: String
    }

    /// Every game the round can carry, in the web's order. Whether a
    /// given round can actually play one is answered by `blocker(for:)`.
    static let sideGameOptions: [SideGameOption] = [
        SideGameOption(
            kind: "SKINS",
            label: "Skins",
            blurb: "Win a hole outright to take the skin."
        ),
        SideGameOption(
            kind: "STABLEFORD",
            label: "Stableford",
            blurb: "Points per hole against par."
        ),
        SideGameOption(
            kind: "NASSAU",
            label: "Nassau",
            blurb: "Front nine, back nine, and overall."
        ),
        SideGameOption(
            kind: "BBB",
            label: "BBB",
            blurb: "First on, closest to the pin, first in."
        ),
        SideGameOption(
            kind: "SNAKE",
            label: "Snake",
            blurb: "Last three-putt holds the snake."
        ),
        SideGameOption(
            kind: "WOLF",
            label: "Wolf",
            blurb: "Rotating captain picks a partner — or goes lone wolf."
        ),
        SideGameOption(
            kind: "TARGETS",
            label: "Targets",
            blurb: "Each player chases a target count of pars-or-better (or birdies). Hit the number to win."
        ),
        SideGameOption(
            kind: "MATCH",
            label: "Match",
            blurb: "Match play: lowest net score on a hole wins a dot; ties wash. Round-robin with 3+ players."
        ),
        SideGameOption(
            kind: "SIXES",
            label: "Sixes",
            blurb: "4-player rotating partnerships every 6 holes (1+2 vs 3+4, then 1+3 vs 2+4, then 1+4 vs 2+3). Best-ball match play."
        ),
        SideGameOption(
            kind: "TEAM_VS_TEAM",
            label: "Team vs team",
            blurb: "Split into 2 teams; per-hole team score from best ball, high-low, sum, or net."
        ),
    ]

    /// One team-vs-team scoring rule. `key` is the server's name — the
    /// server publishes a separate leaderboard per rule, keyed
    /// TEAM_<RULE>, which is why this is a multi-select.
    struct TeamRuleOption: Hashable {
        let key: String
        let label: String
        let blurb: String
    }

    /// Offline fallback for `teamRuleChoices` (slice 92) — used only
    /// when GET /round-options never loaded, so no options schema and
    /// every rule posts as a bare id with the server's defaults.
    static let teamRuleOptions: [TeamRuleOption] = [
        TeamRuleOption(key: "BEST_BALL", label: "Best ball", blurb: "The better ball on the hole."),
        TeamRuleOption(key: "WORST_BALL", label: "Worst ball", blurb: "The worse ball on the hole."),
        TeamRuleOption(key: "HIGH_LOW", label: "High-low", blurb: "Low vs low and high vs high — 2 points a hole."),
        TeamRuleOption(key: "HIGH_LOW_BALL", label: "High-low by ball", blurb: "The same, scored per ball."),
        TeamRuleOption(key: "SUM", label: "Sum", blurb: "Both players' gross added."),
        TeamRuleOption(key: "AGGREGATE_NET", label: "Aggregate net", blurb: "Both players' net added."),
        TeamRuleOption(key: "VEGAS", label: "Vegas", blurb: "Two scores form a 2-digit number; lower team wins the difference."),
    ]

    static let teamVsTeam = "TEAM_VS_TEAM"

    /// The server's game list, so a new game appears without a
    /// build; the bundled list covers a fetch that never landed.
    var availableSideGames: [SideGameOption] {
        let served = roundOptions.sideGameSchemas.compactMap { schema -> SideGameOption? in
            guard let label = schema.label else { return nil }
            return SideGameOption(kind: schema.kind, label: label, blurb: schema.blurb ?? "")
        }
        return served.isEmpty ? Self.sideGameOptions : served
    }

    /// Why this round can't play `kind`, or nil when it can. Shown on a
    /// disabled row rather than hiding the game, so people still learn
    /// it exists — one pattern for every constrained game.
    /// Hole and player requirements come from the served schema
    /// (requires18 / requires4Players); the bundled rules cover a
    /// round-options fetch that never landed.
    func blocker(for kind: String) -> String? {
        if let schema = sideGameSchema(for: kind), schema.requires18 != nil || schema.requires4Players != nil || schema.requiresPlayers != nil {
            if schema.requires18 == true, holes != 18 { return "18 holes only" }
            // Nines is three-handed; the server does not send its
            // count yet, so it is bundled until requiresPlayers lands.
            if let count = schema.requiresPlayers ?? (kind == "NINES" ? 3 : nil), seats.count != count {
                return "Needs exactly \(count) players"
            }
            if schema.requires4Players == true, seats.count != 4 { return "Needs 4 players" }
            if kind == Self.teamVsTeam, seats.count < 2 { return "Needs 2 players" }
            return nil
        }
        switch kind {
        case "NASSAU":
            return holes == 18 ? nil : "18 holes only"
        case "SIXES":
            if holes != 18 { return "18 holes only" }
            return seats.count == 4 ? nil : "Needs 4 players"
        case Self.teamVsTeam:
            return seats.count > 1 ? nil : "Needs 2 players"
        default:
            return nil
        }
    }

    /// The Both format IS team vs team — the row reads on and locked
    /// rather than quietly disagreeing with the format above it.
    func isSideGameLocked(_ kind: String) -> Bool {
        kind == Self.teamVsTeam && format == "BOTH" && seats.count > 1
    }

    func isSideGameOn(_ kind: String) -> Bool {
        sideGames.contains(kind) || isSideGameLocked(kind)
    }

    func toggleSideGame(_ kind: String) {
        guard blocker(for: kind) == nil, !isSideGameLocked(kind) else { return }
        if sideGames.contains(kind) {
            sideGames.remove(kind)
        } else {
            sideGames.insert(kind)
            if kind == Self.teamVsTeam {
                // A team game needs two sides, exactly like picking a
                // team format does.
                if seats.count < 2, canAddSeat { addSeat() }
                seedTeamsIfNeeded()
            }
        }
    }

    /// Drops any game this round can no longer play. Called whenever the
    /// hole count or the seat list changes, so the form can never carry
    /// a game the server would reject.
    private func sanitizeSideGames() {
        for kind in sideGames where blocker(for: kind) != nil {
            sideGames.remove(kind)
        }
    }

    /// Splits the seats down the middle the first time a team game is
    /// switched on. The side-games step comes AFTER Players, so without
    /// this the round would land on an empty Team B and disable Create
    /// on a step that shows no teams to fix. Seats stay editable.
    private func seedTeamsIfNeeded() {
        guard seats.count > 1, !teamsAreValid else { return }
        let half = seats.count / 2
        for index in seats.indices {
            seats[index].team = index < half ? 0 : 1
        }
    }

    // MARK: - Side-game settings

    /// The settings `kind` takes, as served on GET /round-options. Nil
    /// until that loads (or when it fails) — the game is still pickable,
    /// its settings just wait for the round screen.
    func sideGameSchema(for kind: String) -> SideGameSchema? {
        roundOptions.sideGameSchemas.first { $0.kind == kind }
    }

    /// What a field currently reads: the user's edit, else the round's
    /// stored value (edit mode), else the served default.
    func settingValue(kind: String, _ setting: SideGameSetting) -> SideGameConfigValue? {
        if kind.hasPrefix(Self.teamRuleKindPrefix) {
            let rule = String(kind.dropFirst(Self.teamRuleKindPrefix.count))
            return teamRuleDrafts[rule]?[setting.key]
                ?? storedTeamRuleConfigs[rule]?[setting.key]
                ?? setting.defaultValue
        }
        return sideGameDrafts[kind]?[setting.key]
            ?? storedSideGameConfigs[kind]?[setting.key]
            ?? setting.defaultValue
    }

    func setSetting(kind: String, key: String, to value: SideGameConfigValue) {
        if kind.hasPrefix(Self.teamRuleKindPrefix) {
            let rule = String(kind.dropFirst(Self.teamRuleKindPrefix.count))
            teamRuleDrafts[rule, default: [:]][key] = value
            return
        }
        sideGameDrafts[kind, default: [:]][key] = value
    }

    /// A dependent field (Nassau's "Press at") only means something
    /// while its boolean sibling is on — hidden, and never posted, off.
    func isSettingActive(kind: String, _ setting: SideGameSetting, in schema: SideGameSchema) -> Bool {
        isSettingActive(kind: kind, setting, in: schema.settings)
    }

    /// Same rule over a bare settings list — team rules carry their
    /// fields straight on the choice, no schema wrapper.
    func isSettingActive(kind: String, _ setting: SideGameSetting, in settings: [SideGameSetting]) -> Bool {
        guard let parentKey = setting.dependsOn else { return true }
        guard let parent = settings.first(where: { $0.key == parentKey }) else { return true }
        return settingValue(kind: kind, parent)?.boolValue == true
    }

    /// The config to send for `kind` (inline on create, per game after
    /// an edit), or empty when nothing changed. POST side-game-config REPLACES the stored
    /// config (verified live: posting only autoPressThreshold wiped the
    /// stake), so once any field changed the WHOLE config goes up —
    /// every active field at its current value. A dependent field whose
    /// switch is off is left out; the server discards it anyway.
    func pendingConfig(for kind: String) -> [String: SideGameConfigValue] {
        guard let schema = sideGameSchema(for: kind), schema.settingsComplete,
              let drafts = sideGameDrafts[kind] else { return [:] }
        let changed = schema.settings.contains { setting in
            guard let value = drafts[setting.key] else { return false }
            let baseline = storedSideGameConfigs[kind]?[setting.key] ?? setting.defaultValue
            if baseline == nil, value.numberValue == 0 { return false }
            return value != baseline
        }
        guard changed else { return [:] }
        var out: [String: SideGameConfigValue] = [:]
        for setting in schema.settings where isSettingActive(kind: kind, setting, in: schema) {
            if let value = settingValue(kind: kind, setting) {
                out[setting.key] = value
            }
        }
        return out
    }

    /// The options to post for a picked team rule: every active field
    /// at its current value (draft → stored → served default). Fields
    /// with no value at all (a null stake default) are omitted, so an
    /// untouched stake never invents a 0.
    func pendingTeamRuleOptions(for ruleId: String) -> [String: SideGameConfigValue] {
        guard let rule = roundOptions.teamRules.first(where: { $0.id == ruleId }),
              !rule.options.isEmpty else { return [:] }
        let kind = Self.teamRuleSettingKind(ruleId)
        var out: [String: SideGameConfigValue] = [:]
        for setting in rule.options where isSettingActive(kind: kind, setting, in: rule.options) {
            if let value = settingValue(kind: kind, setting) {
                out[setting.key] = value
            }
        }
        return out
    }

    /// How a picked rule rides in the body. Edit mode posts the legacy
    /// bare id unless this session touched (or stored) the rule's
    /// options — a bare id replaces the stored rule object, which
    /// would silently drop its stake (verified live).
    func teamRulePost(for ruleId: String) -> TeamRulePost {
        if isEditing, teamRuleDrafts[ruleId] == nil, (storedTeamRuleConfigs[ruleId] ?? [:]).isEmpty {
            return .id(ruleId)
        }
        return .rule(ruleId, options: pendingTeamRuleOptions(for: ruleId))
    }

    /// Edit mode: POSTs each picked game's changed settings after the
    /// PATCH. Retries a failure once; returns true when every config
    /// landed with nothing dropped.
    private func postSideGameConfigs(matchId: String, kinds: Set<String>, token: String) async -> Bool {
        var allLanded = true
        for kind in kinds.sorted() {
            let config = pendingConfig(for: kind)
            guard !config.isEmpty else { continue }
            var landed = false
            for _ in 0..<2 where !landed {
                if let dropped = try? await api.setSideGameConfig(matchId: matchId, kind: kind, config: config, token: token) {
                    landed = true
                    if !dropped.isEmpty {
                        print("[CreateMatch] \(kind) config dropped keys: \(dropped)")
                        allLanded = false
                    }
                }
            }
            if !landed {
                print("[CreateMatch] \(kind) config failed to save")
                allLanded = false
            }
        }
        return allLanded
    }

    /// Toggles a team rule. Unchecking down to zero is allowed — the
    /// round then asks for at least one before it can be created (the
    /// canCreate gate), which reads more honestly than a chip that
    /// refuses to uncheck.
    func toggleTeamRule(_ key: String) {
        if teamRules.contains(key) {
            teamRules.remove(key)
        } else {
            teamRules.insert(key)
        }
    }

    // MARK: - Submit

    func clearError() {
        createError = nil
    }

    /// POST /matches — or PATCH /matches/:id in edit mode. Returns the
    /// match id on success; on 400/403 surfaces the server's message
    /// verbatim and re-enables.
    func create(session: SessionStore) async -> String? {
        guard canCreate, let course = selectedCourse else { return nil }
        guard let token = session.token else {
            session.signOut()
            return nil
        }
        isCreating = true
        createError = nil
        defer { isCreating = false }

        // Belt & braces on the server's rules: a solo round is always
        // Individual, and games this round can't play never post.
        var games = sideGames
        for kind in games where blocker(for: kind) != nil {
            games.remove(kind)
        }
        // Slice 92, verified live: BOTH posts as BOTH and the server
        // spins up the team-vs-team game itself (teams map + default
        // BEST_BALL rule) — no side-game entry needed. The picked rules
        // and team handicap go on the round request itself.
        let effectiveFormat = seats.count > 1 ? format : "INDIVIDUAL"
        // Teams + a real team game posts as BOTH with that single rule —
        // the server has no scramble-plus-game format, and it drops
        // teamRules sent on a SCRAMBLE round. A true scramble (the
        // default Teams game) stays SCRAMBLE.
        var postedFormat = effectiveFormat
        var postedRules: [TeamRulePost]?
        if effectiveFormat == "SCRAMBLE", teamsGame != "SCRAMBLE" {
            postedFormat = "BOTH"
            postedRules = [teamRulePost(for: teamsGame)]
        }
        // Team assignments travel for a team format AND for an
        // individual round with a team match running on top of it.
        let sendsTeams = effectiveFormat != "INDIVIDUAL" || games.contains(Self.teamVsTeam)
        let players = seats.map { seat in
            // Seats on the default still send their tee explicitly; when
            // the course has no rated tees the keys are omitted entirely.
            let tee = tee(withId: seat.teeId)
            return CreateMatchPlayer(
                displayName: seat.name.trimmingCharacters(in: .whitespacesAndNewlines),
                handicap: Self.parseHandicap(seat.handicapText) ?? 0,
                userId: seat.userId,
                teeName: tee?.name,
                teeGender: tee?.gender,
                team: sendsTeams ? seat.team : nil
            )
        }
        // The starting hole is sent always — an explicit 1 and an absent
        // field mean the same thing, and always sending it keeps the
        // request shape stable.
        //
        // Team handicap rides only on a posted-scramble round — the
        // moment a team game rides along (Teams + game, or Individual
        // and Team) the round's NET/GROSS/CUSTOM scoring is already the
        // team handicap. On an edit it rides only when the user
        // actually touched the picker (see teamHandicapTouched).
        // Rules ride on Individual and Team from the multi-select, and
        // on Teams from the game picker, as a bare id list; empty is
        // sent as absent so an edit never wipes rules already stored
        // on the round.
        let handicapMode: String?
        if isEditing && !teamHandicapTouched {
            handicapMode = nil
        } else {
            handicapMode = postedFormat == "SCRAMBLE" ? teamHandicap : nil
        }
        if postedRules == nil, postedFormat == "BOTH" {
            let picked = teamRuleChoices.map(\.id).filter { teamRules.contains($0) }
            postedRules = picked.isEmpty ? nil : picked.map(teamRulePost(for:))
        }
        var request = CreateMatchRequest(
            courseName: course.name,
            holes: holes,
            startingHole: effectiveStartingHole,
            scheduledAt: ISO8601DateFormatter().string(from: teeTime),
            scoringMode: scoringMode,
            format: postedFormat,
            players: players,
            sideGames: games.isEmpty ? nil : games.sorted(),
            groupId: selectedGroupId,
            tournamentId: isEditing ? nil : tournamentId,
            teamHandicapMode: handicapMode,
            teamRules: postedRules
        )
        // A new round carries its settings inline (validated like
        // side-game-config). A config the server can't parse leaves that
        // game on with defaults rather than failing the round.
        var inlineConfigs: [String: [String: SideGameConfigValue]] = [:]
        if !isEditing {
            for kind in games {
                let config = pendingConfig(for: kind)
                if !config.isEmpty { inlineConfigs[kind] = config }
            }
            request.sideGameConfigs = inlineConfigs.isEmpty ? nil : inlineConfigs
        }
        do {
            let response: CreateMatchResponse
            if let editingMatchId {
                response = try await api.updateMatch(id: editingMatchId, request, token: token)
            } else {
                response = try await api.createMatch(request, token: token)
            }
            let matchId = response.match.id
            // Edits post settings per game once the PATCH lands. The
            // round itself is saved either way; a miss is flagged.
            if isEditing {
                settingsSaveFailed = !(await postSideGameConfigs(matchId: matchId, kinds: games, token: token))
            }
            return matchId
        } catch let error as APIError where error.isUnauthorized {
            session.signOut()
            return nil
        } catch let error as APIError {
            createError = error.message
            return nil
        } catch {
            createError = "Can't reach Sticks. Check your connection and try again."
            return nil
        }
    }

    // MARK: - Handicap helpers

    /// Parses a handicap field. Blank = invalid (nil), NOT 0 — the
    /// create button stays disabled. Accepts "," as a decimal separator.
    static func parseHandicap(_ text: String) -> Double? {
        let normalized = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty else { return nil }
        return Double(normalized)
    }

    /// Maps a detail player's `team` ("0"/"1", "A"/"B", or null) to the
    /// wizard's 0/1 seat assignment — anything unrecognized lands on A.
    static func teamIndex(_ team: String?) -> Int {
        switch team?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "1", "B": return 1
        default: return 0
        }
    }

    /// "11.6" or "8" — one decimal max, no trailing .0.
    static func formatHandicap(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        return String(format: "%.1f", rounded)
    }
}

// MARK: - One-shot location

/// Grabs a single CoreLocation fix for the "Near me" course search.
/// Self-contained — deliberately separate from LocationService, which is
/// owned by the round session and streams continuously.
final class OneShotLocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D?, Never>?

    override init() {
        super.init()
        manager.delegate = self
        // A rough fix is plenty for "courses near me".
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var isDenied: Bool {
        manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted
    }

    /// Requests permission if needed and resolves with one fix, or nil
    /// on denial/failure. Never throws — callers degrade to name search.
    func requestFix() async -> CLLocationCoordinate2D? {
        if continuation != nil { return nil }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            return nil
        case .notDetermined:
            // The auth callback below kicks off requestLocation().
            return await withCheckedContinuation { continuation in
                self.continuation = continuation
                manager.requestWhenInUseAuthorization()
            }
        default:
            return await withCheckedContinuation { continuation in
                self.continuation = continuation
                manager.requestLocation()
            }
        }
    }

    private func resume(with value: CLLocationCoordinate2D?) {
        continuation?.resume(returning: value)
        continuation = nil
    }

    // MARK: CLLocationManagerDelegate

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard self.continuation != nil else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.manager.requestLocation()
            case .denied, .restricted:
                self.resume(with: nil)
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last?.coordinate
        Task { @MainActor in
            self.resume(with: coordinate)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.resume(with: nil)
        }
    }
}
