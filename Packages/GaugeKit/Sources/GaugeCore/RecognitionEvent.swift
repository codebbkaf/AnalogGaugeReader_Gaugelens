/// A number that the text finder read, for showing what was seen.
public struct TracedNumber: Sendable, Hashable {
    public var value: Double
    /// Around the printed number, in normalized image coordinates.
    public var box: NormalizedRect
    /// Whether the scale uses this number.
    public var isUsed: Bool

    public init(value: Double, box: NormalizedRect, isUsed: Bool) {
        self.value = value
        self.box = box
        self.isUsed = isUsed
    }
}

/// A red or green setpoint hand, which marks a limit and is not the needle.
public struct TracedHand: Sendable, Hashable {
    public enum Color: String, Sendable, Hashable { case red, green }

    public var color: Color
    /// Direction from the centre, in the `GaugeAngle` convention.
    public var angle: Double

    public init(color: Color, angle: Double) {
        self.color = color
        self.angle = angle
    }
}

/// One of the two directions of a needle whose tip and tail cannot be told apart.
public enum NeedleCandidate: String, Sendable, Hashable {
    /// The more likely direction, whose value is the method's value.
    case a
    /// The opposite direction, the method's `MethodOutcome.Alternative`.
    case b
}

/// What one stage of reading a gauge found, so that it can be drawn over the photo while the
/// reading goes on. Every position is in normalized image coordinates of the upright image.
public enum RecognitionEvent: Sendable, Hashable {
    public enum CenterSource: Sendable, Hashable {
        /// The circle through the printed numbers, refined by the round edges of the dial.
        case printedNumbers
        /// The pivot that a model saw, because too few numbers were read.
        case model
    }

    /// Every number that was read, used by the scale or not.
    case numbers([TracedNumber])
    /// The dial, and the part of the photo that was read again enlarged, if it was.
    case dialArea(NormalizedRect, crop: NormalizedRect?)
    case center(NormalizedPoint, source: CenterSource)
    /// The lowest and the highest value of the scale.
    case scaleEnds(start: NormalizedPoint, end: NormalizedPoint)
    case setpointHands([TracedHand])
    /// - Parameters:
    ///   - angle: In the `GaugeAngle` convention.
    ///   - confidence: `0...1`.
    ///   - isEstimated: Whether the direction was worked out from the visible part of the needle
    ///     rather than seen whole.
    ///   - candidate: When the needle's two ends cannot be told apart, which of the two
    ///     directions this is; both are reported. `nil` for the one needle of a clear reading.
    case needle(
        pivot: NormalizedPoint, tip: NormalizedPoint, angle: Double, confidence: Double,
        isEstimated: Bool, candidate: NeedleCandidate? = nil)
    case value(MethodOutcome)
}

/// Receives the stages of a reading as they happen, on whatever thread found them.
public typealias RecognitionEventHandler = @Sendable (RecognitionEvent) -> Void
