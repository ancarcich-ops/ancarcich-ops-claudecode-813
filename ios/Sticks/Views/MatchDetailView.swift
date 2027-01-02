//
//  MatchDetailView.swift
//  Sticks
//
//  Slice 3: match detail / scorecard. Header with course + status,
//  scorecard grid (caller's row first), On-course GPS CTA, and a
//  30-second foreground poll of GET /matches/:id.
//
//  Slice 27: the ⋯ actions menu (top-right) — Edit details (creator,
//  UPCOMING, no scores), Mark final (in progress), Reopen (creator,
//  completed), Delete round (creator, any status).
//
//  The same actions also render as a visible "Round actions" card at
//  the bottom of the page (the ⋯ menu alone was too easy to miss),
//  plus a prominent gold FINISH ROUND button once every score is in.
//
//  Slice 29: web parity — the GPS launcher moves to the TOP (right
//  under the header, "Resume/Start on-course GPS →"), Edit pars on the
//  scorecard card (creator, any status), an Edit side games CTA
//  (creator, not completed), and the Share my round card (any seated
//  player).
//
//  Slice 36: the standard app header (back chevron + Sticks wordmark +
//  HeaderControls) replaces the floating back/⋯ circles; the ⋯ actions
//  menu moves inline next to the course title, like the web.
//
//  Slice 54: web parity — a Scorecard | Live odds tab switcher under
//  the match header. The Market lives on the Live-odds tab only; the
//  scorecard/standings/side-games stay on Scorecard. The Live-odds tab
//  is hidden entirely for unpriced/solo rounds.
//

import SwiftUI
import UIKit

struct MatchDetailView: View {
    let match: MatchSummary
    let session: SessionStore

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: MatchDetailViewModel
    @State private var selectedCell: ScoreCellSelection?
    @State private var showsGPS = false
    /// Read by the queued coach-mark tour: still on this screen?
    @State private var tutorialPresence = TutorialPresence()
    @State private var showsEdit = false
    @State private var showsCreate = false
    @State private var showsEditPars = false
    @State private var showsEditSideGames = false
    /// Slice 100: the round-scoring editor (mode, posted group,
    /// handicaps) — creator, live round only.
    @State private var showsRoundScoring = false
    /// Slice 50: the event-driven side game whose per-hole editor sheet
    /// is open (Snake, BBB, Match press).
    @State private var eventEditorGame: SideGame?
    /// Slice 57: which side-game settings editor sheet is open
    /// (Stableford scale, BBB points, Snake stake). Separate from the
    /// event editor — Snake/BBB need both.
    @State private var configEditorKind: SideGameConfigKind?
    /// Slice 54: which content tab is showing — Scorecard (default) or
    /// Live odds (the Market). Matches the web's match-page tabs.
    @State private var selectedTab: MatchDetailTab = .scorecard
    /// Slice 101: the once-per-person post-round recap card, and the
    /// one-time recap-tab default on a finished round.
    @State private var showsRecapCard = false
    /// Hole-detail hole chooser, from the round menu — opens the
    /// per-hole sheet for any hole, played or not, live or finished.
    @State private var showsHoleDetailPicker = false
    private var displayPrefs = DisplayPrefsStore.shared
    @State private var didInitialRecapCheck = false
    @State private var showsDeleteConfirm = false
    @State private var showsFinalConfirm = false
    @State private var showsReopenConfirm = false
    @State private var isDeleting = false
    @State private var actionError: String?
    /// Slice 93: a reaction push's parked scroll target, consumed once
    /// the detail has loaded — hole-level keys scroll to Highlights.
    @State private var pendingScrollTarget: String?
    /// Who-reacted: the long-pressed chip's target — the reactors sheet
    /// (docs/reactions-who-reacted-spec.md) opens for that emoji there.
    @State private var whoReactedTarget: WhoReactedTarget?

    init(match: MatchSummary, session: SessionStore) {
        self.match = match
        self.session = session
        // The opening summary's format string rides along as the
        // shared-card hint — tournament rounds are pushed with the
        // tournament's format id on the navigation stub (slice 89). The
        // tournament id (89b) seats the round's players into sides.
        _viewModel = State(initialValue: MatchDetailViewModel(
            matchId: match.id,
            formatHint: match.format,
            tournamentId: match.tournamentId
        ))
    }

