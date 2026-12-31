//
//  MatchCardView.swift
//  Sticks
//
//  Slice 11: status-aware home-feed match cards. The whole card is the
//  tap target. LIVE cards carry per-player stat rows, the solid-fill
//  hole dot row, and momentum chips; UPCOMING cards show a countdown
//  pill and compact player rows; FINAL cards get the gold winner band
//  and a recap footer.
//
//  TO PAR here is GROSS to par through played holes (deliberate v1
//  simplification — net arrives with the match-detail parity slice).
//

import SwiftUI
import UIKit

struct MatchCardView: View {
    let match: MatchSummary
    /// Home feed only: live rows get a tappable "+ PICK" chip that places
    /// the caller's crowd pick without leaving the card. Off elsewhere,
    /// where the whole card is a NavigationLink and nested taps wouldn't
    /// land.
    var showsPicks: Bool = false

    private var pickStore: RoundPickStore { .shared }

    @State private var pickError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            // Slice 48: live-odds marquee, LIVE/UPCOMING only — bleeds to
            // the card edges by cancelling the card's 16pt padding.
            if match.status != .completed, !match.tickerItems.isEmpty {
                MatchTickerView(items: match.tickerItems)
                    .padding(.horizontal, -16)
            }

            switch match.status {
            case .inProgress:
                livePlayerBlocks
            case .upcoming:
                if showsUpcomingOdds {
                    upcomingOddsRows
                } else {
                    compactRows(showsToPar: false)
                }
            case .completed:
                finalBody
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                .stroke(
                    match.status == .inProgress
                        ? Color.sticksGreen.opacity(0.4)
                        : Color.sticksHairline,
                    lineWidth: 1
                )
        )
        // Adopt the server's market state whenever a payload carries it,
        // so a pick placed on another device (or the match page) shows.
        .onAppear { pickStore.adopt(from: match) }
        .onChange(of: match) { _, updated in pickStore.adopt(from: updated) }
        .alert(
            "Couldn't place that pick",
            isPresented: Binding(
                get: { pickError != nil },
                set: { if !$0 { pickError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(pickError ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                (
                    Text(match.courseName)
                        .foregroundStyle(Color.sticksInk)
                    + Text(" · \(nineSuffix)")
                        .foregroundStyle(Color.sticksMuted)
                )
                .font(SticksFont.display(16))
                .lineLimit(1)

                metaLine
            }

            Spacer(minLength: 8)

            statusPill
        }
    }

    /// "· 18" / "· Front 9" / "· Back 9" (9 holes starting on 10 = Back 9).
    private var nineSuffix: String {
        guard match.holes == 9 else { return "\(match.holes)" }
        return match.startingHole == 10 ? "Back 9" : "Front 9"
    }

    /// "SAT 8:44 AM", plus "· HOLE 7 NEXT · P4" on live cards with the
    /// hole part in accent.
    private var metaLine: some View {
        var line = Text(Self.dateText(for: match))
            .foregroundStyle(Color.sticksMuted)
        if match.status == .inProgress {
            let index = match.nextHoleIndex
            line = line
                + Text(" · HOLE \(match.holeNumber(at: index)) NEXT")
                    .foregroundStyle(Color.sticksGreen)
                + Text(" · P\(match.par(at: index))")
                    .foregroundStyle(Color.sticksMuted)
        }
        return line
            .font(SticksFont.mono(10))
            .kerning(0.8)
            .textCase(.uppercase)
            .lineLimit(1)
    }

    private static func dateText(for match: MatchSummary) -> String {
        let date = match.status == .completed
            ? (match.completedAt ?? match.scheduledAt)
            : match.scheduledAt
        return dateFormatter.string(from: date).uppercased()
    }

    /// Built once: DateFormatter is expensive and this runs per card
    /// per render.
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE, MMM d · h:mm a"
        return formatter
    }()

    // MARK: - Status pill

    @ViewBuilder private var statusPill: some View {
        switch match.status {
        case .inProgress:
            CardPill(fill: .sticksGreen) {
                HStack(spacing: 5) {
                    CardPulsingDot()
                    Text("LIVE")
                }
            }
        case .completed:
            CardPill(fill: .sticksGold, borderOpacity: 0.4) {
                Text("FINAL")
            }
        case .upcoming:
            // Ticks at the displayed granularity (minutes), on minute
            // boundaries — never faster. The accessibility label is a
            // coarse relative phrase, computed once per render and
            // deliberately not ticked: stable for a reader, and no
            // absolute clock time to get wrong — the app has no
            // per-course timezone to print one from.
            TimelineView(.everyMinute) { context in
                CardPill(
                    fill: Color(red: 14 / 255, green: 165 / 255, blue: 233 / 255),
                    text: Color(red: 2 / 255, green: 132 / 255, blue: 199 / 255),
                    borderOpacity: 0.4
                ) {
                    Text(Self.countdownText(to: match.scheduledAt, now: context.date))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.teeTimeLabel(for: match.scheduledAt, now: .now))
        }
    }

    /// "Tees off in about 3 hours." — a relative phrase, not an absolute
    /// time. Rounds carry no per-course timezone (about a thousand
    /// courses, none with coordinates to derive one from), so a printed
    /// clock time could read wrong to someone in another zone; a coarse
    /// relative figure is true from anywhere and stale only harmlessly.
    private static func teeTimeLabel(for date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        if seconds < 60 { return "Tees off now." }
        let minutes = Int(seconds / 60)
        if minutes < 60 {
            return "Tees off in about \(minutes) minute\(minutes == 1 ? "" : "s")."
        }
        // "About" rounds, so 2h58m reads "about 3 hours".
        let hours = Int((Double(minutes) / 60).rounded())
        if hours < 24 {
            return "Tees off in about \(hours) hour\(hours == 1 ? "" : "s")."
        }
        let days = Int((Double(hours) / 24).rounded())
        return "Tees off in about \(days) day\(days == 1 ? "" : "s")."
    }

    /// "IN 2H 14M" / "IN 3D 2H" / "NOW".
    private static func countdownText(to date: Date, now: Date) -> String {
        let seconds = date.timeIntervalSince(now)
        guard seconds >= 60 else { return "NOW" }
        let minutes = Int(seconds / 60)
        let days = minutes / (60 * 24)
        let hours = (minutes % (60 * 24)) / 60
        if days > 0 { return "IN \(days)D \(hours)H" }
        if hours > 0 { return "IN \(hours)H \(minutes % 60)M" }
        return "IN \(minutes)M"
    }

    // MARK: - LIVE player blocks

    private var livePlayerBlocks: some View {
        let showsWin = !match.probabilities.isEmpty && match.players.count > 1
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(match.players.enumerated()), id: \.element.id) { position, player in
                if position > 0 {
                    Rectangle()
                        .fill(Color.sticksHairline)
                        .frame(height: 1)
                }
                LivePlayerBlock(
                    match: match,
                    player: player,
                    showsWin: showsWin,
                    showsPick: showsPicks && match.isMarketOpen && match.players.count > 1,
                    pickError: $pickError
                )
            }
        }
    }

