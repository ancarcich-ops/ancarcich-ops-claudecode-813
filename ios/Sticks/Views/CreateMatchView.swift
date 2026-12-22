//
//  CreateMatchView.swift
//  Sticks
//
//  Slice 20: the "start a round" flow — course search (name + one-shot
//  "near me"), 9/18 + front/back, NET/GROSS, the seat list with
//  recent-partner suggestions, side-game chips and a group picker,
//  ending in a pinned ledge CREATE button that posts the match and
//  hands the new id back to the caller.
//
//  Slice 27: the same form reopens in EDIT MODE (pass a
//  MatchEditContext) — pre-filled from the match, "Save changes"
//  PATCHes /matches/:id instead of POSTing.
//
//  Slice 32: reorganized into a step-by-step wizard — Course → Round →
//  Players → Side games (solo rounds skip Side games), with a labeled
//  step indicator up top and a pinned Back/Next footer. Same sections,
//  same view model, same API calls — one step on screen at a time.
//
//  Slice 45: web parity — Course folded into a single progressive-
//  reveal "Round" step (Course → Tee & holes → Format), one group open
//  at a time, answered groups collapsing to tappable chips. Adds the
//  tee-time picker (→ scheduledAt), Full 18/Front 9/Back 9, and the
//  Solo/Twosome/Threesome/Foursome+ player-count chips.
//

import SwiftUI
import UIKit

struct CreateMatchView: View {
    /// One wizard step — each shows one slice of the old single-scroll
    /// form. Solo rounds (just the "me" seat) skip `.sideGames`.
    enum Step: Int, CaseIterable {
        case round
        case players
        case sideGames
    }

    let user: User
    let session: SessionStore
    /// Called with the match id after a successful POST (or PATCH in
    /// edit mode).
    let onCreated: (String) -> Void
    /// True when this wizard was opened from a tournament's "add round"
    /// flow — the tournament note would be circular there.
    private let isTournamentBound: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: CreateMatchViewModel
    @State private var step: Step
    /// Slice 94: whether the templates chip is expanded into its list.
    /// Collapsed by default — one chip with a count, expanding to one
    /// tappable row per saved setup.
    @State private var isTemplateListOpen = false
    /// True while moving forward — drives the slide direction.
    @State private var isAdvancing = true
    @FocusState private var focusedSeat: UUID?
    @FocusState private var isCourseFieldFocused: Bool
    /// "KIND.key" of the side-game money field being typed in.
    @FocusState private var focusedSetting: String?
    @State private var showsSettingsSaveAlert = false
    @State private var createdMatchId: String?
    /// Full-screen covers this wizard presents. ONE item-based cover
    /// for all of them: stacking separate isPresented covers on one
    /// view presents blank (verified in the simulator), and the item
    /// payload guarantees the stroke-index cover gets its match id.
    private enum WizardCover: Identifiable {
        case importRound
        case strokeIndex(matchId: String)
        var id: String {
            switch self {
            case .importRound: return "import"
            case .strokeIndex(let matchId): return "stroke-" + matchId
            }
        }
    }
    @State private var activeCover: WizardCover?
    /// Read by queued coach-mark tours: is the wizard still up?
    @State private var tutorialPresence = TutorialPresence()

    init(
        user: User,
        session: SessionStore,
        editing: MatchEditContext? = nil,
        initialStep: Step = .round,
        tournamentId: String? = nil,
        onCreated: @escaping (String) -> Void
    ) {
        self.user = user
        self.session = session
        self.onCreated = onCreated
        self.isTournamentBound = tournamentId != nil
        _step = State(initialValue: initialStep)
        _viewModel = State(initialValue: CreateMatchViewModel(
            editing: editing,
            user: user,
            tournamentId: tournamentId
        ))
    }

    var body: some View {
        ZStack {
            Color.sticksBg.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    stepTitleBlock
                    stepSections
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(step)
                .transition(stepTransition)
            }
            .scrollDismissesKeyboard(.interactively)
            .alert("Round saved", isPresented: $showsSettingsSaveAlert) {
                Button("OK") {
                    if let createdMatchId {
                        let matchId = createdMatchId
                        Task { await continueAfterCreate(matchId) }
                    }
                }
            } message: {
                Text("Some side-game settings didn't save. Open Side games on the round to set them.")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { footerBar }
        .sticksReadableWidth()
        .fullScreenCover(item: $activeCover) { cover in
            switch cover {
            case .importRound:
                ScorecardImportView(user: user, session: session) { matchId in
                    activeCover = nil
                    onCreated(matchId)
                }
            case .strokeIndex(let matchId):
                StrokeIndexCaptureView(
                    courseName: viewModel.selectedCourse?.name ?? "",
                    holes: 18,
                    matchId: matchId,
                    session: session
                ) {
                    activeCover = nil
                    onCreated(matchId)
                }
            }
        }
        // The wizard is a full-screen cover: its own coach-mark surface,
        // so tab tours wait until it closes.
        .onAppear {
            tutorialPresence.isVisible = true
            TutorialCenter.shared.pushSurface()
            requestTutorial(for: step)
        }
        .onDisappear {
            tutorialPresence.isVisible = false
            TutorialCenter.shared.popSurface()
        }
        .onChange(of: step) { _, newStep in
            requestTutorial(for: newStep)
        }
        .task {
            async let bootstrap: Void = viewModel.bootstrap(user: user, session: session)
            async let nearby: Void = viewModel.autoLoadNearby(session: session)
            _ = await (bootstrap, nearby)
        }
    }

    // MARK: - Coach marks

    /// First time on the Round step (new rounds only) and the first time
    /// on Side games.
    private func requestTutorial(for step: Step) {
        guard !viewModel.isEditing else { return }
        let presence = tutorialPresence
        switch step {
        case .round:
            TutorialCenter.shared.request(
                .createRound,
                isRelevant: { presence.isVisible },
                steps: TutorialTours.createRound
            )
        case .sideGames:
            TutorialCenter.shared.request(
                .createSideGames,
                isRelevant: { presence.isVisible },
                steps: TutorialTours.createSideGames
            )
        case .players:
            break
        }
    }

    // MARK: - Wizard plumbing

    /// The steps this round actually shows — solo rounds have no
    /// side-games step (mirrors the web, where solo ends at Players).
    private var visibleSteps: [Step] {
        var steps: [Step] = [.round, .players]
        if viewModel.seats.count > 1 {
            steps.append(.sideGames)
        }
        return steps
    }

    private var isLastStep: Bool { step == visibleSteps.last }

    /// Per-step gate on Next. The final step defers to `canCreate`.
    private func canLeave(_ step: Step) -> Bool {
        switch step {
        case .round: return viewModel.selectedCourse != nil && viewModel.roundStage >= 2
        case .players: return viewModel.seatsAreValid && viewModel.teamsAreValid
        case .sideGames: return true
        }
    }

    private var isPrimaryEnabled: Bool {
        isLastStep ? viewModel.canCreate : canLeave(step)
    }

    private var stepTransition: AnyTransition {
        .asymmetric(
            insertion: .move(edge: isAdvancing ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: isAdvancing ? .leading : .trailing).combined(with: .opacity)
        )
    }

    private func goNext() {
        guard let index = visibleSteps.firstIndex(of: step),
              index + 1 < visibleSteps.count else { return }
        if step == .round {
            // Leaving the Round step collapses every group to a chip,
            // so coming Back shows the web's answered state.
            viewModel.advanceRound(from: 2)
        }
        focusedSeat = nil
        isCourseFieldFocused = false
        isAdvancing = true
        withAnimation(.easeOut(duration: 0.22)) {
            step = visibleSteps[index + 1]
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func goBack() {
        guard let index = visibleSteps.firstIndex(of: step), index > 0 else { return }
        focusedSeat = nil
        isCourseFieldFocused = false
        isAdvancing = false
        withAnimation(.easeOut(duration: 0.22)) {
            step = visibleSteps[index - 1]
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// The current step's sections — one step's content on screen at a
    /// time, each a plain VStack of cards on the cream background.
    @ViewBuilder private var stepSections: some View {
        switch step {
        case .round:
            roundRevealSections
        case .players:
            playersSection
        case .sideGames:
            sideGamesSection
        }
    }

    // MARK: - Chrome

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(viewModel.isEditing ? "EDIT ROUND" : "NEW ROUND")
                    .font(SticksFont.mono(11))
                    .kerning(1.54)
                    .foregroundStyle(Color.sticksGreen)

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.sticksMuted)
                        .frame(width: 32, height: 32)
                        .background(Color.sticksPanel2)
                        .clipShape(.circle)
                }
                .accessibilityLabel("Close")
            }

            stepIndicator
                .tutorialAnchor(TutorialAnchor.createSteps)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(Color.sticksBg.opacity(0.97))
    }

    /// Labeled dots — Course · Round · Players · Side games — with the
    /// current one in accent green. The side-games dot disappears for
    /// solo rounds so the count stays honest.
    private var stepIndicator: some View {
        HStack(spacing: 14) {
            ForEach(visibleSteps, id: \.self) { item in
                HStack(spacing: 5) {
                    Circle()
                        .fill(item == step ? Color.sticksGreen : Color.sticksHairline)
                        .frame(width: 6, height: 6)

                    Text(stepLabel(item))
                        .font(SticksFont.mono(9))
                        .kerning(1.1)
                        .foregroundStyle(item == step ? Color.sticksGreen : Color.sticksFaint)
                }
            }

            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.18), value: step)
        .animation(.easeOut(duration: 0.18), value: visibleSteps)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \((visibleSteps.firstIndex(of: step) ?? 0) + 1) of \(visibleSteps.count): \(stepLabel(step).capitalized)")
    }