    var body: some View {
        ZStack {
            Color.sticksBg.ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header

                        switch viewModel.phase {
                        case .loading:
                            loadingCard
                        case .failed(let message, let statusCode):
                            failedCard(message, statusCode: statusCode)
                        case .loaded:
                            if let detail = viewModel.detail {
                                // Slice 54: the tab switcher only exists when
                                // the match is priced — solo/unpriced rounds
                                // have no Market, so no tab bar at all.
                                // Slice 101: a finished round with a recap
                                // gets the switcher too (Scorecard | Recap).
                                if isMarketPriced(detail) || viewModel.hasRecap {
                                    detailTabBar(detail)
                                        .tutorialAnchor(TutorialAnchor.matchTabs)
                                }
                                if selectedTab == .recap, let recap = viewModel.recapPayload {
                                    // Recap tab: the whole post-round recap.
                                    RecapTabView(
                                        recap: recap,
                                        detail: detail,
                                        sideGames: viewModel.response?.sideGames ?? [],
                                        teamConfig: TeamVsTeamConfig.decode(
                                            from: viewModel.response?.sideGameConfigs["TEAM_VS_TEAM"]
                                        ),
                                        holeDetailFloor: viewModel.holeDetailFloor
                                    )
                                } else if selectedTab == .liveOdds,
                                   isMarketPriced(detail),
                                   let odds = viewModel.response?.odds {
                                    // Live odds tab: the Market only.
                                    MarketCard(
                                        detail: detail,
                                        odds: odds,
                                        sideGameSeries: viewModel.response?.sideGameSeries,
                                        viewModel: viewModel,
                                        session: session
                                    )
                                } else {
                                    scorecardTabContent(detail)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .tutorialScrollHost()
                .refreshable {
                    await viewModel.load(session: session, quiet: true)
                }
                // Slice 93: a reaction push that pointed at a scored hole
                // scrolls to the highlights card once content lands.
                .onChange(of: viewModel.phase) { _, phase in
                    guard case .loaded = phase else { return }
                    if let target = pendingScrollTarget {
                        pendingScrollTarget = nil
                        guard target.hasPrefix("hole:") else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            withAnimation(.easeOut(duration: 0.4)) {
                                proxy.scrollTo(HighlightScrollAnchor.id, anchor: .top)
                            }
                        }
                    }
                    handleLoadedDetail()
                }
                // Slice 101: a round marked final while this screen is
                // up gets the same treatment as one opened final.
                .onChange(of: viewModel.detail?.status) { _, status in
                    guard status == .completed else { return }
                    handleLoadedDetail()
                }
            }
        }
        // Slice 36: the shared app header replaces the system nav bar
        // and its floating back/⋯ circles.
        .safeAreaInset(edge: .top, spacing: 0) { appHeaderBar }
        .toolbar(.hidden, for: .navigationBar)
        .tint(Color.sticksGreen)
        .navigationDestination(isPresented: $showsGPS) {
            OnCourseGPSView(viewModel: viewModel, session: session)
        }
        .sheet(item: $selectedCell) { cell in
            ScoreEntryView(cell: cell, viewModel: viewModel, session: session)
        }
        .sheet(isPresented: $showsEditPars) {
            if let detail = viewModel.detail {
                EditParsSheet(detail: detail, viewModel: viewModel, session: session)
            }
        }
        .sheet(item: $eventEditorGame) { game in
            // Slice 53: Wolf and Targets get their own editors; the
            // event-driven trio keeps the slice-50 per-hole editor.
            switch MatchDetailMath.eventGameKey(game.kind) {
            case "WOLF":
                WolfEditorView(game: game, viewModel: viewModel, session: session)
            case "TARGETS":
                TargetsConfigView(viewModel: viewModel, session: session)
            default:
                SideGameEventEditorView(game: game, viewModel: viewModel, session: session)
            }
        }
        .sheet(item: $configEditorKind) { kind in
            // Slice 57: house-rule settings editors, creator-only.
            switch kind {
            case .stableford:
                StablefordConfigView(viewModel: viewModel, session: session)
            case .bbb:
                BbbConfigView(viewModel: viewModel, session: session)
            case .snake:
                SnakeConfigView(viewModel: viewModel, session: session)
            case .nassau:
                // Slice 58: Nassau auto-press + stake.
                NassauConfigView(viewModel: viewModel, session: session)
            }
        }
        .sheet(isPresented: $showsEditSideGames) {
            if let detail = viewModel.detail {
                EditSideGamesSheet(
                    detail: detail,
                    viewModel: viewModel,
                    session: session
                )
            }
        }
        .sheet(isPresented: $showsRoundScoring) {
            if let detail = viewModel.detail {
                RoundScoringSheet(detail: detail, viewModel: viewModel, session: session)
            }
        }
        .sheet(isPresented: $showsHoleDetailPicker) {
            if let detail = viewModel.detail {
                HoleDetailPickerView(detail: detail, session: session)
            }
        }
        .sheet(isPresented: $showsRecapCard) {
            if let detail = viewModel.detail, let recap = viewModel.recapPayload {
                RecapHeadlineCard(
                    recap: recap,
                    courseName: detail.courseName,
                    isOwnSeat: recap.seat.matchPlayerId == detail.myMatchPlayerId
                ) {
                    // Tapping through lands on the full recap tab.
                    selectTab(.recap)
                }
                .tutorialSurface()
            }
        }
        .fullScreenCover(isPresented: $showsCreate) {
            if let user = session.user {
                CreateMatchView(user: user, session: session) { matchId in
                    showsCreate = false
                    NotificationCenter.default.post(name: .sticksMatchesDidChange, object: nil)
                    NotificationCenter.default.post(
                        name: .sticksOpenMatch,
                        object: nil,
                        userInfo: ["matchId": matchId]
                    )
                }
            }
        }
        .fullScreenCover(isPresented: $showsEdit) {
            if let detail = viewModel.detail, let user = session.user {
                CreateMatchView(
                    user: user,
                    session: session,
                    editing: MatchEditContext(
                        detail: detail,
                        sideGameKinds: viewModel.response?.sideGames.map(\.kind) ?? [],
                        groupId: match.groupId,
                        sideGameConfigs: viewModel.response?.sideGameConfigs ?? [:]
                    )
                ) { _ in
                    showsEdit = false
                    NotificationCenter.default.post(name: .sticksMatchesDidChange, object: nil)
                    Task { await viewModel.load(session: session, quiet: true) }
                }
            }
        }
        .confirmationDialog(
            "Delete this round for everyone? This can't be undone.",
            isPresented: $showsDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete round", role: .destructive) { deleteRound() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Mark this round final?", isPresented: $showsFinalConfirm) {
            Button("Mark final") { markFinal() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Scores lock in and the round moves to Recent.")
        }
        .alert("Reopen this round?", isPresented: $showsReopenConfirm) {
            Button("Reopen") { reopenRound() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It won't count as final until you finish it again.")
        }
        .alert(
            "Couldn't do that",
            isPresented: Binding(
                get: { actionError != nil },
                set: { if !$0 { actionError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .onAppear {
            tutorialPresence.isVisible = true
            // Tabs keep their stacks mounted, so a round left open on
            // Home never re-runs `.task` — after Replay tutorials (or
            // a tab hop) the tour would never be asked for again. Ask
            // on every appearance once the round has loaded; the
            // center drops seen and already-queued tours.
            if viewModel.detail != nil {
                requestMatchTour()
            }
        }
        .onDisappear { tutorialPresence.isVisible = false }
        .task {
            // Slice 93: claim any reaction push's scroll target before
            // loading, so the phase change below can act on it.
            pendingScrollTarget = PendingHighlightScroll.consume(matchId: match.id)
            await viewModel.load(session: session)
            // First visit: the round-screen coach marks. A finished
            // round may pop its recap card first — give it a beat so the
            // tour queues behind that sheet instead of under it.
            if viewModel.detail?.status == .completed {
                try? await Task.sleep(for: .seconds(1.5))
            }
            requestMatchTour()
            // Slice 96: re-sync the account's display prefs (throttled
            // in the store) so a website flip lands here too.
            await DisplayPrefsStore.shared.refresh(session: session)
            // 30s poll while this screen is up; only fires when foregrounded.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { break }
                if scenePhase == .active {
                    await viewModel.load(session: session, quiet: true)
                }
            }
        }
    }

    // MARK: - Actions menu (slice 27)

    /// Edit only while the round is untouched — seated creator, UPCOMING,
    /// and not a single score logged (the server 400s otherwise).
    private var canEditDetails: Bool {
        guard let detail = viewModel.detail else { return false }
        return detail.canManageRound
            && detail.status == .upcoming
            && detail.players.allSatisfy { $0.scoresByHole.isEmpty }
    }

    /// Only golfers seated in the round can mark it final — spectators
    /// and unseated creators never lock someone else's scores.
    private var canMarkFinal: Bool {
        guard let detail = viewModel.detail else { return false }
        return detail.isSeated && detail.status == .inProgress
    }

    /// Slice 100: round-scoring edits (mode, posted group, handicaps)
    /// mid-round — creator, not completed. Upcoming rounds use the full
    /// Edit details flow instead; completed rounds need Reopen first.
    private var canEditScoring: Bool {
        guard let detail = viewModel.detail else { return false }
        return detail.canManageRound && detail.status == .inProgress
    }

    /// Reopen a finished round — seated creator, COMPLETED only. The
    /// server reverts it to IN_PROGRESS (or UPCOMING if it had no scores).
    private var canReopen: Bool {
        guard let detail = viewModel.detail else { return false }
        return detail.canManageRound && detail.status == .completed
    }

    private var canDelete: Bool {
        viewModel.detail?.isCreator == true
    }

    private var hasMenuActions: Bool {
        canEditDetails || canEditScoring || canMarkFinal || canReopen || canDelete
            // A seated player always gets the menu: it carries the
            // hole-detail toggle, which must be reachable mid-round
            // without leaving for Settings.
            || viewModel.detail?.isSeated == true
    }

    /// The big gold FINISH ROUND moment — live round, every hole scored.
    private var showsFinishCTA: Bool {
        canMarkFinal && viewModel.isRoundComplete
    }

    /// Queues the round-page coach marks; a no-op once seen.
    private func requestMatchTour() {
        let presence = tutorialPresence
        TutorialCenter.shared.request(
            .match,
            isRelevant: { presence.isVisible },
            steps: TutorialTours.match
        )
    }

    private var actionsMenu: some View {
        Menu {
            if canEditDetails {
                Button {
                    showsEdit = true
                } label: {
                    Label("Edit details", systemImage: "pencil")
                }
            }
            if canEditScoring {
                Button {
                    showsRoundScoring = true
                } label: {
                    Label("Round settings", systemImage: "slider.horizontal.3")
                }
            }
            // Per-hole detail tracking: the same preference as the
            // Settings switch, reachable from the round itself.
            // Declining on the first tee is stop-asking, not a dead
            // end — this toggle is the way back in. When it's on,
            // the hole chooser opens the sheet for any hole (played
            // holes too, and finished rounds).
            if viewModel.detail?.isSeated == true {
                Toggle(isOn: Binding(
                    get: { displayPrefs.logHoleDetail ?? false },
                    set: { newValue in
                        Task { await displayPrefs.setLogHoleDetail(newValue, session: session) }
                    }
                )) {
                    Text("Track fairways, putts & penalties")
                }
                if displayPrefs.logHoleDetail == true {
                    Button {
                        showsHoleDetailPicker = true
                    } label: {
                        Label("Hole detail…", systemImage: "note.text")
                    }
                }
            }
            // Second entrance for the side-games editor — the card
            // further down the page is the primary one, but a menu
            // item means nobody has to scroll to find it.
            if canEditSideGames {
                Button {
                    showsEditSideGames = true
                } label: {
                    Label("Side games", systemImage: "dice")
                }
            }
            if canMarkFinal {
                Button {
                    showsFinalConfirm = true
                } label: {
                    Label("Mark final", systemImage: "flag.checkered")
                }
            }
            if canReopen {
                Button {
                    showsReopenConfirm = true
                } label: {
                    Label("Reopen", systemImage: "arrow.uturn.backward")
                }
            }
            if canDelete {
                Button(role: .destructive) {
                    showsDeleteConfirm = true
                } label: {
                    Label("Delete round", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.sticksInk)
                .frame(width: 32, height: 32)
                .background(Color.sticksPanel2)
                .clipShape(.circle)
                .contentShape(.circle)
        }
        .disabled(isDeleting)
        .accessibilityLabel("Round actions")
    }

    /// DELETE /matches/:id → pop back to the feed and refresh it.
    /// A 403's server message shows verbatim.
    private func deleteRound() {
        guard !isDeleting else { return }
        isDeleting = true
        Task {
            defer { isDeleting = false }
            do {
                try await viewModel.deleteMatch(session: session)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                NotificationCenter.default.post(name: .sticksMatchesDidChange, object: nil)
                dismiss()
            } catch let error as APIError {
                actionError = error.message
            } catch {
                actionError = "Can't reach Sticks. Check your connection and try again."
            }
        }
    }

    /// POST /matches/:id/reopen → refetch (renders IN_PROGRESS, or
    /// UPCOMING if it had no scores). A 403's server message shows verbatim.
    private func reopenRound() {
        Task {
            do {
                try await viewModel.reopenMatch(session: session)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                NotificationCenter.default.post(name: .sticksMatchesDidChange, object: nil)
            } catch let error as APIError {
                actionError = error.message
            } catch {
                actionError = "Can't reach Sticks. Check your connection and try again."
            }
        }
    }

    /// POST /matches/:id/complete → refetch (renders COMPLETED).
    private func markFinal() {
        Task {
            do {
                try await viewModel.completeMatch(session: session)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                NotificationCenter.default.post(name: .sticksMatchesDidChange, object: nil)
            } catch let error as APIError {
                actionError = error.message
            } catch {
                actionError = "Can't reach Sticks. Check your connection and try again."
            }
        }
    }

    // MARK: - Header

    /// Slice 36: the same cream header bar the tabs use — back chevron
    /// leading, Sticks wordmark, then the shared [+ New round] +
    /// [All my groups ▾] cluster — so match detail reads like the rest
    /// of the app instead of a bare pushed view.
    ///
    /// Like Home's header, the row is a ViewThatFits ladder: the back
    /// chevron, wordmark, and [+ New round]/[All my groups] pills never
    /// give way; the (redundant here — there's already a back chevron)
    /// Home pill steps text → icon → hidden and the wordmark shrinks
    /// before anything squishes or truncates.
    private var appHeaderBar: some View {
        ViewThatFits(in: .horizontal) {
            appHeaderRow(wordmarkSize: 26, homePill: .text)
            appHeaderRow(wordmarkSize: 26, homePill: .icon)
            appHeaderRow(wordmarkSize: 22, homePill: .icon)
            appHeaderRow(wordmarkSize: 26, homePill: .hidden)
            appHeaderRow(wordmarkSize: 22, homePill: .hidden)
            // Last-resort rung: nothing above fit (huge Dynamic Type /
            // very narrow width), so ViewThatFits falls back here. The
            // wordmark scales down instead of truncating to "Stic…".
            appHeaderRow(wordmarkSize: 22, homePill: .hidden, wordmarkScales: true)
        }
        .padding(.leading, 12)
        .padding(.trailing, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(Color.sticksBg)
        .overlay(alignment: .bottom) {
            Color.sticksHairline.frame(height: 1)
        }
    }

    /// One candidate row for the ViewThatFits ladder. Rows are rigid
    /// apart from the Spacer (fixedSize wordmark, fixed-size pills), so
    /// ViewThatFits picks the first row whose content truly fits.
    private func appHeaderRow(
        wordmarkSize: CGFloat,
        homePill: HeaderControls.HomePillStyle,
        wordmarkScales: Bool = false
    ) -> some View {
        HStack(alignment: .center, spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.sticksInk)
                        .frame(width: 32, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")

                // The wordmark is a second way home: tap it anywhere
                // and you land on the Home tab, same as the ghost pill.
                // Pushed screens have no tab binding, so pop first and
                // let MainTabView switch.
                Button {
                    dismiss()
                    NotificationCenter.default.post(name: .sticksGoHome, object: nil)
                } label: {
                    let mark = (Text("Sticks").foregroundStyle(Color.sticksInk)
                        + Text(".").foregroundStyle(Color.sticksGreen))
                        .font(SticksFont.display(wordmarkSize))
                        .lineLimit(1)

                    Group {
                        if wordmarkScales {
                            // Fallback rung only: shrink to fit, never ellipsize.
                            mark
                                .minimumScaleFactor(0.55)
                                .layoutPriority(1)
                        } else {
                            mark.fixedSize()
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sticks — go to Home")
            }

            Spacer(minLength: 8)

            if let user = session.user {
                HeaderControls(
                    user: user,
                    session: session,
                    showsCreate: $showsCreate,
                    homePill: homePill
                )
            }
        }
    }

    private var header: some View {
        let detail = viewModel.detail
        return VStack(alignment: .leading, spacing: 8) {
            // Slice 36: the ⋯ actions menu sits inline next to the
            // title (web parity), not floating in a nav bar.
            HStack(alignment: .center, spacing: 10) {
                Text(match.courseName)
                    .font(SticksFont.display(28))
                    .foregroundStyle(Color.sticksInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                if hasMenuActions {
                    actionsMenu
                        .tutorialAnchor(TutorialAnchor.matchActions)
                }
            }

            HStack(spacing: 10) {
                StatusChip(status: detail?.status ?? match.status)
                Text(dateText)
                    .font(SticksFont.label(11, weight: .medium))
                    .kerning(0.6)
                    .foregroundStyle(Color.sticksMuted)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(summaryLine(detail))
                    .font(SticksFont.label(11, weight: .semibold))
                    .kerning(1.0)
                    .foregroundStyle(Color.sticksMuted)

                // Slice 63 tweaks: the creator's handle links to their
                // read-only profile (the caller's own resolves back to the
                // Stats tab via the profile's isSelf routing).
                if let creatorUsername = detail?.createdByUsername {
                    createdByLink(
                        username: creatorUsername,
                        displayName: detail?.createdByDisplayName,
                        // Prefer the payload's createdBy.id; older servers omit
                        // it, so fall back to the seat matched by exact handle.
                        userId: detail?.createdById
                            ?? detail?.players.first { $0.username == creatorUsername }?.userId
                    )
                }
            }
        }
    }

    /// "CREATED BY @USER ›" — pushes the creator's read-only profile.
    private func createdByLink(username: String, displayName: String?, userId: String?) -> some View {
        NavigationLink(
            value: MemberProfileDestination(
                username: username,
                displayName: displayName ?? username,
                userId: userId
            )
        ) {
            HStack(spacing: 4) {
                (
                    Text("CREATED BY ").foregroundStyle(Color.sticksFaint)
                    + Text("@\(username.uppercased())").foregroundStyle(Color.sticksGreen)
                )
                .font(SticksFont.label(11, weight: .semibold))
                .kerning(1.4)
                .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Color.sticksGreen.opacity(0.8))
            }
            .padding(.vertical, 2)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Created by \(username). Opens their stats")
    }

    private var dateText: String {
        let date = viewModel.detail?.scheduledAt ?? match.scheduledAt
        if Calendar.current.isDateInToday(date) {
            return "TODAY · \(date.formatted(date: .omitted, time: .shortened))"
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d · h:mm a"
        return formatter.string(from: date).uppercased()
    }

    private func summaryLine(_ detail: MatchDetail?) -> String {
        let holes = detail?.holes ?? match.holes
        let mode = detail?.scoringMode ?? match.scoringMode
        // A resolved tournament format shows its proper label
        // ("Two-man scramble"), not the legacy wire value.
        let format: String
        if let resolved = viewModel.tournamentFormat {
            format = resolved.label
        } else if let ui = detail?.uiFormat {
            // uiFormat separates a plain individual round from an
            // Individual-and-Team one — format reads INDIVIDUAL for both
            // (the team half rides a TEAM_VS_TEAM side game).
            format = Self.uiFormatLabel(ui)
        } else {
            format = detail?.format ?? match.format
        }
        return "\(holes) HOLES · \(mode.uppercased()) · \(format.replacingOccurrences(of: "_", with: " ").uppercased())"
    }

    /// INDIVIDUAL → Individual, SCRAMBLE → Teams, BOTH → Individual and
    /// Team; anything unexpected keeps its raw value.
    private static func uiFormatLabel(_ value: String) -> String {
        switch value.uppercased() {
        case "SCRAMBLE": return "Teams"
        case "BOTH": return "Individual and Team"
        case "INDIVIDUAL": return "Individual"
        default: return value
        }
    }

    // MARK: - Tabs (slice 54)

    /// Priced = the server sent non-empty win probabilities and there's
    /// an actual field to bet on (≥ 2 players).
    private func isMarketPriced(_ detail: MatchDetail) -> Bool {
        guard let odds = viewModel.response?.odds else { return false }
        return !odds.probabilities.isEmpty && detail.players.count > 1
    }

    /// Web-style segmented text tabs — Scorecard (with thru/holes badge)
    /// and Live odds (with the call count, hidden at 0). Active tab gets
    /// an ink label and a green underline; inactive is muted.
    private func detailTabBar(_ detail: MatchDetail) -> some View {
        let callCount = viewModel.response?.odds?.totalCalls ?? 0
        // Three tabs on a finished, priced round (Scorecard | Recap |
        // Live odds) only just fit the card width — tighter spacing and
        // shrinkable single-line labels keep "Scorecard" from wrapping.
        return HStack(spacing: 24) {
            tabButton(
                title: "Scorecard",
                badge: "\(thruCount(detail))/\(detail.holes)",
                isActive: selectedTab == .scorecard
            ) { selectTab(.scorecard) }

            if viewModel.hasRecap {
                tabButton(
                    title: "Recap",
                    badge: nil,
                    isActive: selectedTab == .recap
                ) { selectTab(.recap) }
            }

            tabButton(
                title: "Live odds",
                badge: callCount > 0 ? "\(callCount)" : nil,
                isActive: selectedTab == .liveOdds
            ) { selectTab(.liveOdds) }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Color.sticksHairline.frame(height: 1)
        }
    }

    private func selectTab(_ tab: MatchDetailTab) {
        guard selectedTab != tab else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.15)) {
            selectedTab = tab
        }
    }

    /// Slice 101: once the detail is loaded and the round is final,
    /// fetch the recap, default the tab to it (first open of an
    /// already-final round only — a round that goes final while this
    /// screen is up announces itself with the card instead), and show
    /// the headline card once per person per round.
    private func handleLoadedDetail() {
        guard let detail = viewModel.detail, detail.status == .completed else { return }
        let isFirstLoad = !didInitialRecapCheck
        didInitialRecapCheck = true
        Task {
            await viewModel.loadRecap(session: session)
            guard viewModel.hasRecap else { return }
            if isFirstLoad, selectedTab == .scorecard {
                selectedTab = .recap
            }
            if let user = session.user,
               !RecapCardStore.hasShown(userId: user.id, matchId: match.id) {
                RecapCardStore.markShown(userId: user.id, matchId: match.id)
                showsRecapCard = true
            }
        }
    }

    private func tabButton(
        title: String,
        badge: String?,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            // Sized to its own label — equal-width columns squeezed the
            // "16/18" badge into "16…".
            HStack(spacing: 6) {
                Text(title)
                    .font(SticksFont.sans(15, weight: .semibold))
                    .foregroundStyle(isActive ? Color.sticksInk : Color.sticksMuted)
                if let badge {
                    Text(badge)
                        .font(SticksFont.mono(10))
                        .foregroundStyle(isActive ? Color.sticksGreen : Color.sticksFaint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (isActive ? Color.sticksGreen : Color.sticksFaint)
                                .opacity(0.1)
                        )
                        .clipShape(.capsule)
                }
            }
            .lineLimit(1)
            .fixedSize()
            .frame(height: 22)
            .padding(.bottom, 10)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(isActive ? Color.sticksGreen : Color.clear)
                    .frame(height: 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }

    /// Holes-scored count for the Scorecard badge — the caller's row when
    /// seated, else the first player (same rule as the scorecard's meta).
    private func thruCount(_ detail: MatchDetail) -> Int {
        let player = detail.players.first { $0.id == detail.myMatchPlayerId }
            ?? detail.players.first
        guard let player else { return 0 }
        return MatchDetailMath.holesPlayed(for: player, in: detail)
    }

    /// Everything except the Market — the whole pre-slice-54 flow.
    @ViewBuilder
    private func scorecardTabContent(_ detail: MatchDetail) -> some View {
        // Slice 61: "Claim your seat" — the caller is a group member
        // with no seat, and at least one seat was added by name
        // (userId == nil). Sits right under the header, above the
        // scorecard/standings, like the web.
        if detail.canClaimSeat {
            ClaimSeatCard(detail: detail, viewModel: viewModel, session: session)
        }
        // Web order: the GPS launcher is the first
        // thing under the header.
        if detail.status != .completed {
            gpsButton(detail)
                .tutorialAnchor(TutorialAnchor.matchGPS, scrollable: true)
            WatchStartControl(detail: detail, viewModel: viewModel, session: session)
        }
        // Slice 65: the Hero renders on any non-upcoming round, seated
        // or not — a spectator's nil seat shows em-dashes for the personal
        // stats while keeping the hole line, matching the web.
        if detail.status != .upcoming {
            MatchHeroCard(
                detail: detail,
                holeGeo: viewModel.response?.holeGeo ?? [:],
                currentHoleIndex: currentHoleIndex(detail)
            )
        }
        // The scorecard sits directly under the hero — entering scores
        // mid-round shouldn't mean scrolling past the highlights first.
        scorecardCard(detail)
            .tutorialAnchor(TutorialAnchor.matchScorecard, scrollable: true)
        // Slice 93: reactions + highlights — the round's five-emoji row
        // plus the server's highlight feed when it has entries. Anyone
        // who can SEE the round can react; no canScore gate.
        reactionsCard(detail)
        // Slice 72: per-round alert override — the "I want to follow
        // THIS match" switch. Spectators only (seated players never get
        // pushes for their own round) and never on finished rounds.
        if detail.myMatchPlayerId == nil, detail.status != .completed {
            RoundAlertsCard(matchId: match.id)
        }
        // Slice 65: Standings also renders on completed rounds (final
        // odds, winner at 100%). The inner onRecordEvents/onOpenSettings
        // gates keep editors off completed/spectator rounds.
        if detail.status != .upcoming {
            StandingsCard(
                detail: detail,
                probabilities: viewModel.response?.odds?.probabilities ?? [:],
                sideGames: viewModel.response?.sideGames ?? [],
                teamConfig: TeamVsTeamConfig.decode(
                    from: viewModel.response?.sideGameConfigs["TEAM_VS_TEAM"]
                ),
                onRecordEvents: detail.canEnterScores && detail.status != .completed
                    ? { game in eventEditorGame = game }
                    : nil,
                onOpenSettings: detail.canManageRound && detail.status != .completed
                    ? { kind in configEditorKind = SideGameConfigKind(rawValue: kind) }
                    : nil,
                onEditSideGames: canEditSideGames ? { showsEditSideGames = true } : nil
            )
            .tutorialAnchor(TutorialAnchor.matchStandings, scrollable: true)
        }
        // Slice 52/53: one prominent "score it" card per
        // enabled game with a native editor (Snake, BBB,
        // Match press, Wolf, Targets) — the obvious way
        // in, matching the web's inline editor. Sits under
        // the Standings. Hidden for spectators and
        // completed rounds; Targets is config-only, so
        // its card is creator-only.
        if detail.canEnterScores, detail.status != .completed {
            ForEach(editableSideGames) { game in
                SideGameScoreCard(
                    game: game,
                    eventCount: eventCount(for: game),
                    stateOverride: stateOverride(for: game),
                    onOpen: { eventEditorGame = $0 },
                    onSettings: settingsAction(for: game)
                )
            }
        }
        if showsFinishCTA {
            finishRoundButton
        }
        if canEditSideGames {
            editSideGamesButton
        }
        if detail.myMatchPlayerId != nil {
            if detail.status == .completed {
                ScorecardExportCard(detail: detail)
            }
            ShareRoundCard(viewModel: viewModel, session: session)
                .tutorialAnchor(TutorialAnchor.matchShare, scrollable: true)
        }
        if !detail.canEnterScores {
            Text("You're viewing as a spectator — only golfers in this round can enter scores.")
                .font(SticksFont.sans(12))
                .foregroundStyle(Color.sticksMuted)
                .padding(.horizontal, 4)
        }
        if hasMenuActions {
            roundActionsCard
        }
    }

    // MARK: - Reactions (slice 93) · display prefs (slice 96)

    /// The round's reaction row and — when the server has highlights —
    /// the HIGHLIGHTS feed, each row rendered exactly as sent with its
    /// own per-hole reaction row. Empty highlights render no section at
    /// all.
    ///
    /// Slice 96 adds two independent quiet-downs:
    /// - the account's "Show reactions" setting hides EVERY reaction
    ///   row (feed, round, per-highlight) but keeps the Highlights
    ///   list;
    /// - the per-round "hide highlights" fold (device-local, keyed by
    ///   match id) collapses the list behind its header, which keeps
    ///   the count and a Show/Hide tap target.
    @ViewBuilder
    private func reactionsCard(_ detail: MatchDetail) -> some View {
        let showsReactions = DisplayPrefsStore.shared.showReactions
        let hasHighlights = !detail.highlights.isEmpty

        // With reactions hidden, no highlights, and comments not yet
        // shipped by the server there's nothing left to render — no
        // empty card. Comments render independently of the reactions
        // preference: hiding reactions never hides discussion.
        if hasHighlights || showsReactions || detail.commentsEnabled {
            VStack(alignment: .leading, spacing: 12) {
                if hasHighlights {
                    highlightsHeader(count: detail.highlights.count)

                    if !HighlightFoldStore.shared.isFolded(match.id) {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(detail.highlights.enumerated()), id: \.offset) { index, highlight in
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color.sticksHairline.opacity(0.6))
                                        .frame(height: 1)
                                }
                                HighlightRow(
                                    highlight: highlight,
                                    tallies: detail.tallies(for: highlight.reactionKey),
                                    emojiSet: detail.emojiSet,
                                    showsReactions: showsReactions,
                                    onWhoReacted: { emoji in
                                        whoReactedTarget = WhoReactedTarget(
                                            targetKey: highlight.reactionKey,
                                            emoji: emoji
                                        )
                                    },
                                    comments: detail.comments(for: highlight.reactionKey),
                                    showsComments: detail.commentsEnabled,
                                    onPostComment: { text in
                                        Task { await viewModel.postComment(
                                            text: text,
                                            targetKey: highlight.reactionKey,
                                            session: session
                                        ) }
                                    },
                                    onDeleteComment: { comment in
                                        Task { await viewModel.deleteComment(
                                            comment,
                                            targetKey: highlight.reactionKey,
                                            session: session
                                        ) }
                                    }
                                ) { emoji in
                                    Task { await viewModel.toggleReaction(
                                        emoji: emoji,
                                        targetKey: highlight.reactionKey,
                                        session: session
                                    ) }
                                }
                            }
                        }
                    }

                    if showsReactions {
                        Rectangle()
                            .fill(Color.sticksHairline)
                            .frame(height: 1)
                    }
                }

                if showsReactions {
                    ReactionRow(
                        emojis: detail.emojiSet,
                        tallies: detail.tallies(for: ReactionTarget.roundKey),
                        onWhoReacted: { emoji in
                            whoReactedTarget = WhoReactedTarget(
                                targetKey: ReactionTarget.roundKey,
                                emoji: emoji
                            )
                        }
                    ) { emoji in
                        Task { await viewModel.toggleReaction(
                            emoji: emoji,
                            targetKey: ReactionTarget.roundKey,
                            session: session
                        ) }
                    }
                }

                // Round comments sit directly under the round
                // reactions (docs/comments-spec.md) — independent of
                // the reactions display preference above.
                if detail.commentsEnabled {
                    if showsReactions {
                        Rectangle()
                            .fill(Color.sticksHairline)
                            .frame(height: 1)
                    }
                    CommentSection(
                        comments: detail.comments(for: ReactionTarget.roundKey),
                        onPost: { text in
                            Task { await viewModel.postComment(
                                text: text,
                                targetKey: ReactionTarget.roundKey,
                                session: session
                            ) }
                        },
                        onDelete: { comment in
                            Task { await viewModel.deleteComment(
                                comment,
                                targetKey: ReactionTarget.roundKey,
                                session: session
                            ) }
                        }
                    )
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
            .id(HighlightScrollAnchor.id)
            .sheet(item: $whoReactedTarget) { target in
                ReactionListSheet(
                    matchId: match.id,
                    targetKey: target.targetKey,
                    emoji: target.emoji,
                    session: session
                )
            }
        }
    }

    /// "HIGHLIGHTS · 3 … Show/Hide" — the whole header is the fold tap
    /// target. The count stays visible while folded, so the section
    /// still says there's something there.
    private func highlightsHeader(count: Int) -> some View {
        let isFolded = HighlightFoldStore.shared.isFolded(match.id)
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.2)) {
                HighlightFoldStore.shared.setFolded(!isFolded, matchId: match.id)
            }
        } label: {
            HStack(spacing: 6) {
                Text("HIGHLIGHTS · \(count)")
                    .font(SticksFont.label(11, weight: .semibold))
                    .kerning(1.4)
                    .foregroundStyle(Color.sticksFaint)

                Spacer(minLength: 8)

                Text(isFolded ? "SHOW" : "HIDE")
                    .font(SticksFont.mono(10, weight: .semibold))
                    .kerning(0.8)
                    .foregroundStyle(Color.sticksGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.sticksGreen.opacity(0.1))
                    .clipShape(.capsule)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Highlights, \(count) entries. Double tap to \(isFolded ? "show" : "hide") them.")
    }

    // MARK: - Scorecard

    private func scorecardCard(_ detail: MatchDetail) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScorecardGrid(
                detail: detail,
                players: viewModel.scorecardPlayers,
                currentHoleIndex: currentHoleIndex(detail),
                // Slice 89: shared-card entry scores one row per side,
                // labeled for the side, not a name.
                sideLabels: viewModel.scorecardSideLabels,
                // Score cells only respond for golfers seated in the
                // round — spectators get a read-only scorecard.
                onSelect: { cell in
                    if detail.canEnterScores { selectedCell = cell }
                }
            )

            // Slice 29: compact par editing, any status — seated creator only.
            if detail.canManageRound {
                Rectangle()
                    .fill(Color.sticksHairline.opacity(0.6))
                    .frame(height: 1)
                    .padding(.top, 12)

                Button {
                    showsEditPars = true
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: "pencil")
                                .font(.system(size: 11, weight: .semibold))
                            Text("EDIT PARS")
                                .font(SticksFont.mono(10.5))
                                .kerning(1)
                        }
                        .foregroundStyle(Color.sticksGreen)

                        Text("Scorecard par look wrong? Fix any hole's par here.")
                            .font(SticksFont.sans(12))
                            .foregroundStyle(Color.sticksMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 11)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit pars")
                .accessibilityHint("Fix incorrect pars on the scorecard")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
    }

    /// Round index of the current hole — the round session's hole when
    /// this match is on-course (it advances live), otherwise the first
    /// hole any player still hasn't scored, else the last hole (so a
    /// completed round anchors on hole 18, like the web). Nil only for
    /// upcoming. Read-only — purely visual.
    private func currentHoleIndex(_ detail: MatchDetail) -> Int? {
        guard detail.status != .upcoming else { return nil }
        let roundSession = RoundSessionService.shared
        if roundSession.activeMatchId == detail.id {
            return min(roundSession.holeIndex, detail.holes - 1)
        }
        guard !detail.players.isEmpty else { return 0 }
        for index in 0 ..< detail.holes {
            let hole = detail.holeNumber(at: index)
            if detail.players.contains(where: { $0.scoresByHole[hole] == nil }) {
                return index
            }
        }
        return detail.holes - 1
    }

    // MARK: - Visible round actions

    /// All scores are in — the one moment marking final is THE next step,
    /// so it gets a full-width gold CTA instead of hiding in the ⋯ menu.
    private var finishRoundButton: some View {
        Button {
            showsFinalConfirm = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "flag.checkered")
                    .font(.system(size: 15, weight: .semibold))
                Text("Finish Round — Mark Final")
                    .font(SticksFont.sans(16, weight: .semibold))
            }
            .foregroundStyle(Color.sticksCream)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(Color.sticksGold)
            .clipShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(PressableButtonStyle())
    }

    /// The ⋯ menu's actions as visible, labeled rows at the bottom of
    /// the page — discoverable by scrolling, no hidden gestures.
    private var roundActionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ROUND ACTIONS")
                .font(SticksFont.label(11, weight: .semibold))
                .kerning(1.4)
                .foregroundStyle(Color.sticksFaint)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if canEditDetails {
                    actionRow(
                        icon: "pencil",
                        title: "Edit details",
                        subtitle: "Course, tee time, players — until scoring starts"
                    ) { showsEdit = true }
                    if canMarkFinal || canReopen || canDelete { actionDivider }
                }
                if canMarkFinal {
                    actionRow(
                        icon: "flag.checkered",
                        title: "Mark final",
                        subtitle: "Lock scores and move the round to Recent"
                    ) { showsFinalConfirm = true }
                    if canReopen || canDelete { actionDivider }
                }
                if canReopen {
                    actionRow(
                        icon: "arrow.uturn.backward",
                        title: "Reopen round",
                        subtitle: "Unlock scoring — it won't count until finished again"
                    ) { showsReopenConfirm = true }
                    if canDelete { actionDivider }
                }
                if canDelete {
                    actionRow(
                        icon: "trash",
                        title: "Delete round",
                        subtitle: "Removes it for everyone — can't be undone",
                        isDestructive: true
                    ) { showsDeleteConfirm = true }
                }
            }
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
        }
        .padding(.top, 6)
    }

    private var actionDivider: some View {
        Rectangle()
            .fill(Color.sticksHairline.opacity(0.6))
            .frame(height: 1)
            .padding(.leading, 58)
    }

    private func actionRow(
        icon: String,
        title: String,
        subtitle: String,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let tint: Color = isDestructive ? .sticksError : .sticksGreen
        return Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(0.1))
                    .clipShape(.circle)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(SticksFont.sans(15, weight: .semibold))
                        .foregroundStyle(isDestructive ? Color.sticksError : Color.sticksInk)
                    Text(subtitle)
                        .font(SticksFont.sans(12))
                        .foregroundStyle(Color.sticksMuted)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.sticksFaint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isDeleting)
    }

    // MARK: - CTA

    private func gpsButton(_ detail: MatchDetail) -> some View {
        Button {
            showsGPS = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "location.fill")
                    .font(.system(size: 15, weight: .semibold))
                Text(detail.status == .inProgress ? "Resume on-course GPS" : "Start on-course GPS")
                    .font(SticksFont.sans(16, weight: .semibold))
                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(Color.sticksCream)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(Color.sticksGreen)
            .clipShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(PressableButtonStyle())
    }

    /// Slice 52/53: enabled side games with a native editor (Snake, BBB,
    /// Match press, Wolf, Targets) — the server emits a section for every
    /// enabled game even with zero events, so an on-but-empty game still
    /// gets a card. Targets is settings-only (creator-only endpoint), so
    /// non-creators don't get its card.
    private var editableSideGames: [SideGame] {
        (viewModel.response?.sideGames ?? []).filter { game in
            guard MatchDetailMath.hasNativeEditor(game.kind) else { return false }
            if MatchDetailMath.eventGameKey(game.kind) == "TARGETS" {
                return viewModel.detail?.canManageRound == true
            }
            return true
        }
    }

    /// Slice 53: config-driven state lines — Targets shows its saved
    /// settings (or a set-up nudge); an unconfigured Wolf nudges toward
    /// the rotation. Nil keeps the default event-count line.
    private func stateOverride(for game: SideGame) -> String? {
        switch MatchDetailMath.eventGameKey(game.kind) {
        case "TARGETS":
            guard let config = TargetsConfig.decode(from: viewModel.response?.sideGameConfigs["TARGETS"]) else {
                return "Not set up yet — tap to configure"
            }
            let stat = config.stat == TargetsConfig.birdieOrBetter ? "Birdie or better" : "Par or better"
            let ante = config.ante > 0 ? " · $\(config.ante) ante" : ""
            return "\(stat) × \(config.target)\(ante)"
        case "WOLF":
            if WolfConfig.decode(from: viewModel.response?.sideGameConfigs["WOLF"]) == nil {
                return "Set the rotation, then record picks"
            }
            return nil
        default:
            return nil
        }
    }

    /// Slice 57: creator-only settings for the games with a config
    /// editor on their score card (Snake stake, BBB points). Stableford
    /// has no score card — its entry lives on the Standings tab.
    private func settingsAction(for game: SideGame) -> (() -> Void)? {
        guard viewModel.detail?.canManageRound == true else { return nil }
        switch MatchDetailMath.eventGameKey(game.kind) {
        case "SNAKE": return { configEditorKind = .snake }
        case "BBB": return { configEditorKind = .bbb }
        default: return nil
        }
    }

    /// Recorded events for one game, aliases normalized.
    private func eventCount(for game: SideGame) -> Int {
        let key = MatchDetailMath.eventGameKey(game.kind)
        return (viewModel.response?.sideGameEvents ?? [])
            .filter { MatchDetailMath.eventGameKey($0.gameKind) == key }
            .count
    }

    /// Slice 29: creator-only side-game add/remove, hidden once the
    /// round is completed.
    private var canEditSideGames: Bool {
        guard let detail = viewModel.detail else { return false }
        return detail.canManageRound && detail.status != .completed
    }

    private var editSideGamesButton: some View {
        Button {
            showsEditSideGames = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "dice")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.sticksGreen)
                    .frame(width: 32, height: 32)
                    .background(Color.sticksGreen.opacity(0.1))
                    .clipShape(.circle)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Edit side games")
                        .font(SticksFont.sans(15, weight: .semibold))
                        .foregroundStyle(Color.sticksInk)
                    Text("Skins, Wolf, Snake and more — on or off any time")
                        .font(SticksFont.sans(12))
                        .foregroundStyle(Color.sticksMuted)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 8)

                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.sticksGreen)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
            .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("Edit side games")
    }

    // MARK: - States

    private var loadingCard: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(Color.sticksGreen)
            Text("Loading scorecard…")
                .font(SticksFont.sans(14))
                .foregroundStyle(Color.sticksMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    /// Access denials (403/404) render as an honest "private round"
    /// state — a lock, an explanation, and a way back. Retrying a 403
    /// can never succeed, so Try Again only appears for transport/5xx
    /// failures.
    private func failedCard(_ message: String, statusCode: Int) -> some View {
        let isAccessDenied = statusCode == 403 || statusCode == 404
        return VStack(spacing: 14) {
            Image(systemName: isAccessDenied ? "lock.fill" : "wifi.slash")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Color.sticksMuted)
            Text(isAccessDenied ? "This round is private" : message)
                .font(SticksFont.sans(16, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.sticksInk)
            if isAccessDenied {
                Text("It shows in your feed because someone in your groups is playing, but the full scorecard is only open to the round's players and its group.")
                    .font(SticksFont.sans(13))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.sticksMuted)
                    .padding(.horizontal, 12)
            }
            Button {
                if isAccessDenied {
                    dismiss()
                } else {
                    Task { await viewModel.load(session: session) }
                }
            } label: {
                Text(isAccessDenied ? "Back to feed" : "Try Again")
                    .font(SticksFont.sans(15, weight: .semibold))
                    .foregroundStyle(Color.sticksCream)
                    .padding(.horizontal, 28)
                    .frame(height: 44)
                    .background(Color.sticksGreen)
                    .clipShape(.rect(cornerRadius: 12))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

/// Slice 54: the match-detail content tabs, mirroring the web's
/// Scorecard | Live odds switcher. Slice 101 adds Recap, shown on
/// finished rounds that have one.
enum MatchDetailTab {
    case scorecard
    case liveOdds
    case recap
}

/// Shared press-scale feedback for prominent buttons.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
