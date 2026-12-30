//
//  RecapTabView.swift
//  Sticks
//
//  Slice 101: the post-round recap. Two surfaces, one server-computed
//  payload (GET /matches/:id/recap):
//    - RecapHeadlineCard — fires once per person per round when the
//      round goes final. Headline only; tapping through opens the tab.
//    - RecapTabView — the whole thing, on the round screen. Default tab
//      on a finished round.
//
//  The server computes the maths (naming scores against par, walking
//  the real routing, allocating strokes by position); the app lays it
//  out. Numbers tie out by contract — if they don't, that's a server
//  bug to report, not to patch around.
//
//  House language (the web went through two rounds of correction):
//  "Straight up" / "Handicap", never bare "gross"/"net"; "Tied", never
//  "halved"; signed figures always labelled so a +2 against a +16 can't
//  read as the same unit.
//

import SwiftUI

// MARK: - Formatting

/// Shared recap formatting — signed vs-par text and its colour.
enum RecapFormat {
    /// "+3" over par, "-1" under, "E" at level — the app's convention.
    static func vsPar(_ value: Int) -> String {
        value == 0 ? "E" : (value > 0 ? "+\(value)" : "\(value)")
    }

    static func vsPar(_ value: Double) -> String {
        if value == 0 { return "E" }
        let rounded = (value * 10).rounded() / 10
        return rounded > 0 ? "+\(String(format: "%.1f", rounded))" : String(format: "%.1f", rounded)
    }

    /// Red over par, green under, muted at level.
    static func vsParColor(_ value: Int) -> Color {
        value > 0 ? .sticksError : (value < 0 ? .sticksGreen : .sticksMuted)
    }

    /// The server pads a max-sum window with level holes at the
    /// edges (longest window wins ties), so a "worst run" can open
    /// with two pars. Trim those — the run should be the stretch that
    /// earned the label: holes 2 through 5 · 3 over becomes 4 through 5.
    static func trimmedStretch(_ arc: [RecapArcPoint], _ stretch: RecapStretch) -> RecapStretch {
        guard arc.indices.contains(stretch.from), stretch.to > stretch.from else { return stretch }
        var from = stretch.from
        var to = min(stretch.to, arc.count - 1)
        while to > from, arc[from].delta == 0 { from += 1 }
        while to > from, arc[to].delta == 0 { to -= 1 }
        return RecapStretch(from: from, to: to, vsPar: stretch.vsPar, holes: to - from + 1)
    }

    /// A stretch of holes in playing order, named for speech: any
    /// stretch crossing the turn is "17 through 2", never "17–2" —
    /// so every stretch says "through" and none misleads.
    static func stretchText(_ arc: [RecapArcPoint], _ stretch: RecapStretch) -> String? {
        let stretch = trimmedStretch(arc, stretch)
        guard arc.indices.contains(stretch.from) else { return nil }
        let to = min(stretch.to, arc.count - 1)
        guard to >= stretch.from, to < arc.count else { return nil }
        let firstHole = arc[stretch.from].hole
        let lastHole = arc[to].hole
        let direction = stretch.vsPar < 0
            ? "\(-stretch.vsPar) UNDER"
            : (stretch.vsPar > 0 ? "\(stretch.vsPar) OVER" : "LEVEL")
        return firstHole == lastHole
            ? "HOLE \(firstHole) · \(direction)"
            : "HOLES \(firstHole) THROUGH \(lastHole) · \(direction)"
    }

    static func countLabel(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }
}

// MARK: - Tab

struct RecapTabView: View {
    let recap: RoundRecap
    let detail: MatchDetail
    let sideGames: [SideGame]
    let teamConfig: TeamVsTeamConfig?

    @Environment(\.openURL) private var openURL
    /// Which opponent's swings are showing — nearest finish first, so
    /// the closest match lands first (that's the one people argue about).
    @State private var swingIndex = 0
    @State private var arcSelection: Int?

    private var payload: RecapBody { recap.recap }
    /// Whether the payload is the caller's own card (history only
    /// exists then; the seat tells a spectator whose round they read).
    private var isOwnSeat: Bool {
        recap.seat.matchPlayerId.isEmpty || recap.seat.matchPlayerId == detail.myMatchPlayerId
    }
    private var settledWithHandicaps: String {
        guard let net = recap.netRecap, let totals = net.totals else { return "" }
        let figure = String(totals.net ?? 0)
        return figure + " (" + RecapFormat.vsPar(totals.netToPar ?? 0) + ")"
    }

