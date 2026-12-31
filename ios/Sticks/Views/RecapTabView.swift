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

    /// "3–6" for a stretch, as the website writes it. A stretch that
    /// crosses the turn reads "17 through 2", never "17–2". The holes
    /// are the server's, untrimmed, so the count and vs-par agree.
    static func stretchHoles(_ arc: [RecapArcPoint], _ stretch: RecapStretch) -> String? {
        guard arc.indices.contains(stretch.from), arc.indices.contains(stretch.to) else { return nil }
        let first = arc[stretch.from].hole
        let last = arc[stretch.to].hole
        if first == last { return "\(first)" }
        return first < last ? "\(first)–\(last)" : "\(first) through \(last)"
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
    /// Sample floor for today's percentages, when the recap payload
    /// doesn't carry one — fetched by the view model from the same
    /// endpoint as the career card, so both screens share it.
    var holeDetailFloor: Int? = nil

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
            roundGameSection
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

    // MARK: Your game, this round

    /// The caller's own hole detail for this round, beside the same
    /// lines over every other round. Today's counts always show —
    /// "10 of 14" is just what happened; today's *percentage* waits
    /// for the server's sample floor, so three swings never get
    /// compared against a career. Lines with nothing attempted drop.
    @ViewBuilder
    private var roundGameSection: some View {
        if let card = recap.holeDetail ?? payload.holeDetail {
            let floor = card.minimumSample ?? recap.minimumSample ?? holeDetailFloor
            section("YOUR GAME, THIS ROUND") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(card.lines.filter { $0.of > 0 }).enumerated(), id: \.offset) { _, line in
                        recapGameLine(
                            label: line.label,
                            value: recapCountText(made: line.made, of: line.of, floor: floor),
                            usual: line.usualPct.map { "usually \(recapPctText($0))" }
                        )
                    }
                    if let putts = card.putts {
                        recapGameLine(
                            label: "putts",
                            value: "\(putts)",
                            usual: card.usualPutts.map { "usually \(recapAverageText($0))" }
                        )
                    }
                    if let penalties = card.penalties {
                        recapGameLine(
                            label: "penalties",
                            value: "\(penalties)",
                            usual: card.usualPenalties.map { "usually \(recapAverageText($0))" }
                        )
                    }
                }
            }
        }
    }

    private func recapGameLine(label: String, value: String, usual: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(SticksFont.sans(13))
                .foregroundStyle(Color.sticksInk)
            Spacer(minLength: 8)
            Text(value)
                .font(SticksFont.mono(12))
                .foregroundStyle(Color.sticksInk)
            if let usual {
                Text(usual)
                    .font(SticksFont.mono(11))
                    .foregroundStyle(Color.sticksMuted)
            }
        }
    }

    private func recapCountText(made: Int, of: Int, floor: Int?) -> String {
        var text = "\(made) of \(of)"
        if let floor, of >= floor, of > 0 {
            text += " (\(recapPctText(Double(made) / Double(of) * 100)))"
        }
        return text
    }

    private func recapPctText(_ pct: Double) -> String {
        "\(pct.formatted(.number.precision(.fractionLength(0 ... 1))))%"
    }

    private func recapAverageText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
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

    /// The website's card: score line, the chart, then the best
    /// stretch and rough patch as two aligned rows.
    @ViewBuilder
    private var theRoundSection: some View {
        if let totals = payload.totals {
            VStack(alignment: .leading, spacing: 10) {
                section("THE ROUND") {
                    roundScoreLine(totals)

                    RecapArcChart(arc: payload.arc, best: payload.best, worst: payload.worst, selection: $arcSelection)

                    if payload.best != nil || payload.worst != nil {
                        Rectangle()
                            .fill(Color.sticksHairline)
                            .frame(height: 1)
                        VStack(spacing: 12) {
                            if let best = payload.best {
                                stretchRow("BEST STRETCH", best)
                            }
                            if let worst = payload.worst {
                                stretchRow("ROUGH PATCH", worst)
                            }
                        }
                    }
                }

                if isNetRound, let net = totals.net, net != totals.gross {
                    Text("These are straight-up scores — handicap strokes aren't counted. With them, \(isOwnSeat ? "your" : "the") total was **\(net)**.")
                        .font(SticksFont.sans(12.5))
                        .foregroundStyle(Color.sticksMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    private func roundScoreLine(_ totals: RecapTotals) -> some View {
        let toPar = totals.grossToPar ?? 0
        let nines: String? = {
            guard let front = totals.front?.gross, let back = totals.back?.gross,
                  front > 0, back > 0 else { return nil }
            return "front \(front) · back \(back)"
        }()
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(totals.gross ?? 0)")
                .font(SticksFont.display(38, weight: .semibold))
                .foregroundStyle(Color.sticksInk)
            Text(RecapFormat.vsPar(toPar))
                .font(SticksFont.mono(17))
                .foregroundStyle(RecapFormat.vsParColor(toPar))
            if let nines {
                Text(nines)
                    .font(SticksFont.sans(13.5))
                    .foregroundStyle(Color.sticksMuted)
            }
            Spacer(minLength: 0)
            Text("\(totals.holesScored ?? payload.arc.count) HOLES")
                .font(SticksFont.mono(11))
                .kerning(0.6)
                .foregroundStyle(Color.sticksMuted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func stretchRow(_ label: String, _ stretch: RecapStretch) -> some View {
        if let holes = RecapFormat.stretchHoles(payload.arc, stretch) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                    .font(SticksFont.mono(11))
                    .kerning(0.8)
                    .foregroundStyle(Color.sticksMuted)
                    .frame(width: 112, alignment: .leading)
                (Text(holes).foregroundStyle(Color.sticksInk)
                    + Text(" · \(RecapFormat.countLabel(stretch.holes, "hole", "holes"))").foregroundStyle(Color.sticksMuted))
                    .font(SticksFont.sans(15))
                Spacer(minLength: 0)
                Text(RecapFormat.vsPar(stretch.vsPar))
                    .font(SticksFont.mono(15))
                    .foregroundStyle(RecapFormat.vsParColor(stretch.vsPar))
            }
            .accessibilityElement(children: .combine)
        }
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
                // One grid for both sides, so the columns line up
                // between BETTER and WORSE.
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                    if !history.better.isEmpty {
                        historyGroup(title: "BETTER", holes: history.better, more: history.betterMore, color: Color.sticksGreen)
                    }
                    if !history.worse.isEmpty {
                        historyGroup(title: "WORSE", holes: history.worse, more: history.worseMore, color: Color.sticksError)
                    }
                }
                .monospacedDigit()
            }
        }
    }

    /// One side of the history comparison, a hole per line under its
    /// own title and four column labels. The ordinal keeps the hole from
    /// reading as part of the score.
    @ViewBuilder
    private func historyGroup(title: String, holes: [RecapHistory.Hole], more: Int, color: Color) -> some View {
        Text(title)
            .font(SticksFont.mono(10.5))
            .kerning(0.5)
            .foregroundStyle(color)
            .padding(.top, 6)
        let beforeLabel = "AVERAGE"
        GridRow {
            Text("HOLE")
                .frame(minWidth: 38, alignment: .leading)
            Text("THIS ROUND")
                .gridColumnAlignment(.center)
            Text(beforeLabel)
                .gridColumnAlignment(.center)
            Text("CHANGE")
                .gridColumnAlignment(.trailing)
        }
        .font(SticksFont.mono(10))
        .foregroundStyle(Color.sticksMuted)
        .accessibilityHidden(true)
        Divider()
            .overlay(Color.sticksHairline)
            .gridCellUnsizedAxes(.horizontal)
        ForEach(holes) { hole in
            GridRow {
                Text(holeOrdinal(hole.hole))
                    .foregroundStyle(Color.sticksMuted)
                Text(historyNumber(hole.now))
                    .fontWeight(.bold)
                Text(historyBefore(hole))
                    .foregroundStyle(Color.sticksMuted)
                Text(String(format: "%+.1f", hole.delta ?? (hole.now - hole.before)))
                    .foregroundStyle(color)
            }
            .font(SticksFont.mono(12.5, weight: .semibold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(holeOrdinal(hole.hole)) hole, \(historyNumber(hole.now)) this round, \(historyBefore(hole)) \(beforeLabel.lowercased()), change \(String(format: "%+.1f", hole.delta ?? (hole.now - hole.before)))")
        }
        if more > 0 {
            Text("+\(more) more")
                .font(SticksFont.mono(11))
                .foregroundStyle(Color.sticksMuted)
        }
    }

    /// One previous round prints as the integer; an average keeps its decimal.
    private func historyBefore(_ hole: RecapHistory.Hole) -> String {
        hole.samples > 1 ? String(format: "%.1f", hole.before) : historyNumber(hole.before)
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
/// playing order. Above par is up.
///
/// Drawn like the website's: a monotone cubic through every marker
/// (flat through level holes, and it cannot overshoot and invent a
/// par break), a shaded area down to the dashed par line, the best
/// stretch solid green and the rough patch dashed red. The selected
/// hole reads out under the chart.
struct RecapArcChart: View {
    let arc: [RecapArcPoint]
    let best: RecapStretch?
    let worst: RecapStretch?
    @Binding var selection: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if arc.isEmpty {
                Text("NO HOLES SCORED YET")
                    .font(SticksFont.mono(11))
                    .kerning(0.5)
                    .foregroundStyle(Color.sticksFaint)
            } else {
                plot
                axis
                readout
                    .padding(.top, 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(arcSummary)
        .accessibilityValue(selected.map { readoutText($0) } ?? "")
        .accessibilityAdjustableAction { direction in
            let current = selected ?? -1
            let next = direction == .increment ? current + 1 : current - 1
            if arc.indices.contains(next) { selection = next }
        }
    }

    private var plot: some View {
        GeometryReader { geo in
            let layout = ArcLayout(arc: arc, size: geo.size)
            let points = arc.indices.map { layout.point(for: $0, value: arc[$0].toPar) }
            let slopes = monotoneSlopes(points)
            let parY = layout.y(for: 0)
            ZStack {
                if points.count > 1 {
                    Path { path in
                        addCurve(points, slopes, 0...(points.count - 1), to: &path)
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: parY))
                        path.addLine(to: CGPoint(x: points[0].x, y: parY))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(
                        colors: [Color.sticksInk.opacity(0.24), Color.sticksInk.opacity(0.03)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                }

                Path { path in
                    path.move(to: CGPoint(x: layout.x(for: 0), y: parY))
                    path.addLine(to: CGPoint(x: geo.size.width, y: parY))
                }
                .stroke(Color.sticksInk.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Text("PAR")
                    .font(SticksFont.mono(9))
                    .kerning(0.6)
                    .foregroundStyle(Color.sticksMuted)
                    .position(x: geo.size.width - 14, y: parY - 10)

                if points.count > 1 {
                    Path { addCurve(points, slopes, 0...(points.count - 1), to: &$0) }
                        .stroke(Color.sticksInk.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    if let best {
                        Path { addCurve(points, slopes, best.from...max(best.from, best.to), to: &$0) }
                            .stroke(Color.sticksGreen, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    }
                    if let worst {
                        // Dashed as well as red, for colour blindness.
                        Path { addCurve(points, slopes, worst.from...max(worst.from, worst.to), to: &$0) }
                            .stroke(Color.sticksError, style: StrokeStyle(lineWidth: 3, lineJoin: .round, dash: [7, 3]))
                    }
                }

                ForEach(points.indices, id: \.self) { index in
                    let isSelected = selected == index
                    Circle()
                        .fill(Color.sticksCard)
                        .overlay(Circle().stroke(
                            Color.sticksInk.opacity(isSelected ? 1 : 0.7),
                            lineWidth: isSelected ? 2.5 : 2
                        ))
                        .frame(width: isSelected ? 11 : 6.5, height: isSelected ? 11 : 6.5)
                        .position(points[index])
                }
            }
            .contentShape(.rect)
            // A tap or a sideways drag picks a hole; vertical drags
            // are left to the page so it still scrolls.
            .onTapGesture { location in
                selection = layout.index(forX: location.x)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 10)
                    .onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        selection = layout.index(forX: value.location.x)
                    }
            )
        }
        .frame(height: 150)
        .sensoryFeedback(.selection, trigger: selection)
    }

    /// Hole numbers in playing order: every fourth and the last.
    private var axis: some View {
        GeometryReader { geo in
            let layout = ArcLayout(arc: arc, size: geo.size)
            let last = arc.count - 1
            let indexes = arc.indices.filter { $0 == last || ($0 % 4 == 0 && last - $0 > 1) }
            ZStack {
                ForEach(indexes, id: \.self) { index in
                    Text("\(arc[index].hole)")
                        .font(SticksFont.mono(10))
                        .foregroundStyle(Color.sticksMuted)
                        .position(x: layout.x(for: index), y: 7)
                }
            }
        }
        .frame(height: 14)
    }

    @ViewBuilder
    private var readout: some View {
        Group {
            if let selected {
                let point = arc[selected]
                HStack(spacing: 12) {
                    Text("HOLE \(point.hole) · PAR \(point.par)")
                        .foregroundStyle(Color.sticksMuted)
                    Text("SCORED \(point.strokes)")
                        .foregroundStyle(Color.sticksInk)
                    Text(RecapFormat.vsPar(point.delta))
                        .foregroundStyle(RecapFormat.vsParColor(point.delta))
                    Text("TOTAL \(RecapFormat.vsPar(point.toPar))")
                        .foregroundStyle(Color.sticksMuted)
                }
            } else {
                Text("TAP THE LINE FOR A HOLE")
                    .foregroundStyle(Color.sticksMuted)
            }
        }
        .font(SticksFont.mono(11.5))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(height: 16)
    }

    private func readoutText(_ index: Int) -> String {
        let point = arc[index]
        return "Hole \(point.hole), par \(point.par), scored \(point.strokes), total \(RecapFormat.vsPar(point.toPar))"
    }

    private var selected: Int? {
        selection.flatMap { arc.indices.contains($0) ? $0 : nil }
    }

    private var arcSummary: String {
        guard let first = arc.first, let last = arc.last else {
            return "No holes scored yet."
        }
        return "Round chart across \(arc.count) holes, from \(RecapFormat.vsPar(first.toPar)) at hole \(first.hole) to \(RecapFormat.vsPar(last.toPar)) at hole \(last.hole)."
    }

    /// Tangents for a monotone cubic in x (the web's curve).
    private func monotoneSlopes(_ p: [CGPoint]) -> [CGFloat] {
        guard p.count > 1 else { return p.map { _ in 0 } }
        let secants = (0 ..< p.count - 1).map { (p[$0 + 1].y - p[$0].y) / max(p[$0 + 1].x - p[$0].x, 0.001) }
        guard p.count > 2 else { return [secants[0], secants[0]] }
        var slopes = [CGFloat](repeating: 0, count: p.count)
        for i in 1 ..< p.count - 1 {
            let a = secants[i - 1]
            let b = secants[i]
            if a * b > 0 {
                slopes[i] = (a > 0 ? 2 : -2) * min(abs(a), abs(b), abs(a + b) / 4)
            }
        }
        slopes[0] = (3 * secants[0] - slopes[1]) / 2
        slopes[p.count - 1] = (3 * secants[p.count - 2] - slopes[p.count - 2]) / 2
        return slopes
    }

    /// The curve from one marker to another, so a highlight lies
    /// exactly on the base line.
    private func addCurve(_ p: [CGPoint], _ m: [CGFloat], _ range: ClosedRange<Int>, to path: inout Path) {
        let lower = max(range.lowerBound, 0)
        let upper = min(range.upperBound, p.count - 1)
        guard upper > lower else { return }
        path.move(to: p[lower])
        for i in lower ..< upper {
            let third = (p[i + 1].x - p[i].x) / 3
            path.addCurve(
                to: p[i + 1],
                control1: CGPoint(x: p[i].x + third, y: p[i].y + m[i] * third),
                control2: CGPoint(x: p[i + 1].x - third, y: p[i + 1].y - m[i + 1] * third)
            )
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
            return (CGFloat(index) / CGFloat(arc.count - 1)) * (size.width - 16) + 8
        }

        func y(for value: Int) -> CGFloat {
            let low = Double(min(arc.map(\.toPar).min() ?? 0, 0))
            let high = Double(max(arc.map(\.toPar).max() ?? 0, 0))
            // A minimum span keeps a quiet round looking quiet.
            let span = max(high - low, 4)
            let inset: CGFloat = 10
            return inset + CGFloat((high - Double(value)) / span) * (size.height - inset * 2)
        }

        func index(forX x: CGFloat) -> Int? {
            guard !arc.isEmpty else { return nil }
            guard arc.count > 1 else { return 0 }
            let fraction = (x - 8) / (size.width - 16)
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
