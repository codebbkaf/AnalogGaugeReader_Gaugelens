import CoreGraphics

public struct NeedleDetection: Codable, Sendable, Hashable {
    /// Direction the needle points in, in `[0, 360)`, using the `GaugeAngle` convention.
    public var angle: Double
    /// `0...1`, as the model judges itself.
    public var confidence: Double

    public init(angle: Double, confidence: Double) {
        self.angle = angle
        self.confidence = confidence
    }
}

/// Finds the needle of a dial whose position is known at least roughly.
public protocol NeedleFinding: Sendable {
    /// - Parameters:
    ///   - image: Must already be upright.
    ///   - center: Dial centre.
    ///   - radius: Dial radius as a fraction of the image width, as in `GaugeCalibration`.
    /// - Returns: `nil` when nothing looks like a needle.
    func findNeedle(
        in image: CGImage, center: NormalizedPoint, radius: Double
    ) async throws -> NeedleDetection?
}