    // MARK: - UPCOMING odds rows

    /// Priced upcoming round: the server sent win probabilities for a
    /// field of two or more, so the card mirrors the web's pre-round
    /// market — % plus a player-colored win bar per row.
    private var showsUpcomingOdds: Bool {
        !match.probabilities.isEmpty && match.players.count > 1
    }

    private var upcomingOddsRows: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(match.players.enumerated()), id: \.element.id) { index, player in
                UpcomingOddsRow(
                    player: player,
                    probability: match.probabilities[player.id],
                    color: MarketPalette.color(index)
                )
            }
        }
    }

    // MARK: - Compact rows (upcoming + final)

    private func compactRows(showsToPar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(match.players) { player in
                HStack(spacing: 10) {
                    PlayerAvatar(player: player, size: 24)

                    Text(player.displayName)
                        .font(SticksFont.sans(14, weight: .medium))
                        .foregroundStyle(Color.sticksInk)
                        .lineLimit(1)

                    if let handicap = player.handicap {
                        Text("Handicap \(handicap, specifier: "%.1f")")
                            .font(SticksFont.mono(10))
                            .foregroundStyle(Color.sticksMuted)
                    }

                    Spacer()

                    if showsToPar {
                        ToParText(diff: MatchCardMath.grossToPar(for: player, in: match), size: 13)
                    }
                }
            }
        }
    }

    // MARK: - FINAL body

    // Mirrors the web's past-round card: winner band, then a full block
    // per player — rank, identity, TO PAR, the hole-by-hole score chips,
    // and FRONT/BACK/TOTAL summary pills.
    @ViewBuilder private var finalBody: some View {
        // Solo rounds show no winner. A shared rank 1 reads as a tie.
        if match.players.count > 1 {
            let winners = MatchCardMath.winners(of: match)
            if winners.count == 1, let winner = winners.first {
                WinnerBand(
                    label: "WINNER",
                    name: winner.displayName,
                    diff: MatchCardMath.grossToPar(for: winner, in: match)
                )
            } else if winners.count > 1 {
                WinnerBand(
                    label: "TIED",
                    name: "Tied \u{2014} " + MatchCardMath.tiedNames(winners.map(\.displayName)),
                    diff: MatchCardMath.grossToPar(for: winners[0], in: match)
                )
            }
        }

        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(match.players.enumerated()), id: \.element.id) { position, player in
                if position > 0 {
                    Rectangle()
                        .fill(Color.sticksHairline)
                        .frame(height: 1)
                }
                FinalPlayerBlock(
                    match: match,
                    player: player,
                    rank: match.players.count > 1
                        ? MatchCardMath.position(of: player, in: match)
                        : nil
                )
            }
        }

        Rectangle()
            .fill(Color.sticksHairline)
            .frame(height: 1)

        HStack {
            Text("\(match.holes) HOLES")
            Spacer()
            Text("RECAP →")
        }
        .font(SticksFont.mono(10))
        .kerning(0.8)
        .foregroundStyle(Color.sticksMuted)
    }
}

