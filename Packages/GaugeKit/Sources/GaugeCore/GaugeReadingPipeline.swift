import CoreGraphics
import Foundation

/// A reading and everything it was derived from.
public struct GaugeAnalysis: Codable, Sendable, Hashable {
    public var reading: GaugeReading
    public var confidence: ReadingConfidence
    /// Contains only the marks that were used.
    public var calibration: GaugeCalibration
    public var needle: NeedleDetection
    /// What the dial reader saw, including rejected labels.
    public var dial: DialObservation

    public init(
        reading: GaugeReading, confidence: ReadingConfidence, calibration: GaugeCalibration,
        needle: NeedleDetection, dial: DialObservation
    ) {
        self.reading = reading
        self.confidence = confidence
        self.calibration = calibration
        self.needle = needle
        self.dial = dial
    }
}

/// What is known when there is too little for a reading. Nothing in it was made up to fill a hole.
public struct PartialGaugeAnalysis: Codable, Sendable, Hashable {
    public enum Reason: String, Codable, Sendable, Hashable, CaseIterable {
        /// The dial reader gave no usable box around the dial.
        case dialNotFound
        /// Too few labels were found, or too few of them agree with each other.
        case tooFewMarks
        case needleNotFound
        /// The needle is beyond the last usable mark, but the printed scale continues there.
        case needleBeyondMarks
    }

    public var reason: Reason
    /// `nil` if the dial was not found. May have fewer than two marks. If they are too few to
    /// agree, it has a mark for every label, right or wrong; otherwise only those that agree.
    public var calibration: GaugeCalibration?
    /// May have a very low confidence, which means that the needle is only a guess.
    public var needle: NeedleDetection?
    /// What the dial reader saw.
    public var dial: DialObservation

    public init(
        reason: Reason, calibration: GaugeCalibration? = nil, needle: NeedleDetection? = nil,
        dial: DialObservation
    ) {
        self.reason = reason
        self.calibration = calibration
        self.needle = needle
        self.dial = dial
    }
}

public enum GaugeReadingOutcome: Codable, Sendable, Hashable {
    case reading(GaugeAnalysis)
    case needsCalibration(PartialGaugeAnalysis)
}

public enum GaugeReadingError: Error, Equatable, Sendable {
    /// The image has no pixels that can be read.
    case unreadableImage
}

/// Reads a gauge: dial, calibration, needle, value.
public struct GaugeReadingPipeline: Sendable {
    private let reader: any DialReading
    private let needleFinder: any NeedleFinding

    public init(reader: any DialReading, needleFinder: any NeedleFinding) {
        self.reader = reader
        self.needleFinder = needleFinder
    }

    /// - Parameters:
    ///   - image: Must already be upright.
    ///   - onEvent: Told what each stage found, in the order found, ending with the value.
    /// - Throws: The error of the dial reader or needle finder, or `CancellationError`.
    public func read(
        _ image: CGImage, onEvent: RecognitionEventHandler? = nil
    ) async throws -> GaugeReadingOutcome {
        let outcome = try await outcome(of: image, onEvent: onEvent)
        onEvent?(.value(MethodOutcome(outcome)))
        return outcome
    }