    private func stepLabel(_ step: Step) -> String {
        switch step {
        case .round: return "ROUND"
        case .players: return "PLAYERS"
        case .sideGames: return "SIDE GAMES"
        }
    }

    private var stepTitleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(stepTitle)
                .font(SticksFont.display(34, weight: .bold))
                .kerning(-0.7)
                .foregroundStyle(Color.sticksInk)

            if !stepSubtitle.isEmpty {
                Text(stepSubtitle)
                    .font(SticksFont.sans(14))
                    .foregroundStyle(Color.sticksMuted)
            }

            if step == .round, !viewModel.isEditing, !isTournamentBound {
                tournamentNote
                importNote
                    .tutorialAnchor(TutorialAnchor.createImport, scrollable: true)
            }
        }
    }

    /// The web's note under the intro copy: "Stringing rounds together
    /// or playing with a large group? Start a tournament here →".
    /// Tapping it closes the wizard and lands on the Tournaments list
    /// (Groups tab).
    private var tournamentNote: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            dismiss()
            NotificationCenter.default.post(name: .sticksOpenTournaments, object: nil)
        } label: {
            (
                Text("Stringing rounds together or playing with a large group? ")
                    .foregroundStyle(Color.sticksMuted)
                + Text("Start a tournament here →")
                    .foregroundStyle(Color.sticksGreen)
                    .underline()
            )
            .font(SticksFont.sans(13))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityLabel("Start a tournament instead")
        .accessibilityHint("Closes this form and opens tournaments")
    }

    /// "Looking to import? Click here →" — sits under the tournament
    /// note and opens the screenshot import.
    private var importNote: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            activeCover = .importRound
        } label: {
            (
                Text("Looking to log a round you've already played? ")
                    .foregroundStyle(Color.sticksMuted)
                + Text("Click here →")
                    .foregroundStyle(Color.sticksGreen)
                    .underline()
            )
            .font(SticksFont.sans(13))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Import a round from a scorecard screenshot")
        .accessibilityHint("Opens the scorecard import")
    }

    private var stepTitle: String {
        switch step {
        case .round: return viewModel.isEditing ? "Edit round" : "Start a round"
        case .players: return "Players"
        case .sideGames: return "Side games"
        }
    }

    private var stepSubtitle: String {
        switch step {
        case .round:
            return viewModel.isEditing
                ? "Adjust the details — nothing changes until you save."
                : ""
        case .players:
            return "Seat your group and set handicaps."
        case .sideGames:
            return "Optional — pick what's in play."
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(SticksFont.mono(10.5))
            .kerning(1.47)
            .foregroundStyle(Color.sticksGreen)
    }

    // MARK: - Round step — guided reveal (slice 45)

    /// The web's progressive-reveal Round step: Course → Tee & holes →
    /// Format, one group open at a time, answered groups collapsing to
    /// tappable chips that re-open on tap.
    private var roundRevealSections: some View {
        VStack(alignment: .leading, spacing: 18) {
            courseGroup

            templateSection

            if viewModel.roundStage >= 1 {
                teeHolesGroup
            }

            if viewModel.roundStage >= 2 {
                formatGroup
                groupSection
            }
        }
        .animation(.easeOut(duration: 0.22), value: viewModel.roundStage)
        .animation(.easeOut(duration: 0.22), value: viewModel.openRoundGroup)
    }

    // MARK: - Saved setups (slice 94)

    /// The player's saved round setups — called "templates" on the wire,
    /// never on screen: the word tests as jargon. A collapsed chip under
    /// the course picker states what one IS, and expands to one tappable
    /// row per setup; applying one is a pre-fill, not a commitment —
    /// every answer stays editable. An empty list renders NOTHING: no
    /// header, no empty-state copy.
    @ViewBuilder private var templateSection: some View {
        if !viewModel.isEditing, !viewModel.roundTemplates.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if isTemplateListOpen {
                    templateListCard
                } else {
                    templateChip
                }
            }
            .animation(.easeOut(duration: 0.2), value: isTemplateListOpen)
        }
    }

    private var templateChip: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.22)) {
                isTemplateListOpen = true
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("REUSE A PAST SETUP")
                        .font(SticksFont.mono(9))
                        .kerning(1.1)
                        .foregroundStyle(Color.sticksGreen)

                    Text("\(viewModel.roundTemplates.count) saved setup\(viewModel.roundTemplates.count == 1 ? "" : "s")")
                        .font(SticksFont.sans(14.5, weight: .semibold))
                        .foregroundStyle(Color.sticksInk)
                        .lineLimit(1)

                    Text("Your usual course, format and side games, filled in and ready to go — every part stays editable.")
                        .font(SticksFont.sans(11))
                        .foregroundStyle(Color.sticksFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.sticksMuted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
            .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("\(viewModel.roundTemplates.count) saved round setups. Double tap to show them.")
    }

    private var templateListCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("SAVED SETUPS")
                    .font(SticksFont.mono(10.5))
                    .kerning(1.47)
                    .foregroundStyle(Color.sticksGreen)

                Spacer(minLength: 8)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeOut(duration: 0.22)) {
                        isTemplateListOpen = false
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.sticksMuted)
                        .frame(width: 28, height: 28)
                        .background(Color.sticksPanel2)
                        .clipShape(.circle)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("Hide saved setups")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Rectangle().fill(Color.sticksHairline).frame(height: 1)

            Text("Each is a round you set up before, saved as-is. Tap USE to fill the form from it — then change anything.")
                .font(SticksFont.sans(11))
                .foregroundStyle(Color.sticksFaint)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.top, 10)

            ForEach(Array(viewModel.roundTemplates.enumerated()), id: \.element.id) { index, template in
                if index > 0 {
                    Rectangle().fill(Color.sticksHairline).frame(height: 1)
                }
                templateRow(template)
            }
        }
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
    }

    /// One saved setup — the summary line replays the round as saved
    /// ("Rustic Canyon Golf Course 11/10/26 / 18H · Net · 2 players ·
    /// 1 side game"); tapping it pre-fills the form and collapses the
    /// list back to a chip.
    private func templateRow(_ template: RoundTemplate) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.22)) {
                isTemplateListOpen = false
                viewModel.applyTemplate(template, session: session)
            }
        } label: {
            HStack(spacing: 10) {
                Text(template.summaryLine.isEmpty ? "Saved round" : template.summaryLine)
                    .font(SticksFont.sans(13.5, weight: .medium))
                    .foregroundStyle(Color.sticksInk)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                Text("USE")
                    .font(SticksFont.mono(10))
                    .kerning(0.8)
                    .foregroundStyle(Color.sticksGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.sticksGreen.opacity(0.1))
                    .clipShape(.capsule)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel("Use saved setup: \(template.summaryLine)")
    }

    @ViewBuilder private var courseGroup: some View {
        if viewModel.openRoundGroup == 0 || viewModel.selectedCourse == nil {
            VStack(alignment: .leading, spacing: 10) {
                courseSection
                    .tutorialAnchor(TutorialAnchor.createCourse)

                if viewModel.selectedCourse != nil, viewModel.roundStage >= 1 {
                    roundContinueButton(from: 0, label: "DONE")
                }
            }
        } else if let course = viewModel.selectedCourse {
            roundChip(label: "COURSE", summary: course.name, group: 0)
        }
    }

    @ViewBuilder private var teeHolesGroup: some View {
        if viewModel.openRoundGroup == 1 {
            VStack(alignment: .leading, spacing: 10) {
                sectionLabel("TEE TIME & HOLES")

                teeTimeRow

                SegmentPicker(
                    options: [
                        (CreateMatchViewModel.HolesChoice.full18, "FULL 18"),
                        (.front9, "FRONT 9"),
                        (.back9, "BACK 9"),
                    ],
                    selection: Bindable(viewModel).holesChoice
                )

                if viewModel.showsStartTeePicker {
                    startTeeSection
                }

                roundContinueButton(from: 1, label: viewModel.roundStage >= 3 ? "DONE" : "CONTINUE")
            }
        } else {
            roundChip(label: "TEE & HOLES", summary: teeHolesSummary, group: 1)
        }
    }

    // MARK: - Starting tee (slice 80)

    /// Shotgun starts: every group tees off a different hole. Nearly all
    /// rounds go off 1 or 10, so those get one tap each and the other
    /// sixteen holes stay behind CUSTOM. 18-hole rounds only — a nine
    /// already answers this with Front 9 / Back 9.
    private var startTeeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("STARTING TEE")

            SegmentPicker(
                options: [
                    (CreateMatchViewModel.StartTeeOption.hole1, "HOLE 1"),
                    (.hole10, "HOLE 10"),
                    (.custom, "CUSTOM"),
                ],
                selection: startTeeBinding
            )

            if viewModel.startTeeCustom {
                startTeeGrid
                Text("The round's scorecard begins here and wraps back around.")
                    .font(SticksFont.mono(10.5, weight: .regular))
                    .foregroundStyle(Color.sticksFaint)
            }
        }
        .animation(.easeOut(duration: 0.2), value: viewModel.startTeeCustom)
        .animation(.easeOut(duration: 0.16), value: viewModel.startingHole)
    }

    /// Reads through the view model's derived selection so exactly one of
    /// the three buttons is ever active; writes go through selectStartTee,
    /// which keeps the current hole when CUSTOM opens.
    private var startTeeBinding: Binding<CreateMatchViewModel.StartTeeOption> {
        Binding(
            get: { viewModel.startTeeSelection },
            set: { option in
                withAnimation(.easeOut(duration: 0.2)) {
                    viewModel.selectStartTee(option)
                }
            }
        )
    }

    private var startTeeGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(spacing: 7), count: 6), spacing: 7) {
            ForEach(1 ... 18, id: \.self) { hole in
                let isActive = viewModel.startingHole == hole
                Button {
                    guard !isActive else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    viewModel.setStartingHole(hole)
                } label: {
                    Text("\(hole)")
                        .font(SticksFont.display(15, weight: .bold))
                        .foregroundStyle(isActive ? Color.sticksCream : Color.sticksInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(isActive ? Color.sticksGreen : Color.sticksPanel2)
                        .clipShape(.rect(cornerRadius: 9))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9)
                                .stroke(isActive ? Color.clear : Color.sticksHairline, lineWidth: 1)
                        )
                        .contentShape(.rect)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("Start on hole \(hole)")
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
    }

    /// Native date/time picker defaulting to now — maps to the create
    /// body's `scheduledAt`.
    private var teeTimeRow: some View {
        HStack(spacing: 10) {
            Text("TEE TIME")
                .font(SticksFont.mono(9))
                .kerning(1.1)
                .foregroundStyle(Color.sticksFaint)

            Spacer(minLength: 8)

            DatePicker(
                "",
                selection: Bindable(viewModel).teeTime,
                displayedComponents: [.date, .hourAndMinute]
            )
            .labelsHidden()
            .tint(Color.sticksGreen)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
    }

    /// Slice 92, rebuilt to match the website: player count FIRST (it
    /// decides which formats can be offered), then format, scoring, and
    /// the team extras — team handicap on Teams only (on Individual and
    /// Team the round's scoring mode already sets it), team rules on
    /// Individual and Team only.
    @ViewBuilder private var formatGroup: some View {
        if viewModel.openRoundGroup == 2 {
            VStack(alignment: .leading, spacing: 18) {
                playerCountSection
                formatSection
                scoringSection

                if viewModel.format == "SCRAMBLE" {
                    teamGameSection
                    if viewModel.teamsGame == "SCRAMBLE" {
                        teamHandicapSection
                    }
                }
                if viewModel.format == "BOTH" {
                    roundTeamRulesSection
                }

                if viewModel.roundStage >= 3 {
                    roundContinueButton(from: 2, label: "DONE")
                }
            }
            .animation(.easeOut(duration: 0.18), value: viewModel.format)
        } else {
            roundChip(label: "FORMAT", summary: formatSummary, group: 2)
        }
    }

    /// Solo / Twosome / Threesome / Foursome+ — sets how many seats the
    /// Players step starts with. Foursome+ is a floor, not a cap: it
    /// stays active for 5–8 players and tapping it never shrinks a
    /// larger party back to 4.
    private var playerCountSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("NUMBER OF PLAYERS")

            SegmentPicker(
                options: viewModel.roundOptions.playerCounts.map { ($0.count, $0.label) },
                selection: playerCountBinding
            )

            Text(playerCountBlurb)
                .font(SticksFont.mono(10.5, weight: .regular))
                .foregroundStyle(Color.sticksFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The chosen count's blurb from the server — Solo's says there are
    /// no opponents and no odds. Falls back when the list is short.
    private var playerCountBlurb: String {
        if let option = viewModel.roundOptions.playerCount(min(viewModel.seats.count, 4)) {
            return option.blurb
        }
        return viewModel.seats.count == 1
            ? "Just you — solo rounds play Individual."
            : "Add up to 8 on the next step."
    }

    /// Clamps the read side to 4 so a 5–8 party keeps Foursome+ lit;
    /// the picker's own is-active guard then makes tapping it a no-op
    /// for any party of 4 or more.
    private var playerCountBinding: Binding<Int> {
        Binding(
            get: { min(viewModel.seats.count, 4) },
            set: { count in
                withAnimation(.easeOut(duration: 0.18)) {
                    viewModel.setPlayerCount(count)
                }
            }
        )
    }

    /// A collapsed, answered group — tap to re-open it, like the web's
    /// StepChip.
    private func roundChip(label: String, summary: String, group: Int) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.22)) {
                viewModel.reopenRoundGroup(group)
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(label)
                        .font(SticksFont.mono(9))
                        .kerning(1.1)
                        .foregroundStyle(Color.sticksGreen)

                    Text(summary)
                        .font(SticksFont.sans(14.5, weight: .semibold))
                        .foregroundStyle(Color.sticksInk)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text("EDIT")
                    .font(SticksFont.mono(10))
                    .kerning(0.8)
                    .foregroundStyle(Color.sticksGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.sticksGreen.opacity(0.1))
                    .clipShape(.capsule)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
            .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("\(label): \(summary). Double tap to edit.")
    }

    /// Inline advance for a reveal group — green-tinted, deliberately
    /// lighter than the footer CTA.
    private func roundContinueButton(from group: Int, label: String) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.22)) {
                viewModel.advanceRound(from: group)
            }
        } label: {
            HStack(spacing: 7) {
                Text(label)
                    .font(SticksFont.sans(14, weight: .semibold))
                    .kerning(0.5)

                if label == "CONTINUE" {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 12, weight: .bold))
                }
            }
            .foregroundStyle(Color.sticksGreen)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(Color.sticksGreen.opacity(0.1))
            .clipShape(.rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.sticksGreen.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(PressableButtonStyle())
    }

    /// "7/11 2:05PM · 18 holes" — the web's chip summary shape.
    private static let teeTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d h:mma"
        return formatter
    }()

    private var teeHolesSummary: String {
        "\(Self.teeTimeFormatter.string(from: viewModel.teeTime)) · \(holesLabel)"
    }

    /// A shotgun group has to see their own start reflected back before
    /// they commit — scoring against the wrong holes ruins the round.
    private var holesLabel: String {
        switch viewModel.holesChoice {
        case .full18:
            let start = viewModel.effectiveStartingHole
            return start == 1 ? "18 holes" : "18 holes from \(start)"
        case .front9: return "Front 9"
        case .back9: return "Back 9"
        }
    }

    /// Player count first, then format, then scoring — reading the
    /// chip replays the order the questions were asked. Server labels
    /// throughout: "Teams", never the stored "SCRAMBLE".
    private var formatSummary: String {
        let formatName = viewModel.selectedFormatOption?.label ?? "Individual"
        let scoring = viewModel.roundOptions.scoringMode(id: viewModel.scoringMode)?.label
            ?? (viewModel.scoringMode == "GROSS" ? "Gross" : "Net")
        // Teams + a named game reads the game, since that's the round's
        // whole competition ("Foursome · Teams · Best Ball · Net").
        let game = viewModel.format == "SCRAMBLE" && viewModel.teamsGame != "SCRAMBLE"
            ? " · \(viewModel.roundOptions.teamRule(id: viewModel.teamsGame)?.label ?? "")"
            : ""
        return "\(playerCountLabel) · \(formatName)\(game) · \(scoring)"
    }

    private var playerCountLabel: String {
        switch viewModel.seats.count {
        case 1: return "Solo"
        case 2: return "Twosome"
        case 3: return "Threesome"
        case 4: return "Foursome"
        default: return "\(viewModel.seats.count) players"
        }
    }

    // MARK: - Course

    @ViewBuilder private var courseSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("COURSE")

            if let course = viewModel.selectedCourse {
                selectedCourseChip(course)
            } else {
                courseSearchField

                if viewModel.nearMeFailed {
                    Text("Couldn't find you — search by name instead.")
                        .font(SticksFont.mono(10.5))
                        .foregroundStyle(Color.sticksMuted)
                }

                if !viewModel.courseResults.isEmpty {
                    courseResultsCard
                } else if viewModel.isSearchingCourses || viewModel.isLocating {
                    HStack(spacing: 8) {
                        ProgressView().tint(Color.sticksGreen).controlSize(.small)
                        Text(viewModel.isLocating ? "Finding courses near you…" : "Searching…")
                            .font(SticksFont.mono(11))
                            .foregroundStyle(Color.sticksFaint)
                    }
                    .padding(.leading, 4)
                }

                // Slice 95: the escape hatch for a course the search
                // doesn't know — a mailto link to the server's support
                // address with a pre-filled subject. Never hard-coded,
                // and hidden entirely when the server sends no address.
                if let email = viewModel.roundOptions.supportEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !email.isEmpty {
                    addCourseNote(email: email)
                }
            }
        }
    }

    /// "Can't find your course? Ask us to add it →" — opens the mail
    /// composer with the subject pre-filled so the request is one tap.
    private func addCourseNote(email: String) -> some View {
        Button {
            var components = URLComponents()
            components.scheme = "mailto"
            components.path = email
            components.queryItems = [URLQueryItem(name: "subject", value: "Add a course")]
            if let url = components.url {
                UIApplication.shared.open(url)
            }
        } label: {
            (
                Text("Can't find your course? ")
                    .foregroundStyle(Color.sticksMuted)
                + Text("Ask us to add it →")
                    .foregroundStyle(Color.sticksGreen)
                    .underline()
            )
            .font(SticksFont.sans(13))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityLabel("Can't find your course? Email \(email) to add it")
    }

    private var courseSearchField: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.sticksFaint)

                TextField(
                    "",
                    text: Bindable(viewModel).courseQuery,
                    prompt: Text("Search courses…")
                        .font(SticksFont.sans(15))
                        .foregroundStyle(Color.sticksFaint)
                )
                .font(SticksFont.sans(15))
                .foregroundStyle(Color.sticksInk)
                .autocorrectionDisabled()
                .focused($isCourseFieldFocused)
                .onChange(of: viewModel.courseQuery) { _, _ in
                    viewModel.searchCourses(session: session)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(Color.sticksPanel2)
            .clipShape(.rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isCourseFieldFocused ? Color.sticksGreen : Color.sticksHairline, lineWidth: 1)
            )
            .shadow(color: isCourseFieldFocused ? Color.sticksGreen.opacity(0.25) : .clear, radius: 5)

            if !viewModel.isLocationDenied {
                nearMeButton
            }
        }
    }

    private var nearMeButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { await viewModel.findNearby(session: session) }
        } label: {
            Group {
                if viewModel.isLocating {
                    ProgressView().tint(Color.sticksGreen).controlSize(.small)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text("NEAR ME")
                            .font(SticksFont.mono(10.5))
                            .kerning(0.8)
                    }
                    .foregroundStyle(Color.sticksGreen)
                }
            }
            .padding(.horizontal, 13)
            .frame(height: 50)
            .background(Color.sticksPanel2)
            .clipShape(.rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(viewModel.isLocating)
        .accessibilityLabel("Find courses near me")
    }

    /// With nothing typed the list is the "near me" set: show only the
    /// three closest so the saved setups and the rest of the page stay
    /// on screen. Typing a query shows the usual search results.
    private var visibleCourseResults: [CourseResult] {
        if viewModel.courseQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            let nearest = viewModel.courseResults.sorted {
                ($0.distanceMi ?? .greatestFiniteMagnitude) < ($1.distanceMi ?? .greatestFiniteMagnitude)
            }
            return Array(nearest.prefix(3))
        }
        return Array(viewModel.courseResults.prefix(8))
    }

    private var courseResultsCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(visibleCourseResults.enumerated()), id: \.element.id) { index, course in
                if index > 0 {
                    Rectangle().fill(Color.sticksHairline).frame(height: 1)
                }
                Button {
                    withAnimation(.easeOut(duration: 0.22)) {
                        viewModel.selectCourse(course, session: session)
                    }
                    isCourseFieldFocused = false
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    courseRow(course)
                }
                .buttonStyle(RowPressStyle())
            }
        }
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
    }

    private func courseRow(_ course: CourseResult) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(course.name)
                    .font(SticksFont.display(16))
                    .foregroundStyle(Color.sticksInk)
                    .lineLimit(1)

                Text(courseMeta(course))
                    .font(SticksFont.mono(11, weight: .regular))
                    .foregroundStyle(Color.sticksMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let distance = course.distanceMi {
                Text(String(format: "%.1f MI", distance))
                    .font(SticksFont.mono(10))
                    .foregroundStyle(Color.sticksGreen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.sticksGreen.opacity(0.1))
                    .clipShape(.capsule)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(.rect)
    }

    private func selectedCourseChip(_ course: CourseResult) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "flag.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.sticksCream)
                .frame(width: 38, height: 38)
                .background(Color.sticksGreen)
                .clipShape(.rect(cornerRadius: 11))

            VStack(alignment: .leading, spacing: 2) {
                Text(course.name)
                    .font(SticksFont.display(18))
                    .foregroundStyle(Color.sticksInk)
                    .lineLimit(1)

                Text(courseMeta(course))
                    .font(SticksFont.mono(11, weight: .regular))
                    .foregroundStyle(Color.sticksMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                withAnimation(.easeOut(duration: 0.22)) {
                    viewModel.selectedCourse = nil
                }
            } label: {
                Text("CHANGE")
                    .font(SticksFont.mono(10))
                    .kerning(0.8)
                    .foregroundStyle(Color.sticksGreen)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.sticksGreen.opacity(0.1))
                    .clipShape(.capsule)
            }
        }
        .padding(12)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.sticksGreen.opacity(0.45), lineWidth: 1)
        )
    }

    private func courseMeta(_ course: CourseResult) -> String {
        var parts: [String] = []
        if let city = course.city, !city.isEmpty { parts.append(city) }
        parts.append("\(course.holes) holes")
        return parts.joined(separator: " · ")
    }

    // MARK: - Scoring

    /// Net · Gross · Custom — the Custom mode ("the group sets the
    /// strokes given") was missing from the app entirely before 92.
    private var scoringSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("SCORING")

            SegmentPicker(
                options: viewModel.roundOptions.scoringModes.map { ($0.id, $0.label) },
                selection: Bindable(viewModel).scoringMode
            )

            if let mode = viewModel.roundOptions.scoringMode(id: viewModel.scoringMode) {
                scoringModeBlurb(mode)
            }
        }
    }

    /// "HANDICAP — Lowest gross minus handicap wins."
    private func scoringModeBlurb(_ mode: RoundScoringMode) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let hint = mode.hint {
                Text(hint.uppercased())
                    .font(SticksFont.mono(9))
                    .kerning(1)
                    .foregroundStyle(Color.sticksGreen)
            }
            Text(mode.blurb)
                .font(SticksFont.mono(10.5, weight: .regular))
                .foregroundStyle(Color.sticksFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Format (slice 39 / 92)

    /// Individual · Teams · Individual and Team — the server's words,
    /// never the stored enum. A format the chosen player count can't
    /// play is HIDDEN (a twosome is never offered a team format), and a
    /// format outgrown by shrinking falls back to Individual in the
    /// view model rather than sitting unplayable on screen.
    private var formatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("ROUND FORMAT")

            let columns = [GridItem(.adaptive(minimum: 140), spacing: 8)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(viewModel.availableFormats) { option in
                    formatChip(option)
                }
            }

            if let blurb = viewModel.selectedFormatOption?.blurb {
                Text(blurb)
                    .font(SticksFont.mono(10.5, weight: .regular))
                    .foregroundStyle(Color.sticksFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func formatChip(_ option: RoundFormatOption) -> some View {
        let isActive = viewModel.format == option.id
        return Button {
            withAnimation(.easeOut(duration: 0.18)) {
                viewModel.format = option.id
            }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            Text(option.label)
                .font(SticksFont.sans(13.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isActive ? Color.sticksCream : Color.sticksMuted)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(isActive ? Color.sticksGreen : Color.sticksPanel2)
                .clipShape(.rect(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(isActive ? Color.clear : Color.sticksHairline, lineWidth: 1)
                )
                .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("Format \(option.label)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: - Team questions (slice 92)

    /// Teams asks WHICH game the two sides play: a true scramble, or
    /// one of the team-vs-team rules as the round's whole competition
    /// (single choice — this IS the game, not boards running alongside).
    /// A non-scramble game posts as BOTH, so the team-handicap question
    /// gives way to the round's Net/Gross/Custom scoring.
    private var teamGameSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("TEAM GAME")

            let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                teamGameChip(
                    id: "SCRAMBLE", label: "Scramble",
                    blurb: "Both play their own balls, the better lie is taken each shot — one ball per side is recorded.")
                ForEach(viewModel.teamRuleChoices) { rule in
                    teamGameChip(id: rule.id, label: rule.label, blurb: rule.blurb)
                }
            }

            // The one picked game's options (Vegas's stake, birdie
            // flip, doubling holes) right under the grid.
            if viewModel.teamsGame != "SCRAMBLE",
               let rule = viewModel.teamRuleChoices.first(where: { $0.id == viewModel.teamsGame }),
               !rule.options.isEmpty {
                teamRuleSettingsPanel(rule)
            }
        }
        .padding(.top, 4)
    }

    private func teamGameChip(id: String, label: String, blurb: String) -> some View {
        let isActive = viewModel.teamsGame == id
        return Button {
            withAnimation(.easeOut(duration: 0.18)) {
                viewModel.teamsGame = id
            }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12, weight: .semibold))
                    Text(label)
                        .font(SticksFont.sans(13.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .foregroundStyle(isActive ? Color.sticksGreen : Color.sticksMuted)

                Text(blurb)
                    .font(SticksFont.sans(11))
                    .foregroundStyle(Color.sticksFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
            .background(isActive ? Color.sticksGreen.opacity(0.1) : Color.sticksPanel2)
            .clipShape(.rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isActive ? Color.sticksGreen.opacity(0.45) : Color.sticksHairline, lineWidth: 1)
            )
            .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .animation(.easeOut(duration: 0.12), value: isActive)
        .accessibilityLabel("Team game \(label)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    /// Only asked for a true scramble: how a SIDE's score is
    /// handicapped — no allowance, the average, or set by hand.
    private var teamHandicapSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("TEAM HANDICAP")

            SegmentPicker(
                options: viewModel.roundOptions.teamHandicapModes.map { ($0.id, $0.label) },
                selection: Bindable(viewModel).teamHandicap
            )

            if let mode = viewModel.roundOptions.teamHandicapMode(id: viewModel.teamHandicap) {
                Text(mode.blurb)
                    .font(SticksFont.mono(10.5, weight: .regular))
                    .foregroundStyle(Color.sticksFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Team-vs-team rules, multi-select — every rule picked runs
    /// simultaneously with its own leaderboard, which is why these are
    /// checkboxes and not a picker. Only on Individual and Team: a
    /// Scramble records one ball per team and none of the rules (they
    /// all compare two balls per side) can be computed there, so the
    /// section — and any selection — is simply gone when Scramble is on.
    private var roundTeamRulesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionLabel("TEAM RULES")
                Spacer()
                if !viewModel.teamRulesAreValid {
                    Text("PICK AT LEAST ONE")
                        .font(SticksFont.mono(9.5))
                        .kerning(0.8)
                        .foregroundStyle(Color.sticksError)
                }
            }

            let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(viewModel.teamRuleChoices) { rule in
                    teamRuleChip(rule)
                }
            }

            // Each picked rule with options gets its panel, in pick
            // order — the multi-select twin of the side games' inline
            // settings.
            ForEach(Array(viewModel.teamRuleChoices
                .filter { viewModel.teamRules.contains($0.id) && !$0.options.isEmpty }
                .enumerated()), id: \.element.id) { _, rule in
                teamRuleSettingsPanel(rule)
                    .transition(.opacity)
            }

            Text("Every rule you pick gets its own board. Teams are set on the Players step.")
                .font(SticksFont.mono(10.5, weight: .regular))
                .foregroundStyle(Color.sticksFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
        .animation(.easeOut(duration: 0.15), value: viewModel.teamRuleDrafts)
    }

    /// One picked team rule's served options — the side games' inline
    /// renderer against the rule's own fields, stored under a
    /// TEAM_RULE-namespaced kind.
    private func teamRuleSettingsPanel(_ rule: TeamRuleChoice) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(rule.label.uppercased())
                .font(SticksFont.mono(9.5))
                .kerning(1)
                .foregroundStyle(Color.sticksGreen)
            ForEach(rule.options) { setting in
                if viewModel.isSettingActive(
                    kind: CreateMatchViewModel.teamRuleSettingKind(rule.id),
                    setting, in: rule.options
                ) {
                    settingField(kind: CreateMatchViewModel.teamRuleSettingKind(rule.id), setting)
                        .transition(.opacity)
                }
            }
        }
        .padding(12)
        .background(Color.sticksPanel2.opacity(0.55))
        .clipShape(.rect(cornerRadius: 10))
        .animation(.easeOut(duration: 0.15), value: viewModel.teamRuleDrafts)
    }

    // MARK: - Players

    private var playersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionLabel("PLAYERS")

                Spacer()

                Text("\(viewModel.seats.count)/8")
                    .font(SticksFont.mono(10.5))
                    .foregroundStyle(Color.sticksFaint)
            }

            if viewModel.scoringMode == "GROSS" {
                Text("Handicaps are kept for net scoring.")
                    .font(SticksFont.mono(10.5, weight: .regular))
                    .foregroundStyle(Color.sticksFaint)
            }

            if viewModel.usesTeams {
                teamSummary
            }

            VStack(spacing: 10) {
                ForEach($viewModel.seats) { $seat in
                    VStack(spacing: 8) {
                        SeatRow(
                            seat: $seat,
                            tees: viewModel.tees,
                            showsTeam: viewModel.usesTeams,
                            focusedSeat: $focusedSeat,
                            onSelectTeam: { team in
                                viewModel.setTeam(seatId: seat.id, team: team)
                                UISelectionFeedbackGenerator().selectionChanged()
                            },
                            onSelectTee: { tee in
                                viewModel.setTee(seatId: seat.id, teeId: tee.id)
                                UISelectionFeedbackGenerator().selectionChanged()
                            },
                            onNameEdited: { query in
                                viewModel.unlinkIfEdited(seatId: seat.id)
                                viewModel.searchPlayers(query: query, session: session)
                            },
                            onStep: { delta in
                                viewModel.stepHandicap(seatId: seat.id, by: delta)
                            },
                            onRemove: {
                                if focusedSeat == seat.id { focusedSeat = nil }
                                withAnimation(.easeOut(duration: 0.18)) {
                                    viewModel.removeSeat(id: seat.id)
                                }
                            }
                        )

                        if focusedSeat == seat.id, !seat.isMe {
                            suggestionsCard(for: seat)
                        }
                    }
                }
            }

            if viewModel.canAddSeat {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        viewModel.addSeat()
                    }
                    if let newSeat = viewModel.seats.last {
                        focusedSeat = newSeat.id
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .bold))
                        Text("Add player")
                            .font(SticksFont.sans(14, weight: .semibold))
                    }
                    .foregroundStyle(Color.sticksGreen)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Color.sticksGreen.opacity(0.07))
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.sticksGreen.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    )
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
        .animation(.easeOut(duration: 0.18), value: viewModel.usesTeams)
    }

    /// Live Team A / Team B tally for SCRAMBLE/BOTH — with the "both
    /// teams need a player" nudge while one side is empty.
    private var teamSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("TEAM A \(viewModel.teamACount)")
                    .font(SticksFont.mono(10.5))
                    .kerning(0.8)
                    .foregroundStyle(viewModel.teamACount > 0 ? Color.sticksGreen : Color.sticksError)

                Text("·")
                    .font(SticksFont.mono(10.5))
                    .foregroundStyle(Color.sticksFaint)

                Text("TEAM B \(viewModel.teamBCount)")
                    .font(SticksFont.mono(10.5))
                    .kerning(0.8)
                    .foregroundStyle(viewModel.teamBCount > 0 ? Color.sticksGreen : Color.sticksError)
            }

            if !viewModel.teamsAreValid {
                Text(
                    viewModel.seats.count < 2
                        ? "\(teamFormatName) needs at least 2 players — add one below."
                        : "Both teams need at least one player."
                )
                .font(SticksFont.mono(10.5, weight: .regular))
                .foregroundStyle(Color.sticksError)
            }
        }
        .animation(.easeOut(duration: 0.18), value: viewModel.teamsAreValid)
    }

    /// What put teams on screen — the format (server label: "Teams",
    /// "Individual and Team"), or the team-vs-team side game riding on
    /// an individual round.
    private var teamFormatName: String {
        if viewModel.format == "INDIVIDUAL" { return "Team vs team" }
        return viewModel.selectedFormatOption?.label ?? "Team vs team"
    }

    @ViewBuilder private func suggestionsCard(for seat: CreateMatchViewModel.Seat) -> some View {
        let suggestions = viewModel.suggestions(forQuery: seat.name)
        let isRecent = seat.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(isRecent ? "RECENT PARTNERS" : "PLAYERS")
                    .font(SticksFont.mono(9))
                    .kerning(1.1)
                    .foregroundStyle(Color.sticksFaint)
                    .padding(.horizontal, 14)
                    .padding(.top, 11)
                    .padding(.bottom, 7)

                ForEach(suggestions.prefix(5)) { suggestion in
                    Rectangle().fill(Color.sticksHairline).frame(height: 1)
                    Button {
                        viewModel.link(seatId: seat.id, to: suggestion)
                        focusedSeat = nil
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        suggestionRow(suggestion)
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
            .transition(.opacity)
        }
    }

    private func suggestionRow(_ suggestion: PlayerSuggestion) -> some View {
        HStack(spacing: 10) {
            PlayerBubble(name: suggestion.displayName, avatarUrl: suggestion.avatarUrl, seed: suggestion.userId, size: 28)

            VStack(alignment: .leading, spacing: 1) {
                Text(suggestion.displayName)
                    .font(SticksFont.sans(13.5, weight: .semibold))
                    .foregroundStyle(Color.sticksInk)
                    .lineLimit(1)

                Text("@\(suggestion.username)")
                    .font(SticksFont.mono(10, weight: .regular))
                    .foregroundStyle(Color.sticksFaint)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let handicap = suggestion.lastHandicap {
                Text("HCP \(CreateMatchViewModel.formatHandicap(handicap))")
                    .font(SticksFont.mono(10))
                    .foregroundStyle(Color.sticksMuted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.sticksPanel2)
                    .clipShape(.capsule)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(.rect)
    }

    // MARK: - Side games

    /// Slice 82: every game the web offers, as rows with the web's
    /// blurbs. Games this round can't play stay visible and disabled
    /// with the reason — a game you can see is a game you can learn.
    private var sideGamesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionLabel("SIDE GAMES")

                Text("OPTIONAL")
                    .font(SticksFont.mono(9))
                    .kerning(1)
                    .foregroundStyle(Color.sticksFaint)
            }

            VStack(spacing: 0) {
                ForEach(Array(CreateMatchViewModel.sideGameOptions.enumerated()), id: \.element.kind) { position, option in
                    if position > 0 {
                        Rectangle()
                            .fill(Color.sticksHairline.opacity(0.6))
                            .frame(height: 1)
                            .padding(.leading, 42)
                    }
                    VStack(spacing: 0) {
                        sideGameRow(option)
                            .tutorialAnchor(position == 0 ? TutorialAnchor.createSideGames : nil)
                        if viewModel.isSideGameOn(option.kind), option.kind != CreateMatchViewModel.teamVsTeam {
                            sideGameSettings(option)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
            }
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )

            if viewModel.isSideGameOn(CreateMatchViewModel.teamVsTeam) {
                teamRulesSection
            }
        }
        .animation(.easeOut(duration: 0.18), value: viewModel.sideGames)
    }

    private func sideGameRow(_ option: CreateMatchViewModel.SideGameOption) -> some View {
        let blocker = viewModel.blocker(for: option.kind)
        let isLocked = viewModel.isSideGameLocked(option.kind)
        let isOn = viewModel.isSideGameOn(option.kind)
        let isDisabled = blocker != nil || isLocked

        return Button {
            viewModel.toggleSideGame(option.kind)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isOn ? Color.sticksGreen : Color.sticksFaint)
                    .frame(width: 22, alignment: .leading)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(option.label)
                        .font(SticksFont.sans(15, weight: .semibold))
                        .foregroundStyle(isDisabled && !isOn ? Color.sticksMuted : Color.sticksInk)

                    Text(option.blurb)
                        .font(SticksFont.sans(12))
                        .foregroundStyle(Color.sticksMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let reason = blocker ?? (isLocked ? "On with the Both format" : nil) {
                        Text(reason.uppercased())
                            .font(SticksFont.mono(9.5))
                            .kerning(0.8)
                            .foregroundStyle(Color.sticksFaint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.sticksPanel2)
                            .clipShape(.rect(cornerRadius: 5))
                            .padding(.top, 1)
                    }
                }

                if isDisabled {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.sticksFaint)
                        .padding(.top, 3)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled && !isOn ? 0.62 : 1)
        .animation(.easeOut(duration: 0.12), value: isOn)
    }

    // MARK: Side-game settings (create step)

    /// The picked game's served settings, inline under its row — the
    /// same schema the mid-round editor renders, so a game is set up
    /// here instead of after the round starts. Choices show every
    /// option on screen (carry vs no carry is the whole decision).
    @ViewBuilder
    private func sideGameSettings(_ option: CreateMatchViewModel.SideGameOption) -> some View {
        if let schema = viewModel.sideGameSchema(for: option.kind) {
            if !schema.settingsComplete {
                // Stableford and BBB have in-app points editors on the
                // round screen; the rest (Match strokes, team rules)
                // are set up on the web.
                Text(SideGameConfigKind(rawValue: option.kind) != nil
                     ? "Plays the standard points table. Change it from the round once it's created."
                     : "Extra setup for this game, like per-player strokes, lives on the web once the round is created.")
                    .font(SticksFont.sans(11.5))
                    .foregroundStyle(Color.sticksFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 46)
                    .padding(.trailing, 14)
                    .padding(.bottom, 12)
            } else if !schema.settings.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(schema.settings) { setting in
                        if viewModel.isSettingActive(kind: option.kind, setting, in: schema) {
                            settingField(kind: option.kind, setting)
                                .transition(.opacity)
                        }
                    }
                }
                .padding(12)
                .background(Color.sticksPanel2.opacity(0.55))
                .clipShape(.rect(cornerRadius: 10))
                .padding(.leading, 46)
                .padding(.trailing, 14)
                .padding(.bottom, 12)
                .animation(.easeOut(duration: 0.15), value: viewModel.sideGameDrafts)
            }
        }
    }

    @ViewBuilder
    private func settingField(kind: String, _ setting: SideGameSetting) -> some View {
        switch setting.type {
        case "choice":
            VStack(alignment: .leading, spacing: 7) {
                settingLabel(setting.label)
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array((setting.choices ?? []).enumerated()), id: \.offset) { _, choice in
                        settingChoiceChip(kind: kind, setting: setting, choice: choice)
                    }
                }
                if let blurb = setting.blurb { settingBlurb(blurb) }
            }
        case "boolean":
            let isOn = Binding<Bool>(
                get: { viewModel.settingValue(kind: kind, setting)?.boolValue ?? false },
                set: {
                    viewModel.setSetting(kind: kind, key: setting.key, to: .flag($0))
                    UISelectionFeedbackGenerator().selectionChanged()
                }
            )
            Toggle(isOn: isOn) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(setting.label)
                        .font(SticksFont.sans(13.5, weight: .semibold))
                        .foregroundStyle(Color.sticksInk)
                    if let blurb = setting.blurb { settingBlurb(blurb) }
                }
            }
            .tint(Color.sticksGreen)
        case "number":
            settingStepper(kind: kind, setting)
        case "money":
            settingMoney(kind: kind, setting)
        default:
            // A type this build doesn't know — nothing, never a guess.
            EmptyView()
        }
    }

    private func settingLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(SticksFont.mono(9.5))
            .kerning(1)
            .foregroundStyle(Color.sticksMuted)
    }

    private func settingBlurb(_ text: String) -> some View {
        Text(text)
            .font(SticksFont.sans(11))
            .foregroundStyle(Color.sticksFaint)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settingChoiceChip(kind: String, setting: SideGameSetting, choice: SideGameSettingChoice) -> some View {
        let isOn = viewModel.settingValue(kind: kind, setting) == choice.value
        return Button {
            viewModel.setSetting(kind: kind, key: setting.key, to: choice.value)
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isOn ? Color.sticksGreen : Color.sticksFaint)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.label)
                        .font(SticksFont.sans(13, weight: .semibold))
                        .foregroundStyle(Color.sticksInk)
                    if let blurb = choice.blurb {
                        Text(blurb)
                            .font(SticksFont.sans(11))
                            .foregroundStyle(Color.sticksFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(isOn ? Color.sticksGreen.opacity(0.1) : Color.sticksCard)
            .clipShape(.rect(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(isOn ? Color.sticksGreen.opacity(0.45) : Color.sticksHairline, lineWidth: 1)
            )
            .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("\(setting.label): \(choice.label)")
        .accessibilityHint(choice.blurb ?? "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func settingStepper(kind: String, _ setting: SideGameSetting) -> some View {
        let step = setting.step ?? 1
        let lower = setting.min ?? 0
        let upper = setting.max ?? 99
        let value = viewModel.settingValue(kind: kind, setting)?.numberValue ?? lower
        let shown = Int(value.rounded())
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(setting.label)
                    .font(SticksFont.sans(13.5, weight: .semibold))
                    .foregroundStyle(Color.sticksInk)
                if let blurb = setting.blurb { settingBlurb(blurb) }
            }
            Spacer(minLength: 6)
            HStack(spacing: 0) {
                stepperButton("minus", enabled: value - step >= lower) {
                    viewModel.setSetting(kind: kind, key: setting.key, to: .number(max(lower, value - step)))
                }
                Text("\(shown)")
                    .font(SticksFont.mono(15, weight: .semibold))
                    .foregroundStyle(Color.sticksInk)
                    .monospacedDigit()
                    .frame(minWidth: 30)
                    .contentTransition(.numericText(value: value))
                    .animation(.snappy(duration: 0.2), value: value)
                stepperButton("plus", enabled: value + step <= upper) {
                    viewModel.setSetting(kind: kind, key: setting.key, to: .number(min(upper, value + step)))
                }
            }
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.sticksHairline, lineWidth: 1))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(setting.label)
        .accessibilityValue("\(shown)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                viewModel.setSetting(kind: kind, key: setting.key, to: .number(min(upper, value + step)))
            case .decrement:
                viewModel.setSetting(kind: kind, key: setting.key, to: .number(max(lower, value - step)))
            @unknown default: break
            }
        }
    }

    private func stepperButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(enabled ? Color.sticksGreen : Color.sticksFaint)
                .frame(width: 34, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!enabled)
    }

    /// Money: blank and 0 both mean "no money" (the server stores a
    /// stake only above zero), so clearing the field posts 0.
    private func settingMoney(kind: String, _ setting: SideGameSetting) -> some View {
        let focusKey = "\(kind).\(setting.key)"
        let current = viewModel.settingValue(kind: kind, setting)?.numberValue ?? 0
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(setting.label)
                    .font(SticksFont.sans(13.5, weight: .semibold))
                    .foregroundStyle(Color.sticksInk)
                if let blurb = setting.blurb { settingBlurb(blurb) }
            }
            Spacer(minLength: 6)
            HStack(spacing: 4) {
                Text("$")
                    .font(SticksFont.mono(13))
                    .foregroundStyle(Color.sticksMuted)
                MoneyAmountField(amount: current, minimum: setting.min ?? 0) { value in
                    viewModel.setSetting(kind: kind, key: setting.key, to: .number(value))
                }
                .focused($focusedSetting, equals: focusKey)
                .frame(width: 58)
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(focusedSetting == focusKey ? Color.sticksGreen.opacity(0.6) : Color.sticksHairline, lineWidth: 1)
            )
            .accessibilityLabel("\(setting.label), dollars")
        }
    }

    /// Team vs team is scored per rule — the server publishes a board
    /// for each one picked, so this is a multi-select, not a choice.
    private var teamRulesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("TEAM SCORING")

            let columns = [GridItem(.adaptive(minimum: 150), spacing: 8)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(viewModel.teamRuleChoices) { rule in
                    teamRuleChip(rule)
                }
            }

            ForEach(Array(viewModel.teamRuleChoices
                .filter { viewModel.teamRules.contains($0.id) && !$0.options.isEmpty }
                .enumerated()), id: \.element.id) { _, rule in
                teamRuleSettingsPanel(rule)
                    .transition(.opacity)
            }

            Text("Every rule you pick gets its own board. Teams are set on the Players step.")
                .font(SticksFont.mono(10.5, weight: .regular))
                .foregroundStyle(Color.sticksFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
        .animation(.easeOut(duration: 0.15), value: viewModel.teamRuleDrafts)
    }

    private func teamRuleChip(_ rule: TeamRuleChoice) -> some View {
        let isOn = viewModel.teamRules.contains(rule.id)
        return Button {
            viewModel.toggleTeamRule(rule.id)
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12, weight: .semibold))
                    Text(rule.label)
                        .font(SticksFont.sans(13.5, weight: .semibold))
                }
                .foregroundStyle(isOn ? Color.sticksGreen : Color.sticksMuted)

                Text(rule.blurb)
                    .font(SticksFont.sans(11))
                    .foregroundStyle(Color.sticksFaint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
            .background(isOn ? Color.sticksGreen.opacity(0.1) : Color.sticksPanel2)
            .clipShape(.rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isOn ? Color.sticksGreen.opacity(0.45) : Color.sticksHairline, lineWidth: 1)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .animation(.easeOut(duration: 0.12), value: isOn)
    }

    // MARK: - Group

    @ViewBuilder private var groupSection: some View {
        if !viewModel.groups.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionLabel("POST TO")

                Menu {
                    Button("Public (no group)") {
                        viewModel.selectedGroupId = nil
                    }
                    ForEach(viewModel.groups) { group in
                        Button(group.name) {
                            viewModel.selectedGroupId = group.id
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        if let group = selectedGroup {
                            Circle()
                                .fill(GroupIdentity.color(for: group.id))
                                .frame(width: 9, height: 9)
                            Text(group.name)
                                .font(SticksFont.sans(15, weight: .semibold))
                                .foregroundStyle(Color.sticksInk)
                                .lineLimit(1)
                        } else {
                            Image(systemName: "globe")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.sticksFaint)
                            Text("Public (no group)")
                                .font(SticksFont.sans(15))
                                .foregroundStyle(Color.sticksMuted)
                        }

                        Spacer()

                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.sticksFaint)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 50)
                    .background(Color.sticksPanel2)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.sticksHairline, lineWidth: 1)
                    )
                }
            }
        }
    }

    private var selectedGroup: SticksGroup? {
        viewModel.selectedGroupId.flatMap { id in
            viewModel.groups.first { $0.id == id }
        }
    }

    // MARK: - Footer (Back / Next / Create)

    private var footerBar: some View {
        VStack(spacing: 10) {
            if let error = viewModel.createError {
                Text(error)
                    .font(SticksFont.sans(13))
                    .foregroundStyle(Color.sticksError)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                if step != visibleSteps.first {
                    backButton
                }

                Button {
                    if isLastStep {
                        create()
                    } else {
                        goNext()
                    }
                } label: {
                    Group {
                        if viewModel.isCreating {
                            ProgressView().tint(Color.sticksCream)
                        } else {
                            HStack(spacing: 7) {
                                Text(primaryLabel)
                                    .font(SticksFont.sans(15, weight: .bold))
                                    .kerning(0.6)

                                if !isLastStep {
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 13, weight: .bold))
                                }
                            }
                            .foregroundStyle(Color.sticksCream)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                }
                .buttonStyle(CreateLedgeButtonStyle(showsLedge: isPrimaryEnabled))
                .disabled(!isPrimaryEnabled)
                .opacity(isPrimaryEnabled ? 1 : 0.5)
                .tutorialAnchor(TutorialAnchor.createPrimary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Color.sticksBg.opacity(0.97))
        .animation(.easeOut(duration: 0.18), value: step)
    }

    private var primaryLabel: String {
        guard isLastStep else { return "NEXT" }
        return viewModel.isEditing ? "SAVE CHANGES" : "CREATE ROUND"
    }

    private var backButton: some View {
        Button {
            goBack()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 12, weight: .bold))
                Text("BACK")
                    .font(SticksFont.mono(11))
                    .kerning(1)
            }
            .foregroundStyle(Color.sticksMuted)
            .frame(width: 92, height: 52)
            .background(Color.sticksPanel2)
            .clipShape(.rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(viewModel.isCreating)
        .accessibilityLabel("Back")
    }

    /// After a successful create: when the course has no handicap
    /// row on the server, offer the photographed-scorecard prompt
    /// before handing the new round back. Any failure or uncertainty
    /// proceeds exactly as before — the round exists either way.
    /// Edit mode never prompts (the round may already carry scores),
    /// and nine-hole rounds skip it (the card row is an 18 ranking).
    private func continueAfterCreate(_ matchId: String) async {
        guard !viewModel.isEditing, viewModel.holes == 18 else {
            onCreated(matchId)
            return
        }
        if let row = viewModel.courseStrokeIndexFromTees,
           row.count == 18, Set(row) == Set(1 ... 18) {
            onCreated(matchId)
            return
        }
        guard let token = session.token,
              let detail = try? await APIClient.shared.matchDetail(id: matchId, token: token)
        else {
            onCreated(matchId)
            return
        }
        if detail.match.strokeIndex.count == 18 {
            onCreated(matchId)
            return
        }
        activeCover = .strokeIndex(matchId: matchId)
    }

    private func create() {
        guard viewModel.canCreate else { return }
        focusedSeat = nil
        focusedSetting = nil
        Task {
            if let matchId = await viewModel.create(session: session) {
                if viewModel.settingsSaveFailed {
                    // The round exists — say so, then carry on to it.
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    createdMatchId = matchId
                    showsSettingsSaveAlert = true
                    return
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await continueAfterCreate(matchId)
            } else if viewModel.createError != nil {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }
}

// MARK: - Money field

/// A dollar amount typed on a decimal pad. Commits on every keystroke —
/// a decimal pad has no return key, so a value-formatted field could
/// still be uncommitted when Create is tapped. Blank commits 0, which
/// the server reads as "no money".
private struct MoneyAmountField: View {
    let amount: Double
    let minimum: Double
    let onChange: (Double) -> Void
    @State private var text = ""

    var body: some View {
        TextField("0", text: $text)
            .font(SticksFont.mono(14, weight: .semibold))
            .foregroundStyle(Color.sticksInk)
            .multilineTextAlignment(.trailing)
            .keyboardType(.decimalPad)
            .onAppear {
                text = amount > 0 ? amount.formatted(.number.grouping(.never)) : ""
            }
            .onChange(of: text) { _, newValue in
                let normalized = newValue.replacingOccurrences(of: ",", with: ".")
                let parsed = Double(normalized) ?? 0
                onChange(Swift.max(minimum, parsed))
            }
    }
}

// MARK: - Seat row

private struct SeatRow: View {
    @Binding var seat: CreateMatchViewModel.Seat
    let tees: [CourseTee]
    /// True for SCRAMBLE/BOTH — shows the Team A / Team B toggle.
    let showsTeam: Bool
    var focusedSeat: FocusState<UUID?>.Binding
    let onSelectTeam: (Int) -> Void
    let onSelectTee: (CourseTee) -> Void
    let onNameEdited: (String) -> Void
    let onStep: (Double) -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            mainRow

            if !tees.isEmpty {
                Rectangle()
                    .fill(Color.sticksHairline)
                    .frame(height: 1)
                    .padding(.horizontal, 12)

                teeRow
            }

            if showsTeam {
                Rectangle()
                    .fill(Color.sticksHairline)
                    .frame(height: 1)
                    .padding(.horizontal, 12)

                teamRow
            }
        }
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.18), value: tees.isEmpty)
        .animation(.easeOut(duration: 0.18), value: showsTeam)
    }

    // MARK: Team picker (slice 39)

    /// Team A / Team B toggle for SCRAMBLE and BOTH rounds.
    private var teamRow: some View {
        HStack(spacing: 8) {
            Text("TEAM")
                .font(SticksFont.mono(9))
                .kerning(1.1)
                .foregroundStyle(Color.sticksFaint)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                teamButton(0, label: "A")
                teamButton(1, label: "B")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private func teamButton(_ team: Int, label: String) -> some View {
        let isActive = seat.team == team
        return Button {
            guard !isActive else { return }
            onSelectTeam(team)
        } label: {
            Text(label)
                .font(SticksFont.mono(10.5))
                .kerning(0.6)
                .foregroundStyle(isActive ? Color.sticksCream : Color.sticksMuted)
                .frame(width: 44, height: 26)
                .background(isActive ? Color.sticksGreen : Color.sticksPanel2)
                .clipShape(.capsule)
                .overlay(
                    Capsule()
                        .stroke(isActive ? Color.clear : Color.sticksHairline, lineWidth: 1)
                )
        }
        .animation(.easeOut(duration: 0.12), value: isActive)
        .accessibilityLabel("Team \(label) for \(seat.name.isEmpty ? "player" : seat.name)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var mainRow: some View {
        HStack(spacing: 10) {
            PlayerBubble(
                name: seat.name,
                avatarUrl: seat.avatarUrl,
                seed: seat.userId ?? seat.id.uuidString,
                size: 34,
                isMe: seat.isMe
            )

            VStack(alignment: .leading, spacing: 1) {
                if seat.isMe {
                    (
                        Text(seat.name).foregroundStyle(Color.sticksInk)
                        + Text("  (you)").foregroundStyle(Color.sticksFaint)
                    )
                    .font(SticksFont.sans(14.5, weight: .semibold))
                    .lineLimit(1)
                } else {
                    TextField(
                        "",
                        text: $seat.name,
                        prompt: Text("Player name")
                            .font(SticksFont.sans(14.5))
                            .foregroundStyle(Color.sticksFaint)
                    )
                    .font(SticksFont.sans(14.5, weight: .semibold))
                    .foregroundStyle(Color.sticksInk)
                    .autocorrectionDisabled()
                    .focused(focusedSeat, equals: seat.id)
                    .onChange(of: seat.name) { _, newValue in
                        guard focusedSeat.wrappedValue == seat.id else { return }
                        onNameEdited(newValue)
                    }
                }

                if let username = seat.username {
                    Text("@\(username)")
                        .font(SticksFont.mono(10, weight: .regular))
                        .foregroundStyle(Color.sticksFaint)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            handicapStepper

            if !seat.isMe {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.sticksFaint)
                        .frame(width: 28, height: 28)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Remove \(seat.name.isEmpty ? "player" : seat.name)")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, seat.isMe ? 12 : 6)
        .padding(.vertical, 10)
    }

    // MARK: Tee picker

    private var selectedTee: CourseTee? {
        tees.first { $0.id == seat.teeId }
    }

    /// Compact per-seat tee menu — always seeded with the course default
    /// when tees exist, so it never blocks Create.
    private var teeRow: some View {
        Menu {
            ForEach(tees) { tee in
                Button {
                    onSelectTee(tee)
                } label: {
                    if tee.id == seat.teeId {
                        Label(Self.teeLabel(tee, withEstTag: true), systemImage: "checkmark")
                    } else {
                        Text(Self.teeLabel(tee, withEstTag: true))
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text("TEE")
                    .font(SticksFont.mono(9))
                    .kerning(1.1)
                    .foregroundStyle(Color.sticksFaint)

                Spacer(minLength: 8)

                if let tee = selectedTee {
                    Text(Self.teeLabel(tee, withEstTag: false))
                        .font(SticksFont.mono(10.5))
                        .foregroundStyle(Color.sticksInk)
                        .lineLimit(1)

                    if tee.estimated {
                        Text("est.")
                            .font(SticksFont.mono(8.5, weight: .regular))
                            .foregroundStyle(Color.sticksFaint)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.sticksPanel2)
                            .clipShape(.capsule)
                    }
                } else {
                    Text("Choose tee")
                        .font(SticksFont.mono(10.5, weight: .regular))
                        .foregroundStyle(Color.sticksMuted)
                }

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.sticksFaint)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .contentShape(.rect)
        }
        .accessibilityLabel("Tee for \(seat.name.isEmpty ? "player" : seat.name)")
    }

    /// "Blue · M · 70.0/118 · 6445y" (+ " · est." inside menus, where
    /// the tag can't render as a separate chip).
    private static func teeLabel(_ tee: CourseTee, withEstTag: Bool) -> String {
        var parts = [
            tee.name,
            tee.gender,
            String(format: "%.1f", tee.rating) + "/\(tee.slope)",
        ]
        if let yardage = tee.yardage {
            parts.append("\(yardage)y")
        }
        if withEstTag, tee.estimated {
            parts.append("est.")
        }
        return parts.joined(separator: " · ")
    }

    /// −/+ around a typeable handicap value. Blank = invalid (the
    /// create button stays disabled), not zero.
    private var handicapStepper: some View {
        HStack(spacing: 0) {
            stepButton(glyph: "minus", delta: -1)

            TextField("", text: $seat.handicapText)
                .font(SticksFont.mono(13.5))
                .foregroundStyle(
                    CreateMatchViewModel.parseHandicap(seat.handicapText) == nil
                        ? Color.sticksError
                        : Color.sticksInk
                )
                .multilineTextAlignment(.center)
                .keyboardType(.numbersAndPunctuation)
                .frame(width: 44)

            stepButton(glyph: "plus", delta: 1)
        }
        .frame(height: 36)
        .background(Color.sticksPanel2)
        .clipShape(.rect(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
        .accessibilityLabel("Handicap")
    }

    private func stepButton(glyph: String, delta: Double) -> some View {
        Button {
            onStep(delta)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } label: {
            Image(systemName: glyph)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.sticksMuted)
                .frame(width: 30, height: 36)
                .contentShape(.rect)
        }
    }
}

// MARK: - Pieces

/// Avatar bubble — photo when a URL exists, otherwise initials on a
/// stable identity color (green for the signed-in user's seat).
private struct PlayerBubble: View {
    let name: String
    let avatarUrl: String?
    let seed: String
    let size: CGFloat
    var isMe = false

    var body: some View {
        Group {
            if let avatarUrl, let url = URL(string: avatarUrl) {
                Color.sticksPanel2
                    .overlay {
                        RemoteAvatarImage(url: url) {
                            initialsView
                        }
                        .allowsHitTesting(false)
                    }
            } else {
                initialsView
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }

    private var initialsView: some View {
        Text(initials)
            .font(SticksFont.label(size * 0.34, weight: .bold))
            .foregroundStyle(Color.sticksCream)
            .frame(width: size, height: size)
            .background(isMe ? Color.sticksGreen : GroupIdentity.color(for: seed))
    }

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first.map(String.init) }
        return letters.isEmpty ? "?" : letters.joined().uppercased()
    }
}

/// Equal-width mono segments — accent fill + cream when active,
/// panel2 + hairline when idle (the slice-16 segment language).
private struct SegmentPicker<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isActive = option.0 == selection
                Button {
                    guard !isActive else { return }
                    selection = option.0
                    UISelectionFeedbackGenerator().selectionChanged()
                } label: {
                    Text(option.1)
                        .font(SticksFont.mono(11.5))
                        .kerning(0.7)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(isActive ? Color.sticksCream : Color.sticksMuted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(isActive ? Color.sticksGreen : Color.sticksPanel2)
                        .clipShape(.rect(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(isActive ? Color.clear : Color.sticksHairline, lineWidth: 1)
                        )
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
        .animation(.easeOut(duration: 0.14), value: selection)
    }
}

/// Accent-filled button on a 2pt darker-green ledge that compresses on
/// press; no ledge while disabled. The ledge lives in a `.background`
/// so it can never size past the label — the old free-floating ZStack
/// shape was flexible and could balloon into a full-screen green block
/// (slice 39's Course-step takeover).
struct CreateLedgeButtonStyle: ButtonStyle {
    let showsLedge: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && showsLedge
        return configuration.label
            .background(Color.sticksGreen)
            .clipShape(.rect(cornerRadius: 12))
            .offset(y: pressed ? 2 : 0)
            .background {
                if showsLedge {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.sticksGreenDark)
                        .offset(y: 2)
                }
            }
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.sticksPanel2.opacity(0.6) : Color.clear)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

#Preview {
    CreateMatchView(
        user: User(id: "1", username: "tj", displayName: "Tj Sokoll"),
        session: SessionStore()
    ) { _ in }
}