// MARK: - Upcoming odds row

/// One player on a priced UPCOMING card: identity line with the win %
/// right-aligned, and a full-width win bar in the player's market color
/// that fills in on appear.
private struct UpcomingOddsRow: View {
    let player: MatchPlayerSummary
    /// 0..1 win probability — nil renders an em dash and an empty track.
    let probability: Double?
    let color: Color

    @State private var hasAppeared = false

    private var fraction: Double {
        min(max(probability ?? 0, 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                PlayerAvatar(player: player, size: 26, ringWidth: 2)

                Text(player.displayName)
                    .font(SticksFont.sans(14, weight: .medium))
                    .foregroundStyle(Color.sticksInk)
                    .lineLimit(1)

                if let handicap = player.handicap {
                    Text("Handicap \(MatchCardMath.handicapText(handicap))")
                        .font(SticksFont.mono(10))
                        .foregroundStyle(Color.sticksMuted)
                        .layoutPriority(-1)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 5) {
                    Circle()
                        .fill(color)
                        .frame(width: 5, height: 5)
                    Text(percentText)
                        .font(SticksFont.display(17, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(Color.sticksInk)
                }
                .fixedSize()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.sticksPanel2)
                    Capsule()
                        .fill(color)
                        .frame(
                            width: probability == nil
                                ? 0
                                : max(geo.size.width * (hasAppeared ? fraction : 0), 4)
                        )
                }
            }
            .frame(height: 5)
            .animation(.easeOut(duration: 0.55), value: hasAppeared)
            .animation(.easeOut(duration: 0.35), value: fraction)
            .onAppear { hasAppeared = true }
            .accessibilityElement()
            .accessibilityLabel("\(player.displayName) win chance")
            .accessibilityValue(percentText)
        }
    }

    private var percentText: String {
        guard let probability else { return "—" }
        return "\(Int((probability * 100).rounded()))%"
    }
}

// MARK: - Live player block

private struct LivePlayerBlock: View {
    let match: MatchSummary
    let player: MatchPlayerSummary
    let showsWin: Bool
    var showsPick: Bool = false
    @Binding var pickError: String?

    var body: some View {
        let holesPlayed = player.scoresByHole.count

        VStack(alignment: .leading, spacing: 9) {
            identityRow
            HoleDotRow(match: match, player: player)
            if holesPlayed > 0 {
                progressRow(holesPlayed: holesPlayed)
            }
        }
    }

    private var identityRow: some View {
        HStack(spacing: 10) {
            PlayerAvatar(player: player, size: 24, ringWidth: 2)

            Text(player.displayName)
                .font(SticksFont.sans(14, weight: .medium))
                .foregroundStyle(Color.sticksInk)
                .lineLimit(1)

            if let handicap = player.handicap {
                Text("Handicap \(MatchCardMath.handicapText(handicap))")
                    .font(SticksFont.mono(10))
                    .foregroundStyle(Color.sticksMuted)
                    .layoutPriority(-1)
                    .lineLimit(1)
            }

            if showsPick {
                PickChip(match: match, player: player, pickError: $pickError)
            }

            Spacer(minLength: 6)

            statPair(label: "TO PAR") {
                ToParText(diff: MatchCardMath.grossToPar(for: player, in: match), size: 14)
            }

            if showsWin {
                statPair(label: "WIN") {
                    Text(winText)
                        .font(SticksFont.display(13, weight: .bold))
                        .foregroundStyle(Color.sticksInk)
                }
            }
        }
    }

    private var winText: String {
        guard let probability = match.probabilities[player.id] else { return "—" }
        return "\(Int((probability * 100).rounded()))%"
    }

