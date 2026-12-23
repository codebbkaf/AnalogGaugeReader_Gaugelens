import CoreGraphics
import Foundation
import GaugeFixtures
import Testing

@testable import GaugeCore

/// A needle finder that also knows where the dial and the ends of its scale are.
private struct LocatingNeedle: NeedleFinding {
    var needle: FixedNeedle
    var geometry: DialGeometry?

    init(of gauge: GaugeParameters, withEnds: Bool = true) {
        needle = FixedNeedle(of: gauge)
        let width = Double(gauge.width)
        let center = CGPoint(x: gauge.center.x * width, y: gauge.center.y * Double(gauge.height))
        let radius = gauge.radius * width
        func point(_ mark: ScaleMark?) -> CGPoint? {
            mark.map { mark in
                let radians = mark.angle * .pi / 180
                return CGPoint(
                    x: center.x + 0.85 * radius * sin(radians),
                    y: center.y - 0.85 * radius * cos(radians))
            }
        }
        geometry = DialGeometry(
            pivot: center, radius: radius,
            start: withEnds ? point(gauge.marks.first) : nil,
            end: withEnds ? point(gauge.marks.last) : nil)
    }

    func findNeedle(
        in image: CGImage, center: NormalizedPoint, radius: Double
    ) async throws -> NeedleDetection? {
        try await needle.findNeedle(in: image, center: center, radius: radius)
    }

    func locateDial(in image: CGImage) async throws -> DialGeometry? { geometry }
}

@Suite struct ModelFallbackTests {
    private static func gauge(_ fraction: Double) -> GaugeParameters {
        var gauge = GaugeParameters()
        gauge.needleFraction = fraction
        return gauge
    }

    /// Only these numbers of the gauge, where they are printed.
    private static func words(of gauge: GaugeParameters, only values: Set<Double>) -> [PrintedText] {
        let width = Double(gauge.width)
        let center = (x: gauge.center.x * width, y: gauge.center.y * Double(gauge.height))
        return gauge.marks.filter { values.contains($0.value) }.map { mark in
            let (radians, reach) = (mark.angle * .pi / 180, 0.7 * gauge.radius * width)
            return PrintedText(
                text: "\(Int(mark.value))", x: center.x + reach * sin(radians),
                y: center.y - reach * cos(radians))
        }
    }

    private func read(
        _ gauge: GaugeParameters, _ finder: some NeedleFinding,
        words: @escaping @Sendable (CGImage) -> [PrintedText]
    ) async throws -> GaugeReadingOutcome {
        try await GaugeReadingPipeline(
            reader: PrintedScaleReader(needleFinder: finder) { words($0) }, needleFinder: finder
        ).read(GaugeFixture(gauge).cgImage)
    }

    private func value(_ outcome: GaugeReadingOutcome) -> Double? {
        if case .reading(let analysis) = outcome { analysis.reading.value } else { nil }
    }

    @Test func threeNumbersAreEnoughWithTheModelsCentre() async throws {
        let gauge = Self.gauge(0.45)
        let words = Self.words(of: gauge, only: [3, 4, 5])
        let outcome = try await read(gauge, LocatingNeedle(of: gauge, withEnds: false)) { _ in words }
        #expect(abs(try #require(value(outcome)) - 4.5) < 0.05, "\(outcome)")
    }

    @Test func twoNumbersAreEnoughWithBothEndsOfTheScale() async throws {
        let gauge = Self.gauge(0.63)
        let words = Self.words(of: gauge, only: [4, 6])
        let outcome = try await read(gauge, LocatingNeedle(of: gauge)) { _ in words }
        #expect(abs(try #require(value(outcome)) - 6.3) < 0.05, "\(outcome)")
        guard case .reading(let analysis) = outcome else { return }
        #expect(analysis.dial.minimum == 0 && analysis.dial.maximum == 10)
        #expect(analysis.dial.labels.map(\.value) == [0, 4, 6, 10])
    }

    @Test func twoNumbersWithoutTheEndsGiveNothing() async throws {
        let gauge = Self.gauge(0.63)
        let words = Self.words(of: gauge, only: [4, 6])
        let outcome = try await read(gauge, LocatingNeedle(of: gauge, withEnds: false)) { _ in words }
        guard case .needsCalibration(let partial) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(partial.reason == .dialNotFound)
        #expect(partial.dial.printedNumberCount == 2)
    }

    @Test func anEndFarBeyondTheNumbersIsNotUsed() async throws {
        let gauge = Self.gauge(0.15)
        // 10 is eight steps beyond 2, so the numbers are more likely misread than so many missed.
        let words = Self.words(of: gauge, only: [1, 2])
        let outcome = try await read(gauge, LocatingNeedle(of: gauge)) { _ in words }
        #expect(value(outcome) == nil, "\(outcome)")
    }

