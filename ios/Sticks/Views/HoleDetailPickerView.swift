//
//  HoleDetailPickerView.swift
//  Sticks
//
//  Hole chooser for the per-hole detail sheet, opened from the
//  round's menu. The server accepts detail for ANY hole at ANY time
//  (a played hole mid-round, a hole not yet reached, a finished
//  round) — the only door until now was the score sheet, which
//  can't open for a hole already played once the round is over.
//  Tapping a hole opens HoleDetailSheetView for it; saving again
//  corrects the stored record rather than duplicating it.
//

import SwiftUI

struct HoleDetailPickerView: View {
    let detail: MatchDetail
    let session: SessionStore

    @Environment(\.dismiss) private var dismiss
    @State private var sheetHole: PickerHole?

    private struct PickerHole: Identifiable {
        let index: Int
        var id: Int { index }
    }

    private var myPlayer: MatchDetailPlayer? {
        guard let myId = detail.myMatchPlayerId else { return nil }
        return detail.players.first { $0.id == myId }
    }

    var body: some View {
        VStack(spacing: 16) {
            header

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(0 ..< detail.holes, id: \.self) { index in
                        holeRow(index: index)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.sticksBg)
        .sheet(item: $sheetHole) { picked in
            HoleDetailSheetView(
                matchId: detail.id,
                hole: detail.holeNumber(at: picked.index),
                par: par(at: picked.index),
                strokeIndex: strokeIndex(at: picked.index),
                session: session
            )
        }
    }

    private func par(at index: Int) -> Int {
        detail.pars.indices.contains(index) ? detail.pars[index] : 4
    }

    private func strokeIndex(at index: Int) -> Int? {
        guard detail.strokeIndex.indices.contains(index) else { return nil }
        let value = detail.strokeIndex[index]
        return value > 0 ? value : nil
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("HOLE DETAIL")
                    .font(SticksFont.display(26))
                    .foregroundStyle(Color.sticksInk)
                Text("Your fairway, green and putts — any hole, anytime. Private, and it never changes your score.")
                    .font(SticksFont.sans(13))
                    .foregroundStyle(Color.sticksMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.sticksInk)
                    .frame(width: 32, height: 32)
                    .background(Color.sticksPanel2)
                    .clipShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
    }

    private func holeRow(index: Int) -> some View {
        let hole = detail.holeNumber(at: index)
        let score = myPlayer?.scoresByHole[hole]
        return Button {
            sheetHole = PickerHole(index: index)
        } label: {
            HStack(spacing: 10) {
                Text("Hole \(hole)")
                    .font(SticksFont.sans(15, weight: .semibold))
                    .foregroundStyle(Color.sticksInk)
                Text("Par \(par(at: index))")
                    .font(SticksFont.sans(12))
                    .foregroundStyle(Color.sticksMuted)
                if let strokeIndex = strokeIndex(at: index) {
                    Text("SI \(strokeIndex)")
                        .font(SticksFont.sans(12))
                        .foregroundStyle(Color.sticksFaint)
                }
                Spacer()
                if let score {
                    Text("\(score)")
                        .font(SticksFont.sans(13, weight: .bold))
                        .foregroundStyle(Color.sticksGreen)
                }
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
        .accessibilityLabel("Hole \(hole) detail")
    }
}