    private func statPair<Content: View>(
        label: String,
        @ViewBuilder value: () -> Content
    ) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(label)
                .font(SticksFont.mono(9))
                .kerning(0.7)
                .foregroundStyle(Color.sticksMuted.opacity(0.75))
            value()
        }
    }

    private func thruPill(holesPlayed: Int) -> some View {
        Text("THRU \(holesPlayed) OF \(match.holes)")
            .font(SticksFont.mono(10))
            .kerning(0.8)
            .foregroundStyle(Color.sticksMuted)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.sticksPanel2)
            .clipShape(.capsule)
    }

    private func progressRow(holesPlayed: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    thruPill(holesPlayed: holesPlayed)
                    NineSummaryPill(match: match, player: player, holesPlayed: holesPlayed)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 6) {
                    thruPill(holesPlayed: holesPlayed)
                    NineSummaryPill(match: match, player: player, holesPlayed: holesPlayed)
                }
            }

            if let chip = MatchCardMath.momentumChip(for: player, in: match) {
                Text("\(chip.emoji) \(chip.label)")
                    .font(SticksFont.mono(10))
                    .kerning(0.8)
                    .foregroundStyle(chip.color)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(chip.color.opacity(0.1))
                    .clipShape(.capsule)
                    .overlay(
                        Capsule().stroke(chip.color.opacity(0.3), lineWidth: 1)
                    )
            }
        }
    }
}

// MARK: - Pick chip

/// "+ PICK" on a live home card — places the caller's crowd pick for this
/// player without opening the match, and reads "PICKED" once it's theirs
/// (tap again to withdraw). Optimistic: the chip flips instantly and the
/// store reverts it if the server refuses.
private struct PickChip: View {
    let match: MatchSummary
    let player: MatchPlayerSummary
    @Binding var pickError: String?

    private var store: RoundPickStore { .shared }

    private var isMine: Bool { store.pick(for: match.id) == player.id }
    private var isPending: Bool { store.isPending(matchId: match.id, playerId: player.id) }

    var body: some View {
        Button(action: place) {
            HStack(spacing: 4) {
                if isPending {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(isMine ? Color.sticksGreen : Color.sticksMuted)
                } else {
                    Image(systemName: isMine ? "checkmark" : "plus")
                        .font(.system(size: 8, weight: .bold))
                }
                Text(isMine ? "PICKED" : "PICK")
            }
            .font(SticksFont.mono(9))
            .kerning(0.8)
            .foregroundStyle(isMine ? Color.sticksGreen : Color.sticksMuted)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(isMine ? Color.sticksGreen.opacity(0.1) : Color.sticksPanel2)
            .clipShape(.capsule)
            .overlay(
                Capsule().stroke(
                    isMine ? Color.sticksGreen.opacity(0.55) : Color.sticksHairline,
                    lineWidth: 1
                )
            )
            .contentShape(.capsule)
        }
        .buttonStyle(PickChipButtonStyle())
        .disabled(store.isBusy(matchId: match.id))
        .animation(.easeOut(duration: 0.18), value: isMine)
        .accessibilityLabel(
            isMine
                ? "Withdraw your pick on \(player.displayName)"
                : "Pick \(player.displayName) to win"
        )
        .accessibilityAddTraits(isMine ? [.isSelected] : [])
    }

    private func place() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            do {
                try await store.toggle(playerId: player.id, matchId: match.id)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch let error as APIError {
                pickError = error.message
            } catch {
                pickError = "Can't reach Sticks. Check your connection and try again."
            }
        }
    }
}

private struct PickChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Final player block

