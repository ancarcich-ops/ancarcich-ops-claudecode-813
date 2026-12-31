//
//  DisplayPrefsStore.swift
//  Sticks
//
//  Slice 96: the account's display preferences, cached on the device
//  and reconciled with GET/POST /me/display-prefs. Exposes
//  `showReactions`, which hides EVERY reaction row — feed cards, the
//  round-level bar, and the rows under each highlight. The Highlights
//  list itself stays; only the emoji go.
//
//  Deliberately NOT the reactions push toggle: that lives in
//  PushNotificationService (/me/push-prefs) and decides whether the
//  phone buzzes. A quiet screen keeps its notifications.
//
//  Failure policy: a failed fetch or post keeps the last known value
//  (cached in UserDefaults), so the screen the user asked for stays
//  quiet even while offline — the next successful refresh re-syncs
//  with the server.
//

import Foundation

@Observable
final class DisplayPrefsStore {
    static let shared = DisplayPrefsStore()

    private static let cacheKey = "sticks.displayPrefs.v1"
    private static let logHoleDetailCacheKey = "sticks.logHoleDetail.v1"
    private static let refreshInterval: TimeInterval = 60

    private let api: APIClient
    private var lastRefreshAt: Date?

    private(set) var showReactions: Bool
    /// Per-hole detail tracking, tri-state exactly as the server sends
    /// it: nil = never asked (offer it once), false = declined (never
    /// ask again), true = opted in (the sheet is available). Cached
    /// separately; a missing cache entry reads as nil.
    private(set) var logHoleDetail: Bool?
    /// Rounds where the one-time offer was dismissed without an
    /// answer this session — the offer may return on a later round,
    /// never twice in the same one. In memory only.
    private(set) var offerDismissedMatchIds: Set<String> = []

    init(api: APIClient = .shared) {
        self.api = api
        showReactions = UserDefaults.standard.object(forKey: Self.cacheKey) as? Bool ?? true
        logHoleDetail = UserDefaults.standard.object(forKey: Self.logHoleDetailCacheKey) as? Bool
    }

    /// Whether the one-time offer may be shown for a round: still
    /// never-asked, and not already dismissed in this round.
    func shouldOfferLogHoleDetail(matchId: String) -> Bool {
        logHoleDetail == nil && !offerDismissedMatchIds.contains(matchId)
    }

    /// Dismissed without answering: nothing is sent to the server
    /// (the pref stays nil), and the offer stays quiet for the rest
    /// of this round.
    func markLogHoleDetailOfferDismissed(matchId: String) {
        offerDismissedMatchIds.insert(matchId)
    }

    /// Re-syncs with the server, throttled so the feed, detail, and
    /// Settings can all call it without hammering the endpoint. A
    /// failed call (including a 404 before the route ships) keeps the
    /// cached value.
    func refresh(session: SessionStore) async {
        if let lastRefreshAt, Date().timeIntervalSince(lastRefreshAt) < Self.refreshInterval {
            return
        }
        lastRefreshAt = Date()
        guard let token = session.token else { return }
        guard let response = try? await api.displayPrefs(token: token) else { return }
        apply(response.prefs.showReactions)
        applyLogHoleDetail(response.prefs.logHoleDetail)
    }

    /// Optimistic toggle — the rows vanish the moment the switch flips —
    /// then the server post. The response's prefs are authoritative
    /// (only a real boolean counts there), so the value reconciles from
    /// the reply.
    func setShowReactions(_ value: Bool, session: SessionStore) async {
        apply(value)
        guard let token = session.token else { return }
        if let response = try? await api.setDisplayPrefs(showReactions: value, token: token) {
            apply(response.prefs.showReactions)
        }
    }

    /// Optimistic toggle, same pattern as `setShowReactions`: the
    /// sheet appears/vanishes the moment the switch flips, then the
    /// server post reconciles.
    func setLogHoleDetail(_ value: Bool, session: SessionStore) async {
        applyLogHoleDetail(value)
        guard let token = session.token else { return }
        if let response = try? await api.setDisplayPrefs(logHoleDetail: value, token: token) {
            applyLogHoleDetail(response.prefs.logHoleDetail ?? value)
        }
    }

    private func applyLogHoleDetail(_ value: Bool?) {
        logHoleDetail = value
        if let value {
            UserDefaults.standard.set(value, forKey: Self.logHoleDetailCacheKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.logHoleDetailCacheKey)
        }
    }

    private func apply(_ value: Bool) {
        showReactions = value
        UserDefaults.standard.set(value, forKey: Self.cacheKey)
    }
}
