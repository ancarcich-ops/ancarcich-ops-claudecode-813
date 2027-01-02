//
//  RoundGlanceView.swift
//  SticksWatch
//
//  Direction A — "Rangefinder". The purest read: no ring, no ornament.
//  Hole header beside the clock · hero center yardage between chevrons ·
//  flanks · score pill and OVERALL. Holes switch via the chevrons or a
//  horizontal swipe (the crown is left alone — too sensitive for hole
//  jumps); switching is optimistic and reverts on failure. No course
//  name or Health control here — the wearer is standing on the course,
//  and the workout is managed from the phone. In always-on wrist-down
//  the chrome recedes and the yardage + to-par persist, dimmed.
//

import SwiftUI
import WatchKit

struct RoundGlanceView: View {
    let snapshot: RoundSnapshot

    @Environment(PhoneSessionService.self) private var phoneSession
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    /// Round index a hole switch is optimistically showing while the
    /// command is in flight — reverted on error/timeout, replaced by the
    /// reply snapshot on success. Shared by the chevrons and swipes;
    /// debounced so fast taps or repeated swipes send one command.
    @State private var pendingHoleIndex: Int?
    @State private var commitTask: Task<Void, Never>?
    @State private var commitGeneration = 0
    /// Brief command failure notice ("CAN'T REACH IPHONE") shown in the
    /// status line, auto-dismissed.
    @State private var transientError: String?
    @State private var showScoreEntry = false

    /// Snapshots older than this are treated as stale — the yardage is no
    /// longer trustworthy and must not be presented as live.
    private static let staleAfter: TimeInterval = 3 * 60
    /// How long a switch target rests before the command is committed —
    /// collapses chevron taps or swipes in quick succession into one.
    private static let switchSettleDelay: Duration = .milliseconds(350)

    var body: some View {
        // TimelineView re-evaluates staleness as time passes, even when no
        // fresh snapshot arrives from the phone (the exact case that matters).
        TimelineView(.periodic(from: .now, by: 15)) { context in
            let isStale = context.date.timeIntervalSince(snapshot.updatedAt) > Self.staleAfter
            content(isStale: isStale)
        }
        .sheet(isPresented: $showScoreEntry) {
            WatchScoreEntryView(
                hole: snapshot.hole,
                par: snapshot.par,
                initialScore: snapshot.myScore,
                overallToPar: snapshot.myToPar
            )
        }
    }

    /// The whole round read on one screen. The header sits in the clock's
    /// row (watchOS reserves that strip either way), so nothing is pushed
    /// off the bottom; scrolling is only a fallback for very large text.
    private func content(isStale: Bool) -> some View {
        GeometryReader { proxy in
            let headerHeight = max(proxy.safeAreaInsets.top, 36)
            ViewThatFits(in: .vertical) {
                readout(isStale: isStale, headerHeight: headerHeight)
                ScrollView {
                    readout(isStale: isStale, headerHeight: headerHeight)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(edges: .vertical)
        }
        .animation(.easeInOut(duration: 0.3), value: isStale)
        .animation(.easeInOut(duration: 0.2), value: pendingHoleIndex)
        .simultaneousGesture(holeSwipeGesture)
    }

    private func readout(isStale: Bool, headerHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            holeHeader
                .frame(height: headerHeight, alignment: .bottom)

            Spacer(minLength: 2)

            HStack(spacing: 0) {
                chevron("chevron.left", delta: -1)
                Group {
                    if pendingHoleIndex != nil {
                        ProgressView()
                            .tint(Color.sticksGreenBright)
                    } else {
                        Text(centerText)
                            .font(.system(size: 62, weight: .semibold, design: .serif))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .contentTransition(.numericText())
                            .opacity(heroOpacity(isStale: isStale))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 66)
                chevron("chevron.right", delta: 1)
            }

            if !isLuminanceReduced {
                statusLine(isStale: isStale)
            }

            HStack(spacing: 24) {
                flank(label: "FRONT", yards: snapshot.frontYds)
                flank(label: "BACK", yards: snapshot.backYds)
            }
            .padding(.top, 4)
            .opacity(heroOpacity(isStale: isStale))

            Spacer(minLength: 4)

            // Score and overall share one line. Spectators (no seat) get
            // the overall alone; wrist-down drops the score button —
            // chrome recedes in always-on.
            HStack(spacing: 14) {
                if snapshot.isSeated && !isLuminanceReduced {
                    scoreButton
                }
                overallScore
            }
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    /// Stale and pending both dim the live numbers; wrist-down dims them
    /// further but keeps them readable — the whole point of always-on.
    private func heroOpacity(isStale: Bool) -> Double {
        if isStale || pendingHoleIndex != nil { return 0.35 }
        return isLuminanceReduced ? 0.55 : 1
    }

    // MARK: - Hole header

    /// HOLE 7 over PAR 4, top left, level with the clock. Two short lines
    /// so it clears the time on every watch size.
    private var holeHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("HOLE \(displayedHoleNumber)")
                    .font(.system(size: 17, weight: .bold))
                    .kerning(0.5)
                // The target par arrives with the reply snapshot.
                Text("PAR \(snapshot.par)")
                    .font(.system(size: 13, weight: .semibold))
                    .kerning(1)
                    .foregroundStyle(.secondary)
                    .opacity(pendingHoleIndex == nil ? 1 : 0)
            }
            .lineLimit(1)
            .opacity(isLuminanceReduced ? 0.55 : 1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
        .padding(.leading, 22)
    }

    /// The watch has no course data — a pending hole NUMBER is derived
    /// from the current one (holes wrap 1–18).
    private var displayedHoleNumber: Int {
        guard let pendingHoleIndex else { return snapshot.hole }
        let delta = pendingHoleIndex - snapshot.holeIndex
        return ((snapshot.hole - 1 + delta) % 18 + 18) % 18 + 1
    }

    private func chevron(_ systemName: String, delta: Int) -> some View {
        let target = displayedHoleIndex + delta
        let disabled = target < 0 || target >= snapshot.totalHoles
        return Button {
            WKInterfaceDevice.current().play(.click)
            queueHoleSwitch(to: target)
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled || isLuminanceReduced)
        .opacity(isLuminanceReduced ? 0 : (disabled ? 0.3 : 1))
    }

    // MARK: - Hole switching (swipes + chevrons share this path)

    private var displayedHoleIndex: Int {
        pendingHoleIndex ?? snapshot.holeIndex
    }

    /// Swipe left/right moves a hole, like paging. Horizontal-dominant
    /// drags only, so vertical scrolling through the round screen (score
    /// pill, OVERALL) still scrolls; the crown plays no part.
    private var holeSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let horizontal = value.translation.width
                guard abs(horizontal) > abs(value.translation.height) * 1.5 else { return }
                WKInterfaceDevice.current().play(.click)
                queueHoleSwitch(to: displayedHoleIndex + (horizontal < 0 ? 1 : -1))
            }
    }

    /// Optimistic label immediately; the command fires once the target
    /// settles so rapid swipes send one setHole, not one per swipe.
    private func queueHoleSwitch(to rawTarget: Int) {
        let target = min(max(rawTarget, 0), max(snapshot.totalHoles - 1, 0))
        guard target != displayedHoleIndex else { return }
        transientError = nil
        pendingHoleIndex = target
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(for: Self.switchSettleDelay)
            guard !Task.isCancelled else { return }
            await commit(target)
        }
    }