/// One player on a FINAL card, matching the web's past-round layout:
/// rank · avatar · name · hcp with TO PAR right-aligned, the solid-fill
/// hole chip row, and FRONT/BACK/TOTAL + per-nine to-par pills below.
private struct FinalPlayerBlock: View {
    let match: MatchSummary
    let player: MatchPlayerSummary
    /// 1-based standing (net in net modes) — nil for solo rounds.
    let rank: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            identityRow
            HoleDotRow(match: match, player: player, showsInPlay: false)
            summaryPills
        }
    }

    private var identityRow: some View {
        HStack(spacing: 10) {
            if let rank {
                Text("\(rank)")
                    .font(SticksFont.mono(12))
                    .foregroundStyle(Color.sticksMuted)
                    .frame(width: 12, alignment: .center)
            }

            PlayerAvatar(player: player, size: 24, ringWidth: 2)

            Text(player.displayName)
                .font(SticksFont.sans(14, weight: .medium))
                .foregroundStyle(Color.sticksInk)
                .lineLimit(1)

            if MatchCardMath.isEffectivelyTied(player, in: match), rank != nil {
                Text("Tie")
                    .font(SticksFont.mono(8))
                    .kerning(0.6)
                    .foregroundStyle(Color.sticksGold)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.sticksGold.opacity(0.1))
                    .clipShape(.capsule)
                    .overlay(
                        Capsule().stroke(Color.sticksGold.opacity(0.3), lineWidth: 1)
                    )
            }

            if let handicap = player.handicap {
                Text("Handicap \(handicap, specifier: "%.1f")")
                    .font(SticksFont.mono(10))
                    .foregroundStyle(Color.sticksMuted)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text("TO PAR")
                    .font(SticksFont.mono(9))
                    .kerning(0.7)
                    .foregroundStyle(Color.sticksMuted.opacity(0.75))
                ToParText(diff: MatchCardMath.grossToPar(for: player, in: match), size: 14)
            }
        }
    }

    // MARK: Summary pills

    /// The full "FRONT 9 / BACK 9 / TOTAL" wording, always — when
    /// both pills won't sit side by side they stack (the web layout),
    /// they never shrink to F9/B9/TOT.
    private var summaryPills: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                totalsPill
                ninesToParPill
            }
            VStack(alignment: .leading, spacing: 6) {
                totalsPill
                ninesToParPill
            }
        }
    }

    private var frontStrokes: Int? { MatchCardMath.strokes(for: player, holes: 1 ... 9) }
    private var backStrokes: Int? { MatchCardMath.strokes(for: player, holes: 10 ... 18) }

    private var totalStrokes: Int? {
        switch (frontStrokes, backStrokes) {
        case (nil, nil): nil
        case (let front, let back): (front ?? 0) + (back ?? 0)
        }
    }

    /// "FRONT 9 44 · BACK 9 40 · TOTAL 84" — 9-hole rounds collapse to
    /// just the total.
    private var totalsPill: some View {
        var parts: [Text] = []
        if match.holes > 9 {
            parts.append(segment(label: "FRONT 9", value: frontStrokes))
            parts.append(segment(label: "BACK 9", value: backStrokes))
        }
        parts.append(segment(label: "TOTAL", value: totalStrokes))

        let separator = Text(" · ").foregroundStyle(Color.sticksMuted.opacity(0.6))
        return pill(parts.dropFirst().reduce(parts[0]) { $0 + separator + $1 })
    }

    /// "FRONT +8 | BACK +6" — colored per-nine to par, 18-hole only.
    @ViewBuilder private var ninesToParPill: some View {
        if match.holes > 9 {
            let front = MatchCardMath.toPar(for: player, holes: 1 ... 9, in: match)
            let back = MatchCardMath.toPar(for: player, holes: 10 ... 18, in: match)
            pill(
                Text("FRONT ").foregroundStyle(Color.sticksMuted)
                    + coloredToPar(front)
                    + Text(" | ").foregroundStyle(Color.sticksMuted.opacity(0.6))
                    + Text("BACK ").foregroundStyle(Color.sticksMuted)
                    + coloredToPar(back)
            )
        }
    }

    private func segment(label: String, value: Int?) -> Text {
        Text("\(label) ").foregroundStyle(Color.sticksMuted)
            + Text(value.map(String.init) ?? "—")
                .fontWeight(value == nil ? .regular : .semibold)
                .foregroundStyle(value == nil ? Color.sticksMuted : Color.sticksInk)
    }

    private func coloredToPar(_ diff: Int?) -> Text {
        let color: Color = {
            guard let diff, diff != 0 else { return .sticksMuted }
            return diff < 0 ? .sticksGreen : .sticksError
        }()
        return Text(MatchCardMath.toParLabel(diff))
            .fontWeight(.semibold)
            .foregroundStyle(color)
    }

    private func pill(_ content: Text) -> some View {
        content
            .font(SticksFont.mono(10))
            .kerning(0.6)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .overlay(
                Capsule().stroke(Color.sticksHairline, lineWidth: 1)
            )
    }
}

// MARK: - Nine summary pill

/// "FRONT 9 39 · BACK 9 — · TOTAL 39 (9h)" — mirrors the web's live-card
/// summary. 9-hole rounds collapse to just "TOTAL n (mh)". The labels
/// are always spelled out; callers stack this pill onto its own line
/// when it won't fit beside its neighbours.
private struct NineSummaryPill: View {
    let match: MatchSummary
    let player: MatchPlayerSummary
    let holesPlayed: Int

    var body: some View {
        pill(text)
    }

    private func pill(_ content: Text) -> some View {
        content
            .font(SticksFont.mono(10))
            .kerning(0.6)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.sticksPanel2)
            .clipShape(.capsule)
    }

    private var frontTotal: Int? { MatchCardMath.strokes(for: player, holes: 1 ... 9) }
    private var backTotal: Int? { MatchCardMath.strokes(for: player, holes: 10 ... 18) }

    private var roundTotal: Int? {
        switch (frontTotal, backTotal) {
        case (nil, nil): nil
        case (let front, let back): (front ?? 0) + (back ?? 0)
        }
    }

    private var text: Text {
        var parts: [Text] = []
        // 18-hole rounds get the nine splits; 9-hole rounds just the total.
        if match.holes > 9 {
            parts.append(segment(label: "FRONT 9", value: frontTotal))
            parts.append(segment(label: "BACK 9", value: backTotal))
        }
        parts.append(
            segment(label: "TOTAL", value: roundTotal)
                + Text(" (\(holesPlayed)h)").foregroundStyle(Color.sticksMuted)
        )

        let separator = Text(" · ").foregroundStyle(Color.sticksMuted.opacity(0.6))
        return parts.dropFirst().reduce(parts[0]) { $0 + separator + $1 }
    }

    private func segment(label: String, value: Int?) -> Text {
        Text("\(label) ").foregroundStyle(Color.sticksMuted)
            + Text(value.map(String.init) ?? "—")
                .fontWeight(value == nil ? .regular : .semibold)
                .foregroundStyle(value == nil ? Color.sticksMuted : Color.sticksInk)
    }
}

