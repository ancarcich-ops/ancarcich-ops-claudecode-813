//
//  StatsView.swift
//  Sticks
//
//  Slice 15: the Stats tab — identity header with SHARE, the hero index
//  card, rounds-over-time bars, scoring analysis vs handicap baselines,
//  at-a-glance grid, wins by game, course bests, and logged rounds.
//  Slice 19: index goal (set/clear via the hero pencil) and logged-round
//  delete (creator-only, confirm alert, verbatim 403 messages).
//  Slice 22: bar score labels + per-round HI reference ticks on the
//  chart, the baseline selector moved atop Scoring analysis (with an HI
//  option), and remove-my-score on rounds the caller didn't create.
//  Slice 25: web-parity chart + scoring analysis — the compact VS HI
//  picker (shared by both headers), a continuous dotted baseline across
//  the chart, strokes-gained par cards, and track+triangle distribution
//  rows.
//

import SwiftUI

struct StatsView: View {
    let user: User
    let session: SessionStore
    @Binding var tabSelection: SticksTab

    @State private var viewModel = StatsViewModel()
    @State private var baselineSelection: BaselineSelection = .hcp(10)
    @State private var showsCreate = false
    /// The import pill goes straight to the screenshot-import flow
    /// (what "Already played?" opens in the new-round wizard), so a
    /// player who came here to import never lands on Start a round.
    @State private var showsImport = false
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Color.sticksBg.ignoresSafeArea()

                switch viewModel.phase {
                case .loading:
                    loadingView
                case .failed(let message):
                    failedView(message)
                case .empty:
                    emptyView
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            addScoreFooter
                        }
                case .loaded:
                    if let stats = viewModel.stats {
                        content(stats)
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                TabHeaderBar(
                    title: "Stats",
                    user: user,
                    session: session,
                    showsCreate: $showsCreate,
                    tabSelection: $tabSelection
                )
            }
            .navigationDestination(for: MatchSummary.self) { match in
                MatchDetailView(match: match, session: session)
            }
            // Slice 63 tweaks: match detail's "created by" pushes a
            // member profile here too. The caller's own profile just
            // pops to root — this tab IS their editable stats.
            .navigationDestination(for: MemberProfileDestination.self) { destination in
                MemberProfileView(
                    username: destination.username,
                    fallbackName: destination.displayName,
                    expectedUserId: destination.userId,
                    session: session,
                    onOpenOwnStats: {
                        path = NavigationPath()
                    }
                )
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .fullScreenCover(isPresented: $showsCreate) {
            CreateMatchView(user: user, session: session) { matchId in
                handleCreated(matchId)
            }
        }
        .fullScreenCover(isPresented: $showsImport) {
            ScorecardImportView(user: user, session: session) { matchId in
                showsImport = false
                handleCreated(matchId)
            }
        }
        .popsToRoot(on: .stats, path: $path)
        .task {
            await viewModel.load(session: session)
        }
    }

    /// A round created away from Home: refresh feeds, hop to the Home
    /// tab, and let it push the new match's detail (its create flow).
    private func handleCreated(_ matchId: String) {
        showsCreate = false
        NotificationCenter.default.post(name: .sticksMatchesDidChange, object: nil)
        tabSelection = .home
        NotificationCenter.default.post(
            name: .sticksOpenMatch,
            object: nil,
            userInfo: ["matchId": matchId]
        )
    }

    // MARK: - Content

    private func content(_ stats: PlayerStats) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                identityHeader(stats)

                StatsHeroCard(stats: stats)
                    .tutorialAnchor(TutorialAnchor.statsHero, scrollable: true)

                if stats.matchesPlayed > 0 {
                    AtAGlanceGrid(stats: stats, onImport: { showsImport = true })
                        .tutorialAnchor(TutorialAnchor.statsGlance, scrollable: true)
                }

                // Shot-tracking summary — shown whenever detail has
                // been recorded, independent of the wins block.
                if let holeGame = viewModel.holeGame {
                    YourGameCard(summary: holeGame.summary, minimum: holeGame.minimumSample, response: holeGame) { range in
                        Task { await viewModel.selectHoleGameRange(range, session: session) }
                    }
                }

                if stats.matchesPlayed > 0 {
                    WinsByGameGrid(wins: stats.winsByGame)
                }

                if stats.rounds.count >= 2 {
                    RoundsOverTimeCard(
                        rounds: Array(stats.rounds.suffix(20)),
                        index: stats.index,
                        baselines: viewModel.baselines,
                        selection: $baselineSelection
                    )
                    .tutorialAnchor(TutorialAnchor.statsTrend, scrollable: true)
                }

                if stats.distribution.totalHolesPlayed > 0 {
                    ScoringAnalysisCard(
                        stats: stats,
                        baselines: viewModel.baselines,
                        selection: $baselineSelection
                    )
                }

                if !stats.courseRecords.isEmpty {
                    CourseBestsCard(records: stats.courseRecords, personalBest: stats.bestRound)
                }

