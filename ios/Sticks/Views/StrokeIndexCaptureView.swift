//
//  StrokeIndexCaptureView.swift
//
//  Offered right after a round is created at a course whose server
//  record has no handicap row: photograph the scorecard, the existing
//  import reader pulls the hole handicaps, and the row is submitted
//  against the new round (POST /courses/stroke-index). Skippable at
//  every step — a round without it works exactly as before (net
//  strokes fall back to the even spread everywhere).
//
//  Wording rules from the server spec: use the response `message` /
//  `roundProblem` as-is; NEVER say the course has been updated —
//  `liveForEveryone` is always false here, the card is checked first.
//

import PhotosUI
import SwiftUI
import UIKit

struct StrokeIndexCaptureView: View {
    let courseName: String
    let holes: Int
    let matchId: String
    let session: SessionStore
    /// Terminal callback — fired on submit, on skip, and on dismiss.
    /// The round already exists; this only hands control back.
    let onFinished: () -> Void

    private enum Phase {
        case offer
        case working(String)
        case failed(message: String, allowRetry: Bool)
        case done(message: String, secondary: String?)
    }

    @State private var phase: Phase = .offer
    @State private var showsCamera = false
    @State private var showsPicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var cropImage: UIImage?

    private var isWorking: Bool {
        if case .working = phase { return true }
        return false
    }

    var body: some View {
        ZStack {
            Color.sticksBg.ignoresSafeArea()

            VStack(spacing: 0) {
                header

                switch phase {
                case .offer:
                    offerView
                case .working(let label):
                    workingView(label: label)
                case .failed(let message, let allowRetry):
                    failedView(message: message, allowRetry: allowRetry)
                case .done(let message, let secondary):
                    doneView(message: message, secondary: secondary)
                }
            }
        }
        .sticksReadableWidth()
        .photosPicker(
            isPresented: $showsPicker,
            selection: $pickerItem,
            matching: .images
        )
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            pickerItem = nil
            Task { await loadPicked(item) }
        }
        .fullScreenCover(isPresented: $showsCamera) {
            ScorecardCaptureFlow(
                onFinish: { image in
                    showsCamera = false
                    process(image)
                },
                onCancel: { showsCamera = false },
                onChoosePhoto: {
                    showsCamera = false
                    Task {
                        try? await Task.sleep(for: .milliseconds(450))
                        showsPicker = true
                    }
                }
            )
        }
        .fullScreenCover(item: Binding(
            get: { cropImage.map { CropImageBox(image: $0) } },
            set: { cropImage = $0?.image }
        )) { _ in
            if let cropImage {
                ScorecardCropView(
                    image: cropImage,
                    onDone: { cropped in
                        self.cropImage = nil
                        process(cropped)
                    },
                    onCancel: { self.cropImage = nil }
                )
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Text("HOLE HANDICAPS")
                .font(SticksFont.mono(11))
                .kerning(1.54)
                .foregroundStyle(Color.sticksGreen)

            Spacer()

            Button {
                onFinished()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.sticksMuted)
                    .frame(width: 32, height: 32)
                    .background(Color.sticksPanel2)
                    .clipShape(.circle)
            }
            .disabled(isWorking)
            .accessibilityLabel("Skip")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(Color.sticksBg.opacity(0.97))
    }

    // MARK: - Offer

    private var offerView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("This course has no hole handicaps.")
                        .font(SticksFont.display(30, weight: .bold))
                        .kerning(-0.6)
                        .foregroundStyle(Color.sticksInk)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Photograph the scorecard and this round will use the real ones.")
                        .font(SticksFont.sans(14.5))
                        .foregroundStyle(Color.sticksMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 12) {
                    tipRow("crop", "Frame the grid, close and square — straight on, filling the frame with the card.")
                    tipRow("text.viewfinder", "The digits are small: a photo taken from standing height won't read. Get close.")
                }