// MARK: - Hole dot row

/// One square per hole, 9 + "|" + 9 for 18. This is where the
/// solid-fill score language lives (NOT the detail-grid outline style).
private struct HoleDotRow: View {
    let match: MatchSummary
    let player: MatchPlayerSummary
    /// Dashed accent on the hole in play — off for FINAL cards, where an
    /// unscored hole is just a gap, not "up next".
    var showsInPlay: Bool = true

    var body: some View {
        HStack(spacing: 3) {
            group(indices: 0 ..< min(9, match.holes))
            if match.holes > 9 {
                Text("|")
                    .font(SticksFont.mono(9))
                    .foregroundStyle(Color.sticksHairline)
                group(indices: 9 ..< match.holes)
            }
        }
    }

    private func group(indices: Range<Int>) -> some View {
        ForEach(indices, id: \.self) { index in
            dot(at: index)
        }
    }

    @ViewBuilder private func dot(at index: Int) -> some View {
        let hole = match.holeNumber(at: index)
        let score = player.scoresByHole[hole]

        Group {
            if let score {
                scoredDot(score: score, par: match.par(at: index))
            } else if showsInPlay, index == match.nextHoleIndex {
                // Hole currently in play: dashed accent, no number.
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.sticksGreen.opacity(0.08))
                    .strokeBorder(
                        Color.sticksGreen,
                        style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                    )
            } else {
                // Unplayed: outline only, empty.
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.sticksHairline, lineWidth: 1)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 17)
    }

    private func scoredDot(score: Int, par: Int) -> some View {
        let style = ScoreStyle.forScore(score, par: par)
        return RoundedRectangle(cornerRadius: 3)
            .fill(style.fill)
            .strokeBorder(style.border, lineWidth: 1)
            .overlay(
                Text("\(score)")
                    .font(SticksFont.mono(8.5))
                    .foregroundStyle(style.text)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke((style.ring ?? .clear).opacity(0.45), lineWidth: 1.5)
                    .padding(-1.5)
            )
    }
}

// MARK: - Winner band

private struct WinnerBand: View {
    let label: String
    let name: String
    let diff: Int?

    var body: some View {
        ZStack {
            HStack {
                Text(label)
                    .font(SticksFont.mono(10, weight: .medium))
                    .kerning(1)
                Spacer()
                Text(MatchCardMath.toParLabel(diff))
                    .font(SticksFont.mono(13))
            }
            .foregroundStyle(Color.sticksGold)

            Text(name)
                .font(SticksFont.sans(14, weight: .semibold))
                .foregroundStyle(Color.sticksInk)
                .lineLimit(1)
                .padding(.horizontal, 66)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.sticksGold.opacity(0.06))
        .clipShape(.rect(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.sticksGold.opacity(0.3), lineWidth: 1)
        )
    }
}

// MARK: - Shared pieces

/// Avatar bubble — photo from avatarUrl, else initials on a seat-colored
/// circle. Optional seat-color ring for the live identity row.
private struct PlayerAvatar: View {
    let player: MatchPlayerSummary
    let size: CGFloat
    var ringWidth: CGFloat = 0

    var body: some View {
        Group {
            if let urlString = player.avatarUrl, let url = URL(string: urlString) {
                RemoteAvatarImage(url: url) {
                    initialsBubble
                }
            } else {
                initialsBubble
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .overlay(
            Circle().stroke(
                ringWidth > 0 ? seatColor : .clear,
                lineWidth: ringWidth
            )
        )
    }

    private var initialsBubble: some View {
        ZStack {
            seatColor
            Text(initials)
                .font(SticksFont.label(size * 0.4, weight: .bold))
                .foregroundStyle(Color.sticksCream)
        }
    }

    private var initials: String {
        let parts = player.displayName.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first.map(String.init) }
        return letters.isEmpty ? "?" : letters.joined().uppercased()
    }

    private var seatColor: Color {
        MatchCardMath.seatColor(player.seat)
    }
}

/// Gross to-par value — accent negative / danger positive / mute even.
private struct ToParText: View {
    let diff: Int?
    let size: CGFloat

    var body: some View {
        Text(MatchCardMath.toParLabel(diff))
            .font(SticksFont.mono(size))
            .foregroundStyle(color)
    }