                if !stats.rounds.isEmpty {
                    LoggedRoundsCard(
                        rounds: stats.rounds,
                        currentUserId: user.id,
                        onDelete: { round in
                            await viewModel.deleteRound(matchId: round.matchId, session: session)
                        },
                        onRemoveScores: { round in
                            await viewModel.removeMyScores(matchId: round.matchId, session: session)
                        }
                    )
                    .tutorialAnchor(TutorialAnchor.statsLogged, scrollable: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .tutorialScrollHost()
        .refreshable {
            await viewModel.load(session: session)
        }
    }

    /// The empty state's call to action pinned to the bottom, where
    /// a thumb can reach it. Once rounds exist the same pill moves
    /// down to the At a glance header (importPill). The At a glance
    /// card only appears when matchesPlayed > 0, so the empty state
    /// and the header pill never show at the same time.
    private var addScoreFooter: some View {
        importPill { showsImport = true }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .background(Color.sticksBg)
    }

    // MARK: - Identity header

    private func identityHeader(_ stats: PlayerStats) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            (
                Text(displayName(stats))
                    .font(SticksFont.display(25, weight: .bold))
                    .foregroundStyle(Color.sticksInk)
                + Text(" · personal stats")
                    .font(SticksFont.display(17, weight: .regular))
                    .foregroundStyle(Color.sticksMuted)
            )
            .lineLimit(2)

            Spacer(minLength: 8)

            sharePill(stats)
                .tutorialAnchor(TutorialAnchor.statsShare, scrollable: true)
        }
    }

    private func displayName(_ stats: PlayerStats) -> String {
        stats.displayName.isEmpty ? user.displayName : stats.displayName
    }

    private func sharePill(_ stats: PlayerStats) -> some View {
        let username = stats.username.isEmpty ? user.username : stats.username
        let url = URL(string: "https://sticks-golf.vercel.app/u/\(username)")!
        return ShareLink(item: url) {
            HStack(spacing: 5) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 11, weight: .semibold))
                Text("SHARE")
                    .font(SticksFont.mono(10))
                    .kerning(1)
            }
            .foregroundStyle(Color.sticksGreen)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.sticksCard)
            .clipShape(.capsule)
            .overlay(
                Capsule().stroke(Color.sticksHairline, lineWidth: 1)
            )
        }
    }

    // MARK: - States

    private var loadingView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .tint(Color.sticksGreen)
            Text("Loading stats…")
                .font(SticksFont.sans(14))
                .foregroundStyle(Color.sticksMuted)
        }
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.bar")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(Color.sticksMuted)
            Text("Nothing logged yet")
                .font(SticksFont.display(24))
                .foregroundStyle(Color.sticksInk)
            Text("Your stats fill in as rounds wrap up.")
                .font(SticksFont.sans(14))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.sticksMuted)
        }
        .padding(.horizontal, 40)
    }

    private func failedView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(Color.sticksMuted)
            Text(message)
                .font(SticksFont.sans(15))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.sticksInk)
                .padding(.horizontal, 40)
            Button {
                Task { await viewModel.load(session: session) }
            } label: {
                Text("Try Again")
                    .font(SticksFont.sans(15, weight: .semibold))
                    .foregroundStyle(Color.sticksCream)
                    .padding(.horizontal, 28)
                    .frame(height: 44)
                    .background(Color.sticksGreen)
                    .clipShape(.rect(cornerRadius: 12))
            }
        }
    }
}

// MARK: - Section card shell

/// Shared card chrome for the Stats tab AND the read-only member
/// profile (slice 63) — keep internal.
struct StatsSectionCard<Content: View, Accessory: View>: View {
    let title: String
    let accessory: Accessory
    let content: Content

    init(
        title: String,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(SticksFont.display(13, weight: .bold))
                    .foregroundStyle(Color.sticksInk)

                Spacer(minLength: 0)

                accessory
            }

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
    }
}

extension StatsSectionCard where Accessory == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

// MARK: - Baseline selection

/// A fixed comparison handicap, or the player's own index (shown as
/// "My index" in the picker) — shared by the chart and the scoring
/// analysis so both stay in sync.
/// Internal: the member profile (slice 63) reuses it too.
enum BaselineSelection: Equatable {
    case hcp(Int)
    case myIndex
}

/// The compact "VS A [10 ▾]" control — a bordered capsule showing the
/// selected comparison handicap; tapping opens a menu of the fixed
/// baselines plus the player's own index. Selection applies instantly
/// — the baselines are already local.
struct BaselinePickerControl: View {
    @Binding var selection: BaselineSelection
    let baselines: [StatsBaseline]
    let hasIndex: Bool
    /// The player's own index — shown as the capsule's value when the
    /// selection points at it.
    let index: Double?

    private var selectedLabel: String {
        switch selection {
        case .hcp(let value): return "\(value)"
        case .myIndex: return index.map { String(format: "%.1f", $0) } ?? "—"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Text("VS A")
                .font(SticksFont.mono(9))
                .kerning(0.8)
                .foregroundStyle(Color.sticksFaint)

            Menu {
                ForEach(baselines.sorted { $0.hcp < $1.hcp }) { entry in
                    Button {
                        selection = .hcp(entry.hcp)
                    } label: {
                        if selection == .hcp(entry.hcp) {
                            Label("\(entry.hcp)", systemImage: "checkmark")
                        } else {
                            Text("\(entry.hcp)")
                        }
                    }
                }

                if hasIndex {
                    Button {
                        selection = .myIndex
                    } label: {
                        if selection == .myIndex {
                            Label("My index", systemImage: "checkmark")
                        } else {
                            Text("My index")
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(selectedLabel)
                        .font(SticksFont.mono(11))
                        .monospacedDigit()
                        .foregroundStyle(Color.sticksGreen)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Color.sticksFaint)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.sticksPanel2)
                .clipShape(.rect(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.sticksHairline, lineWidth: 1)
                )
                .contentShape(.rect)
            }
            .accessibilityLabel("Comparison handicap")
        }
    }
}

// MARK: - Rounds over time

/// Vertical accent-green bars, one per round — height ∝ |vsPar| — each
/// carrying its vs-par score. A dark-green dotted baseline weaves across
/// the chart at every round's expected vs-par for the selected
/// comparison handicap (18-hole expectation scaled to that round's
/// holes). Control row, sparse month labels, and a legend underneath.
/// Internal: reused by the read-only member profile (slice 63).
struct RoundsOverTimeCard: View {
    /// Chronological, capped to the last ~20 by the caller.
    let rounds: [LoggedRound]
    let index: Double?
    let baselines: [StatsBaseline]
    @Binding var selection: BaselineSelection

    private let chartHeight: CGFloat = 84
    /// Headroom above the tallest bar for its score label.
    private let labelBand: CGFloat = 13
    private let barSpacing: CGFloat = 3

    /// The handicap the dotted baseline tracks — the player's own index
    /// for HI.
    private var targetHcp: Double? {
        switch selection {
        case .hcp(let value): return Double(value)
        case .myIndex: return index
        }
    }

