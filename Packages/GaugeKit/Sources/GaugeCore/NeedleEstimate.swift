import CoreGraphics
import Foundation

/// Where the needle points when a model cannot say, for instance because a setpoint hand hides
/// its tip. Looks for the dark (or light) line through the centre that is left once the hands are
/// painted out: the needle runs through the centre, so its tail lies opposite its tip, and a
/// hidden tip is found from the tail.
public enum NeedleEstimate {
    public struct Result: Sendable, Hashable {
        /// Where the tip points, in the `GaugeAngle` convention.
        public var angle: Double
        /// `0...1`.
        public var confidence: Double
        /// `false` when the two ends of the line cannot be told apart: their outer parts differ
        /// by less than `tipRatio`, or neither shows.
        public var isTipCertain: Bool
    }

    /// Directions this close to an excluded angle, in degrees, are not taken for the needle.
    static let exclusion = 4.0
    /// The part of the line near the hub, and the outer part that only the tip reaches, in dial
    /// radii.
    static let inner = 0.1...0.4
    static let outer = 0.4...0.95
    /// An outer part with less contrast than this does not show.
    static let visibleOuter = 0.04
    /// A piece of line near the hub with less contrast than this does not show.
    static let visiblePiece = 0.05
    /// A tip this close to a setpoint hand, in degrees, may be hidden by it, or by its arrow head.
    static let hidingPlace = 12.0
    /// A line with less contrast than this, near the hub and outside together, is no needle.
    static let weakest = 0.05
    /// How many times more contrast the tip's outer part must have than the tail's.
    static let tipRatio = 1.5

    /// - Parameters:
    ///   - image: With the setpoint hands already painted out.
    ///   - center: Pixels.
    ///   - radius: Dial radius in pixels.
    ///   - excluding: Directions of setpoint hands. The needle may lie under them, but they are not
    ///     taken for it.
    ///   - modelAngle: Where a model saw the needle, if it did, for when the two ends of the line
    ///     look the same.
    /// - Returns: `nil` if no line runs through the centre.
    public static func angle(
        in image: CGImage, center: CGPoint, radius: Double, excluding: [Double],
        modelAngle: Double? = nil
    ) -> Result? {
        guard radius > 0, let grey = NeedleLine.Grey(image) else { return nil }
        let angles = (0..<360).map(Double.init)
        let (near, far, _) = profile(of: grey, center: center, radius: radius)
        let strength = zip(near, far).map(+)

        func isExcluded(_ angle: Double) -> Bool {
            excluding.contains { distance(angle, $0) <= exclusion }
        }
        guard let best = angles.indices
            .filter({ !isExcluded(angles[$0]) })
            .max(by: { strength[$0] < strength[$1] }),
            strength[best] >= weakest
        else { return nil }

        // A broad tail gives a broad peak: the line runs through its middle.
        // It may go on under a hand that was painted out: what is left there is the needle.
        func isPeak(_ offset: Int) -> Bool {
            strength[(best + offset + 360) % 360] >= strength[best] / 2
        }
        var (low, high) = (0, 0)
        while low > -25, isPeak(low - 1) { low -= 1 }
        while high < 25, isPeak(high + 1) { high += 1 }
        let line = GaugeAngle.normalized(Double(best) + Double(low + high) / 2)
        let opposite = GaugeAngle.normalized(line + 180)

        /// The outer part's contrast near a direction, which may lie a little off.
        func outerPart(_ angle: Double) -> Double {
            (-2...2).map { far[(Int(angle.rounded()) + $0 + 360) % 360] }.max() ?? 0
        }
        func nearPart(_ angle: Double) -> Double {
            (-2...2).map { near[(Int(angle.rounded()) + $0 + 360) % 360] }.max() ?? 0
        }
        /// Under or right beside a setpoint hand, where a tip can hide.
        func isUnderHand(_ angle: Double) -> Bool {
            excluding.contains { distance(angle, $0) <= hidingPlace }
        }
        let (lineOuter, oppositeOuter) = (outerPart(line), outerPart(opposite))
        let neitherShows = max(lineOuter, oppositeOuter) < visibleOuter
        let isTipCertain = !neitherShows
            && max(lineOuter, oppositeOuter) >= tipRatio * min(lineOuter, oppositeOuter)

        let tip: Double
        if !neitherShows {
            // The tip reaches further out than the tail.
            tip = lineOuter >= oppositeOuter ? line : opposite
        } else if isUnderHand(line) != isUnderHand(opposite) {
            // The tip lies under a setpoint hand; what shows of the other end is the tail.
            tip = isUnderHand(line) ? line : opposite
        } else if let modelAngle {
            tip = distance(line, modelAngle) <= distance(opposite, modelAngle) ? line : opposite
        } else {
            // Near the hub, a tail is broader and darker than the tip.
            tip = nearPart(line) <= nearPart(opposite) ? line : opposite
        }
        let confidence = min(1, strength[best] / 0.4) * (isTipCertain ? 1 : 0.5)
        return Result(angle: tip, confidence: confidence, isTipCertain: isTipCertain)
    }

    /// For each whole degree, how clearly a line runs near the hub and in the outer part, and
    /// every piece's contrast.
    static func profile(
        of grey: NeedleLine.Grey, center: CGPoint, radius: Double
    ) -> (near: [Double], far: [Double], pieces: [[Double]]) {
        let angles = (0..<360).map(Double.init)
        /// Each part of the line is split in shorter pieces, compared with the dial at that
        /// distance, so that a printed number crossing one piece does not look like a needle.
        func pieces(_ part: ClosedRange<Double>, _ count: Int) -> [[Double]] {
            let length = (part.upperBound - part.lowerBound) / Double(count)
            return (0..<count).map { index in
                let start = part.lowerBound + Double(index) * length
                return NeedleLine.contrast(
                    in: grey, center: center, radius: radius, angles: angles,
                    reach: start...(start + length), against: .dial)
            }
        }
        /// A line runs outwards from the hub without a break, so a piece counts only if every
        /// piece nearer the hub shows. A short tail fills only the first piece; a printed unit
        /// below the hub, and the numbers and ticks outside, do not start at the hub.
        let nearPieces = pieces(inner, 3)
        let farPieces = pieces(outer, 4)
        var (near, far) = ([Double](repeating: 0, count: 360), [Double](repeating: 0, count: 360))
        for index in angles.indices {
            for (number, piece) in (nearPieces + farPieces).enumerated() {
                if number < nearPieces.count {
                    near[index] += piece[index] / Double(nearPieces.count)
                } else {
                    far[index] += piece[index] / Double(farPieces.count)
                }
                guard piece[index] >= visiblePiece else { break }
            }
        }
        return (near, far, nearPieces + farPieces)
    }

    /// Degrees between two directions, `0...180`.
    static func distance(_ a: Double, _ b: Double) -> Double {
        let d = GaugeAngle.normalized(a - b)
        return min(d, 360 - d)
    }
}