    @Test func numbersAreReadAgainInACropOfTheDial() async throws {
        let gauge = Self.gauge(0.63)
        let finder = LocatingNeedle(of: gauge)
        let geometry = try #require(finder.geometry)
        let half = 1.15 * geometry.radius
        let area = CGRect(
            x: geometry.pivot.x - half, y: geometry.pivot.y - half, width: 2 * half,
            height: 2 * half
        ).integral.intersection(CGRect(x: 0, y: 0, width: gauge.width, height: gauge.height))
        let all = Self.words(of: gauge, only: Set(gauge.marks.map(\.value)))
        let outcome = try await read(gauge, finder) { image in
            // Nothing in the whole photo, everything in the crop.
            image.width == gauge.width ? [] : all.map {
                PrintedText(text: $0.text, x: $0.x - area.minX, y: $0.y - area.minY)
            }
        }
        #expect(abs(try #require(value(outcome)) - 6.3) < 0.05, "\(outcome)")
    }
}

@Suite struct CheckedNeedleTests {
    private static func needle(_ angle: Double, _ confidence: Double) -> NeedleDetection {
        NeedleDetection(angle: angle, confidence: confidence)
    }

    @Test func agreeingModelsAreBelievedMore() throws {
        let both = try #require(CheckedNeedle.combined(
            Self.needle(358, 0.05), Self.needle(2, 0.95)) { angles, _ in angles.map { _ in 0 } })
        #expect(abs(both.angle.remainder(dividingBy: 360) - 1.8) < 0.01)
        #expect(both.confidence >= CheckedNeedle.agreedConfidence)
        #expect(both.disagreement == nil)
    }

    @Test func thePhotoSettlesADisagreement() throws {
        // The second is surer of itself, but no line runs its way.
        let both = try #require(CheckedNeedle.combined(
            Self.needle(100, 0.5), Self.needle(200, 0.99)) { angles, reach in
                #expect(reach == 0.25...0.75)
                return angles.map { $0 == 100 ? 0.4 : 0.1 }
            })
        #expect(both.angle == 100)
        #expect(both.confidence <= CheckedNeedle.disputedConfidence)
        #expect(both.disagreement == 100)
    }

    @Test func aTailIsToldFromATipByHowFarItReaches() throws {
        let both = try #require(CheckedNeedle.combined(
            Self.needle(30, 0.9), Self.needle(212, 0.7)) { angles, reach in
                #expect(reach == 0.8...1.0)
                return angles.map { $0 == 212 ? 0.2 : 0.05 }
            })
        #expect(both.angle == 212)
    }

    @Test func oneModelAloneIsTakenAsItIs() {
        let one = Self.needle(40, 0.6)
        #expect(CheckedNeedle.combined(nil, one) { _, _ in [] } == one)
        #expect(CheckedNeedle.combined(one, nil) { _, _ in [] } == one)
        #expect(CheckedNeedle.combined(nil, nil) { _, _ in [] } == nil)
    }
}

@Suite struct NeedleLineTests {
    @Test func aDarkLineStandsOut() throws {
        let gauge = GaugeParameters()
        let image = GaugeFixture(gauge).cgImage
        let angle = try #require(gauge.needleAngle)
        let width = Double(gauge.width)
        let contrast = NeedleLine.contrast(
            in: image, center: CGPoint(x: gauge.center.x * width, y: gauge.center.y * width),
            radius: gauge.radius * width, angles: [angle, angle + 90])
        #expect(contrast[0] > 2 * contrast[1], "\(contrast)")
    }
}

@Suite struct GuessTests {
    /// Marks 0 to 3, 27° apart from the bottom left, as on a 0–10 dial.
    private static func partial(
        _ reason: PartialGaugeAnalysis.Reason, needle: NeedleDetection?, marks: Bool = true
    ) -> PartialGaugeAnalysis {
        PartialGaugeAnalysis(
            reason: reason,
            calibration: marks ? GaugeCalibration(
                center: NormalizedPoint(x: 0.5, y: 0.5), radius: 0.4, unit: "bar",
                marks: (0...3).map {
                    ScaleMark(value: Double($0), angle: GaugeAngle.normalized(225 + 27 * Double($0)))
                }) : nil,
            needle: needle, dial: DialObservation())
    }

    @Test func anUnclearNeedleStillGivesAValue() throws {
        let outcome = NeedleModelMethod.guess(from: Self.partial(
            .needleNotFound, needle: NeedleDetection(angle: 265.5, confidence: 0.02)))
        guard case .value(let value, let unit, let confidence, _, _, let caveat, _)? = outcome else {
            Issue.record("\(String(describing: outcome))")
            return
        }
        #expect(abs(value - 1.5) < 1e-6)
        #expect(unit == "bar" && confidence == .low && caveat == .needleNotFound)
    }

    @Test func aNeedleBeyondTheNumbersIsExtrapolated() throws {
        let outcome = NeedleModelMethod.guess(from: Self.partial(
            .needleBeyondMarks, needle: NeedleDetection(angle: 0, confidence: 0.9)))
        guard case .value(let value, _, _, let isOutOfRange, _, _, _)? = outcome else {
            Issue.record("\(String(describing: outcome))")
            return
        }
        #expect(abs(value - 5) < 1e-6)
        #expect(!isOutOfRange)
    }

    @Test func withoutNeedleOrScaleThereIsNothingToShow() {
        #expect(NeedleModelMethod.guess(from: Self.partial(.needleNotFound, needle: nil)) == nil)
        #expect(NeedleModelMethod.guess(from: Self.partial(
            .dialNotFound, needle: NeedleDetection(angle: 0, confidence: 1), marks: false)) == nil)
    }
}
