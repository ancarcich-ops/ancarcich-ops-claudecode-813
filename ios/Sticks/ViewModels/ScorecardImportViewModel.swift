//
//  ScorecardImportViewModel.swift
//  Sticks
//
//  Screenshot import: pick 1–3 scorecard screenshots → the server reads
//  each one (POST /imports/scorecard) → the player reviews an editable
//  grid → saving creates a real, finished round with the existing
//  endpoints (POST /matches, /pars, /score, /complete).
//

import Foundation
import Observation
import UIKit

/// One editable row of the review grid.
struct ImportSeat: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var isMe: Bool
    /// One entry per round column (index 0 = startingHole).
    var scores: [Int?]
    /// Column indexes the reader wasn't sure about.
    var uncertain: Set<Int>
    /// The total printed on the card, when it showed one.
    var printedTotal: Int?
}

/// Which holes the round covers.
enum ImportHoleLayout: String, CaseIterable, Identifiable {
    case full = "18 holes"
    case front = "Front 9"
    case back = "Back 9"

    var id: String { rawValue }
    var count: Int { self == .full ? 18 : 9 }
    var startingHole: Int { self == .back ? 10 : 1 }
}

/// Why a read failed — each one gets a different way forward.
struct ImportFailure: Equatable {
    enum Kind: Equatable {
        /// 502 / network: transient — the same photo often works on a
        /// second try, so offer one-tap Try again.
        case retryable
        /// 422: the reader looked and couldn't read it — a better (tighter)
        /// photo or manual entry, never a blind retry.
        case unreadable
        /// 503 / endpoint missing: the feature is off server-side; retrying
        /// can't help, so go straight to manual entry.
        case unavailable
        case other
    }

    let kind: Kind
    let message: String
}

@Observable
final class ScorecardImportViewModel {
    enum Phase: Equatable {
        case pick
        /// Photos staged for reading; each can be cropped to the card.
        case prepare
        case reading
        case failed(ImportFailure)
        case review
        case saving
    }

    static let maxImages = 3
    static let maxSeats = 8

    var phase: Phase = .pick
    /// What will be sent, in order (full resolution; crops applied).
    var staged: [UIImage] = []
    var thumbnails: [UIImage] = []
    var warnings: [String] = []
    var sourceLabel: String?

    // Course
    var courseQuery = ""
    var courseResults: [CourseResult] = []
    var selectedCourse: CourseResult?
    var isSearchingCourses = false

    // Round
    var playedAt = Date()
    private(set) var layout: ImportHoleLayout = .full
    /// nil = not on the card; the course's own par fills in on save.
    var pars: [Int?] = Array(repeating: nil, count: 18)
    var seats: [ImportSeat] = []

    // Save
    var saveProgress: Double = 0
    var saveStatus = ""
    var saveError: String?

    private let user: User
    private var myHandicap: Double = 0
    private var searchTask: Task<Void, Never>?
    /// Survives a failed save so a retry never creates a second round.
    private var createdMatchId: String?
    private var createdPlayerIds: [UUID: String] = [:]
    private let api = APIClient.shared

    init(user: User) {
        self.user = user
    }

    // MARK: - Derived

    var holeCount: Int { layout.count }

    func holeNumber(at index: Int) -> Int { layout.startingHole + index }

    var missingScoreCount: Int {
        seats.reduce(0) { $0 + $1.scores.filter { $0 == nil }.count }
    }

    var uncertainCount: Int {
        seats.reduce(0) { $0 + $1.uncertain.count }
    }

    var hasMe: Bool { seats.contains(where: \.isMe) }