    private var isNetRound: Bool { (recap.scoringMode ?? "").uppercased() != "GROSS" }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            headlineCard
            netRecapLine
            TeamGamesCard(detail: detail, sideGames: sideGames, config: teamConfig)
            swingsSection
            theRoundSection
            scoringSection
            difficultySection
            historySection
        }
    }

    // MARK: Headline

    private var headlineCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isOwnSeat ? "YOUR ROUND" : "\(recap.seat.displayName.uppercased())'S ROUND")
                .font(SticksFont.mono(11))
                .kerning(0.8)
                .foregroundStyle(Color.sticksMuted)

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(recap.headline.score)
                    .font(SticksFont.display(52, weight: .bold))
                    .foregroundStyle(Color.sticksInk)
                if !recap.headline.toPar.isEmpty {
                    Text(recap.headline.toPar)
                        .font(SticksFont.display(22, weight: .semibold))
                        .foregroundStyle(Color.sticksError)
                }
                Spacer(minLength: 0)
            }

            Text(recap.headline.story)
                .font(SticksFont.sans(15))
                .foregroundStyle(Color.sticksInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
    }

    /// Where gross and net disagree about who won, the settled result
    /// prints beside the gross one — never hidden behind a toggle.
    private var netRecapLine: some View {
        Group {
            if isNetRound, let net = recap.netRecap, let netTotals = net.totals {
                VStack(alignment: .leading, spacing: 4) {
                    Text("WITH HANDICAPS")
                        .font(SticksFont.mono(10.5))
                        .kerning(0.8)
                        .foregroundStyle(Color.sticksMuted)
                    HStack(spacing: 8) {
                        Text(settledWithHandicaps)
                            .font(SticksFont.sans(13.5, weight: .semibold))
                            .foregroundStyle(RecapFormat.vsParColor(netTotals.netToPar ?? 0))
                        Text("settled with handicaps — where that disagrees with the straight-up result, both are shown below.")
                            .font(SticksFont.sans(12))
                            .foregroundStyle(Color.sticksMuted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.sticksGreen.opacity(0.07))
                .clipShape(.rect(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.sticksGreen.opacity(0.35), lineWidth: 1)
                )
            }
        }
    }

    // MARK: Where the match was won

    /// Opponents who didn't finish the round sort last, whatever the
    /// pairwise margin over the holes both played — an unfinished
    /// card can't win the match, so it shouldn't lead the section
    /// (El Dorado, Dec 8: Corn's 15-hole card led with "finished 5
    /// ahead" while HonMond won the round). Stable within each group:
    /// the server's nearest-finish order is kept.
    private var orderedSwings: [RecapSwing] {
        payload.swings.sorted {
            opponentIncomplete($0) == false && opponentIncomplete($1)
        }
    }

    /// The opponent's card is short of the round's hole count. The
    /// detail payload is the authority; the compared-holes count is
    /// the fallback when the names don't line up.
    private func opponentIncomplete(_ swing: RecapSwing) -> Bool {
        guard detail.holes > 0 else { return false }
        if let player = detail.players.first(where: {
            $0.displayName.caseInsensitiveCompare(swing.opponentName) == .orderedSame
        }) {
            return player.scoresByHole.count < detail.holes
        }
        return swing.comparedHoles < detail.holes
    }

    @ViewBuilder
    private var swingsSection: some View {
        let swings = orderedSwings
        if !swings.isEmpty {
            section("WHERE THE MATCH WAS WON") {
                if swings.count > 1 {
                    HStack(spacing: 8) {
                        ForEach(Array(swings.enumerated()), id: \.offset) { index, swing in
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) { swingIndex = index }
                                UISelectionFeedbackGenerator().selectionChanged()
                            } label: {
                                Text(swing.opponentName)
                                    .font(SticksFont.mono(11))
                                    .kerning(0.4)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(swingIndex == index ? Color.sticksGreen : Color.sticksBg)
                                    .foregroundStyle(swingIndex == index ? Color.sticksCream : Color.sticksMuted)
                                    .clipShape(.capsule)
                                    .overlay(
                                        Capsule().stroke(
                                            swingIndex == index ? Color.clear : Color.sticksHairline,
                                            lineWidth: 1
                                        )
                                    )
                            }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityLabel("Match versus \(swing.opponentName)")
                            .accessibilityAddTraits(swingIndex == index ? .isSelected : [])
                        }
                    }
                }

                if swings.indices.contains(swingIndex) {
                    swingRows(swings[swingIndex])
                }
            }
        }
    }

    private func swingRows(_ swing: RecapSwing) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(marginText(swing))
                .font(SticksFont.sans(14, weight: .semibold))
                .foregroundStyle(Color.sticksInk)
                .padding(.bottom, 10)

            ForEach(
                // In hole order, not the server's biggest-swing-first —
                // the list shouldn't reshuffle when the opponent changes.
                swing.holes.sorted { $0.hole < $1.hole },
                id: \.position
            ) { hole in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("H\(hole.hole)")
                        .font(SticksFont.mono(11))
                        .kerning(0.4)
                        .foregroundStyle(Color.sticksMuted)
                        .frame(width: 30, alignment: .leading)

                    Text("\(hole.yourLabel ?? "\(hole.yourStrokes)") v \(hole.theirLabel ?? "\(hole.theirStrokes)")")
                        .font(SticksFont.sans(12.5))
                        .foregroundStyle(Color.sticksInk)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(swingDirection(hole.swing))
                        .font(SticksFont.mono(11.5, weight: .semibold))
                        .kerning(0.3)
                        .foregroundStyle(hole.swing > 0 ? Color.sticksGreen : Color.sticksError)
                }
                .padding(.vertical, 7)
                .overlay(alignment: .top) {
                    Color.sticksHairline.opacity(0.6).frame(height: 1)
                }
            }

            Text(RecapFormat.countLabel(swing.halved, "hole tied", "holes tied"))
                .font(SticksFont.mono(11))
                .kerning(0.4)
                .foregroundStyle(Color.sticksMuted)
                .padding(.top, 10)
        }
    }

    /// "2 your way" / "2 their way" — a signed figure with words
    /// beside it, so it can't be misread as vs-par. Reading someone
    /// else's card, the names take over: "2 BIGPEAS" / "2 SROKA".
    private func swingDirection(_ swing: Int) -> String {
        if swing == 0 { return "EVEN" }
        if isOwnSeat { return swing > 0 ? "\(swing) YOUR WAY" : "\(-swing) THEIR WAY" }
        let won = swing > 0
        let name = won ? firstName(recap.seat.displayName) : firstName(currentSwing?.opponentName ?? "")
        return "\(abs(swing)) \(name.uppercased())"
    }

    private var currentSwing: RecapSwing? {
        let swings = orderedSwings
        return swings.indices.contains(swingIndex) ? swings[swingIndex] : nil
    }

    private func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    private func marginText(_ swing: RecapSwing) -> String {
        let across = " across \(swing.comparedHoles) holes"
        // An unfinished card's margin only covers the holes both
        // played — say so, or "finished ahead" reads as a result.
        let note = opponentIncomplete(swing)
            ? " \(swing.opponentName) didn't finish the round."
            : ""
        let seat = firstName(recap.seat.displayName)
        if isOwnSeat {
            if swing.total > 0 { return "You finished \(swing.total) ahead of \(swing.opponentName)\(across).\(note)" }
            if swing.total < 0 { return "\(swing.opponentName) finished \(-swing.total) ahead of you\(across).\(note)" }
            return "All square with \(swing.opponentName)\(across).\(note)"
        }
        if swing.total > 0 { return "\(seat) finished \(swing.total) ahead of \(swing.opponentName)\(across).\(note)" }
        if swing.total < 0 { return "\(swing.opponentName) finished \(-swing.total) ahead of \(seat)\(across).\(note)" }
        return "\(seat) and \(swing.opponentName) finished all square\(across).\(note)"
    }

    // MARK: The round

    @ViewBuilder
    private var theRoundSection: some View {
        if let totals = payload.totals {
            section("THE ROUND") {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    totalColumn("HOLES", "\(totals.holesScored ?? 0)")
                    totalColumn("STRAIGHT UP", "\(totals.gross ?? 0)", vsPar: totals.grossToPar ?? 0)
                    totalColumn("HANDICAP", "\(totals.net ?? 0)", vsPar: totals.netToPar ?? 0)
                }

                if let best = payload.best, let worst = payload.worst {
                    RecapArcChart(arc: payload.arc, best: best, worst: worst, selection: $arcSelection)
                }

                if let best = payload.best,
                   let bestText = RecapFormat.stretchText(payload.arc, best) {
                    HStack(spacing: 6) {
                        Circle().fill(Color.sticksGreen).frame(width: 7, height: 7)
                        Text("Best run — \(bestText.lowercased(with: .current))")
                            .font(SticksFont.sans(12))
                            .foregroundStyle(Color.sticksMuted)
                    }
                }
                if let worst = payload.worst,
                   let worstText = RecapFormat.stretchText(payload.arc, worst) {
                    HStack(spacing: 6) {
                        // Dashed in the chart; dashed here too — red
                        // alone isn't the cue (colourblindness).
                        Image(systemName: "minus.dashed")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.sticksError)
                        Text("Worst run — \(worstText.lowercased(with: .current))")
                            .font(SticksFont.sans(12))
                            .foregroundStyle(Color.sticksMuted)
                    }
                }
            }
        }
    }

    private func totalColumn(_ label: String, _ value: String, vsPar: Int? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(SticksFont.mono(10))
                .kerning(0.7)
                .foregroundStyle(Color.sticksMuted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value)
                    .font(SticksFont.display(24, weight: .bold))
                    .foregroundStyle(Color.sticksInk)
                if let vsPar {
                    Text(RecapFormat.vsPar(vsPar))
                        .font(SticksFont.mono(12, weight: .semibold))
                        .foregroundStyle(RecapFormat.vsParColor(vsPar))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Scoring

    @ViewBuilder
    private var scoringSection: some View {
        let distributionRows = distributionChips
        if !distributionRows.isEmpty || !payload.byPar.isEmpty {
            section("SCORING") {
                if !distributionRows.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(distributionRows, id: \.0) { label, count in
                            VStack(spacing: 3) {
                                Text("\(count)")
                                    .font(SticksFont.display(19, weight: .bold))
                                    .foregroundStyle(Color.sticksInk)
                                Text(label)
                                    .font(SticksFont.mono(9))
                                    .kerning(0.5)
                                    .foregroundStyle(Color.sticksMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(Color.sticksBg)
                    .clipShape(.rect(cornerRadius: 10))
                }

                if !payload.byPar.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            byParCell("PAR", header: true, alignment: .leading)
                            byParCell("HOLES", header: true)
                            byParCell("AVG", header: true)
                            byParCell("VS PAR", header: true)
                        }
                        ForEach(payload.byPar, id: \.par) { row in
                            HStack(spacing: 0) {
                                byParCell("PAR \(row.par)", alignment: .leading)
                                byParCell("\(row.holes)")
                                byParCell(row.avgScore.map { String(format: "%.1f", $0) } ?? "—")
                                // avgVsPar is per hole — scale it to the
                                // bucket's strokes over par, so the rows
                                // sum to the round's headline number.
                                let vs = row.avgVsPar.map { Int(($0 * Double(row.holes)).rounded()) }
                                byParCell(
                                    vs.map(RecapFormat.vsPar) ?? "—",
                                    color: vs.map(RecapFormat.vsParColor) ?? .sticksMuted
                                )
                            }
                            .overlay(alignment: .top) {
                                Color.sticksHairline.opacity(0.6).frame(height: 1)
                            }
                        }
                    }
                }
            }
        }
    }

    /// Only the counts that happened — a row of zeroes is noise.
    private var distributionChips: [(String, Int)] {
        guard let d = payload.distribution else { return [] }
        return [
            ("EAGLES+", d.eaglesOrBetter ?? 0),
            ("BIRDIES", d.birdies ?? 0),
            ("PARS", d.pars ?? 0),
            ("BOGEYS", d.bogeys ?? 0),
            ("DOUBLES", d.doubles ?? 0),
            ("3 OR MORE", d.triplesOrWorse ?? 0),
        ]
        .filter { $0.1 > 0 }
    }

    private func byParCell(
        _ text: String,
        header: Bool = false,
        alignment: Alignment = .trailing,
        color: Color = .sticksInk
    ) -> some View {
        Text(text)
            .font(header ? SticksFont.mono(10) : SticksFont.mono(12))
            .kerning(0.4)
            .foregroundStyle(header ? Color.sticksMuted : color)
            .frame(maxWidth: .infinity, alignment: alignment)
            .padding(.vertical, header ? 6 : 8)
    }

    // MARK: Strokes by hole difficulty

    @ViewBuilder
    private var difficultySection: some View {
        let rows = payload.difficulty
        if !rows.isEmpty {
            // A course with no stroke index sends an empty array — the
            // section is absent, not empty.
            section("STROKES BY HOLE DIFFICULTY") {
                let maxMagnitude = max(
                    rows.map { abs($0.avgVsPar ?? 0) }.max() ?? 1,
                    0.1
                )

                Text("The card ranks its holes 1 to 18 by difficulty — 1 is the hardest. This is your average against par in each third.")
                    .font(SticksFont.sans(12))
                    .foregroundStyle(Color.sticksMuted)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        difficultyRow(row, maxMagnitude: maxMagnitude)
                    }
                }

                if let verdict = difficultyVerdict(rows) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "lightbulb")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.sticksGold)
                            .padding(.top, 2)
                        Text(verdict)
                            .font(SticksFont.sans(12))
                            .foregroundStyle(Color.sticksMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// "HARDEST  /  6 holes · +0.3 per hole  [====]  +2" — total is the
    /// headline number, average the context beneath the label.
    private func difficultyRow(_ row: RecapDifficultyRow, maxMagnitude: Double) -> some View {
        let value = row.avgVsPar ?? 0
        let perHole = value == 0 ? "E" : RecapFormat.vsPar(value)
        let totalText = row.vsPar.map(RecapFormat.vsPar) ?? RecapFormat.vsPar(value)
        let totalValue = row.vsPar ?? Int(value.rounded())
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.label.uppercased())
                    .font(SticksFont.mono(10.5))
                    .kerning(0.5)
                    .foregroundStyle(Color.sticksInk)
                Text("\(row.holes) HOLES · \(perHole) PER HOLE")
                    .font(SticksFont.mono(9))
                    .kerning(0.3)
                    .foregroundStyle(Color.sticksFaint)
            }
            .frame(width: 118, alignment: .leading)

            GeometryReader { geo in
                let width = max(abs(value) / maxMagnitude * geo.size.width, value != 0 ? 4 : 0)
                Capsule()
                    .fill(value > 0 ? Color.sticksError.opacity(0.85) : Color.sticksGreen)
                    .frame(width: width, height: 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 12)

            Text(totalText)
                .font(SticksFont.mono(14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(RecapFormat.vsParColor(totalValue))
                .frame(width: 36, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(row.label) \(row.holes) holes: \(totalText) against par, \(perHole) per hole"
        )
    }

    /// One plain-English read on where the round leaked. Quiet when the
    /// thirds are within a quarter stroke of each other.
    private func difficultyVerdict(_ rows: [RecapDifficultyRow]) -> String? {
        let withValues = rows.compactMap { row -> (RecapDifficultyRow, Double)? in
            guard let v = row.avgVsPar else { return nil }
            return (row, v)
        }
        guard withValues.count >= 2,
              let worst = withValues.max(by: { $0.1 < $1.1 }),
              let best = withValues.min(by: { $0.1 < $1.1 }),
              worst.1 - best.1 >= 0.2
        else { return nil }

        let where_ = "Most strokes lost on the \(worst.0.label.lowercased()) \(worst.0.holes) holes (\(RecapFormat.vsPar(worst.0.vsPar ?? Int(worst.1.rounded()))) over)."
        if worst.0.label.lowercased().contains("easiest") {
            return where_ + " The easier holes are usually the quickest place to win some back."
        }
        if best.1 < 0 {
            return where_ + " You matched or beat par on the \(best.0.label.lowercased()) third — keep that."
        }
        return where_
    }

    // MARK: History

    @ViewBuilder
    private var historySection: some View {
        if let history = recap.history, let label = recap.historyLabel, !label.isEmpty,
           !history.better.isEmpty || !history.worse.isEmpty {
            section(label.uppercased()) {
                VStack(alignment: .leading, spacing: 14) {
                    if !history.better.isEmpty {
                        historyRow(title: "BETTER", holes: history.better, color: Color.sticksGreen)
                    }
                    if !history.worse.isEmpty {
                        historyRow(title: "WORSE", holes: history.worse, color: Color.sticksError)
                    }
                }
            }
        }
    }

    /// One side of the history comparison: "BETTER" over its holes,
    /// each as "now v before (7th)". A single previous round prints
    /// the score as-is; an average keeps one decimal. An empty side
    /// is skipped by the caller — matched-or-beat-everywhere is real.
    private func historyRow(title: String, holes: [RecapHistory.Hole], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(SticksFont.mono(10.5))
                .kerning(0.5)
                .foregroundStyle(color)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 118), alignment: .leading)],
                spacing: 6
            ) {
                ForEach(holes) { hole in
                    Text(historyEntry(hole))
                        .font(SticksFont.mono(12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(color)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func historyEntry(_ hole: RecapHistory.Hole) -> String {
        let before = hole.samples > 1
            ? String(format: "%.1f", hole.before)
            : historyNumber(hole.before)
        return "\(historyNumber(hole.now)) v \(before) (\(holeOrdinal(hole.hole)))"
    }

    private func historyNumber(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(value))
            : String(format: "%g", value)
    }

    private func holeOrdinal(_ hole: Int) -> String {
        let suffix: String
        switch hole % 100 {
        case 11, 12, 13: suffix = "th"
        default:
            switch hole % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        return "\(hole)\(suffix)"
    }

    // MARK: Shared pieces

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(SticksFont.mono(11))
                .kerning(0.8)
                .foregroundStyle(Color.sticksMuted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
    }
}

// MARK: - Arc chart

/// Cumulative strokes against par, one point per scored hole, in
/// playing order. ABOVE PAR IS UP — the line follows the number it
/// draws: a round that got worse climbs.
///
/// Straight segments, deliberately: a smoothed curve can overshoot its
/// endpoints and invent a birdie between two pars. Best runs solid
/// green; worst runs dashed — red alone isn't the cue the commonest
/// colourblindness can separate. The hole readout lives UNDER the
/// chart, fixed, where it's always legible; idle it doubles as legend.
struct RecapArcChart: View {
    let arc: [RecapArcPoint]
    let best: RecapStretch
    let worst: RecapStretch
    @Binding var selection: Int?
    /// The headline card draws a compact version: no labels, no readout.
    var compact = false

    // Trimmed on both ends, so the highlight matches the caption —
    // a worst run's leading pars shouldn't glow red.
    private var bestRange: ClosedRange<Int> {
        let trimmed = RecapFormat.trimmedStretch(arc, best)
        return trimmed.from...min(trimmed.to, max(arc.count - 1, 0))
    }
    private var worstRange: ClosedRange<Int> {
        let trimmed = RecapFormat.trimmedStretch(arc, worst)
        return trimmed.from...min(trimmed.to, max(arc.count - 1, 0))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let layout = ArcLayout(
                    arc: arc,
                    size: CGSize(width: geo.size.width, height: geo.size.height)
                )
                ZStack {
                    // Dashed reference line at par, labelled.
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: layout.y(for: 0)))
                        path.addLine(to: CGPoint(x: geo.size.width, y: layout.y(for: 0)))
                    }
                    .stroke(Color.sticksHairline, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    Text("PAR")
                        .font(SticksFont.mono(8.5))
                        .kerning(0.6)
                        .foregroundStyle(Color.sticksFaint)
                        .position(x: geo.size.width - 2, y: layout.y(for: 0) - 8)

                    // Highlight segments under the dots and line.
                    if arc.count > 1 {
                        Path { path in
                            addRange(layout, bestRange, to: &path)
                        }
                        .stroke(Color.sticksGreen, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

                        Path { path in
                            addRange(layout, worstRange, to: &path)
                        }
                        .stroke(
                            Color.sticksError,
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [5, 4])
                        )

                        // The joining line — only joining the dots.
                        Path { path in
                            for (index, point) in arc.enumerated() {
                                let p = layout.point(for: index, value: point.toPar)
                                if index == 0 {
                                    path.move(to: p)
                                } else {
                                    path.addLine(to: p)
                                }
                            }
                        }
                        .stroke(Color.sticksMuted.opacity(0.5), style: StrokeStyle(lineWidth: 1.5))

                        // One dot per hole — the data.
                        ForEach(arc.indices, id: \.self) { index in
                            let p = layout.point(for: index, value: arc[index].toPar)
                            Circle()
                                .fill(
                                    selected == index
                                        ? Color.sticksInk
                                        : (arc[index].toPar > 0 ? Color.sticksError : Color.sticksGreen)
                                )
                                .frame(width: selected == index ? 10 : 7, height: selected == index ? 10 : 7)
                                .position(p)
                        }
                    }
                }
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            selection = layout.index(forX: value.location.x)
                        }
                        .onEnded { _ in }
                )
            }
            .frame(height: compact ? 80 : 170)

            if !compact {
                if arc.isEmpty {
                    Text("NO HOLES SCORED YET")
                        .font(SticksFont.mono(11))
                        .kerning(0.5)
                        .foregroundStyle(Color.sticksFaint)
                } else {
                    // The readout lives under the chart — a floating
                    // tooltip escapes the card at the top edge and sits
                    // under the thumb that summoned it. Idle it's the
                    // legend, so it costs no extra height.
                    HStack {
                        if let selected, arc.indices.contains(selected) {
                            let point = arc[selected]
                            Text("HOLE \(point.hole) · \(point.strokes) STROKES · \(RecapFormat.vsPar(point.delta)) ON THE HOLE")
                                .font(SticksFont.mono(11, weight: .semibold))
                                .kerning(0.4)
                                .foregroundStyle(Color.sticksInk)
                        } else {
                            Text("\(arc.count) HOLES · TAP THE LINE FOR A HOLE")
                                .font(SticksFont.mono(11))
                                .kerning(0.4)
                                .foregroundStyle(Color.sticksMuted)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 16)

                    // X labels from `hole`, in playing order — off the
                    // tenth this reads 10 … 18, 1 … 9. Not sorted.
                    HStack {
                        ForEach(arc.indices, id: \.self) { index in
                            Spacer(minLength: 0)
                            if labelIndexes.contains(index) {
                                Text("\(arc[index].hole)")
                                    .font(SticksFont.mono(9))
                                    .foregroundStyle(
                                        selected == index ? Color.sticksInk : Color.sticksFaint
                                    )
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(arcSummary)
    }

    private var selected: Int? {
        selection.flatMap { arc.indices.contains($0) ? $0 : nil }
    }

    /// Label at most every third hole plus the last, so 18 fit without
    /// crowding.
    private var labelIndexes: Set<Int> {
        guard arc.count > 3 else { return Set(arc.indices) }
        var indexes = Set(stride(from: 0, to: arc.count, by: 3))
        indexes.insert(arc.count - 1)
        return indexes
    }

    private var arcSummary: String {
        guard let first = arc.first, let last = arc.last else {
            return "No holes scored yet."
        }
        return "Round arc across \(arc.count) holes, from \(RecapFormat.vsPar(first.toPar)) at hole \(first.hole) to \(RecapFormat.vsPar(last.toPar)) at hole \(last.hole)."
    }

    private func addRange(_ layout: ArcLayout, _ range: ClosedRange<Int>, to path: inout Path) {
        let lower = max(range.lowerBound, 0)
        let upper = min(range.upperBound, arc.count - 1)
        guard upper > lower else { return }
        for index in lower...upper {
            let p = layout.point(for: index, value: arc[index].toPar)
            if index == lower {
                path.move(to: p)
            } else {
                path.addLine(to: p)
            }
        }
    }

    /// Even spacing in playing order, y scaled to the toPar range with
    /// the par line pinned inside the view.
    private struct ArcLayout {
        let arc: [RecapArcPoint]
        let size: CGSize

        func point(for index: Int, value: Int) -> CGPoint {
            CGPoint(x: x(for: index), y: y(for: value))
        }

        func x(for index: Int) -> CGFloat {
            guard arc.count > 1 else { return size.width / 2 }
            return (CGFloat(index) / CGFloat(arc.count - 1)) * (size.width - 12) + 6
        }

        func y(for value: Int) -> CGFloat {
            guard let minValue = arc.map(\.toPar).min(),
                  let maxValue = arc.map(\.toPar).max() else { return size.height / 2 }
            let low = Double(min(minValue, 0))
            let high = Double(max(maxValue, 0))
            let span = max(high - low, 1)
            let inset: CGFloat = 14
            let usable = size.height - inset * 2
            // Above par is UP: bigger toPar sits higher on screen.
            return inset + CGFloat((high - Double(value)) / span) * usable
        }

        func index(forX x: CGFloat) -> Int? {
            guard !arc.isEmpty else { return nil }
            guard arc.count > 1 else { return 0 }
            let fraction = (x - 6) / (size.width - 12)
            return min(max(Int((fraction * CGFloat(arc.count - 1)).rounded()), 0), arc.count - 1)
        }
    }
}

// MARK: - The once-only headline card

/// Fires once per person per round, when the round goes final — keyed
/// off local storage per round, so re-checking the score never brings
/// it back. A second device may show it once more; nothing is harmed.
enum RecapCardStore {
    static func hasShown(userId: String, matchId: String) -> Bool {
        UserDefaults.standard.bool(forKey: key(userId: userId, matchId: matchId))
    }

    static func markShown(userId: String, matchId: String) {
        UserDefaults.standard.set(true, forKey: key(userId: userId, matchId: matchId))
    }

    private static func key(userId: String, matchId: String) -> String {
        "recap-card-shown.\(userId).\(matchId)"
    }
}

/// Headline only: score, toPar, the one sentence, a small trend line and
/// the ends of the scale. Laid out like the web's "Round final" card — the
/// sheet is sized to its content, so there's no dead space under it.
struct RecapHeadlineCard: View {
    let recap: RoundRecap
    let courseName: String
    let isOwnSeat: Bool
    let onReadRecap: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat = 380

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                titleBar

                Rectangle()
                    .fill(Color.sticksHairline)
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 16) {
                    scoreRow

                    Text(recap.headline.story)
                        .font(SticksFont.sans(15))
                        .foregroundStyle(Color.sticksInk)
                        .fixedSize(horizontal: false, vertical: true)

                    chips

                    buttons

                    if !isOwnSeat {
                        Text("Showing \(recap.seat.displayName)'s card.")
                            .font(SticksFont.sans(11.5))
                            .foregroundStyle(Color.sticksFaint)
                    }
                }
                .padding(20)
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                contentHeight = height
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationBackground(Color.sticksCard)
        .presentationDragIndicator(.hidden)
        .presentationDetents([.height(contentHeight)])
    }

    private var titleBar: some View {
        HStack(spacing: 12) {
            Text("ROUND FINAL")
                .foregroundStyle(Color.sticksGreen)
                .fixedSize()
            Spacer(minLength: 0)
            Text(courseName.uppercased())
                .foregroundStyle(Color.sticksMuted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(SticksFont.mono(10.5))
        .kerning(0.8)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var scoreRow: some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(recap.headline.score)
                    .font(SticksFont.display(56, weight: .bold))
                    .foregroundStyle(Color.sticksInk)
                if !recap.headline.toPar.isEmpty {
                    Text(recap.headline.toPar)
                        .font(SticksFont.mono(18))
                        .foregroundStyle(Color.sticksError)
                }
            }
            .lineLimit(1)
            .fixedSize()

            Spacer(minLength: 0)

            if recap.recap.arc.count > 1 {
                RecapSparkline(values: [0] + recap.recap.arc.map(\.toPar))
                    .frame(maxWidth: 150)
                    .frame(height: 54)
            }
        }
    }

    /// Ends of the scale only — "14 bogeys" is a statistic, not a highlight.
    @ViewBuilder
    private var chips: some View {
        let spread = recap.recap.distribution
        let items: [(String, Color)] = [
            (spread?.eaglesOrBetter ?? 0, "eagle", "eagles", Color.sticksGreen),
            (spread?.birdies ?? 0, "birdie", "birdies", Color.sticksGreen),
            (spread?.doubles ?? 0, "double", "doubles", Color.sticksError),
            (spread?.triplesOrWorse ?? 0, "triple+", "triple+", Color.sticksError)
        ]
        .filter { $0.0 > 0 }
        .map { (RecapFormat.countLabel($0.0, $0.1, $0.2), $0.3) }

        if !items.isEmpty {
            ViewThatFits(in: .horizontal) {
                chipRow(items)
                ScrollView(.horizontal, showsIndicators: false) { chipRow(items) }
            }
        }
    }

    private func chipRow(_ items: [(String, Color)]) -> some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.0) { item in
                Text(item.0)
                    .font(SticksFont.mono(11))
                    .foregroundStyle(item.1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .overlay(Capsule().stroke(item.1.opacity(0.4), lineWidth: 1))
                    .fixedSize()
            }
        }
        .padding(1)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
                // Let the sheet finish dismissing before the tab
                // switches underneath it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    onReadRecap()
                }
            } label: {
                Text("See full recap →")
                    .font(SticksFont.sans(15, weight: .semibold))
                    .foregroundStyle(Color.sticksCream)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Color.sticksGreen)
                    .clipShape(.rect(cornerRadius: 10))
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityHint("Opens the full recap for this round")

            Button {
                dismiss()
            } label: {
                Text("Dismiss")
                    .font(SticksFont.sans(15))
                    .foregroundStyle(Color.sticksMuted)
                    .padding(.horizontal, 14)
                    .frame(height: 46)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Cumulative to-par as one smooth filled line — the shape of the round
/// at a glance. Over par climbs.
private struct RecapSparkline: View {
    let values: [Int]

    var body: some View {
        GeometryReader { geo in
            let points = points(in: geo.size)
            let line = smoothPath(points)
            ZStack {
                if let first = points.first, let last = points.last {
                    Path { path in
                        path.addPath(line)
                        path.addLine(to: CGPoint(x: last.x, y: geo.size.height))
                        path.addLine(to: CGPoint(x: first.x, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(
                        colors: [Color.sticksInk.opacity(0.18), Color.sticksInk.opacity(0.01)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))

                    line.stroke(
                        Color.sticksInk.opacity(0.85),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                    )

                    Circle()
                        .fill(Color.sticksInk)
                        .frame(width: 7, height: 7)
                        .position(last)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let low = min(values.min() ?? 0, 0)
        let span = CGFloat(max((values.max() ?? 0) - low, 1))
        let inset: CGFloat = 4
        return values.enumerated().map { index, value in
            CGPoint(
                x: CGFloat(index) / CGFloat(values.count - 1) * (size.width - inset),
                y: size.height - inset - CGFloat(value - low) / span * (size.height - inset * 2)
            )
        }
    }

    private func smoothPath(_ points: [CGPoint]) -> Path {
        Path { path in
            guard var previous = points.first else { return }
            path.move(to: previous)
            for point in points.dropFirst() {
                let midX = (previous.x + point.x) / 2
                path.addCurve(
                    to: point,
                    control1: CGPoint(x: midX, y: previous.y),
                    control2: CGPoint(x: midX, y: point.y)
                )
                previous = point
            }
        }
    }
}
