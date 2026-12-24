//
//  ScorecardExportView.swift
//  Sticks
//
//  "EXPORT SCORECARD" — on a FINAL round, renders the scorecard as a
//  single shareable image (course header, hole/par rows, every player
//  ranked with OUT/IN/TOT splits, gross, to-par and net) and hands it
//  to the system share sheet. Pure local rendering — no networking,
//  no account needed to open the image afterwards.
//

import SwiftUI
import UIKit

// MARK: - Card on the round detail screen

struct ScorecardExportCard: View {
    let detail: MatchDetail

    @State private var showsExport = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("EXPORT SCORECARD")
                .font(SticksFont.label(11, weight: .semibold))
                .kerning(1.4)
                .foregroundStyle(Color.sticksFaint)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 12) {
                Text("A shareable image of the final scorecard — every hole, every player.")
                    .font(SticksFont.sans(12.5))
                    .foregroundStyle(Color.sticksMuted)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                Button {
                    showsExport = true
                } label: {
                    Label("Export scorecard image", systemImage: "square.and.arrow.up")
                        .font(SticksFont.sans(14, weight: .bold))
                        .kerning(1.5)
                        .foregroundStyle(Color.sticksCream)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.sticksGreen)
                        .clipShape(.rect(cornerRadius: 13))
                }
                .buttonStyle(PressableButtonStyle())
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
            .background(Color.sticksCard)
            .clipShape(.rect(cornerRadius: SticksMetrics.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: SticksMetrics.cardRadius)
                    .stroke(Color.sticksHairline, lineWidth: 1)
            )
        }
        .padding(.top, 6)
        .sheet(isPresented: $showsExport) {
            ScorecardExportSheet(detail: detail)
        }
    }
}

// MARK: - Export sheet (preview + share)

private struct ScorecardExportSheet: View {
    let detail: MatchDetail

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var fileURL: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                Text("Scorecard image")
                    .font(SticksFont.display(22))
                    .foregroundStyle(Color.sticksInk)
                Spacer()
                Button("Done") { dismiss() }
                    .font(SticksFont.sans(15, weight: .semibold))
                    .foregroundStyle(Color.sticksGreen)
            }

            if let image {
                // The card is far wider than the sheet, so show it at a
                // readable height and let the wearer pan sideways —
                // scaled-to-fit would shrink it to an illegible strip.
                ScrollView(.horizontal, showsIndicators: false) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 300)
                        .clipShape(.rect(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color.sticksHairline, lineWidth: 1)
                        )
                }

                Text("Drag sideways to read every hole.")
                    .font(SticksFont.sans(12))
                    .foregroundStyle(Color.sticksFaint)

                ShareLink(
                    item: fileURL ?? URL(fileURLWithPath: "/dev/null"),
                    preview: SharePreview("Scorecard", image: Image(uiImage: image))
                ) {
                    Label("Share image", systemImage: "square.and.arrow.up")
                        .font(SticksFont.sans(15, weight: .bold))
                        .kerning(1.2)
                        .foregroundStyle(Color.sticksCream)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Color.sticksGreen)
                        .clipShape(.rect(cornerRadius: 13))
                }
                .buttonStyle(PressableButtonStyle())

                Text("Anyone you share it with gets the picture — no Sticks account needed.")
                    .font(SticksFont.sans(12.5))
                    .foregroundStyle(Color.sticksMuted)
            } else {
                Spacer()
                ProgressView()
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(20)
        .background(Color.sticksBg)
        .task {
            let rendered = ScorecardImageRenderer.render(detail: detail)
            image = rendered?.image
            fileURL = rendered?.fileURL
        }
    }
}

// MARK: - Renderer

private enum ScorecardImageRenderer {
    /// Rasterizes the scorecard and writes a PNG to a temp file — the
    /// share sheet takes the file URL (UIImage is not Transferable).
    static func render(detail: MatchDetail) -> (image: UIImage, fileURL: URL)? {
        let renderer = ImageRenderer(content: ScorecardImageView(detail: detail))
        renderer.scale = 2
        guard let uiImage = renderer.uiImage,
              let data = uiImage.pngData() else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sticks-scorecard-\(detail.id).png")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        return (uiImage, url)
    }
}

// MARK: - The scorecard image itself

/// Fixed-geometry classic scorecard. Sized intrinsically to its widest
/// row; `ImageRenderer` rasterizes at 2x for a crisp shareable PNG.
private struct ScorecardImageView: View {
    let detail: MatchDetail