    var namesAreValid: Bool {
        seats.allSatisfy { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var canSave: Bool {
        phase == .review && selectedCourse != nil && !seats.isEmpty && hasMe
            && namesAreValid && missingScoreCount == 0
    }

    /// What's blocking Save, in the order the player should fix it.
    var saveBlocker: String? {
        if selectedCourse == nil { return "Pick the course" }
        if seats.isEmpty { return "Add a player" }
        if !hasMe { return "Mark which row is you" }
        if !namesAreValid { return "Every player needs a name" }
        if missingScoreCount > 0 {
            return missingScoreCount == 1 ? "1 score missing" : "\(missingScoreCount) scores missing"
        }
        return nil
    }

    func total(for seat: ImportSeat) -> Int {
        seat.scores.compactMap { $0 }.reduce(0, +)
    }

    var parTotal: Int? {
        let known = pars.compactMap { $0 }
        return known.count == pars.count ? known.reduce(0, +) : nil
    }

    // MARK: - Bootstrap

    func bootstrap(session: SessionStore) async {
        guard let token = session.token else { return }
        async let suggest = try? api.suggestPlayers(query: nil, token: token)
        async let profile = try? api.profile(token: token)
        let profileResponse = await profile
        let suggestResponse = await suggest
        // Default my handicap to the current Sticks index on the
        // account, ahead of the last-played value (fallback only,
        // for accounts whose index is still "pending").
        if let current = profileResponse?.profile.computedIndex {
            myHandicap = current
        } else if let last = suggestResponse?.myLastHandicap {
            myHandicap = last
        }
    }

    // MARK: - Staging

    var canStageMore: Bool { staged.count < Self.maxImages }

    /// Adds photos to the send list. App screenshots (phone-screen tall)
    /// are already "the card filling the frame", so a batch of only those
    /// reads straight away; anything photo-shaped stops at Prepare so it
    /// can be cropped first.
    func stage(_ images: [UIImage], session: SessionStore) async {
        let room = Self.maxImages - staged.count
        guard room > 0, !images.isEmpty else { return }
        let added = Array(images.prefix(room))
        let wasEmpty = staged.isEmpty
        staged.append(contentsOf: added)
        if wasEmpty, added.allSatisfy(Self.looksLikeScreenshot) {
            await read(session: session)
        } else {
            phase = .prepare
        }
    }

    /// Stages an image that's already been cropped (camera flow).
    func stageCropped(_ image: UIImage) {
        guard canStageMore else { return }
        staged.append(image)
        phase = .prepare
    }

    func replaceStaged(at index: Int, with image: UIImage) {
        guard staged.indices.contains(index) else { return }
        staged[index] = image
    }

    func removeStaged(at index: Int) {
        guard staged.indices.contains(index) else { return }
        staged.remove(at: index)
        if staged.isEmpty { phase = .pick }
    }

    /// Back to Prepare from a failure, keeping the photos to crop tighter.
    func backToPrepare() {
        phase = staged.isEmpty ? .pick : .prepare
    }

    nonisolated static func looksLikeScreenshot(_ image: UIImage) -> Bool {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return false }
        return max(w, h) / min(w, h) >= 1.8
    }

    // MARK: - Reading

    /// Sends every staged image in parallel and merges what comes back.
    /// Partial success still lands on the review grid with the failures
    /// listed as warnings. Also the one-tap Try again after a 502.
    func read(session: SessionStore) async {
        guard let token = session.token else { return }
        let originals = Array(staged.prefix(Self.maxImages))
        guard !originals.isEmpty else { return }
        thumbnails = originals
        phase = .reading

        // Turn sideways cards upright before they're sent (and keep them
        // that way, so Crop and Try again start from the same picture).
        var picked: [UIImage] = []
        for image in originals { picked.append(await image.uprightScorecard()) }
        // The golfer may have closed or changed the photos meanwhile.
        guard !Task.isCancelled, Array(staged.prefix(Self.maxImages)) == originals else { return }
        staged.replaceSubrange(0 ..< originals.count, with: picked)
        thumbnails = picked

        var responses: [(Int, ScorecardImportResponse)] = []
        var errors: [APIError] = []
        var sawOtherError = false

        await withTaskGroup(of: (Int, Result<ScorecardImportResponse, Error>).self) { group in
            for (index, image) in picked.enumerated() {
                group.addTask {
                    guard let jpeg = await Self.jpegData(from: image) else {
                        return (index, .failure(APIError(message: "Couldn't prepare that screenshot.", statusCode: 0)))
                    }
                    do {
                        let response = try await APIClient.shared.importScorecard(jpegData: jpeg, token: token)
                        return (index, .success(response))
                    } catch let error as APIError where Self.isFastGatewayFailure(error) {
                        // The gateway fell over quickly (upstream 5xx): one
                        // silent retry is cheap and often works. A timeout
                        // already cost the golfer ~40 s, so it gets a button
                        // instead (see failure(for:)).
                        #if DEBUG
                        print("import_auto_retry status=\(error.statusCode) body=\(error.rawBody ?? "-")")
                        #endif
                        do {
                            let response = try await APIClient.shared.importScorecard(jpegData: jpeg, token: token)
                            return (index, .success(response))
                        } catch {
                            return (index, .failure(error))
                        }
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            for await (index, result) in group {
                switch result {
                case .success(let response): responses.append((index, response))
                case .failure(let error as APIError):
                    if error.isUnauthorized { session.signOut(); return }
                    #if DEBUG
                    print("import_read_failed status=\(error.statusCode) reason=\(error.reason ?? "-") body=\(error.rawBody ?? "-")")
                    #endif
                    errors.append(error)
                case .failure: sawOtherError = true
                }
            }
        }

        guard !responses.isEmpty else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            phase = .failed(Self.failure(for: errors, sawOtherError: sawOtherError))
            return
        }

        let ordered = responses.sorted { $0.0 < $1.0 }.map(\.1)
        var extraWarnings: [String] = []
        let failedCount = picked.count - responses.count
        if failedCount > 0 {
            extraWarnings.append(failedCount == 1
                ? "One screenshot couldn't be read. Check the grid for missing holes."
                : "\(failedCount) screenshots couldn't be read. Check the grid for missing holes.")
        }
        apply(ordered, extraWarnings: extraWarnings, session: session)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        phase = .review
    }

    /// Picks the most useful way forward across every image's error:
    /// feature-off beats everything (nothing else will work), then a
    /// transient failure (retry may fix it), then unreadable.
    static func failure(for errors: [APIError], sawOtherError: Bool) -> ImportFailure {
        if let off = errors.first(where: { [404, 405, 501, 503].contains($0.statusCode) }) {
            let message = off.statusCode == 503
                ? off.message
                : "Scorecard reading isn't available yet. You can still enter the scores by hand."
            return ImportFailure(kind: .unavailable, message: message)
        }
        if let transient = errors.first(where: { $0.statusCode == -1 || $0.statusCode == 502 || $0.statusCode == 504 || $0.reason == "gateway_error" }) {
            let message: String
            if transient.statusCode == -1 {
                message = transient.message
            } else if gatewayDetails(transient).timedOut {
                message = "The reader took too long on that photo. Try again in a moment, or enter the scores by hand."
            } else {
                message = "The reader didn't answer that time. The same photo often works on a second try."
            }
            return ImportFailure(kind: .retryable, message: message)
        }
        if errors.isEmpty, sawOtherError {
            return ImportFailure(kind: .retryable, message: "Can't reach Sticks. Check your connection and try again.")
        }
        if let unreadable = errors.first(where: { $0.statusCode == 422 }) {
            return ImportFailure(kind: .unreadable, message: unreadable.message)
        }
        return ImportFailure(kind: .other, message: errors.first?.message ?? "Couldn't read that scorecard.")
    }

    /// Reads `detail` and `upstream` from a 502 body (server #707).
    /// `upstream` counts only when it is a 5xx status. Without either field (older server) both are
    /// false, so the app falls back to the one-tap button.
    nonisolated static func gatewayDetails(_ error: APIError) -> (upstream: Bool, timedOut: Bool) {
        guard let raw = error.rawBody,
              let data = raw.data(using: .utf8),
              let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (false, false)
        }
        // `upstream` is the provider's HTTP status. Only a 5xx means the
        // provider fell over; a 4xx (e.g. it rejected the image) won't
        // change on a retry.
        let upstreamStatus = (body["upstream"] as? NSNumber)?.intValue
            ?? Int((body["upstream"] as? String) ?? "")
        let upstream = upstreamStatus.map { (500 ..< 600).contains($0) } ?? false
        let detail = (body["detail"] as? String ?? "").lowercased()
        let timedOut = detail.contains("timed out") || detail.contains("timeout")
        return (upstream, timedOut)
    }

    /// A 502 the gateway returned fast with an upstream 5xx, and not a
    /// timeout: worth one automatic retry.
    nonisolated static func isFastGatewayFailure(_ error: APIError) -> Bool {
        guard error.statusCode == 502 else { return false }
        let details = gatewayDetails(error)
        return details.upstream && !details.timedOut
    }

    /// Merges per-image results by absolute hole number and player name.
    private func apply(_ responses: [ScorecardImportResponse], extraWarnings: [String], session: SessionStore) {
        var parByHole: [Int: Int] = [:]
        var holeNumbers = Set<Int>()
        var roundHoles: Int?

        struct Merged {
            var name: String
            var isLikelyMe: Bool
            var strokes: [Int: Int] = [:]
            var uncertain = Set<Int>()
            var total: Int?
            var totalCount = 0
        }
        var merged: [Merged] = []

        func key(_ name: String) -> String {
            name.lowercased().filter { $0.isLetter || $0.isNumber }
        }

        for response in responses {
            if let r = response.roundHoles { roundHoles = max(roundHoles ?? 0, r) }
            for hole in response.holes where (1 ... 18).contains(hole.number) {
                holeNumbers.insert(hole.number)
                if let par = hole.par, (3 ... 6).contains(par) { parByHole[hole.number] = par }
            }
            for (playerIndex, player) in response.players.enumerated() {
                let k = key(player.name)
                let slot: Int
                if !k.isEmpty, let existing = merged.firstIndex(where: { key($0.name) == k }) {
                    slot = existing
                } else if k.isEmpty, merged.indices.contains(playerIndex) {
                    slot = playerIndex
                } else {
                    merged.append(Merged(name: player.name, isLikelyMe: player.isLikelyMe))
                    slot = merged.count - 1
                }
                merged[slot].isLikelyMe = merged[slot].isLikelyMe || player.isLikelyMe
                for score in player.scores where (1 ... 18).contains(score.hole) {
                    holeNumbers.insert(score.hole)
                    if let strokes = score.strokes, (1 ... 15).contains(strokes) {
                        merged[slot].strokes[score.hole] = strokes
                    }
                    if score.uncertain { merged[slot].uncertain.insert(score.hole) }
                }
                if let total = player.total {
                    merged[slot].total = (merged[slot].total ?? 0) + total
                    merged[slot].totalCount += 1
                }
            }
        }

        // Which holes the round covers.
        let hasFront = holeNumbers.contains { $0 <= 9 }
        let hasBack = holeNumbers.contains { $0 >= 10 }
        if hasBack && !hasFront && roundHoles != 18 {
            layout = .back
        } else if hasFront && !hasBack && roundHoles == 9 {
            layout = .front
        } else if hasFront && !hasBack && roundHoles == nil && holeNumbers.count <= 9 {
            // A lone front-nine card: assume a 9-hole round; the picker
            // flips it to 18 in one tap if the back nine was just cut off.
            layout = .front
        } else {
            layout = .full
        }

        clearHiddenHoles()
        pars = (0 ..< holeCount).map { parByHole[holeNumber(at: $0)] }

        // Which row is me.
        let myKeys = Set([key(user.displayName), key(user.username)].filter { !$0.isEmpty })
        var meIndex = merged.firstIndex(where: \.isLikelyMe)
            ?? merged.firstIndex(where: { myKeys.contains(key($0.name)) || $0.name.lowercased() == "you" || $0.name.lowercased() == "me" })
        if meIndex == nil, merged.count == 1 { meIndex = 0 }

        seats = merged.prefix(Self.maxSeats).enumerated().map { index, player in
            var uncertain = Set<Int>()
            let scores: [Int?] = (0 ..< holeCount).map { column in
                let hole = holeNumber(at: column)
                if player.uncertain.contains(hole) { uncertain.insert(column) }
                return player.strokes[hole]
            }
            let isMe = index == meIndex
            return ImportSeat(
                name: isMe ? user.displayName : player.name,
                isMe: isMe,
                scores: scores,
                uncertain: uncertain,
                printedTotal: player.totalCount == responses.count ? player.total : nil
            )
        }
        if seats.isEmpty {
            seats = [blankSeat(isMe: true)]
        }

        // Course + date.
        let first = responses.first
        if let raw = responses.compactMap(\.source).first {
            sourceLabel = Self.sourceName(raw)
        } else {
            sourceLabel = nil
        }
        let courseName = responses.compactMap(\.courseName).first
        if let match = responses.first(where: { $0.matchedCourseId != nil }),
           let id = match.matchedCourseId {
            selectedCourse = CourseResult(
                id: id,
                name: match.matchedCourseName ?? match.courseName ?? "Course",
                city: nil,
                holes: 18,
                access: nil,
                distanceMi: nil
            )
            courseQuery = selectedCourse?.name ?? ""
        } else if let courseName, !courseName.isEmpty {
            courseQuery = courseName
            searchCourses(session: session)
        }
        if let dateString = responses.compactMap(\.date).first ?? first?.date,
           let parsed = Self.parseDay(dateString) {
            playedAt = parsed
        }

        warnings = responses.flatMap(\.warnings) + extraWarnings
    }

    // MARK: - Manual entry

    func startManual() {
        clearHiddenHoles()
        layout = .full
        pars = Array(repeating: nil, count: 18)
        seats = [blankSeat(isMe: true)]
        warnings = []
        thumbnails = []
        sourceLabel = nil
        phase = .review
    }

    private func blankSeat(isMe: Bool) -> ImportSeat {
        ImportSeat(
            name: isMe ? user.displayName : "",
            isMe: isMe,
            scores: Array(repeating: nil, count: holeCount),
            uncertain: [],
            printedTotal: nil
        )
    }

    func startOver() {
        clearHiddenHoles()
        phase = .pick
        staged = []
        thumbnails = []
        warnings = []
        saveError = nil
    }

    // MARK: - Editing

    /// Values by hole number that the current layout doesn't show, so
    /// 18 → back 9 → 18 gives the front nine back instead of blanking it.
    private var hiddenPars: [Int: Int?] = [:]
    private var hiddenScores: [UUID: [Int: Int?]] = [:]
    private var hiddenUncertain: [UUID: Set<Int>] = [:]

    private func clearHiddenHoles() {
        hiddenPars = [:]
        hiddenScores = [:]
        hiddenUncertain = [:]
    }

    /// Switches 18 ↔ front 9 ↔ back 9 without losing anything: holes the new
    /// layout hides are kept aside and come back when it shows them again.
    func setLayout(_ newLayout: ImportHoleLayout) {
        guard newLayout != layout else { return }
        // Stash every visible value by hole number (edits and clears included).
        for column in pars.indices { hiddenPars[holeNumber(at: column)] = .some(pars[column]) }
        for seat in seats {
            var byHole = hiddenScores[seat.id] ?? [:]
            var unsure = hiddenUncertain[seat.id] ?? []
            for column in seat.scores.indices {
                let hole = holeNumber(at: column)
                byHole[hole] = .some(seat.scores[column])
                if seat.uncertain.contains(column) { unsure.insert(hole) } else { unsure.remove(hole) }
            }
            hiddenScores[seat.id] = byHole
            hiddenUncertain[seat.id] = unsure
        }
        layout = newLayout

        pars = (0 ..< holeCount).map { hiddenPars[holeNumber(at: $0)] ?? nil }
        seats = seats.map { seat in
            var copy = seat
            let byHole = hiddenScores[seat.id] ?? [:]
            let unsure = hiddenUncertain[seat.id] ?? []
            copy.scores = (0 ..< holeCount).map { byHole[holeNumber(at: $0)] ?? nil }
            copy.uncertain = Set((0 ..< holeCount).filter { unsure.contains(holeNumber(at: $0)) })
            copy.printedTotal = nil
            return copy
        }
    }

    func setScore(_ value: Int?, seat seatID: UUID, column: Int) {
        guard let index = seats.firstIndex(where: { $0.id == seatID }),
              seats[index].scores.indices.contains(column) else { return }
        seats[index].scores[column] = value
        seats[index].uncertain.remove(column)
    }

    func setPar(_ value: Int?, column: Int) {
        guard pars.indices.contains(column) else { return }
        pars[column] = value
    }

    func markMe(_ seatID: UUID) {
        for index in seats.indices {
            let wasMe = seats[index].isMe
            seats[index].isMe = seats[index].id == seatID
            // The "me" seat posts under the account name; a guest row
            // that stops being me gets its card name back blank-safe.
            if seats[index].isMe { seats[index].name = user.displayName }
            else if wasMe && seats[index].name == user.displayName { seats[index].name = "" }
        }
    }

    func addSeat() {
        guard seats.count < Self.maxSeats else { return }
        seats.append(blankSeat(isMe: !hasMe))
    }

    func removeSeat(_ seatID: UUID) {
        seats.removeAll { $0.id == seatID }
    }

    // MARK: - Course search

    func searchCourses(session: SessionStore) {
        searchTask?.cancel()
        let query = courseQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if let selectedCourse, selectedCourse.name == query { return }
        guard query.count >= 2, let token = session.token else {
            courseResults = []
            isSearchingCourses = false
            return
        }
        isSearchingCourses = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            let response = try? await api.searchCourses(query: query, token: token)
            guard !Task.isCancelled else { return }
            courseResults = response?.courses ?? []
            isSearchingCourses = false
        }
    }

    func selectCourse(_ course: CourseResult) {
        selectedCourse = course
        courseQuery = course.name
        courseResults = []
        searchTask?.cancel()
        isSearchingCourses = false
        if course.holes == 9, layout == .full {
            setLayout(.front)
        }
    }

    func clearCourse() {
        selectedCourse = nil
        courseQuery = ""
        courseResults = []
    }

    // MARK: - Save

    /// Creates the round, applies card pars over the course's, posts
    /// every score, then completes it. Returns the match id on success.
    /// A failure part-way keeps the created round so Save retries
    /// finish it instead of making a duplicate.
    func save(session: SessionStore) async -> String? {
        guard canSave, let course = selectedCourse, let token = session.token else { return nil }
        phase = .saving
        saveError = nil
        saveProgress = 0.02
        let seatsSnapshot = seats

        do {
            // 1. Create (once).
            let matchId: String
            if let createdMatchId {
                matchId = createdMatchId
            } else {
                saveStatus = "Creating round…"
                let players = seatsSnapshot.map { seat in
                    CreateMatchPlayer(
                        displayName: seat.isMe ? user.displayName : seat.name.trimmingCharacters(in: .whitespacesAndNewlines),
                        handicap: seat.isMe ? myHandicap : 0,
                        userId: seat.isMe ? user.id : nil,
                        teeName: nil,
                        teeGender: nil,
                        team: nil
                    )
                }
                let body = CreateMatchRequest(
                    courseName: course.name,
                    holes: holeCount,
                    startingHole: layout.startingHole,
                    scheduledAt: ISO8601DateFormatter().string(from: min(playedAt, Date())),
                    scoringMode: "GROSS",
                    format: "INDIVIDUAL",
                    players: players,
                    sideGames: nil,
                    groupId: nil,
                    tournamentId: nil,
                    teamHandicapMode: nil,
                    teamRules: nil
                )
                matchId = try await api.createMatch(body, token: token).match.id
                createdMatchId = matchId
            }
            saveProgress = 0.1

            // 2. Seat ids + course pars.
            let detail = try await api.matchDetail(id: matchId, token: token).match
            if createdPlayerIds.isEmpty {
                createdPlayerIds = Self.mapSeats(seatsSnapshot, to: detail.players, myUserId: user.id)
            }
            guard createdPlayerIds.count == seatsSnapshot.count else {
                throw APIError(message: "Couldn't match the players on the new round. Try again.", statusCode: 0)
            }

            let merged = (0 ..< holeCount).map { pars[$0] ?? detail.par(at: $0) }
            if merged != detail.pars {
                saveStatus = "Setting pars…"
                _ = try await api.setPars(matchId: matchId, pars: merged, token: token)
            }
            saveProgress = 0.15

            // 3. Scores, six at a time.
            struct Post: Sendable { let playerId: String; let hole: Int; let strokes: Int }
            var posts: [Post] = []
            for seat in seatsSnapshot {
                guard let playerId = createdPlayerIds[seat.id] else { continue }
                for (column, strokes) in seat.scores.enumerated() {
                    if let strokes { posts.append(Post(playerId: playerId, hole: holeNumber(at: column), strokes: strokes)) }
                }
            }
            let totalPosts = max(posts.count, 1)
            var done = 0
            saveStatus = "Saving scores…"
            try await withThrowingTaskGroup(of: Void.self) { group in
                var iterator = posts.makeIterator()
                func enqueue() -> Bool {
                    guard let post = iterator.next() else { return false }
                    group.addTask {
                        try await APIClient.shared.postScore(
                            matchId: matchId,
                            matchPlayerId: post.playerId,
                            hole: post.hole,
                            strokes: post.strokes,
                            token: token
                        )
                    }
                    return true
                }
                for _ in 0 ..< 6 { if !enqueue() { break } }
                while try await group.next() != nil {
                    done += 1
                    saveProgress = 0.15 + 0.8 * Double(done) / Double(totalPosts)
                    saveStatus = "Saving scores… \(done)/\(posts.count)"
                    _ = enqueue()
                }
            }

            // 4. Finish.
            saveStatus = "Finishing…"
            try await api.postComplete(matchId: matchId, token: token)
            saveProgress = 1
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            NotificationCenter.default.post(name: .sticksMatchesDidChange, object: nil)
            return matchId
        } catch let error as APIError {
            if error.isUnauthorized { session.signOut(); return nil }
            fail(error.message)
        } catch {
            fail("Can't reach Sticks. Check your connection and try again.")
        }
        return nil
    }

    private func fail(_ message: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        saveError = createdMatchId == nil
            ? message
            : "\(message) The round was started. Tap Save again to finish it."
        phase = .review
    }

    /// Seat → matchPlayerId: the linked "me" seat by userId, guests by
    /// name, then leftovers in creation order.
    private static func mapSeats(_ seats: [ImportSeat], to players: [MatchDetailPlayer], myUserId: String) -> [UUID: String] {
        var result: [UUID: String] = [:]
        var available = players
        for seat in seats where seat.isMe {
            if let index = available.firstIndex(where: { $0.userId == myUserId }) {
                result[seat.id] = available.remove(at: index).id
            }
        }
        for seat in seats where !seat.isMe {
            let name = seat.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let index = available.firstIndex(where: { $0.userId == nil && $0.displayName.lowercased() == name }) {
                result[seat.id] = available.remove(at: index).id
            }
        }
        for seat in seats where result[seat.id] == nil {
            if !available.isEmpty { result[seat.id] = available.removeFirst().id }
        }
        return result
    }

    // MARK: - Helpers

    private static func sourceName(_ raw: String) -> String? {
        switch raw.lowercased() {
        case "18birdies": return "18Birdies"
        case "arccos": return "Arccos"
        case "ghin": return "GHIN"
        case "golfshot": return "Golfshot"
        case "paper": return "a paper card"
        default: return nil
        }
    }

    private static func parseDay(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let day = formatter.date(from: String(string.prefix(10))) else { return nil }
        // Morning tee time on that day, never in the future.
        let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        return min(morning, Date())
    }

    /// Long edge ≤ 2400 px (scorecard digits need the resolution), JPEG
    /// stepped down until it's under 5 MB. Runs on the already-cropped
    /// image, so a card cropped out of a 4032px photo keeps every pixel
    /// it had (up to 2400) instead of shrinking with the whole frame.
    nonisolated static func jpegData(from image: UIImage) async -> Data? {
        let maxDimension: CGFloat = 2400
        let maxBytes = 5 * 1024 * 1024
        let size = image.size
        let longEdge = max(size.width * image.scale, size.height * image.scale)
        let scale = longEdge > 0 ? min(1, maxDimension / longEdge) : 1
        let target = CGSize(
            width: (size.width * image.scale * scale).rounded(),
            height: (size.height * image.scale * scale).rounded()
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        var quality: CGFloat = 0.8
        while quality >= 0.3 {
            if let data = resized.jpegData(compressionQuality: quality), data.count <= maxBytes {
                return data
            }
            quality -= 0.15
        }
        return nil
    }
}
