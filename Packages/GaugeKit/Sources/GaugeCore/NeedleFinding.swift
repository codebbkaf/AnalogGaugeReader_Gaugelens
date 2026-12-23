import CoreGraphics

public struct NeedleDetection: Codable, Sendable, Hashable {
    /// Direction the needle points in, in `[0, 360)`, using the `GaugeAngle` convention.
    public var angle: Double
    /// `0...1`, as the model judges itself.
    public var confidence: Double
    /// Degrees between the directions of two models that did not agree. `nil` if only one model
    /// looked, or both agreed.
    public var disagreement: Double?
    /// Where the model saw the pivot and the tip, in normalized image coordinates, if it says.
    public var pivot: NormalizedPoint?
    public var tip: NormalizedPoint?
    /// `false` when the two ends of the needle could not be told apart: it may point the
    /// opposite way, `angle + 180°`.
    public var isTipCertain: Bool

    public init(
        angle: Double, confidence: Double, disagreement: Double? = nil,
        pivot: NormalizedPoint? = nil, tip: NormalizedPoint? = nil, isTipCertain: Bool = true
    ) {
        self.angle = angle
        self.confidence = confidence
        self.disagreement = disagreement
        self.pivot = pivot
        self.tip = tip
        self.isTipCertain = isTipCertain
    }
}

/// Where a model saw the dial, in pixels of the image, with the origin at the top left.
public struct DialGeometry: Sendable, Hashable {
    /// Where the needle turns: the centre of the dial.
    public var pivot: CGPoint
    /// Rough radius of the whole dial.
    public var radius: Double
    /// Both ends of the scale, if the model saw them clearly.
    public var start: CGPoint?
    public var end: CGPoint?

    public init(pivot: CGPoint, radius: Double, start: CGPoint? = nil, end: CGPoint? = nil) {
        self.pivot = pivot
        self.radius = radius
        self.start = start
        self.end = end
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

    /// Finds the dial without knowing where it is, for when too few printed numbers were read
    /// to find it from them. `nil` if this finder cannot, or sees no dial.
    func locateDial(in image: CGImage) async throws -> DialGeometry?
}

extension NeedleFinding {
    public func locateDial(in image: CGImage) async throws -> DialGeometry? { nil }
}