    private let nameCol: CGFloat = 320
    private let holeCol: CGFloat = 58
    private let splitCol: CGFloat = 80
    private let totalCol: CGFloat = 96
    private let toParCol: CGFloat = 96
    private let netCol: CGFloat = 96
    private let sidePadding: CGFloat = 48

    private var isNet: Bool { MatchDetailMath.isNetMode(detail) }
    /// OUT/IN splits only mean something on a standard 18 from hole 1.
    private var showsSplits: Bool { detail.holes == 18 && detail.startingHole == 1 }
    private var ranked: [MatchDetailPlayer] { MatchDetailMath.rankedPlayers(in: detail) }

    private var contentWidth: CGFloat {
        // +18: every row's name cell carries an 18pt leading pad after
        // its fixed frame, so the rows are 18pt wider than `nameCol`.
        nameCol + 18
            + CGFloat(max(detail.holes, 0)) * holeCol
            + (showsSplits ? 3 * splitCol : splitCol)
            + toParCol
            + (isNet ? netCol : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            grid
            footer
        }
        .padding(sidePadding)
        .background(Color.sticksCard)
        .frame(width: contentWidth + sidePadding * 2, alignment: .leading)
    }

    // MARK: Header / footer

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("STICKS")
                .font(SticksFont.label(20, weight: .bold))
                .kerning(4)
                .foregroundStyle(Color.sticksGreen)
            Text(detail.courseName)
                .font(SticksFont.display(56))
                .foregroundStyle(Color.sticksInk)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(subline)
                .font(SticksFont.mono(22))
                .foregroundStyle(Color.sticksMuted)
        }
        .padding(.bottom, 30)
    }

    private var subline: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        let holesText = detail.holes == 1 ? "1 HOLE" : "\(detail.holes) HOLES"
        let modeText = isNet ? "NET" : "GROSS"
        return "\(formatter.string(from: detail.scheduledAt)) · \(holesText) · \(modeText) · FINAL"
    }

    private var footer: some View {
        HStack {
            Text("Made with Sticks")
                .font(SticksFont.mono(20))
                .foregroundStyle(Color.sticksFaint)
            Spacer()
            Text("FINAL")
                .font(SticksFont.label(20, weight: .bold))
                .kerning(2)
                .foregroundStyle(Color.sticksGold)
        }
        .padding(.top, 26)
    }

    // MARK: Grid

    private var grid: some View {
        VStack(spacing: 0) {
            headerRow
            divider()
            parRow
            divider(thick: true)
            ForEach(ranked) { player in
                playerRow(player)
                divider()
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.sticksHairline, lineWidth: 2)
        )
    }

    @ViewBuilder
    private func divider(thick: Bool = false) -> some View {
        Rectangle()
            .fill(Color.sticksHairline)
            .frame(height: thick ? 3 : 1.5)
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            cellLabel("PLAYER", width: nameCol, alignment: .leading)
            ForEach(0 ..< max(detail.holes, 0), id: \.self) { index in
                cellLabel("\(detail.holeNumber(at: index))", width: holeCol, alignment: .center)
            }
            if showsSplits {
                cellLabel("OUT", width: splitCol, alignment: .center)
                cellLabel("IN", width: splitCol, alignment: .center)
            }
            cellLabel("TOT", width: splitCol, alignment: .center)
            cellLabel("TO PAR", width: toParCol, alignment: .center)
            if isNet {
                cellLabel("NET", width: netCol, alignment: .center)
            }
        }
        .frame(height: 44)
    }

    private var parRow: some View {
        HStack(spacing: 0) {
            Text("PAR")
                .font(SticksFont.label(22, weight: .semibold))
                .foregroundStyle(Color.sticksMuted)
                .frame(width: nameCol, alignment: .leading)
                .padding(.leading, 18)
            ForEach(0 ..< max(detail.holes, 0), id: \.self) { index in
                Text("\(detail.par(at: index))")
                    .font(SticksFont.mono(24))
                    .foregroundStyle(Color.sticksMuted)
                    .frame(width: holeCol, alignment: .center)
            }
            if showsSplits {
                Text("\(parSum(indices: 0 ..< 9))")
                    .font(SticksFont.mono(24))
                    .foregroundStyle(Color.sticksMuted)
                    .frame(width: splitCol, alignment: .center)
                Text("\(parSum(indices: 9 ..< 18))")
                    .font(SticksFont.mono(24))
                    .foregroundStyle(Color.sticksMuted)
                    .frame(width: splitCol, alignment: .center)
            }
            Text("\(parSum(indices: 0 ..< detail.holes))")
                .font(SticksFont.mono(24, weight: .bold))
                .foregroundStyle(Color.sticksInk)
                .frame(width: splitCol, alignment: .center)
            dash(width: toParCol)
            if isNet { dash(width: netCol) }
        }
        .frame(height: 52)
    }

    private func playerRow(_ player: MatchDetailPlayer) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(playerDisplayName(player))
                    .font(SticksFont.display(27))
                    .foregroundStyle(Color.sticksInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let handicap = player.handicap {
                    Text("HCP \(handicapText(handicap))")
                        .font(SticksFont.mono(17))
                        .foregroundStyle(Color.sticksFaint)
                }
            }
            .frame(width: nameCol, alignment: .leading)
            .padding(.leading, 18)

            ForEach(0 ..< max(detail.holes, 0), id: \.self) { index in
                holeCell(player: player, index: index)
            }

            if showsSplits {
                splitCell(grossSum(player: player, indices: 0 ..< 9))
                splitCell(grossSum(player: player, indices: 9 ..< 18))
            }
            splitCell(grossSum(player: player, indices: 0 ..< detail.holes), bold: true)
            Text(MatchDetailMath.toParLabel(MatchDetailMath.grossToPar(for: player, in: detail)))
                .font(SticksFont.mono(26, weight: .bold))
                .foregroundStyle(Color.sticksInk)
                .frame(width: toParCol, alignment: .center)
            if isNet {
                Text(MatchDetailMath.netLabel(MatchDetailMath.netToPar(for: player, in: detail)))
                    .font(SticksFont.mono(26, weight: .bold))
                    .foregroundStyle(Color.sticksGreen)
                    .frame(width: netCol, alignment: .center)
            }
        }
        .frame(height: 64)
    }

    // MARK: Cells + sums

    private func cellLabel(_ text: String, width: CGFloat, alignment: Alignment) -> some View {
        Text(text)
            .font(SticksFont.label(19, weight: .bold))
            .kerning(1)
            .foregroundStyle(Color.sticksMuted)
            .frame(width: width, alignment: alignment == .center ? .center : .leading)
            .padding(.leading, alignment == .center ? 0 : 18)
    }

    private func dash(width: CGFloat) -> some View {
        Text("—")
            .font(SticksFont.mono(24))
            .foregroundStyle(Color.sticksFaint)
            .frame(width: width, alignment: .center)
    }

    private func holeCell(player: MatchDetailPlayer, index: Int) -> some View {
        let hole = detail.holeNumber(at: index)
        let strokes = player.scoresByHole[hole]
        let par = detail.par(at: index)
        return Text(strokes.map(String.init) ?? "–")
            .font(SticksFont.mono(27, weight: strokes == nil ? .regular : .semibold))
            .foregroundStyle(scoreColor(strokes: strokes, par: par))
            .frame(width: holeCol, alignment: .center)
    }

    private func scoreColor(strokes: Int?, par: Int) -> Color {
        guard let strokes else { return Color.sticksFaint }
        if strokes < par { return Color.sticksGreen }
        if strokes > par { return Color.sticksGold }
        return Color.sticksInk
    }

    private func splitCell(_ value: Int?, bold: Bool = false) -> some View {
        Text(value.map(String.init) ?? "–")
            .font(SticksFont.mono(26, weight: bold ? .bold : .regular))
            .foregroundStyle(Color.sticksInk)
            .frame(width: splitCol, alignment: .center)
    }

    /// Gross sum over a round-index range; nil unless every hole in the
    /// range is scored (a final round qualifies — partial sums would lie).
    private func grossSum(player: MatchDetailPlayer, indices: Range<Int>) -> Int? {
        var total = 0
        for index in indices {
            guard let strokes = player.scoresByHole[detail.holeNumber(at: index)] else { return nil }
            total += strokes
        }
        return total
    }

    private func parSum(indices: Range<Int>) -> Int {
        indices.reduce(0) { $0 + detail.par(at: $1) }
    }

    private func playerDisplayName(_ player: MatchDetailPlayer) -> String {
        if !player.displayName.isEmpty { return player.displayName }
        if let username = player.username, !username.isEmpty { return username }
        return "Player"
    }

    private func handicapText(_ handicap: Double) -> String {
        handicap == handicap.rounded() ? "\(Int(handicap))" : String(format: "%.1f", handicap)
    }
}
