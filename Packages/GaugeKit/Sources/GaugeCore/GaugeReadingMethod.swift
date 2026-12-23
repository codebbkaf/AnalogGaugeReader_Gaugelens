import CoreGraphics

/// What one way of reading a gauge has to say about a photo.
public enum MethodOutcome: Sendable, Hashable {
    /// - Parameters:
    ///   - disagreement: Degrees between two models that saw the needle differently.
    ///   - caveat: Why the value is only a guess, with low confidence. Without it, the reading
    ///     passed every check.
    ///   - alternative: The value if the needle points the other way, when its tip and tail
    ///     cannot be told apart. The confidence is then low.
    case value(
        Double, unit: String, confidence: ReadingConfidence, isOutOfRange: Bool,
        disagreement: Double? = nil, caveat: PartialGaugeAnalysis.Reason? = nil,
        alternative: Alternative? = nil)
    /// - Parameter numbersFound: How many different numbers were read in the photo.
    case noReading(PartialGaugeAnalysis.Reason, numbersFound: Int = 0)

    /// The second candidate value of a needle whose two ends look alike.
    public struct Alternative: Sendable, Hashable {
        public var value: Double
        /// The needle's direction for this value: the first candidate's plus 180°, in the
        /// `GaugeAngle` convention.
        public var angle: Double
        /// Whether the direction lies between the scale's ends. It is never further outside than
        /// `GaugeReadingPipeline.gapTolerance` of the full scale.
        public var isInRange: Bool

        public init(value: Double, angle: Double, isInRange: Bool) {
            self.value = value
            self.angle = angle
            self.isInRange = isInRange
        }
    }
}

/// One complete way of reading a gauge, from photo to value.
public protocol GaugeReadingMethod: Sendable {
    /// Loads what is needed, so that `read` can be timed without it.
    func prepare() async throws
    /// - Parameters:
    ///   - image: Must already be upright.
    ///   - onEvent: Told what each stage found, in the order found. May be called on any thread.
    func read(_ image: CGImage, onEvent: RecognitionEventHandler?) async throws -> MethodOutcome
    /// Frees the memory. The method can be used again afterwards.
    func release() async
}

extension GaugeReadingMethod {
    /// Reads without reporting the stages.
    public func read(_ image: CGImage) async throws -> MethodOutcome {
        try await read(image, onEvent: nil)
    }
}

/// Takes the needle from one or two models and the scale from the printed numbers. When too few
/// numbers are read, the models also say where the dial and the ends of its scale are.
public struct NeedleModelMethod: GaugeReadingMethod {
    private let models: [NeedleModel]
    private let pipeline: GaugeReadingPipeline

    public init(_ model: NeedleModel) {
        self.init(models: [model], finder: model)
    }

    /// Both models look for the needle, and each checks the other.
    public init(_ first: NeedleModel, checkedBy second: NeedleModel) {
        self.init(models: [first, second], finder: CheckedNeedle(first, second))
    }

    private init(models: [NeedleModel], finder: any NeedleFinding) {
        self.models = models
        // Red and green limit arrows stuck on the dial must not be taken for the needle.
        let finder = IgnoringLimitMarks(finder)
        pipeline = GaugeReadingPipeline(
            reader: PrintedScaleReader(needleFinder: finder), needleFinder: finder)
    }

    public func prepare() async throws {
        await TextFinder.warmUp()
        for model in models { try await model.prepare() }
    }

    public func read(
        _ image: CGImage, onEvent: RecognitionEventHandler?
    ) async throws -> MethodOutcome {
        MethodOutcome(try await pipeline.read(image, onEvent: onEvent))
    }

    /// The value that what was found points to, even if it failed a check, so that something is
    /// shown whenever there is a needle and a scale. `nil` if either is missing.
    static func guess(from partial: PartialGaugeAnalysis) -> MethodOutcome? {
        guard let needle = partial.needle, var calibration = partial.calibration else { return nil }
        if partial.reason == .tooFewMarks, let fit = ScaleFit(calibration.marks) {
            calibration.marks = fit.marks
            calibration.gapAngle = fit.gapAngle
        }
        guard let (value, unit, _) = calibration.extrapolated(atAngle: needle.angle) else {
            return nil
        }
        // A needle whose ends look alike may point the other way, unless that is into the gap.
        var alternative: MethodOutcome.Alternative?
        if !needle.isTipCertain {
            let opposite = GaugeAngle.normalized(needle.angle + 180)
            if let other = calibration.extrapolated(atAngle: opposite),
               other.outside <= GaugeReadingPipeline.gapTolerance
            {
                alternative = .init(value: other.value, angle: opposite, isInRange: other.outside == 0)
            }
        }
        let caveat = alternative == nil || partial.reason == .needleEstimated
            ? partial.reason : .tipUncertain
        return .value(
            value, unit: unit, confidence: .low, isOutOfRange: false,
            disagreement: needle.disagreement, caveat: caveat, alternative: alternative)
    }

    public func release() async {
        for model in models { await model.unload() }
    }
}

extension MethodOutcome {
    /// What a pipeline's outcome means to someone reading the gauge: a value whenever there is a
    /// needle and a scale, if need be a guess with low confidence.
    public init(_ outcome: GaugeReadingOutcome) {
        switch outcome {
        case .reading(let analysis):
            self = .value(
                analysis.reading.value, unit: analysis.reading.unit,
                confidence: analysis.confidence, isOutOfRange: analysis.reading.isOutOfRange,
                disagreement: analysis.needle.disagreement)
        case .needsCalibration(let partial):
            self = NeedleModelMethod.guess(from: partial)
                ?? .noReading(partial.reason, numbersFound: partial.dial.printedNumberCount ?? 0)
        }
    }
}

extension GaugeCalibration {
    /// The value at a direction; beyond the marks, their spacing continues the scale.
    /// - Returns: Also how far beyond the first or last mark the direction lies, as a fraction of
    ///   the marks' span, `0` between them. `nil` if the marks give no scale.
    func extrapolated(atAngle angle: Double) -> (value: Double, unit: String, outside: Double)? {
        guard let reading = try? reading(atAngle: angle),
              let marks = try? marksClockwiseFromGap(), marks.count >= 2
        else { return nil }
        guard reading.isOutOfRange else { return (reading.value, reading.unit, 0) }
        let (first, second) = (marks[0], marks[1])
        let (last, before) = (marks[marks.count - 1], marks[marks.count - 2])
        let span = abs(last.value - first.value)
        let pastEnd = GaugeAngle.normalized(angle - last.angle)
        let beforeStart = GaugeAngle.normalized(first.angle - angle)
        let value: Double
        if pastEnd < beforeStart {
            let perDegree = (last.value - before.value)
                / max(1e-6, GaugeAngle.normalized(last.angle - before.angle))
            value = last.value + pastEnd * perDegree
        } else {
            let perDegree = (second.value - first.value)
                / max(1e-6, GaugeAngle.normalized(second.angle - first.angle))
            value = first.value - beforeStart * perDegree
        }
        let outside = min(abs(value - last.value), abs(value - first.value))
        return (value, reading.unit, span > 0 ? outside / span : .infinity)
    }
}