                VStack(spacing: 10) {
                    primaryButton("Photograph scorecard") { showsCamera = true }
                    secondaryButton("Choose a photo") { showsPicker = true }
                    Button("Not now") { onFinished() }
                        .font(SticksFont.sans(15, weight: .semibold))
                        .foregroundStyle(Color.sticksMuted)
                        .padding(.top, 4)
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    private func tipRow(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.sticksGreen)
                .frame(width: 22)
            Text(text)
                .font(SticksFont.sans(13.5))
                .foregroundStyle(Color.sticksMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Working / failed / done

    private func workingView(label: String) -> some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView()
                .tint(Color.sticksGreen)
                .scaleEffect(1.3)
            Text(label)
                .font(SticksFont.sans(15))
                .foregroundStyle(Color.sticksMuted)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }

    private func failedView(message: String, allowRetry: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("That didn't read.")
                        .font(SticksFont.display(30, weight: .bold))
                        .kerning(-0.6)
                        .foregroundStyle(Color.sticksInk)
                    Text(message)
                        .font(SticksFont.sans(14.5))
                        .foregroundStyle(Color.sticksMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 10) {
                    if allowRetry {
                        primaryButton("Try another photo") { showsCamera = true }
                        secondaryButton("Choose a photo") { showsPicker = true }
                    }
                    Button("Continue without it") { onFinished() }
                        .font(SticksFont.sans(15, weight: .semibold))
                        .foregroundStyle(Color.sticksGreen)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    private func doneView(message: String, secondary: String?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.sticksGreen)

                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(SticksFont.display(26, weight: .bold))
                        .kerning(-0.5)
                        .foregroundStyle(Color.sticksInk)
                        .fixedSize(horizontal: false, vertical: true)
                    if let secondary {
                        Text(secondary)
                            .font(SticksFont.sans(14.5))
                            .foregroundStyle(Color.sticksMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                primaryButton("Done") { onFinished() }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(SticksFont.sans(16, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.sticksGreen)
                .clipShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(PressableButtonStyle())
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(SticksFont.sans(16, weight: .semibold))
                .foregroundStyle(Color.sticksGreenDark)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.sticksPanel2)
                .clipShape(.rect(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Color.sticksHairline, lineWidth: 1)
                )
        }
        .buttonStyle(PressableButtonStyle())
    }

    // MARK: - Read & submit

    private func loadPicked(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else {
            phase = .failed(
                message: "Couldn't open that photo. Try a different one, or take a fresh one of the card.",
                allowRetry: true
            )
            return
        }
        cropImage = image
    }

    private func process(_ image: UIImage) {
        Task { await readAndSubmit(image) }
    }

    private func readAndSubmit(_ image: UIImage) async {
        guard let token = session.token else {
            onFinished()
            return
        }
        phase = .working("Reading the card…")
        let index: [Int]
        do {
            guard let jpeg = await ScorecardImportViewModel.jpegData(from: image.uprightScorecard()) else {
                phase = .failed(
                    message: "Couldn't prepare that photo. Try a straighter, brighter one of the card.",
                    allowRetry: true
                )
                return
            }
            let response = try await APIClient.shared.importScorecard(jpegData: jpeg, token: token)
            guard let row = response.courseStrokeIndex, isCompleteRanking(row) else {
                // No readable handicap row (or a part-read one) — ask
                // for a better photo rather than guessing. Never send
                // a partial row to the submit endpoint. The server's
                // `strokeIndexProblem` says why; show it as-is.
                phase = .failed(
                    message: unreadableRowText(response),
                    allowRetry: true
                )
                return
            }
            index = row
        } catch {
            phase = .failed(message: failureText(for: error), allowRetry: allowRetry(for: error))
            return
        }

        phase = .working("Sending the hole handicaps…")
        do {
            let result = try await APIClient.shared.submitStrokeIndex(
                courseName: courseName,
                holes: holes,
                index: index,
                matchId: matchId,
                token: token
            )
            showResult(result)
        } catch {
            phase = .failed(message: failureText(for: error), allowRetry: allowRetry(for: error))
        }
    }

    /// Why the handed-back row can't be used: the server's problem
    /// sentence verbatim plus the framing guidance that fixes most
    /// reads, or the generic retake line when it sent neither.
    private func unreadableRowText(_ response: ScorecardImportResponse) -> String {
        if let problem = response.strokeIndexProblem, !problem.isEmpty {
            return problem + "\n\nFrame the grid, close and square — fill the frame with the card so the handicap digits are big enough to read."
        }
        return "That handicap row didn't read as a complete ranking. Try a straighter, brighter photo of the card, close to the grid."
    }

    /// A complete 1…holes ranking — the only shape the submit
    /// endpoint accepts (422 not_a_ranking otherwise).
    private func isCompleteRanking(_ row: [Int]) -> Bool {
        row.count == holes && Set(row) == Set(1 ... holes)
    }

    private func showResult(_ result: StrokeIndexResponse) {
        if result.appliedToRound == true {
            phase = .done(
                message: result.message ?? "This round is using the card you photographed.",
                secondary: nil
            )
        } else if let problem = result.roundProblem {
            // The card is queued either way; only the shortcut onto
            // this round was declined. Show the server's sentence.
            phase = .done(
                message: problem,
                secondary: "The card is saved — we'll check it before other golfers get it."
            )
        } else {
            phase = .done(
                message: result.message ?? "Thanks — we've got the card. We'll check it before other golfers get it.",
                secondary: nil
            )
        }
    }

    /// Golfer-facing failure copy. 422s get the retake guidance;
    /// 429 gets the hourly-limit explanation with no retry offered;
    /// everything else shows the server's message verbatim.
    private func failureText(for error: Error) -> String {
        guard let apiError = error as? APIError else {
            return "Something went wrong reading that photo. Try a straighter, brighter one of the card."
        }
        if apiError.statusCode == 429 {
            return apiError.message + "\n\nThat's the photo limit for this hour (20). The round works fine without the hole handicaps — you can try again later from a round at this course."
        }
        if apiError.statusCode == 422 || apiError.reason == "not_a_ranking" {
            return apiError.message + "\n\nFrame the grid, close and square — fill the frame with the card so the handicap digits are big enough to read."
        }
        return apiError.message
    }

    private func allowRetry(for error: Error) -> Bool {
        guard let apiError = error as? APIError else { return true }
        return apiError.statusCode != 429
    }
}

/// Identifiable box so a picked photo can drive an item-based cover
/// into the crop view.
private struct CropImageBox: Identifiable {
    let id = UUID()
    let image: UIImage
}
