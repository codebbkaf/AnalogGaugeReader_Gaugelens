import CoreGraphics

/// Two models that look for the same needle and check each other.
///
/// Each fails in its own way: gaugelens is unsure when the tip is hidden, and the pose model
/// can be wrong, and still sure, when the middle of the dial is hidden. A model's confidence
/// therefore cannot settle a disagreement. The photo does: the needle is a line that stands out
/// from the dial beside it.
public struct CheckedNeedle: NeedleFinding {
    private let first: any NeedleFinding
    private let second: any NeedleFinding

    /// Largest difference in degrees at which two directions are the same.
    static let agreement = 6.0
    /// Two models that agree are worth at least this, whatever each says on its own.
    static let agreedConfidence = 0.7
    /// Two models that disagree are worth at most this, which gives a low confidence.
    static let disputedConfidence = 0.3

    /// - Parameter second: Also the first to look for the dial.
    public init(_ first: any NeedleFinding, _ second: any NeedleFinding) {
        self.first = first
        self.second = second
    }

    public func findNeedle(
        in image: CGImage, center: NormalizedPoint, radius: Double
    ) async throws -> NeedleDetection? {
        let a = try await first.findNeedle(in: image, center: center, radius: radius)
        try Task.checkCancellation()
        let b = try await second.findNeedle(in: image, center: center, radius: radius)
        return Self.combined(a, b) { angles, reach in
            let width = Double(image.width)
            return NeedleLine.contrast(
                in: image, center: CGPoint(x: center.x * width, y: center.y * Double(image.height)),
                radius: radius * width, angles: angles, reach: reach)
        }
    }

    public func locateDial(in image: CGImage) async throws -> DialGeometry? {
        if let found = try await second.locateDial(in: image) { return found }
        return try await first.locateDial(in: image)
    }

    /// - Parameter contrast: How clearly a line runs in each of the given directions, within
    ///   the given part of the radius.
    static func combined(
        _ a: NeedleDetection?, _ b: NeedleDetection?,
        contrast: ([Double], ClosedRange<Double>) -> [Double]
    ) -> NeedleDetection? {
        guard let a, let b else { return a ?? b }
        let difference = (b.angle - a.angle).remainder(dividingBy: 360)
        guard abs(difference) <= agreement else {
            // Nearly opposite: one took the tail for the tip. Only the tip reaches the marks, beyond
            // the numbers, which the dial reader puts at 70% of this radius.
            let isTail = abs(abs(difference) - 180) < 25
            let lines = contrast([a.angle, b.angle], isTail ? 0.8...1.0 : 0.25...0.75)
            let better = lines.count == 2 && lines[1] > lines[0] ? b : a
            // Ends that reach about as far out cannot be told apart: the needle may point
            // either way.
            let (low, high) = (lines.min() ?? 0, lines.max() ?? 0)
            let isTipCertain = !isTail
                || lines.count == 2 && high > 0 && high >= NeedleEstimate.tipRatio * low
            return NeedleDetection(
                angle: better.angle, confidence: min(better.confidence, disputedConfidence),
                disagreement: abs(difference), pivot: better.pivot, tip: better.tip,
                isTipCertain: isTipCertain)
        }
        // Even a model that is unsure of itself confirms the other.
        let (weightA, weightB) = (max(a.confidence, 0.05), max(b.confidence, 0.05))
        let share = weightB / (weightA + weightB)
        return NeedleDetection(
            angle: GaugeAngle.normalized(a.angle + difference * share),
            confidence: min(1, max(a.confidence, b.confidence, agreedConfidence)),
            pivot: mix(a.pivot, b.pivot, share), tip: mix(a.tip, b.tip, share))
    }

    /// Between two points, `share` of the way from the first to the second; either if only one
    /// is known.
    private static func mix(
        _ a: NormalizedPoint?, _ b: NormalizedPoint?, _ share: Double
    ) -> NormalizedPoint? {
        guard let a, let b else { return a ?? b }
        return NormalizedPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
    }
}
