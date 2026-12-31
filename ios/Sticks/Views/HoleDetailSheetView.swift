//
//  HoleDetailSheetView.swift
//  Sticks
//
//  The optional per-hole detail sheet: fairway direction, where the
//  approach finished (a 3x3 grid — centre is a green in regulation),
//  putts, chips, sand, penalties and a private note. Every field is
//  optional independently; dismissing with nothing filled in sends
//  nothing. Only ever offered for the caller's own hole and only
//  when the `logHoleDetail` preference is on — the score itself
//  never depends on any of this.
//
//  Saves are tri-state against what the server already holds: a
//  field the player didn't touch in this visit is omitted (leave it
//  as it is); a field they deliberately cleared sends null.
//

import SwiftUI

struct HoleDetailSheetView: View {
    let matchId: String
    let hole: Int
    let par: Int
    let strokeIndex: Int?
    let session: SessionStore

    @Environment(\.dismiss) private var dismiss

    private enum FairwaySel {
        case hit, left, right

        var missName: String? {
            switch self {
            case .left: "LEFT"
            case .right: "RIGHT"
            case .hit: nil
            }
        }
    }

    /// Row-major 3x3 labels and their wire names. Index 4 is the green.
    private static let greenLabels = [
        "Long L", "Long", "Long R",
        "Left", "GREEN", "Right",
        "Short L", "Short", "Short R",
    ]
    private static let greenMissNames = [
        "LONG_LEFT", "LONG", "LONG_RIGHT",
        "LEFT", "", "RIGHT",
        "SHORT_LEFT", "SHORT", "SHORT_RIGHT",
    ]

    @State private var original: HoleDetail?
    @State private var loaded = false
    @State private var fairway: FairwaySel?
    @State private var greenCell: Int?
    @State private var putts: Int?
    @State private var chips: Int?
    @State private var sand: Int?
    @State private var penalties: Int?
    @State private var note = ""
    @State private var fairwayTouched = false
    @State private var greenTouched = false
    @State private var puttsTouched = false
    @State private var chipsTouched = false
    @State private var sandTouched = false
    @State private var penaltiesTouched = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if par != 3 {
                        fairwaySection
                    }
                    greenSection
                    puttsSection
                    countsSection
                    noteSection
                    if let errorMessage {
                        Text(errorMessage)
                            .font(SticksFont.sans(13))
                            .foregroundStyle(Color.sticksError)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }

            saveButton
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.sticksBg)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task { await loadExisting() }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("HOLE \(hole)")
                    .font(SticksFont.display(24, weight: .bold))
                    .foregroundStyle(Color.sticksInk)
                Text(subtitle)
                    .font(SticksFont.mono(11))
                    .kerning(0.6)
                    .foregroundStyle(Color.sticksMuted)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.sticksInk)
                    .frame(width: 36, height: 36)
                    .background(Color.sticksCard)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.sticksHairline, lineWidth: 1))
            }
            .accessibilityLabel("Close without saving")
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
    }

    private var subtitle: String {
        if let strokeIndex, strokeIndex > 0 {
            return "PAR \(par) · STROKE INDEX \(strokeIndex)"
        }
        return "PAR \(par)"
    }

    // MARK: - Sections

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(SticksFont.mono(11))
            .kerning(0.8)
            .foregroundStyle(Color.sticksMuted)
    }

    private var fairwaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("FAIRWAY")
            HStack(spacing: 8) {
                fairwayCell("Left", selection: .left)
                fairwayCell("Hit", selection: .hit)
                fairwayCell("Right", selection: .right)
            }
        }
    }

    private func fairwayCell(_ label: String, selection: FairwaySel) -> some View {
        let selected = fairway == selection
        return Button {
            fairwayTouched = true
            fairway = selected ? nil : selection
        } label: {
            Text(label)
                .font(SticksFont.sans(15, weight: .semibold))
                .foregroundStyle(selected ? Color.sticksCream : Color.sticksInk)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(selected ? Color.sticksInk : Color.sticksCard)
                .clipShape(.rect(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.sticksHairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Fairway \(label.lowercased())")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var greenSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("GREEN — WHERE IT FINISHED")
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 8),
                          GridItem(.flexible(), spacing: 8),
                          GridItem(.flexible(), spacing: 8)],
                spacing: 8
            ) {
                ForEach(0 ..< 9, id: \.self) { cell in
                    greenCellView(cell)
                }
            }
        }
    }

    private func greenCellView(_ cell: Int) -> some View {
        let selected = greenCell == cell
        let isCentre = cell == 4
        return Button {
            greenTouched = true
            greenCell = selected ? nil : cell
        } label: {
            Text(Self.greenLabels[cell])
                .font(SticksFont.sans(isCentre ? 14 : 13, weight: isCentre ? .bold : .semibold))
                .kerning(isCentre ? 0.6 : 0)
                .foregroundStyle(selected ? Color.sticksCream : Color.sticksInk)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(selected ? (isCentre ? Color.sticksGreen : Color.sticksInk) : Color.sticksCard)
                .clipShape(.rect(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.sticksHairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isCentre ? "Green in regulation" : "Approach finished \(Self.greenLabels[cell])")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var puttsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("PUTTS")
            HStack(spacing: 8) {
                ForEach([1, 2, 3], id: \.self) { value in
                    puttPill(value)
                }
                Spacer(minLength: 4)
                stepper(
                    value: putts,
                    onChange: { puttsTouched = true; putts = $0 }
                )
            }
        }
    }

    private func puttPill(_ value: Int) -> some View {
        let selected = putts == value
        return Button {
            puttsTouched = true
            putts = selected ? nil : value
        } label: {
            Text("\(value)")
                .font(SticksFont.sans(16, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(selected ? Color.sticksCream : Color.sticksInk)
                .frame(width: 56, height: 48)
                .background(selected ? Color.sticksInk : Color.sticksCard)
                .clipShape(.rect(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.sticksHairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(value) putts")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var countsSection: some View {
        HStack(alignment: .top, spacing: 12) {
            countColumn("CHIP", value: chips) { chipsTouched = true; chips = $0 }
            countColumn("SAND", value: sand) { sandTouched = true; sand = $0 }
            countColumn("PENALTY", value: penalties) { penaltiesTouched = true; penalties = $0 }
        }
    }

    private func countColumn(_ label: String, value: Int?, onChange: @escaping (Int?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel(label)
            stepper(value: value, compact: true, onChange: onChange)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// − value + stepper. Unset reads "–"; stepping down from 0 clears
    /// back to unset, so a deliberate 0 is recordable and so is
    /// "didn't track it".
    private func stepper(value: Int?, compact: Bool = false, onChange: @escaping (Int?) -> Void) -> some View {
        let buttonSize: CGFloat = compact ? 34 : 40
        return HStack(spacing: 6) {
            stepButton(system: "minus", enabled: value != nil) {
                guard let value else { return }
                onChange(value == 0 ? nil : value - 1)
            }
            .frame(width: buttonSize, height: buttonSize)
            Text(value.map(String.init) ?? "–")
                .font(SticksFont.sans(16, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.sticksInk)
                .frame(width: compact ? 24 : 28)
            stepButton(system: "plus", enabled: (value ?? 0) < 12) {
                onChange(min((value ?? 0) + 1, 12))
            }
            .frame(width: buttonSize, height: buttonSize)
        }
        .padding(.horizontal, 4)
        .background(Color.sticksCard)
        .clipShape(.rect(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.sticksHairline, lineWidth: 1)
        )
    }

    private func stepButton(system: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(enabled ? Color.sticksInk : Color.sticksFaint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionLabel("NOTE")
                Spacer()
                Text("\(note.count)/500")
                    .font(SticksFont.mono(10.5))
                    .foregroundStyle(Color.sticksFaint)
            }
            TextField("left it short on 14, club up", text: $note, axis: .vertical)
                .font(SticksFont.sans(15))
                .foregroundStyle(Color.sticksInk)
                .lineLimit(2 ... 4)
                .padding(12)
                .background(Color.sticksCard)
                .clipShape(.rect(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.sticksHairline, lineWidth: 1)
                )
                .onChange(of: note) {
                    if note.count > 500 {
                        note = String(note.prefix(500))
                    }
                }
            Text("Private — only you can see this note.")
                .font(SticksFont.sans(12))
                .foregroundStyle(Color.sticksMuted)
        }
    }

    private var saveButton: some View {
        Button {
            Task { await save() }
        } label: {
            Text("Save hole detail")
                .font(SticksFont.sans(16, weight: .bold))
                .foregroundStyle(Color.sticksCream)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Color.sticksGreen)
                .clipShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(isSaving || !loaded)
        .opacity(isSaving || !loaded ? 0.6 : 1)
    }

    // MARK: - Load and save

    private func loadExisting() async {
        guard let token = session.token else {
            loaded = true
            return
        }
        do {
            let holes = try await APIClient.shared.holeDetail(matchId: matchId, token: token)
            original = holes.first { $0.hole == hole }
        } catch {
            original = nil
        }
        if let original {
            if original.fairwayHit == true {
                fairway = .hit
            } else if original.fairwayHit == false {
                fairway = original.fairwayMiss == "LEFT" ? FairwaySel.left
                    : original.fairwayMiss == "RIGHT" ? FairwaySel.right : nil
            }
            if original.gir == true {
                greenCell = 4
            } else if original.gir == false, let miss = original.greenMiss,
                      let index = Self.greenMissNames.firstIndex(of: miss) {
                greenCell = index
            }
            putts = original.putts
            chips = original.chipShots
            sand = original.sandShots
            penalties = original.penalties
            note = original.note ?? ""
        }
        loaded = true
    }

    private func countField(_ value: Int?, touched: Bool, originalValue: Int?) -> DetailField<Int> {
        guard touched else { return .omit }
        if let value { return .set(value) }
        return originalValue != nil ? .clear : .omit
    }

    private func buildUpdate() -> HoleDetailUpdate {
        var update = HoleDetailUpdate(hole: hole)

        if par != 3, fairwayTouched {
            switch fairway {
            case .hit:
                update.fairwayHit = .set(true)
                // A hit has no miss side; clear any stale one. (The
                // server clears it too, but null is unambiguous.)
                if original?.fairwayMiss != nil {
                    update.fairwayMiss = .clear
                }
            case .left, .right:
                update.fairwayHit = .set(false)
                if let miss = fairway?.missName {
                    update.fairwayMiss = .set(miss)
                }
            case nil:
                if original?.fairwayHit != nil { update.fairwayHit = .clear }
                if original?.fairwayMiss != nil { update.fairwayMiss = .clear }
            }
        }

        if greenTouched {
            switch greenCell {
            case 4:
                update.gir = .set(true)
                if original?.greenMiss != nil { update.greenMiss = .clear }
            case .some(let cell):
                update.gir = .set(false)
                update.greenMiss = .set(Self.greenMissNames[cell])
            case nil:
                if original?.gir != nil { update.gir = .clear }
                if original?.greenMiss != nil { update.greenMiss = .clear }
            }
        }

        update.putts = countField(putts, touched: puttsTouched, originalValue: original?.putts)
        update.chipShots = countField(chips, touched: chipsTouched, originalValue: original?.chipShots)
        update.sandShots = countField(sand, touched: sandTouched, originalValue: original?.sandShots)
        update.penalties = countField(penalties, touched: penaltiesTouched, originalValue: original?.penalties)

        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != (original?.note ?? "") {
            update.note = trimmed.isEmpty ? .clear : .set(trimmed)
        }

        return update
    }

    private func hasAnyChange(_ update: HoleDetailUpdate) -> Bool {
        func changed<T>(_ field: DetailField<T>) -> Bool {
            if case .omit = field { return false }
            return true
        }
        return changed(update.fairwayHit) || changed(update.fairwayMiss)
            || changed(update.gir) || changed(update.greenMiss)
            || changed(update.putts) || changed(update.chipShots)
            || changed(update.sandShots) || changed(update.penalties)
            || changed(update.note)
    }

    private func save() async {
        let update = buildUpdate()
        guard hasAnyChange(update) else {
            dismiss()
            return
        }
        guard let token = session.token else {
            errorMessage = "You're signed out — sign in again to save this."
            return
        }
        isSaving = true
        errorMessage = nil
        do {
            try await APIClient.shared.saveHoleDetail(matchId: matchId, holes: [update], token: token)
            isSaving = false
            dismiss()
        } catch {
            isSaving = false
            errorMessage = "Couldn't save that. Check your connection and try again."
        }
    }
}