    private var color: Color {
        guard let diff, diff != 0 else { return .sticksMuted }
        return diff < 0 ? .sticksGreen : .sticksError
    }
}

/// Status pill shell shared by LIVE / FINAL / countdown variants.
private struct CardPill<Content: View>: View {
    let fill: Color
    var text: Color?
    var borderOpacity: Double = 0.3
    @ViewBuilder let content: Content

    var body: some View {
        content
            .font(SticksFont.mono(10))
            .kerning(1)
            .textCase(.uppercase)
            .foregroundStyle(text ?? fill)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(fill.opacity(0.1))
            .clipShape(.capsule)
            .overlay(
                Capsule().stroke(fill.opacity(borderOpacity), lineWidth: 1)
            )
    }
}

private struct CardPulsingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    var body: some View {
        Circle()
            .fill(Color.sticksGreen)
            .frame(width: 6, height: 6)
            .opacity(isPulsing ? 0.35 : 1)
            .task {
                // Pulse a few times on appear, then hold at full opacity:
                // an endless animation never lets the UI go idle, which
                // churns accessibility tooling and motion-sensitive users.
                guard !reduceMotion else { return }
                for _ in 0..<6 {
                    withAnimation(.easeInOut(duration: 0.9)) { isPulsing.toggle() }
                    try? await Task.sleep(nanoseconds: 900_000_000)
                }
            }
            // Decorative — hidden from VoiceOver.
            .accessibilityHidden(true)
    }
}

// MARK: - Card math