    private func commit(_ target: Int) async {
        guard target != snapshot.holeIndex else {
            pendingHoleIndex = nil
            return
        }
        commitGeneration += 1
        let generation = commitGeneration
        do {
            // Success merges the reply snapshot into phoneSession.
            _ = try await phoneSession.setHole(index: target)
            if generation == commitGeneration {
                pendingHoleIndex = nil
            }
        } catch {
            // The optimistic label never survives a failed send.
            if generation == commitGeneration {
                pendingHoleIndex = nil
                showTransientError(for: error)
            }
        }
    }

    // MARK: - Status line

    /// Command errors > staleness > the normal yardage caption.
    @ViewBuilder
    private func statusLine(isStale: Bool) -> some View {
        if let transientError {
            Text(transientError)
                .font(.system(size: 9, weight: .bold))
                .kerning(1.2)
                .foregroundStyle(Color.sticksDanger.opacity(0.9))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        } else if isStale {
            Text("OPEN STICKS ON IPHONE")
                .font(.system(size: 9, weight: .bold))
                .kerning(1.2)
                .foregroundStyle(Color.sticksGold)
        } else {
            Text("YARDS TO CENTER")
                .font(.system(size: 9, weight: .semibold))
                .kerning(1.2)
                .foregroundStyle(.secondary)
        }
    }

    private func showTransientError(for error: Error) {
        WKInterfaceDevice.current().play(.failure)
        if case WatchCommandError.phone(let message) = error {
            transientError = message
        } else {
            transientError = "CAN'T REACH IPHONE"
        }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            transientError = nil
        }
    }

    // MARK: - Score button

    /// Shows the wearer's score on the current hole in its par-relative
    /// color, or a SCORE prompt — tapping opens the full-screen stepper.
    private var scoreButton: some View {
        Button {
            showScoreEntry = true
        } label: {
            HStack(spacing: 5) {
                if let score = snapshot.myScore {
                    Text("\(score)")
                        .font(.system(size: 15, weight: .bold, design: .serif))
                        .monospacedDigit()
                    Text(WatchScoreStyle.relativeLabel(for: score, par: snapshot.par))
                        .font(.system(size: 10, weight: .bold))
                        .kerning(1)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                    Text("SCORE")
                        .font(.system(size: 11, weight: .bold))
                        .kerning(1.2)
                }
            }
            .foregroundStyle(scoreButtonStyle.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(scoreButtonStyle.background)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var scoreButtonStyle: WatchScoreStyle {
        if let score = snapshot.myScore {
            return WatchScoreStyle.forScore(score, par: snapshot.par)
        }
        return WatchScoreStyle(background: .sticksGreen, text: .sticksCream)
    }

    // MARK: - Readout pieces

    private var centerText: String {
        snapshot.centerYds.map(String.init) ?? "—"
    }

    /// "OVERALL" caption over the wearer's running to-par ("+3" / "E" /
    /// "-1"), gold, pinned to the base — desaturated wrist-down.
    private var overallScore: some View {
        VStack(spacing: 1) {
            Text("OVERALL")
                .font(.system(size: 9, weight: .semibold))
                .kerning(1.2)
                .foregroundStyle(.secondary)
            Text(overallScoreText)
                .font(.system(size: 22, weight: .bold, design: .serif))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(isLuminanceReduced ? Color.sticksGold.opacity(0.55) : Color.sticksGold)
        }
    }

    private var overallScoreText: String {
        guard let toPar = snapshot.myToPar else { return "—" }
        return toPar == 0 ? "E" : (toPar > 0 ? "+\(toPar)" : "\(toPar)")
    }

    private func flank(label: String, yards: Int?) -> some View {
        VStack(spacing: 0) {
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .kerning(1)
                .foregroundStyle(.secondary)
            Text(yards.map(String.init) ?? "—")
                .font(.system(size: 21, weight: .semibold, design: .serif))
                .monospacedDigit()
        }
    }
}