    private func outcome(
        of image: CGImage, onEvent: RecognitionEventHandler?
    ) async throws -> GaugeReadingOutcome {
        try Task.checkCancellation()
        let dial = try await reader.readDial(in: image, onEvent: onEvent)
        try Task.checkCancellation()
        guard var calibration = GaugeCalibration(
            dial, imageWidth: Double(image.width), imageHeight: Double(image.height))
        else {
            return .needsCalibration(PartialGaugeAnalysis(reason: .dialNotFound, dial: dial))
        }
        // Red and green setpoint hands start at the centre like the needle: paint them out first.
        // Their directions are where the needle is hidden, if it is.
        let setpoints = SetpointHands.excluded(
            from: image, center: calibration.center, radius: calibration.radius)
        if !setpoints.hands.isEmpty {
            onEvent?(.setpointHands(
                setpoints.hands.map { TracedHand(color: $0.color, angle: $0.angle) }))
        }
        let needle = try await findNeedle(in: setpoints.image, calibration)
        if let needle, let onEvent {
            onEvent(Self.event(
                for: needle, calibration, Double(image.width) / Double(image.height)))
        }
        func partial(_ reason: PartialGaugeAnalysis.Reason) -> GaugeReadingOutcome {
            .needsCalibration(PartialGaugeAnalysis(
                reason: reason, calibration: calibration, needle: needle, dial: dial))
        }

        guard let fit = ScaleFit(calibration.marks) else { return partial(.tooFewMarks) }
        let agreement = Double(fit.marks.count) / Double(dial.labels.count)
        guard fit.marks.count >= ReadingThresholds.minimumMarks,
              agreement > ReadingThresholds.minimumAgreement
        else { return partial(.tooFewMarks) }
        calibration.marks = fit.marks
        calibration.gapAngle = fit.gapAngle

        guard let needle, needle.confidence >= ReadingThresholds.minimumNeedle else {
            return partial(.needleNotFound)
        }
        let reading = try calibration.reading(atAngle: needle.angle)
        // The nearest mark is the end of the scale only if no printed number lies beyond it.
        if reading.isOutOfRange, !dial.isEndOfScale(reading.value) {
            return partial(.needleBeyondMarks)
        }
        return .reading(GaugeAnalysis(
            reading: reading,
            confidence: ReadingThresholds.confidence(
                needle: needle.confidence, marks: fit.marks.count, agreement: agreement,
                deviation: fit.deviation),
            calibration: calibration, needle: needle, dial: dial))
    }

    private func findNeedle(
        in image: CGImage, _ calibration: GaugeCalibration
    ) async throws -> NeedleDetection? {
        let needle = try await needleFinder.findNeedle(
            in: image, center: calibration.center, radius: calibration.radius)
        try Task.checkCancellation()
        return needle
    }

    /// Where a finder gives no points, the pivot is the dial's centre and the tip is at 80% of
    /// its radius.
    private static func event(
        for needle: NeedleDetection, _ calibration: GaugeCalibration, _ aspect: Double
    ) -> RecognitionEvent {
        let pivot = needle.pivot ?? calibration.center
        let radians = needle.angle * .pi / 180
        let reach = 0.8 * calibration.radius
        let tip = needle.tip ?? NormalizedPoint(
            x: pivot.x + reach * sin(radians), y: pivot.y - reach * cos(radians) * aspect)
        return .needle(
            pivot: pivot, tip: tip, angle: needle.angle, confidence: needle.confidence,
            isEstimated: false)
    }
}

extension GaugeCalibration {
    /// The dial's box gives the centre and radius, and every label a mark, right or wrong.
    /// The unit is empty if it was not read. `nil` without a usable box.
    fileprivate init?(_ dial: DialObservation, imageWidth: Double, imageHeight: Double) {
        guard let box = dial.bounds else { return nil }
        let width = (box.maxX - box.minX) * imageWidth
        let height = (box.maxY - box.minY) * imageHeight
        guard width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
        let center = NormalizedPoint(
            x: (box.minX + box.maxX) / 2, y: (box.minY + box.maxY) / 2)
        self.init(
            center: center, radius: (width + height) / 4 / imageWidth, unit: dial.unit ?? "",
            marks: dial.labels.map { label in
                // Pixels, because normalized coordinates are distorted unless the image is square.
                let x = (label.position.x - center.x) * imageWidth
                let y = (label.position.y - center.y) * imageHeight
                return ScaleMark(
                    value: label.value,
                    angle: GaugeAngle.normalized(atan2(x, -y) * 180 / .pi))
            })
    }
}

extension DialObservation {
    /// Whether the scale is known to stop at this value, on one side or the other.
    fileprivate func isEndOfScale(_ value: Double) -> Bool {
        let values = labels.map(\.value) + [minimum, maximum].compactMap { $0 }
        return minimum != nil && value == values.min() || maximum != nil && value == values.max()
    }
}