/// Pure helpers shared by the card's sub-views.
nonisolated enum MatchCardMath {
    struct MomentumChip {
        let emoji: String
        let label: String
        let color: Color
    }

    /// GROSS strokes over/under par through the player's scored holes.
    /// nil when the player has no scores yet.
    static func grossToPar(for player: MatchPlayerSummary, in match: MatchSummary) -> Int? {
        var diff = 0
        var played = 0
        for index in 0 ..< match.holes {
            guard let score = player.scoresByHole[match.holeNumber(at: index)] else { continue }
            diff += score - match.par(at: index)
            played += 1
        }
        return played > 0 ? diff : nil
    }

    /// Sum of the player's strokes on the given ABSOLUTE hole numbers —
    /// nil when none of those holes are scored yet.
    static func strokes(for player: MatchPlayerSummary, holes: ClosedRange<Int>) -> Int? {
        let scored = holes.compactMap { player.scoresByHole[$0] }
        return scored.isEmpty ? nil : scored.reduce(0, +)
    }

    /// "12" for whole-number handicaps, "8.4" otherwise.
    static func handicapText(_ handicap: Double) -> String {
        handicap.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(handicap))
            : String(format: "%.1f", handicap)
    }

    /// "-2" / "+3" / "E" / "—".
    static func toParLabel(_ diff: Int?) -> String {
        guard let diff else { return "—" }
        if diff == 0 { return "E" }
        return diff > 0 ? "+\(diff)" : "\(diff)"
    }

    /// GROSS Σ(strokes − par) restricted to the given ABSOLUTE hole
    /// numbers — nil when none of those holes are scored.
    static func toPar(
        for player: MatchPlayerSummary,
        holes range: ClosedRange<Int>,
        in match: MatchSummary
    ) -> Int? {
        var diff = 0
        var played = 0
        for index in 0 ..< match.holes {
            let hole = match.holeNumber(at: index)
            guard range.contains(hole),
                  let score = player.scoresByHole[hole] else { continue }
            diff += score - match.par(at: index)
            played += 1
        }
        return played > 0 ? diff : nil
    }

    /// True for any scoring mode other than GROSS — matches
    /// MatchDetailMath.isNetMode, so cards rank like the detail screen.
    static func isNetMode(_ match: MatchSummary) -> Bool {
        match.scoringMode.uppercased() != "GROSS"
    }

    /// NET = gross-to-par minus the strokes actually received on the
    /// holes played so far — the same per-hole allocation sum as
    /// MatchDetailMath.netToPar (slice 77), via the shared helper.
    static func netToPar(for player: MatchPlayerSummary, in match: MatchSummary) -> Double? {
        if let netTotal = player.netTotal {
            var parSum = 0
            var played = false
            for index in 0 ..< match.holes
            where player.scoresByHole[match.holeNumber(at: index)] != nil {
                parSum += match.par(at: index)
                played = true
            }
            if played { return netTotal - Double(parSum) }
        }
        guard match.holes > 0,
              let gross = grossToPar(for: player, in: match) else { return nil }
        let handicap = player.handicap ?? 0
        var received = 0
        for index in 0 ..< match.holes
        where player.scoresByHole[match.holeNumber(at: index)] != nil {
            received += MatchDetailMath.strokesReceived(
                handicap: handicap,
                at: index,
                holes: match.holes,
                strokeIndex: match.strokeIndex
            )
        }
        return Double(gross - received)
    }

    /// Ranking metric — net in net modes, gross otherwise; no scores
    /// ranks as even (0). Mirrors the web/detail standings.
    static func rankMetric(for player: MatchPlayerSummary, in match: MatchSummary) -> Double {
        if isNetMode(match) {
            return netToPar(for: player, in: match) ?? 0
        }
        return Double(grossToPar(for: player, in: match) ?? 0)
    }

    /// Display position. Server rank wins when sent: ties share it
    /// (never renumbered) and 0 = unfinished gets no position.
    /// Legacy local computation only when the server sent no rank.
    static func position(of player: MatchPlayerSummary, in match: MatchSummary) -> Int? {
        if let rank = player.rank { return rank > 0 ? rank : nil }
        let mine = rankMetric(for: player, in: match)
        let better = match.players.filter { rankMetric(for: $0, in: match) < mine - 0.000001 }.count
        return better + 1
    }

    /// Winner(s) of a completed match — every rank-1 player under the
    /// server's competition ranking (two or more on a tie). Falls back
    /// to the legacy best-metric scorers when no server rank was sent.
    /// Empty when nobody has a score.
    static func winners(of match: MatchSummary) -> [MatchPlayerSummary] {
        if match.players.contains(where: { $0.rank != nil }) {
            return match.players.filter { $0.rank == 1 }
        }
        let scored = match.players.filter { grossToPar(for: $0, in: match) != nil }
        guard let best = scored.map({ rankMetric(for: $0, in: match) }).min() else { return [] }
        return scored.filter { abs(rankMetric(for: $0, in: match) - best) < 0.000001 }
    }

    /// Whether to badge this player as tied. Server `isTied` when a
    /// server rank was sent; otherwise (legacy payloads) computed: a
    /// scored player sharing the mode's metric with another player.
    static func isEffectivelyTied(_ player: MatchPlayerSummary, in match: MatchSummary) -> Bool {
        if player.rank != nil { return player.isTied }
        guard grossToPar(for: player, in: match) != nil else { return false }
        let mine = rankMetric(for: player, in: match)
        return match.players.contains {
            $0.id != player.id
                && grossToPar(for: $0, in: match) != nil
                && abs(rankMetric(for: $0, in: match) - mine) < 0.000001
        }
    }

    /// "Brett & Hunnam" / "A, B & C" for the tied-winners band.
    static func tiedNames(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return names[0] + " & " + names[1]
        default:
            return names.dropLast().joined(separator: ", ") + " & " + (names.last ?? "")
        }
    }

    /// ONE momentum chip when earned, in priority order:
    /// eagle on last hole → 3+ birdies → birdie on last hole → cold streak.
    ///
    /// "Last" means last PLAYED, not highest-numbered (slice 79). A group
    /// teeing off hole 10 reads 16-17-18 as their *first* three holes, so
    /// scoring them in hole order made the chip describe two hours ago.
    static func momentumChip(for player: MatchPlayerSummary, in match: MatchSummary) -> MomentumChip? {
        // Scored holes oldest-played first: (hole number, strokes − par).
        let scored: [(hole: Int, diff: Int)] = MatchDetailMath
            .holesInPlayOrder(scoreOrder: player.scoreOrder, scoresByHole: player.scoresByHole)
            .compactMap { hole in
                guard let index = match.roundIndex(ofHole: hole),
                      let score = player.scoresByHole[hole] else { return nil }
                return (hole, score - match.par(at: index))
            }
        guard let last = scored.last else { return nil }

        if last.diff <= -2 {
            return MomentumChip(emoji: "🦅", label: "EAGLE ON \(last.hole)", color: .sticksGold)
        }
        let birdieCount = scored.filter { $0.diff <= -1 }.count
        if birdieCount >= 3 {
            return MomentumChip(emoji: "🔥", label: "\(birdieCount) BIRDIES", color: .sticksGreen)
        }
        if last.diff == -1 {
            return MomentumChip(emoji: "🐥", label: "BIRDIE ON \(last.hole)", color: .sticksGreen)
        }
        let lastThree = scored.suffix(3)
        let coldSum = lastThree.reduce(0) { $0 + $1.diff }
        if lastThree.count == 3, coldSum >= 4 {
            return MomentumChip(emoji: "❄️", label: "+\(coldSum) · LAST 3", color: .sticksError)
        }
        return nil
    }

    /// Seat-colored avatar fallbacks — green/gold/blue/red rotation.
    static func seatColor(_ seat: Int?) -> Color {
        switch ((seat ?? 1) - 1) % 4 {
        case 0: .sticksGreen
        case 1: .sticksGold
        case 2: Color(red: 2 / 255, green: 132 / 255, blue: 199 / 255)
        default: .sticksError
        }
    }
}