    /// Bars AND the baseline share one scale so everything fits.
    private var maxAbs: Double {
        let bars = rounds.map { Double(abs($0.vsPar)) }.max() ?? 1
        let line = rounds.compactMap { expectedVsPar($0) }.max() ?? 0
        return max(bars, line, 1)
    }

    private var recentAvg: Double? {
        guard !rounds.isEmpty else { return nil }
        return Double(rounds.reduce(0) { $0 + $1.vsPar }) / Double(rounds.count)
    }

    /// The legend's baseline name — the fixed handicap, or the player's
    /// own index for HI.
    private var baselineName: String? {
        switch selection {
        case .hcp(let value): return "\(value)"
        case .myIndex: return index.map { String(format: "%.1f", $0) }
        }
    }

    var body: some View {
        StatsSectionCard(title: "Rounds over time") {
            Text("vs par · lower is better")
                .font(SticksFont.sans(11))
                .foregroundStyle(Color.sticksFaint)
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                controlRow

                VStack(spacing: 6) {
                    chart
                    monthLabels
                }

                if hasBaseline, let baselineName {
                    Text("Dotted line = \(handicapWithArticle(baselineName)) handicap")
                        .font(SticksFont.mono(9))
                        .kerning(0.4)
                        .foregroundStyle(Color.sticksFaint)
                }
            }
        }
    }

    private var hasBaseline: Bool {
        !baselines.isEmpty && targetHcp != nil
    }

    private var controlRow: some View {
        HStack(spacing: 8) {
            Text("\(rounds.count) ROUNDS")
                .font(SticksFont.mono(9))
                .kerning(0.8)
                .foregroundStyle(Color.sticksFaint)

            Spacer(minLength: 4)

            if !baselines.isEmpty {
                BaselinePickerControl(
                    selection: $selection,
                    baselines: baselines,
                    hasIndex: index != nil,
                    index: index
                )
            }

            Spacer(minLength: 4)

            if let recentAvg {
                (
                    Text("recent avg ")
                        .foregroundStyle(Color.sticksFaint)
                    + Text(String(format: "%+.1f", recentAvg))
                        .foregroundStyle(Color.sticksInk)
                )
                .font(SticksFont.mono(9))
                .kerning(0.4)
            }
        }
    }

    private var chart: some View {
        ZStack(alignment: .bottom) {
            HStack(alignment: .bottom, spacing: barSpacing) {
                ForEach(rounds) { round in
                    column(round)
                }
            }

            if hasBaseline {
                baselineLine
            }
        }
        .frame(height: chartHeight + labelBand, alignment: .bottom)
    }

    /// One accent-green bar with its score label riding the top.
    private func column(_ round: LoggedRound) -> some View {
        let height = barHeight(round.vsPar)
        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.sticksGreen)
                .frame(height: height)
                .frame(maxWidth: .infinity)

