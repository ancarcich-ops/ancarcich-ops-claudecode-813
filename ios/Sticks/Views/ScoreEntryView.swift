//
//  ScoreEntryView.swift
//  Sticks
//
//  Score entry sheet, shared by the scorecard grid and the on-course GPS
//  screen. Slice 18: the web app's par-relative grid — one 5-column grid
//  whose cells self-describe against the hole's par (tap selects, SAVE
//  posts), plus X (pickup, logs par × 2) and — (skip, dismisses blank).
//  Saving updates the scorecard optimistically, then cycles to the next
//  seat-ordered player still missing a score on the hole. The FIRST
//  saved score notifies the caller via `onScoreSaved` (the GPS screen
//  advances its map to the next hole immediately); when the hole is
//  complete the sheet dismisses and fires `onHoleComplete`.
//

import SwiftUI

struct ScoreEntryView: View {
    let viewModel: MatchDetailViewModel
    let session: SessionStore
    let hole: Int
    let par: Int
    /// Fired after every successful (non-clear) save — the GPS screen
    /// uses it to auto-advance the map as soon as a score goes in.
    let onScoreSaved: () -> Void
    let onHoleComplete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentPlayerId: String
    @State private var pendingScore: Int?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showHoleDetail = false
    /// Set the moment the one-time offer is answered or dismissed in
    /// this sheet, so the card never flashes back while the pref
    /// round-trip is still in flight.
    @State private var offerHandled = false

    private var displayPrefs = DisplayPrefsStore.shared

    init(
        cell: ScoreCellSelection,
        viewModel: MatchDetailViewModel,
        session: SessionStore,
        onScoreSaved: @escaping () -> Void = {},
        onHoleComplete: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.session = session
        self.hole = cell.hole
        self.par = cell.par
        self.onScoreSaved = onScoreSaved
        self.onHoleComplete = onHoleComplete
        _currentPlayerId = State(initialValue: cell.player.id)
        _pendingScore = State(initialValue: cell.player.scoresByHole[cell.hole])
    }

    /// Live view of the current player so optimistic updates show through.
    private var currentPlayer: MatchDetailPlayer? {
        viewModel.detail?.players.first { $0.id == currentPlayerId }
    }

