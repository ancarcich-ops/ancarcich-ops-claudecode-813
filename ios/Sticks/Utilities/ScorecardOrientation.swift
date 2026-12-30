//
//  ScorecardOrientation.swift
//  Sticks
//
//  The reader fails on a sideways card (422 "unreadable"), and a phone
//  turned over a flat card gives no reliable orientation. So we read the
//  text in all four directions on device and turn the photo to the one
//  that reads best.
//

import UIKit
import Vision

nonisolated enum ScorecardOrientation {
    /// Clockwise quarter turns that make `image` upright. 0 when unsure.
    static func quarterTurns(for image: UIImage) -> Int {
        // Small, orientation-baked copy: enough for printed headings.
        let longEdge = max(image.size.width, image.size.height)
        guard longEdge > 0 else { return 0 }
        let ratio = min(1, 1600 / longEdge)
        let size = CGSize(width: (image.size.width * ratio).rounded(), height: (image.size.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cgImage = small.cgImage else { return 0 }

        // Index = clockwise quarter turns needed.
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let scores = orientations.map { score(cgImage, $0) }
        #if DEBUG
        print("scorecard_orientation scores=\(scores.map { Int($0) })")
        #endif
        guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }),
              best != 0, scores[best] > 10, scores[best] > scores[0] * 1.25 else { return 0 }
        return best
    }

    /// Words printed on nearly every card. They only read the right way
    /// up, which separates upright from upside down (digits often don't).
    private static let headings: Set<String> = [
        "HOLE", "PAR", "OUT", "HANDICAP", "HCP", "TOTAL", "TOT", "NET",
        "SCORER", "DATE", "BLUE", "WHITE", "GOLD", "BLACK", "YARDS",
    ]

    /// Headings count most, then confident longer words; lone digits
    /// read in any direction and count least.
    private static func score(_ image: CGImage, _ orientation: CGImagePropertyOrientation) -> Double {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        return (request.results ?? []).reduce(0) { total, observation in
            guard let text = observation.topCandidates(1).first else { return total }
            let count = Double(min(8, text.string.filter { $0.isLetter || $0.isNumber }.count))
            let matches = text.string.uppercased()
                .split { !$0.isLetter }
                .filter { headings.contains(String($0)) }
                .count
            return total + Double(text.confidence) * count * count + Double(matches) * 150
        }
    }
}

extension UIImage {
    /// The photo turned so the scorecard's text reads upright.
    @concurrent nonisolated func uprightScorecard() async -> UIImage {
        var result = self
        for _ in 0 ..< ScorecardOrientation.quarterTurns(for: self) {
            result = result.rotatedClockwise()
        }
        return result
    }
}