            Text(StatsFormat.vsPar(round.vsPar))
                .font(SticksFont.mono(7.5))
                .monospacedDigit()
                .foregroundStyle(labelColor(round.vsPar))
                .fixedSize()
                .offset(y: -(height + 3))
        }
        .frame(maxWidth: .infinity)
        .frame(height: chartHeight + labelBand, alignment: .bottom)
        .allowsHitTesting(false)
    }

    /// The continuous dotted baseline — one point per round at
    /// targetHcp × (holesPlayed / 18), connected across the chart so a
    /// 9-hole round's expectation dips to about half an 18-hole one's.
    private var baselineLine: some View {
        GeometryReader { geo in
            let count = max(rounds.count, 1)
            let columnWidth = (geo.size.width - barSpacing * CGFloat(count - 1)) / CGFloat(count)
            Path { path in
                var started = false
                for (position, round) in rounds.enumerated() {
                    guard let expected = expectedVsPar(round) else { continue }
                    let x = CGFloat(position) * (columnWidth + barSpacing) + columnWidth / 2
                    let y = geo.size.height - lineOffset(expected)
                    if started {
                        path.addLine(to: CGPoint(x: x, y: y))
                    } else {
                        path.move(to: CGPoint(x: x, y: y))
                        started = true
                    }
                }
            }
            .stroke(
                Color.sticksGreenDark,
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2.5, 3.5])
            )
        }
        .allowsHitTesting(false)
    }

    /// targetHcp × (holesPlayed / 18) — the expectation scales with the
    /// round length. Holes-scaled only (no per-round slope/rating is
    /// stored) — course difficulty shows up naturally in the bar height.
    private func expectedVsPar(_ round: LoggedRound) -> Double? {
        guard let targetHcp, targetHcp >= 0, round.holesPlayed > 0 else { return nil }
        return targetHcp * Double(round.holesPlayed) / 18
    }

    private func lineOffset(_ expected: Double) -> CGFloat {
        min(CGFloat(expected / maxAbs) * chartHeight, chartHeight - 1)
    }

    /// Labels keep their quality color even though bars are uniform:
    /// over par green, under par gold, even par mute (readable on cream).
    private func labelColor(_ vsPar: Int) -> Color {
        if vsPar > 0 { return .sticksGreen }
        if vsPar < 0 { return .sticksGold }
        return .sticksMuted
    }

    private func barHeight(_ vsPar: Int) -> CGFloat {
        guard vsPar != 0 else { return 3 }
        return max(3, CGFloat(Double(abs(vsPar)) / maxAbs) * chartHeight)
    }

    /// Sparse month labels — only where the month changes.
    private var monthLabels: some View {
        HStack(alignment: .top, spacing: barSpacing) {
            ForEach(Array(rounds.enumerated()), id: \.element.id) { position, round in
                Group {
                    if let label = monthLabel(at: position) {
                        Text(label)
                            .font(SticksFont.mono(8))
                            .kerning(0.4)
                            .foregroundStyle(Color.sticksFaint)
                            .fixedSize()
                    } else {
                        Color.clear.frame(height: 1)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 12, alignment: .top)
        .clipped()
    }

    private func monthLabel(at position: Int) -> String? {
        guard let date = rounds[position].scheduledAt else { return nil }
        let month = Calendar.current.component(.month, from: date)
        if position > 0,
           let previous = rounds[position - 1].scheduledAt,
           Calendar.current.component(.month, from: previous) == month {
            return nil
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM"
        return formatter.string(from: date).uppercased()
    }
}

// MARK: - Scoring analysis

/// "a 10" vs "an 8.4" — the article follows how the number is spoken.
private func handicapWithArticle(_ name: String) -> String {
    if name.hasPrefix("8") || name.hasPrefix("11") || name.hasPrefix("18") {
        return "an \(name)"
    }
    return "a \(name)"
}

/// Par-average cards + track-and-triangle distribution rows, compared
/// against a selectable handicap baseline. The compact VS A picker
/// sits in the header; "My index" compares against the player's own
/// index. Selection is shared with the chart above.
/// Internal: reused by the read-only member profile (slice 63).
struct ScoringAnalysisCard: View {
    let stats: PlayerStats
    let baselines: [StatsBaseline]
    @Binding var selection: BaselineSelection

    /// The handicap the selection points at — the player's own index
    /// for HI.
    private var targetHcp: Double? {
        switch selection {
        case .hcp(let value): return Double(value)
        case .myIndex: return stats.index
        }
    }

    private var baseline: StatsBaseline? {
        guard let targetHcp else { return nil }
        return baselines.min {
            abs(Double($0.hcp) - targetHcp) < abs(Double($1.hcp) - targetHcp)
        }
    }

    /// The footer's baseline name — the fixed handicap, or the player's
    /// own index for HI.
    private var baselineName: String {
        switch selection {
        case .hcp(let value): return "\(value)"
        case .myIndex:
            return stats.index.map { String(format: "%.1f", $0) } ?? "your index"
        }
    }

    var body: some View {
        StatsSectionCard(title: "Scoring analysis") {
            if !baselines.isEmpty {
                BaselinePickerControl(
                    selection: $selection,
                    baselines: baselines,
                    hasIndex: stats.index != nil,
                    index: stats.index
                )
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    parCard(title: "PAR 3S", bucket: stats.par3, expected: baseline?.avgScores.par3)
                    parCard(title: "PAR 4S", bucket: stats.par4, expected: baseline?.avgScores.par4)
                    parCard(title: "PAR 5S", bucket: stats.par5, expected: baseline?.avgScores.par5)
                }

                if baseline != nil {
                    Text("How your 18 holes break down, against \(handicapWithArticle(baselineName)) handicap.")
                        .font(SticksFont.sans(11))
                        .foregroundStyle(Color.sticksFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }

                distributionRows

                Text("Share of 18 holes by score type. Change the baseline with the selector above.")
                    .font(SticksFont.sans(11))
                    .foregroundStyle(Color.sticksFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Par cards

    /// "PAR 3S / 4.0 / Avg. Score / 0.4 worse" — the player's average
    /// against the baseline handicap's expected average (strokes per
    /// hole; the unit is stated once beneath the three cards).
    private func parCard(title: String, bucket: ParBucket, expected: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(SticksFont.mono(9))
                .kerning(0.8)
                .foregroundStyle(Color.sticksFaint)

            Text(bucket.avgScore.map { String(format: "%.1f", $0) } ?? "—")
                .font(SticksFont.display(20, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.sticksInk)

            Text("Avg. Score")
                .font(SticksFont.sans(10))
                .foregroundStyle(Color.sticksMuted)

            if let sg = strokesGained(bucket: bucket, expected: expected) {
                Text(comparisonText(sg))
                    .font(SticksFont.sans(10))
                    .foregroundStyle(sgColor(sg))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.sticksPanel2)
        .clipShape(.rect(cornerRadius: 10))
    }

    private func strokesGained(bucket: ParBucket, expected: Double?) -> Double? {
        guard let avg = bucket.avgScore, let expected, expected > 0 else { return nil }
        return expected - avg
    }

    /// Plain-English verdict: "0.4 better", "0.4 worse", or "about the
    /// same" inside the ±0.05 rounding-flat band.
    private func comparisonText(_ sg: Double) -> String {
        if sg > 0.049 { return String(format: "%.1f better", sg) }
        if sg < -0.049 { return String(format: "%.1f worse", -sg) }
        return "about the same"
    }

    /// Gaining strokes reads green, losing reads danger; a rounding-flat
    /// value stays neutral so "+0.0" never screams either way.
    private func sgColor(_ sg: Double) -> Color {
        if sg > 0.049 { return .sticksGreen }
        if sg < -0.049 { return .sticksError }
        return .sticksMuted
    }

    // MARK: Distribution

    private struct ScoreSegment: Identifiable {
        let label: String
        let player: Double
        let expected: Double
        let color: Color
        /// Light fills take ink text; dark fills take cream.
        var isLight: Bool { color == .sticksHairline }
        var id: String { label }
    }

    private var segments: [ScoreSegment] {
        let player = stats.distribution.per18
        let expected = baseline?.distribution ?? .zero
        return [
            ScoreSegment(label: "BIRDIES OR BETTER", player: player.birdiesOrBetter, expected: expected.birdiesOrBetter, color: .sticksGreen),
            ScoreSegment(label: "PARS", player: player.pars, expected: expected.pars, color: .sticksHairline),
            ScoreSegment(label: "BOGEYS", player: player.bogeys, expected: expected.bogeys, color: .sticksGold),
            ScoreSegment(label: "DOUBLES OR WORSE", player: player.doublesOrWorse, expected: expected.doublesOrWorse, color: .sticksError),
        ]
    }

    /// Read as one sentence for VoiceOver.
    private func spokenSummary(_ name: String, _ values: [Double]) -> String {
        let parts = zip(segments, values).map { String(format: "%.1f \($1)", $0.player) }
        return "\(name): " + parts.joined(separator: ", ")
    }

    private var baselineRowLabel: String {
        switch selection {
        case .hcp(let value): return "A \(value) HCP"
        case .myIndex:
            return stats.index.map { String(format: "A %.1f INDEX", $0) } ?? "BASELINE"
        }
    }

    /// Short header for the legend's baseline column.
    private var baselineShortLabel: String {
        switch selection {
        case .hcp(let value): return "A \(value)"
        case .myIndex:
            return stats.index.map { String(format: "A %.1f", $0) } ?? "BASE"
        }
    }

    private var distributionRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            compositionBar(
                label: "YOU",
                values: segments.map { $0.player },
                colors: segments.map { $0.color },
                dimmed: false,
                spokenName: "Your 18 holes"
            )

            if baseline != nil {
                compositionBar(
                    label: baselineRowLabel,
                    values: segments.map { $0.expected },
                    colors: segments.map { $0.color },
                    dimmed: true,
                    spokenName: "Baseline \(baselineRowLabel.lowercased())"
                )
            }

            legend
        }
    }

    /// One full round as a stacked bar: each score type is a capsule
    /// segment, sized by its share of the 18 holes. Counts sit inside
    /// segments wide enough to hold them.
    private func compositionBar(
        label: String,
        values: [Double],
        colors: [Color],
        dimmed: Bool,
        spokenName: String
    ) -> some View {
        let total = max(values.reduce(0, +), 0.5)
        return HStack(spacing: 10) {
            Text(label)
                .font(SticksFont.mono(9.5))
                .kerning(0.6)
                .foregroundStyle(Color.sticksFaint)
                .frame(width: 66, alignment: .leading)

            GeometryReader { geo in
                let width = geo.size.width
                let items = values.indices.map { index in
                    (index: index, value: values[index], color: colors[index])
                }
                HStack(spacing: 2) {
                    ForEach(items, id: \.index) { item in
                        let w = max(width * CGFloat(item.value / total) - 2, 0)
                        Capsule()
                            .fill(item.color.opacity(dimmed ? 0.4 : 1))
                            .frame(width: w, height: 16)
                            .overlay {
                                if w >= 26 {
                                    Text(String(format: "%.1f", item.value))
                                        .font(SticksFont.mono(8.5))
                                        .monospacedDigit()
                                        // Full-color fills take cream text; the
                                        // dimmed baseline and the pale pars
                                        // segment both take ink.
                                        .foregroundStyle(
                                            item.color == .sticksHairline || dimmed
                                                ? Color.sticksInk
                                                : Color.sticksCream
                                        )
                                }
                            }
                    }
                }
            }
            .frame(height: 16)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary(spokenName, values))
    }

    /// Color key plus the exact counts: your per-18 number in ink, the
    /// baseline's in muted — so thin segments that can't hold a label
    /// still read.
    private var legend: some View {
        VStack(spacing: 6) {
            if baseline != nil {
                HStack(spacing: 0) {
                    Spacer()
                    Text("YOU")
                        .font(SticksFont.mono(8.5))
                        .kerning(0.5)
                        .foregroundStyle(Color.sticksFaint)
                        .frame(width: 36, alignment: .trailing)
                    Text(baselineShortLabel.uppercased())
                        .font(SticksFont.mono(8.5))
                        .kerning(0.5)
                        .foregroundStyle(Color.sticksFaint)
                        .frame(width: 44, alignment: .trailing)
                }
            }

            ForEach(segments) { segment in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(segment.color)
                        .frame(width: 9, height: 9)

                    Text(segment.label)
                        .font(SticksFont.mono(8.5))
                        .kerning(0.4)
                        .foregroundStyle(Color.sticksMuted)

                    Spacer()

                    Text(String(format: "%.1f", segment.player))
                        .font(SticksFont.mono(9.5))
                        .monospacedDigit()
                        .foregroundStyle(Color.sticksInk)
                        .frame(width: 36, alignment: .trailing)

                    if baseline != nil {
                        Text(String(format: "%.1f", segment.expected))
                            .font(SticksFont.mono(9.5))
                            .monospacedDigit()
                            .foregroundStyle(Color.sticksMuted)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
        }
    }
}

// MARK: - At a glance

/// Opens the New round flow (which carries the scorecard screenshot
/// import) — the At a glance header's action and the empty state's
/// pinned call to action. Compact fits the card's title line.
private func importPill(action: @escaping () -> Void, compact: Bool = false) -> some View {
    Button {
        action()
    } label: {
        HStack(spacing: compact ? 5 : 6) {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: compact ? 9 : 10, weight: .semibold))
            Text("IMPORT A ROUND")
                .font(SticksFont.mono(compact ? 9.5 : 10.5))
                .kerning(0.8)
        }
        .foregroundStyle(Color.sticksCream)
        .padding(.horizontal, compact ? 11 : 16)
        .frame(height: compact ? 26 : 33)
        .background(Color.sticksGreen)
        .clipShape(.capsule)
        .contentShape(.capsule)
    }
    .buttonStyle(NewRoundPressStyle())
    .accessibilityLabel("Import a round")
}

private struct AtAGlanceGrid: View {
    let stats: PlayerStats
    let onImport: () -> Void

    var body: some View {
        StatsSectionCard(title: "At a glance", accessory: {
            importPill(action: onImport, compact: true)
        }) {
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                spacing: 10
            ) {
                cell(label: "MATCHES", value: "\(stats.matchesPlayed)")
                cell(label: "TOTAL WINS", value: "\(stats.totalWins)", valueColor: .sticksGreen)
                cell(label: "WIN RATE", value: winRateText, sub: mainWinsText)
                cell(
                    label: "CURRENT STREAK",
                    value: "\(stats.currentMainStreak)",
                    sub: "BEST \(stats.bestMainStreak)"
                )
            }
        }
    }

    private var winRateText: String {
        guard stats.matchesPlayed > 0 else { return "0%" }
        let rate = Double(stats.mainWins) / Double(stats.matchesPlayed) * 100
        return "\(Int(rate.rounded()))%"
    }

    private var mainWinsText: String {
        stats.mainWins == 1 ? "1 MAIN WIN" : "\(stats.mainWins) MAIN WINS"
    }

    private func cell(
        label: String,
        value: String,
        sub: String? = nil,
        valueColor: Color = .sticksInk
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(SticksFont.mono(9))
                .kerning(0.8)
                .foregroundStyle(Color.sticksFaint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(value)
                .font(SticksFont.display(22, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(valueColor)

            if let sub {
                Text(sub)
                    .font(SticksFont.mono(9))
                    .kerning(0.6)
                    .foregroundStyle(Color.sticksFaint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.sticksPanel2)
        .clipShape(.rect(cornerRadius: 10))
    }
}

// MARK: - Your game, hole by hole

/// The shot-tracking summary from the optional hole sheet — the
/// same card the website Stats page shows. Rates with too few
/// attempts are withheld ("only N so far") rather than dressed up,
/// and every tile says what it is out of. The range picker is built
/// from the server's `ranges` list; a range with nothing logged
/// keeps the card and says so, rather than vanishing.
private struct YourGameCard: View {
    let summary: HoleGameSummary
    /// Attempts a rate needs before it shows — sent by the server.
    let minimum: Int
    /// The full response — carries the applied range, how many
    /// rounds went in, and the picker's choices.
    let response: HoleGameResponse
    var onSelectRange: (String) -> Void

    private var selectedRangeLabel: String {
        let ranges = response.ranges ?? []
        return ranges.first(where: { $0.value == response.range })?.label
            ?? response.range ?? "All"
    }

    var body: some View {
        StatsSectionCard(title: "Your game, hole by hole") {
            VStack(alignment: .trailing, spacing: 4) {
                if let ranges = response.ranges, !ranges.isEmpty {
                    Menu {
                        ForEach(ranges, id: \.value) { option in
                            Button(option.label) { onSelectRange(option.value) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(selectedRangeLabel)
                            Image(systemName: "chevron.down")
                                .font(SticksFont.mono(8))
                        }
                        .font(SticksFont.mono(10))
                        .foregroundStyle(Color.sticksInk)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.sticksPanel2)
                        .clipShape(.capsule)
                    }
                    .accessibilityLabel("Range: \(selectedRangeLabel)")
                }
                Text(coveredText)
                    .font(SticksFont.mono(9))
                    .kerning(0.8)
                    .foregroundStyle(Color.sticksFaint)
            }
        } content: {
            if summary.holesLogged == 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Nothing logged in this range yet.")
                        .font(SticksFont.sans(12))
                        .foregroundStyle(Color.sticksInk)
                    Text("Pick a wider range above — your earlier rounds are still there.")
                        .font(SticksFont.sans(11))
                        .foregroundStyle(Color.sticksMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    rateTile("FAIRWAYS", summary.fairways, foot: "Par 3s excluded")
                    rateTile("GREENS IN REG", summary.greensInRegulation, foot: nil)
                    averageTile("PUTTS / ROUND", summary.puttsPerRound, caption: "Per 18 holes")
                    averageTile("PUTTS / GREEN", summary.puttsPerGir, caption: "Greens hit only")
                    rateTile("SCRAMBLING", summary.scrambling, foot: "Missed green, still par")
                    rateTile("SAND SAVES", summary.sandSaves, foot: "Greenside bunker, still par")
                }
                averageTile("PENALTIES / ROUND", summary.penaltiesPerRound, caption: "Per 18 holes")

                missSection

                Text("From the optional hole sheet. Rates wait for \(minimum) attempts so they mean something.")
                    .font(SticksFont.sans(11))
                    .foregroundStyle(Color.sticksMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            }
        }
    }

    /// "6 rounds · 108 holes" when the server sends the count —
    /// a narrower label than the range claims would lie.
    private var coveredText: String {
        if let rounds = response.roundsCovered {
            return "\(rounds) \(rounds == 1 ? "ROUND" : "ROUNDS") · \(summary.holesLogged) \(summary.holesLogged == 1 ? "HOLE" : "HOLES")"
        }
        return "\(summary.holesLogged) \(summary.holesLogged == 1 ? "HOLE" : "HOLES") LOGGED"
    }

    // MARK: Miss tendencies

    private var missSection: some View {
        let fairway = summary.fairwayMisses
        let green = summary.greenMisses

        return VStack(alignment: .leading, spacing: 12) {
            Text("DO YOU HAVE A SIDE?")
                .font(SticksFont.mono(9))
                .kerning(0.8)
                .foregroundStyle(Color.sticksFaint)

            missRow(
                "Off the tee",
                of: fairway.left.of,
                bars: [("Left", fairway.left, "Right", fairway.right)]
            )
            // Two axes, not four shares: a long-left miss counts on
            // both, so these deliberately don't total 100%.
            missRow(
                "Into the green",
                of: green.long.of,
                bars: [
                    ("Short", green.short, "Long", green.long),
                    ("Left", green.left, "Right", green.right),
                ]
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.sticksPanel2)
        .clipShape(.rect(cornerRadius: 10))
    }

    private func missRow(
        _ title: String,
        of total: Int,
        bars: [(String, HoleGameSummary.Rate, String, HoleGameSummary.Rate)]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(SticksFont.sans(12))
                    .foregroundStyle(Color.sticksInk)
                Spacer()
                if total >= minimum {
                    Text("\(total) misses")
                        .font(SticksFont.mono(9))
                        .foregroundStyle(Color.sticksFaint)
                }
            }

            if total >= minimum, total > 0 {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, bar in
                    splitBar(bar.0, bar.1.pct, bar.2, bar.3.pct)
                }
            } else {
                Text(total == 0
                     ? "Coming — log which way you miss and your pattern shows here after \(minimum)."
                     : "Coming — only \(total) so far. Your pattern shows after \(minimum) misses with a direction.")
                    .font(SticksFont.sans(11))
                    .foregroundStyle(Color.sticksMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func splitBar(_ leading: String, _ leadingPct: Double?, _ trailing: String, _ trailingPct: Double?) -> some View {
        VStack(spacing: 3) {
            GeometryReader { proxy in
                ZStack {
                    Color.sticksFaint.opacity(0.18)
                    HStack(spacing: 0) {
                        Color.sticksGreen
                            .frame(width: proxy.size.width * min(leadingPct ?? 0, 100) / 100)
                        Spacer(minLength: 0)
                        Color.sticksGreen.opacity(0.5)
                            .frame(width: proxy.size.width * min(trailingPct ?? 0, 100) / 100)
                    }
                }
            }
            .frame(height: 8)
            .clipShape(.capsule)

            HStack {
                Text("\(leading) \(percentText(leadingPct))")
                Spacer()
                Text("\(trailing) \(percentText(trailingPct))")
            }
            .font(SticksFont.mono(9))
            .foregroundStyle(Color.sticksMuted)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Tiles

    private func rateTile(_ label: String, _ rate: HoleGameSummary.Rate, foot: String?) -> some View {
        let shown = rate.shownPct(minimum: minimum)
        let caption: String = if rate.of == 0 {
            "nothing logged yet"
        } else if shown == nil {
            "only \(rate.of) so far"
        } else {
            "\(rate.made) of \(rate.of)"
        }
        return tile(label: label, value: percentText(shown), lines: [caption] + (foot.map { [$0] } ?? []))
    }

    private func averageTile(_ label: String, _ value: Double?, caption: String) -> some View {
        tile(
            label: label,
            value: value.map { String(format: "%.1f", $0) } ?? "—",
            lines: [value == nil ? "nothing logged yet" : caption]
        )
    }

    private func percentText(_ pct: Double?) -> String {
        guard let pct else { return "—" }
        return "\(pct.formatted(.number.precision(.fractionLength(0 ... 1))))%"
    }

    private func tile(label: String, value: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(SticksFont.mono(9))
                .kerning(0.8)
                .foregroundStyle(Color.sticksFaint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(value)
                .font(SticksFont.display(22, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.sticksInk)

            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .font(index == 0 ? SticksFont.sans(11) : SticksFont.mono(9))
                    .kerning(index == 0 ? 0 : 0.4)
                    .foregroundStyle(index == 0 ? Color.sticksMuted : Color.sticksFaint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.sticksPanel2)
        .clipShape(.rect(cornerRadius: 10))
    }
}

// MARK: - Wins by game

private struct WinsByGameGrid: View {
    let wins: WinsByGame

    private var chips: [(label: String, count: Int)] {
        [
            ("MAIN", wins.main),
            ("STAPLE", wins.stableford),
            ("SKINS", wins.skins),
            ("NASSAU", wins.nassau),
            ("BBB", wins.bbb),
            ("SNAKE", wins.snake),
            ("WOLF", wins.wolf),
        ]
    }

    var body: some View {
        StatsSectionCard(title: "Wins by game") {
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                spacing: 8
            ) {
                ForEach(chips, id: \.label) { chip in
                    chipView(label: chip.label, count: chip.count)
                }
            }
        }
    }

    private func chipView(label: String, count: Int) -> some View {
        let earned = count > 0
        return VStack(spacing: 1) {
            Text("\(count)")
                .font(SticksFont.display(16, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(earned ? Color.sticksGreen : Color.sticksFaint)

            Text(label)
                .font(SticksFont.mono(9))
                .kerning(0.6)
                .foregroundStyle(earned ? Color.sticksGreen : Color.sticksFaint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 9)
        .background(earned ? Color.sticksGreen.opacity(0.1) : Color.sticksPanel2.opacity(0.6))
        .clipShape(.rect(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .stroke(earned ? Color.sticksGreen.opacity(0.3) : .clear, lineWidth: 1)
        )
    }
}

// MARK: - Course bests

/// Internal: reused by the read-only member profile (slice 63).
struct CourseBestsCard: View {
    let records: [StatsCourseRecord]
    /// The hero's BEST round. The medal goes on that same round so the
    /// two never disagree (the hero ranks by score vs par, which a
    /// bare lowest-gross pick doesn't match across different pars).
    var personalBest: BestRound? = nil

    /// One gold medal: the personal-best round when it's listed, else
    /// the lowest gross among FULL 18-hole records. 9-hole rounds never
    /// take it — a 42 over nine isn't a personal best.
    private var medalId: String? {
        if let best = personalBest, best.isFullRound,
           let match = records.first(where: { $0.matchId != nil && $0.matchId == best.matchId }) {
            return match.id
        }
        return records
            .filter { $0.gross != nil && $0.holesPlayed == 18 }
            .min { ($0.gross ?? .max) < ($1.gross ?? .max) }?
            .id
    }

    var body: some View {
        StatsSectionCard(title: "Course bests") {
            VStack(spacing: 0) {
                ForEach(Array(records.enumerated()), id: \.element.id) { position, record in
                    if position > 0 {
                        Rectangle().fill(Color.sticksHairline).frame(height: 1)
                    }
                    row(record)
                }
            }
        }
    }

    private func row(_ record: StatsCourseRecord) -> some View {
        HStack(spacing: 8) {
            if record.id == medalId {
                Image(systemName: "medal.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.sticksGold)
            }

            Text(record.courseName)
                .font(SticksFont.sans(13, weight: .semibold))
                .foregroundStyle(Color.sticksInk)
                .lineLimit(1)

            if let holesPlayed = record.holesPlayed {
                Text("· \(holesPlayed)H")
                    .font(SticksFont.mono(11))
                    .monospacedDigit()
                    .foregroundStyle(Color.sticksFaint)
            }

            Spacer(minLength: 8)

            scoreText(record)
                .font(SticksFont.mono(12))
                .lineLimit(1)
        }
        .padding(.vertical, 10)
    }

    private func scoreText(_ record: StatsCourseRecord) -> Text {
        var pieces: [Text] = []
        if let gross = record.gross {
            pieces.append(Text("\(gross) GROSS").foregroundStyle(Color.sticksMuted))
        }
        if let net = record.net {
            pieces.append(
                Text("\(Self.netText(net)) NET").foregroundStyle(Color.sticksGreen)
            )
        }
        guard var combined = pieces.first else {
            return Text("—").foregroundStyle(Color.sticksFaint)
        }
        for piece in pieces.dropFirst() {
            combined = combined + Text(" · ").foregroundStyle(Color.sticksFaint) + piece
        }
        return combined
    }

    /// "74" for a whole net, "74.5" otherwise — never the locale's
    /// "74,0", which read as a pair of numbers in a mono row of them.
    static func netText(_ net: Double) -> String {
        net.rounded() == net ? "\(Int(net))" : String(format: "%.1f", net)
    }
}

// MARK: - Logged rounds

/// Round history, newest first — tap pushes the match detail (scores are
/// editable there). Rounds the caller created get … → Delete round
/// (removes it for everyone); rounds they're merely in get … → Remove my
/// score (their scores only). Both confirm first; 403s surface the
/// server's message verbatim.
private struct LoggedRoundsCard: View {
    let rounds: [LoggedRound]
    let currentUserId: String
    /// DELETE /matches/:id — returns a user-facing error, or nil.
    let onDelete: (LoggedRound) async -> String?
    /// DELETE /matches/:id/my-scores — returns a user-facing error, or nil.
    let onRemoveScores: (LoggedRound) async -> String?

    private struct PendingAction: Identifiable {
        enum Kind { case deleteRound, removeMyScores }

        let kind: Kind
        let round: LoggedRound

        var id: String { round.matchId }
    }

    @State private var pendingAction: PendingAction?
    @State private var busyId: String?
    @State private var actionError: String?

    var body: some View {
        StatsSectionCard(title: "Logged rounds") {
            VStack(spacing: 0) {
                ForEach(Array(rounds.reversed().enumerated()), id: \.element.id) { position, round in
                    if position > 0 {
                        Rectangle().fill(Color.sticksHairline).frame(height: 1)
                    }
                    HStack(spacing: 2) {
                        NavigationLink(value: matchSummary(for: round)) {
                            row(round)
                        }
                        .buttonStyle(.plain)

                        if busyId == round.matchId {
                            ProgressView()
                                .tint(Color.sticksGreen)
                                .frame(width: 30, height: 30)
                        } else {
                            actionsMenu(round)
                        }
                    }
                }
            }
        }
        .alert(
            pendingAction?.kind == .removeMyScores ? "Remove your score?" : "Delete this round?",
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            presenting: pendingAction
        ) { action in
            Button(
                action.kind == .removeMyScores ? "Remove" : "Delete",
                role: .destructive
            ) {
                perform(action)
            }
            Button("Cancel", role: .cancel) {}
        } message: { action in
            switch action.kind {
            case .deleteRound:
                Text("\(action.round.courseName) will be removed for everyone in the match.")
            case .removeMyScores:
                Text("This removes your scores from this round. Other players keep theirs.")
            }
        }
        .alert(
            "That didn't work",
            isPresented: Binding(
                get: { actionError != nil },
                set: { if !$0 { actionError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
    }

    // MARK: Actions

    /// Full delete is creator-only — trust the server flag, fall back to
    /// the id. Everyone else gets remove-my-score.
    private func isCreator(_ round: LoggedRound) -> Bool {
        round.createdByMe || round.creatorId == currentUserId
    }

    private func actionsMenu(_ round: LoggedRound) -> some View {
        Menu {
            if isCreator(round) {
                Button(role: .destructive) {
                    pendingAction = PendingAction(kind: .deleteRound, round: round)
                } label: {
                    Label("Delete round", systemImage: "trash")
                }
            } else {
                Button(role: .destructive) {
                    pendingAction = PendingAction(kind: .removeMyScores, round: round)
                } label: {
                    Label("Remove my score", systemImage: "minus.circle")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.sticksFaint)
                .frame(width: 30, height: 30)
                .contentShape(.rect)
        }
        .accessibilityLabel("Round options")
    }

    private func perform(_ action: PendingAction) {
        busyId = action.round.matchId
        Task {
            let error: String?
            switch action.kind {
            case .deleteRound:
                error = await onDelete(action.round)
            case .removeMyScores:
                error = await onRemoveScores(action.round)
            }
            busyId = nil
            if let error {
                actionError = error
            }
        }
    }

    private func row(_ round: LoggedRound) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(round.courseName)
                    .font(SticksFont.sans(13, weight: .semibold))
                    .foregroundStyle(Color.sticksInk)
                    .lineLimit(1)

                Text(dateText(round.scheduledAt))
                    .font(SticksFont.mono(10))
                    .kerning(0.6)
                    .foregroundStyle(Color.sticksFaint)
            }

            Spacer(minLength: 8)

            scoreChip(round.vsPar)
        }
        .padding(.vertical, 9)
        .contentShape(.rect)
    }

    /// Same coloring as the hero's BEST cell.
    private func scoreChip(_ vsPar: Int) -> some View {
        let color = StatsFormat.vsParColor(vsPar)
        return Text(StatsFormat.vsPar(vsPar))
            .font(SticksFont.mono(12))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(color == .sticksInk ? Color.sticksPanel2 : color.opacity(0.1))
            .clipShape(.rect(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(color == .sticksInk ? Color.sticksHairline : color.opacity(0.3), lineWidth: 1)
            )
    }

    private func dateText(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d"
        return formatter.string(from: date).uppercased()
    }

    /// Minimal summary to seed the detail screen — everything visible in
    /// its header is replaced as soon as GET /matches/:id loads.
    private func matchSummary(for round: LoggedRound) -> MatchSummary {
        MatchSummary(
            id: round.matchId,
            courseName: round.courseName,
            scheduledAt: round.scheduledAt ?? .now,
            completedAt: nil,
            status: .completed,
            holes: round.holesPlayed > 9 ? 18 : 9,
            startingHole: 1,
            scoringMode: "GROSS",
            format: "STROKE_PLAY",
            tournamentId: nil,
            pars: [],
            strokeIndex: [],
            probabilities: [:],
            myMatchPlayerId: nil,
            groupId: nil,
            players: [],
            tickerItems: [],
            myCall: nil,
            wagerCounts: [:],
            hasCallData: false,
            reactions: []
        )
    }
}