    private var holeDetailButton: some View {
        Button {
            showHoleDetail = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "note.text")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.sticksGreen)
                Text("Hole detail")
                    .font(SticksFont.sans(15, weight: .semibold))
                    .foregroundStyle(Color.sticksInk)
                Text("Fairway · green · putts")
                    .font(SticksFont.sans(12))
                    .foregroundStyle(Color.sticksMuted)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.sticksFaint)
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hole detail: fairway, green, putts and more")
    }

    // MARK: - Shared-card side (slice 89 / 89b)

    /// Scramble-style entry: each side records ONE score per hole on a
    /// single card. The sheet pins to that card — tapping any seat's
    /// cell lands on the same entry, so the side can't create four
    /// different cards (the server reads whichever card holds the most
    /// holes, but the UI should never produce them). With multiple
    /// formed sides in the round (89b), the sheet cycles SIDE cards.
    private var isSharedCard: Bool { viewModel.isSharedCard }

    private var sideCards: [MatchDetailViewModel.SideCard] { viewModel.sideCards }

    /// The side whose card this sheet is scoring — the tapped card, or
    /// the first side; nil outside shared mode.
    private var currentCard: MatchDetailViewModel.SideCard? {
        guard isSharedCard else { return nil }
        return sideCards.first { $0.cardPlayer.id == currentPlayerId } ?? sideCards.first
    }

    /// Who the sheet is actually scoring: the team card in shared mode,
    /// the cycled seat otherwise.
    private var effectivePlayer: MatchDetailPlayer? {
        isSharedCard ? currentCard?.cardPlayer : currentPlayer
    }

    private var currentScore: Int? {
        effectivePlayer?.scoresByHole[hole]
    }

    /// Handicap strokes ("pops") the current player receives on this hole
    /// — net rounds only; 0 hides the badge. A team card never shows
    /// them: the side's allowance is a team number, not a seat's.
    private var popCount: Int {
        guard !isSharedCard,
              let detail = viewModel.detail,
              MatchDetailMath.isNetMode(detail),
              let index = (0 ..< detail.holes).first(where: { detail.holeNumber(at: $0) == hole })
        else { return 0 }
        return MatchDetailMath.strokesReceived(
            handicap: currentPlayer?.handicap ?? 0,
            at: index,
            holes: detail.holes,
            strokeIndex: detail.strokeIndex
        )
    }

    /// The detail sheet is the caller's OWN record (first person),
    /// so it is offered only on their own seat — never while entering
    /// someone else's score, and never on a shared team card — and
    /// only when the `logHoleDetail` preference is on.
    private var canLogHoleDetail: Bool {
        guard displayPrefs.logHoleDetail == true, !isSharedCard,
              let myPlayerId = viewModel.detail?.myMatchPlayerId
        else { return false }
        return currentPlayer?.id == myPlayerId
    }

    /// The one-time offer: the player has never been asked
    /// (`logHoleDetail == nil`) and opens score entry for their OWN
    /// hole. Yes opts in and opens the sheet; No posts false and
    /// never asks again; dismissing sends nothing and stays quiet
    /// for the rest of this round.
    private var shouldOfferHoleDetail: Bool {
        guard !offerHandled, !isSharedCard,
              let matchId = viewModel.detail?.id,
              displayPrefs.shouldOfferLogHoleDetail(matchId: matchId),
              let myPlayerId = viewModel.detail?.myMatchPlayerId
        else { return false }
        return currentPlayer?.id == myPlayerId
    }

    private var holeDetailOfferCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Text("Track fairways, putts and penalties?")
                    .font(SticksFont.sans(15, weight: .bold))
                    .foregroundStyle(Color.sticksInk)
                Spacer()
                Button {
                    offerHandled = true
                    if let matchId = viewModel.detail?.id {
                        displayPrefs.markLogHoleDetailOfferDismissed(matchId: matchId)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.sticksMuted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Not now")
            }

            Text("Add the fairway, the green and your putts to each hole. Optional — it never changes your score, and your notes stay private.")
                .font(SticksFont.sans(13))
                .foregroundStyle(Color.sticksMuted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button {
                    offerHandled = true
                    Task { await displayPrefs.setLogHoleDetail(true, session: session) }
                    showHoleDetail = true
                } label: {
                    Text("Yes, track it")
                        .font(SticksFont.sans(14, weight: .bold))
                        .foregroundStyle(Color.sticksCream)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .background(Color.sticksGreen)
                        .clipShape(.capsule)
                }
                .buttonStyle(.plain)

                Button {
                    offerHandled = true
                    Task { await displayPrefs.setLogHoleDetail(false, session: session) }
                } label: {
                    Text("No thanks")
                        .font(SticksFont.sans(14, weight: .semibold))
                        .foregroundStyle(Color.sticksInk)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .background(Color.sticksCard)
                        .clipShape(.capsule)
                        .overlay(Capsule().stroke(Color.sticksHairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    private var holeStrokeIndex: Int? {
        guard let detail = viewModel.detail,
              let index = (0 ..< detail.holes).first(where: { detail.holeNumber(at: $0) == hole }),
              detail.strokeIndex.indices.contains(index)
        else { return nil }
        return detail.strokeIndex[index]
    }

    var body: some View {
        VStack(spacing: 18) {
            header

            if isSharedCard {
                if sideCards.count > 1 {
                    sideCycleRow
                }
            } else if viewModel.seatOrderedPlayers.count > 1 {
                playerCycleRow
            }

            if shouldOfferHoleDetail {
                holeDetailOfferCard
            }

            scoreGrid

            if canLogHoleDetail {
                holeDetailButton
            }

            saveButton

            footer
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .opacity(isSaving ? 0.65 : 1)
        .animation(.easeOut(duration: 0.15), value: isSaving)
        .presentationDetents([.height(canLogHoleDetail ? 614 : (shouldOfferHoleDetail ? 672 : 544))])
        .presentationBackground(Color.sticksBg)
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showHoleDetail) {
            HoleDetailSheetView(
                matchId: viewModel.detail?.id ?? "",
                hole: hole,
                par: par,
                strokeIndex: holeStrokeIndex,
                session: session
            )
        }
        .task {
            // Fresh tri-state on entry, so a never-asked player is
            // offered the sheet even if a stale cached value said off.
            await displayPrefs.refresh(session: session)
        }
        // The team card can resolve after the sheet opens (the format
        // lookup is async) — resync the pending score to that card.
        .onChange(of: effectivePlayer?.id, initial: true) {
            guard isSharedCard else { return }
            pendingScore = effectivePlayer?.scoresByHole[hole]
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 4) {
            Text("HOLE \(hole) · PAR \(par)")
                .font(SticksFont.label(11))
                .kerning(1.8)
                .foregroundStyle(Color.sticksMuted)

            if isSharedCard {
                // One card for the side — show the side, not a seat.
                // Multiple sides in one round show WHICH side (89b).
                Text(currentCard?.label ?? "TEAM CARD")
                    .font(SticksFont.label(9, weight: .heavy))
                    .kerning(0.8)
                    .foregroundStyle(Color.sticksCream)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.sticksGreen)
                    .clipShape(.capsule)
                    .padding(.top, 3)
                Text(sideMembers)
                    .font(SticksFont.sans(13, weight: .semibold))
                    .foregroundStyle(Color.sticksMuted)
                    .lineLimit(1)
                    .padding(.top, 1)
            } else {
                HStack(spacing: 7) {
                    Text(currentPlayer?.displayName ?? "")
                        .font(SticksFont.display(28))
                        .foregroundStyle(Color.sticksInk)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    if isMe(currentPlayerId) {
                        Text("YOU")
                            .font(SticksFont.label(9, weight: .heavy))
                            .kerning(0.8)
                            .foregroundStyle(Color.sticksCream)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2.5)
                            .background(Color.sticksGreen)
                            .clipShape(.capsule)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: currentPlayerId)
            }

            if popCount > 0 {
                popBadge
                    .padding(.top, 2)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: popCount)
    }

    /// The scored side's names for the team-card header, seat order —
    /// the whole roster when the sides haven't resolved yet.
    private var sideMembers: String {
        let members = currentCard?.members ?? viewModel.seatOrderedPlayers
        return members.map(\.displayName).joined(separator: " · ")
    }

    /// "● POPPING · 1 STROKE HERE" — gold, the same marker the scorecard
    /// dots use, so a golfer entering a score knows a pop applies.
    private var popBadge: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2.5) {
                ForEach(0 ..< min(popCount, 3), id: \.self) { _ in
                    Circle()
                        .fill(Color.sticksGold)
                        .frame(width: 5, height: 5)
                }
            }
            Text(popCount == 1 ? "POPPING · 1 STROKE HERE" : "POPPING · \(popCount) STROKES HERE")
                .font(SticksFont.label(9, weight: .heavy))
                .kerning(1)
                .foregroundStyle(Color.sticksGold)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.sticksGold.opacity(0.12))
        .clipShape(.capsule)
        .overlay(Capsule().stroke(Color.sticksGold.opacity(0.35), lineWidth: 1))
        .accessibilityLabel(
            popCount == 1
                ? "Receives one handicap stroke on this hole"
                : "Receives \(popCount) handicap strokes on this hole"
        )
    }

    // MARK: - Player cycle row

    private var playerCycleRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(viewModel.seatOrderedPlayers) { player in
                    playerChip(player)
                }
            }
        }
        .contentMargins(.horizontal, 4, for: .scrollContent)
    }

    // MARK: - Side cycle row (slice 89b)

    /// One chip per formed side's card, in team order.
    private var sideCycleRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sideCards) { card in
                    sideChip(card)
                }
            }
        }
        .contentMargins(.horizontal, 4, for: .scrollContent)
    }

    private func sideChip(_ card: MatchDetailViewModel.SideCard) -> some View {
        let isCurrent = card.cardPlayer.id == currentPlayerId
        let score = card.cardPlayer.scoresByHole[hole]

        return Button {
            guard !isSaving else { return }
            withAnimation(.easeInOut(duration: 0.2)) { currentPlayerId = card.cardPlayer.id }
            pendingScore = card.cardPlayer.scoresByHole[hole]
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            HStack(spacing: 6) {
                Text(card.label)
                    .font(SticksFont.sans(13, weight: .semibold))
                    .lineLimit(1)
                if let score {
                    Text("\(score)")
                        .font(SticksFont.display(12, weight: .bold))
                        .foregroundStyle(isCurrent ? Color.sticksGreen : Color.sticksCream)
                        .frame(width: 19, height: 19)
                        .background(isCurrent ? Color.sticksCream : Color.sticksMuted)
                        .clipShape(Circle())
                } else {
                    Circle()
                        .stroke(
                            isCurrent ? Color.sticksCream.opacity(0.7) : Color.sticksHairline,
                            style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2])
                        )
                        .frame(width: 16, height: 16)
                }
            }
            .foregroundStyle(isCurrent ? Color.sticksCream : Color.sticksInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isCurrent ? Color.sticksGreen : Color.sticksCard)
            .clipShape(.capsule)
            .overlay(
                Capsule().stroke(
                    isCurrent ? Color.sticksGreen : Color.sticksHairline,
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.plain)
    }

    private func playerChip(_ player: MatchDetailPlayer) -> some View {
        let isCurrent = player.id == currentPlayerId
        let score = player.scoresByHole[hole]

        return Button {
            guard !isSaving else { return }
            withAnimation(.easeInOut(duration: 0.2)) { currentPlayerId = player.id }
            pendingScore = player.scoresByHole[hole]
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            HStack(spacing: 6) {
                Text(player.displayName)
                    .font(SticksFont.sans(13, weight: .semibold))
                    .lineLimit(1)
                if let score {
                    Text("\(score)")
                        .font(SticksFont.display(12, weight: .bold))
                        .foregroundStyle(isCurrent ? Color.sticksGreen : Color.sticksCream)
                        .frame(width: 19, height: 19)
                        .background(isCurrent ? Color.sticksCream : Color.sticksMuted)
                        .clipShape(Circle())
                } else {
                    Circle()
                        .stroke(
                            isCurrent ? Color.sticksCream.opacity(0.7) : Color.sticksHairline,
                            style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2])
                        )
                        .frame(width: 16, height: 16)
                }
            }
            .foregroundStyle(isCurrent ? Color.sticksCream : Color.sticksInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isCurrent ? Color.sticksGreen : Color.sticksCard)
            .clipShape(.capsule)
            .overlay(
                Capsule().stroke(
                    isCurrent ? Color.sticksGreen : Color.sticksHairline,
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Par-relative grid

    /// Unselected cell tone for a par-relative value.
    private struct CellTone {
        let fill: Color
        let border: Color
        let text: Color
    }

    private func cellTone(relative: Int) -> CellTone {
        switch relative {
        case ..<(-1):
            return CellTone(
                fill: Color.sticksGold.opacity(0.1),
                border: Color.sticksGold.opacity(0.4),
                text: .sticksGold
            )
        case -1:
            return CellTone(
                fill: Color.sticksGreen.opacity(0.1),
                border: Color.sticksGreen.opacity(0.35),
                text: .sticksGreen
            )
        case 0:
            return CellTone(fill: .sticksCard, border: .sticksHairline, text: .sticksInk)
        case 1:
            return CellTone(fill: .sticksCard, border: .sticksHairline, text: .sticksMuted)
        default:
            return CellTone(fill: .sticksCard, border: .sticksHairline, text: .sticksError)
        }
    }

    /// Par-relative label under the stroke number; nil below albatross.
    private func relativeLabel(_ relative: Int) -> String? {
        switch relative {
        case -3: return "ALBATROSS"
        case -2: return "EAGLE"
        case -1: return "BIRDIE"
        case 0: return "PAR"
        case 1: return "BOGEY"
        case 2: return "DOUBLE"
        case 3: return "TRIPLE"
        case let diff where diff > 3: return "+\(diff)"
        default: return nil
        }
    }

    /// 5-column grid: strokes 1–9, then PICKUP (X) and SKIP (—) on the
    /// last row. Labels and tones recompute against this hole's par.
    private var scoreGrid: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5),
            spacing: 8
        ) {
            ForEach(1 ... 9, id: \.self) { value in
                numberCell(value)
            }
            // Spacer completing the second row so the special cells sit
            // together on the last row.
            Color.clear
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
            specialCell(glyph: "X") {
                // Pickup: log par × 2 so the round rolls forward.
                save(par * 2)
            }
            specialCell(glyph: "—") {
                // Skip: leave the hole blank.
                dismiss()
            }
        }
    }

    private func numberCell(_ value: Int) -> some View {
        let selected = pendingScore == value
        let relative = value - par
        let tone = cellTone(relative: relative)
        return Button {
            guard !isSaving else { return }
            pendingScore = value
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            VStack(spacing: 2) {
                Text("\(value)")
                    .font(SticksFont.mono(22))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.sticksCream : tone.text)
                if let label = relativeLabel(relative) {
                    Text(label)
                        .font(SticksFont.label(9))
                        .kerning(0.7)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(selected ? Color.sticksCream.opacity(0.85) : tone.text.opacity(0.8))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .aspectRatio(1, contentMode: .fit)
            .background(selected ? Color.sticksGreen : tone.fill)
            .clipShape(.rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? Color.clear : tone.border, lineWidth: 1)
            )
            .shadow(
                color: selected ? Color.sticksGreen.opacity(0.35) : .clear,
                radius: 8,
                y: 3
            )
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isSaving)
    }

    /// Dashed, faint action cell — X (pickup) and — (skip).
    private func specialCell(glyph: String, action: @escaping () -> Void) -> some View {
        Button {
            guard !isSaving else { return }
            action()
        } label: {
            Text(glyph)
                .font(SticksFont.mono(18))
                .foregroundStyle(Color.sticksFaint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .contentShape(.rect(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(
                            Color.sticksHairline,
                            style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                        )
                )
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isSaving)
    }

    // MARK: - Save button

    /// True when another player (not the current one) still has no score
    /// on this hole after the pending save.
    private var othersStillNeedScore: Bool {
        viewModel.nextUnscoredPlayer(onHole: hole, after: currentPlayerId) != nil
    }

    /// Shared entry: another side's card still needs this hole.
    private var anotherSideNeedsScore: Bool {
        guard let current = currentCard else { return false }
        return sideCards.contains {
            $0.cardPlayer.id != current.cardPlayer.id && $0.cardPlayer.scoresByHole[hole] == nil
        }
    }

    /// "Save" while others (players or, on shared entry, other sides)
    /// still need a score on this hole; when the caller is the last,
    /// "Save · go to {next}" or "Save · finish round" on the round's
    /// final hole. A lone team card is one save per hole, so it always
    /// moves on or finishes.
    private var saveLabel: String {
        if isSharedCard {
            if anotherSideNeedsScore { return "Save" }
        } else if othersStillNeedScore { return "Save" }
        guard let detail = viewModel.detail,
              let index = (0 ..< detail.holes).first(where: { detail.holeNumber(at: $0) == hole })
        else { return "Save" }
        if index + 1 < detail.holes {
            return "Save · go to \(detail.holeNumber(at: index + 1))"
        }
        return "Save · finish round"
    }

    private var saveButton: some View {
        Button {
            if let pendingScore {
                save(pendingScore)
            }
        } label: {
            Text(saveLabel)
                .font(SticksFont.sans(15, weight: .bold))
                .foregroundStyle(Color.sticksCream)
                .frame(height: 52)
                .frame(maxWidth: .infinity)
                .background(Color.sticksGreen)
                .clipShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(PressableButtonStyle())
        .opacity(pendingScore == nil ? 0.5 : 1)
        .disabled(isSaving || pendingScore == nil)
    }

    // MARK: - Footer (clear / error)

    private var footer: some View {
        VStack(spacing: 8) {
            if let errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(errorMessage)
                        .font(SticksFont.sans(13))
                        .multilineTextAlignment(.leading)
                }
                .foregroundStyle(Color.sticksError)
            }

            if currentScore != nil {
                Button {
                    save(nil)
                } label: {
                    Text("CLEAR SCORE")
                        .font(SticksFont.label(12, weight: .bold))
                        .kerning(1.6)
                        .foregroundStyle(Color.sticksError)
                        .frame(height: 40)
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(isSaving)
            }
        }
    }

    // MARK: - Saving

    /// Posts the score (nil clears), then cycles to the next unscored
    /// player in seat order, or dismisses when the hole is complete.
    /// A team card writes to the side's single card and always finishes
    /// the hole — there is no next seat.
    private func save(_ strokes: Int?) {
        guard !isSaving else { return }
        isSaving = true
        errorMessage = nil
        let playerId = effectivePlayer?.id ?? currentPlayerId

        Task {
            do {
                try await viewModel.submitScore(
                    playerId: playerId,
                    hole: hole,
                    strokes: strokes,
                    session: session
                )
                isSaving = false
                if strokes == nil {
                    // Cleared — stay so a new score can go in.
                    pendingScore = nil
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    return
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onScoreSaved()
                if isSharedCard {
                    // Next side's card still missing this hole (89b), or
                    // the hole is done for every side.
                    if let next = sideCards.first(where: {
                        $0.cardPlayer.id != playerId && $0.cardPlayer.scoresByHole[hole] == nil
                    }) {
                        withAnimation(.easeInOut(duration: 0.2)) { currentPlayerId = next.cardPlayer.id }
                        pendingScore = next.cardPlayer.scoresByHole[hole]
                    } else {
                        dismiss()
                        onHoleComplete()
                    }
                } else if let next = viewModel.nextUnscoredPlayer(onHole: hole, after: playerId) {
                    withAnimation(.easeInOut(duration: 0.2)) { currentPlayerId = next.id }
                    pendingScore = next.scoresByHole[hole]
                } else {
                    dismiss()
                    onHoleComplete()
                }
            } catch let error as APIError {
                isSaving = false
                errorMessage = error.message
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            } catch {
                isSaving = false
                errorMessage = "Couldn't save the score. Try again."
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    // MARK: - Helpers

    private func isMe(_ playerId: String) -> Bool {
        viewModel.detail?.myMatchPlayerId == playerId
    }
}
