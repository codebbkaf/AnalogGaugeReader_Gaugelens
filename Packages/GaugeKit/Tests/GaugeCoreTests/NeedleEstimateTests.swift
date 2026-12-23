import CoreGraphics
import Foundation
import GaugeFixtures
import Testing

@testable import GaugeCore

@Suite struct NeedleEstimateTests {
    private static func pixels(_ gauge: GaugeParameters) -> (center: CGPoint, radius: Double) {
        (CGPoint(x: gauge.center.x * Double(gauge.width), y: gauge.center.y * Double(gauge.height)),
         gauge.radius * Double(gauge.width))
    }

    /// Paints out the hands the way the pipeline does and estimates.
    private static func estimate(
        _ gauge: GaugeParameters, modelAngle: Double? = nil
    ) -> (NeedleEstimate.Result?, hands: [SetpointHands.Hand]) {
        let image = GaugeFixture(gauge).cgImage
        let excluded = SetpointHands.excluded(
            from: image, center: gauge.center, radius: gauge.radius)
        let (center, radius) = pixels(gauge)
        return (NeedleEstimate.angle(
            in: excluded.image, center: center, radius: radius,
            excluding: excluded.hands.map(\.angle), modelAngle: modelAngle), excluded.hands)
    }

    /// Error as a fraction of the full scale.
    private static func error(_ angle: Double, _ gauge: GaugeParameters) -> Double {
        NeedleEstimate.distance(angle, gauge.needleAngle!) / gauge.sweep
    }

    @Test func plainNeedleIsFoundWithItsTip() throws {
        var gauge = GaugeParameters()
        gauge.needleFraction = 0.3
        gauge.needleTail = 0.25
        let (result, _) = Self.estimate(gauge)
        let estimate = try #require(result)
        #expect(Self.error(estimate.angle, gauge) <= 0.01)
        #expect(estimate.isTipCertain)
        #expect(estimate.confidence > 0.3)
    }

    /// A hand lies over the tip and the outer part of the needle; only the tail and the part near
    /// the hub are left.
    @Test func hiddenTipIsFoundFromTheTail() throws {
        var gauge = GaugeParameters()
        gauge.needleFraction = 0.7
        gauge.needleTail = 0.25
        gauge.setpointHands = [
            SetpointHand(
                color: .red, value: gauge.scale.minimum
                    + 0.7 * (gauge.scale.maximum - gauge.scale.minimum),
                length: 0.88, width: 0.014, tip: .arrow),
            SetpointHand(color: .green, value: 1, length: 0.7, width: 0.02, tip: .pointed),
        ]
        let (result, hands) = Self.estimate(gauge)
        #expect(hands.count == 2)
        let estimate = try #require(result)
        #expect(Self.error(estimate.angle, gauge) <= 0.03)
    }

    @Test func emptyDialHasNoNeedle() {
        var gauge = GaugeParameters()
        gauge.needleFraction = nil
        let (center, radius) = Self.pixels(gauge)
        let result = NeedleEstimate.angle(
            in: GaugeFixture(gauge).cgImage, center: center, radius: radius, excluding: [])
        #expect(result == nil)
    }

    /// Acceptance: on the images where a hand covers the tip, at least 80% of the estimates are
    /// within 3% of the full scale.
    @Test func coveredTipsOfTheSetpointSet() {
        var (within, total) = (0, 0)
        var lines: [String] = []
        for (index, scene) in GaugeTestSet.setpointHandScenes.enumerated()
        where scene.kind == .coveringTip {
            let gauge = scene.parameters
            let (result, hands) = Self.estimate(gauge)
            total += 1
            guard let result else {
                lines.append("\(index) \(gauge.needleStyle) none hands \(hands.count)")
                continue
            }
            let error = Self.error(result.angle, gauge)
            if error <= 0.03 { within += 1 }
            lines.append(String(
                format: "%d %@ tail %.2f err %.3f conf %.2f certain %@ hands %d", index,
                "\(gauge.needleStyle)", gauge.needleTail, error, result.confidence,
                "\(result.isTipCertain)", hands.count))
        }
        print("ESTIMATE coveringTip \(within)/\(total)\n" + lines.joined(separator: "\n"))
        #expect(Double(within) >= 0.8 * Double(total))
    }

    /// Acceptance: under 0.3 s on a 3072-pixel photo. Timed only in Release, where it counts.
    @Test(.enabled(
        if: ProcessInfo.processInfo.environment["GAUGE_ESTIMATE_TIMING"] != nil,
        "Set TEST_RUNNER_GAUGE_ESTIMATE_TIMING=1 in a Release build"))
    func fastOnALargePhoto() throws {
        var gauge = GaugeTestSet.setpointHands[2]
        gauge.width = 3072
        gauge.height = 4096
        let image = GaugeFixture(gauge).cgImage
        let (center, radius) = Self.pixels(gauge)
        let start = Date()
        let result = NeedleEstimate.angle(
            in: image, center: center, radius: radius, excluding: [gauge.needleAngle!])
        let seconds = Date().timeIntervalSince(start)
        print(String(format: "ESTIMATE TIMING %.3f s", seconds))
        #expect(result != nil)
        #expect(seconds < 0.3)
    }

    // MARK: In the pipeline

    /// What a perfect dial reader would report.
    private struct TrueDial: DialReading {
        let gauge: GaugeParameters

        func readDial(in image: CGImage) async throws -> DialObservation {
            let height = gauge.radius * Double(gauge.width) / Double(gauge.height)
            return DialObservation(
                bounds: NormalizedRect(
                    minX: gauge.center.x - gauge.radius, minY: gauge.center.y - height,
                    maxX: gauge.center.x + gauge.radius, maxY: gauge.center.y + height),
                unit: gauge.scale.unit, minimum: gauge.scale.minimum,
                maximum: gauge.scale.maximum,
                labels: gauge.marks.map { mark in
                    let radians = mark.angle * .pi / 180
                    let distance = 0.68 * gauge.radius
                    return ScaleLabel(value: mark.value, position: NormalizedPoint(
                        x: gauge.center.x + distance * sin(radians),
                        y: gauge.center.y - distance * cos(radians)
                            * Double(gauge.width) / Double(gauge.height)))
                })
        }
    }

    private struct Answer: NeedleFinding {
        let detection: NeedleDetection?
        func findNeedle(
            in image: CGImage, center: NormalizedPoint, radius: Double
        ) async throws -> NeedleDetection? { detection }
    }

    private final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [RecognitionEvent] = []
        var all: [RecognitionEvent] { lock.withLock { stored } }
        func add(_ event: RecognitionEvent) { lock.withLock { stored.append(event) } }
    }

    /// A hand covers the tip of a needle at 0.7 of the scale.
    private static var coveredTip: GaugeParameters {
        var gauge = GaugeParameters()
        gauge.needleFraction = 0.7
        gauge.needleTail = 0.25
        let value = gauge.scale.minimum + 0.7 * (gauge.scale.maximum - gauge.scale.minimum)
        gauge.setpointHands = [
            SetpointHand(color: .red, value: value, length: 0.88, width: 0.014, tip: .arrow),
            SetpointHand(color: .green, value: 1, length: 0.7, width: 0.02, tip: .pointed),
        ]
        return gauge
    }

    private static func read(
        _ gauge: GaugeParameters, model: NeedleDetection?
    ) async throws -> (MethodOutcome, [RecognitionEvent]) {
        let events = Events()
        let outcome = try await GaugeReadingPipeline(
            reader: TrueDial(gauge: gauge), needleFinder: Answer(detection: model))
            .read(GaugeFixture(gauge).cgImage) { events.add($0) }
        return (MethodOutcome(outcome), events.all)
    }

    private static func needles(_ events: [RecognitionEvent]) -> [(angle: Double, isEstimated: Bool)] {
        events.compactMap { event in
            guard case .needle(_, _, let angle, _, let isEstimated) = event else { return nil }
            return (angle, isEstimated)
        }
    }

    /// The model saw no needle, barely one, or the hand over the tip: each time the value is
    /// estimated, with low confidence and the reason given, and the needle is reported as an
    /// estimate.
    @Test(arguments: [nil, 0.05, 1] as [Double?])
    func pipelineEstimatesWhenTheModelFails(confidence: Double?) async throws {
        let gauge = Self.coveredTip
        let model = confidence.map { NeedleDetection(angle: gauge.needleAngle!, confidence: $0) }
        let (outcome, events) = try await Self.read(gauge, model: model)

        guard case .value(let value, _, let level, _, _, let caveat) = outcome else {
            Issue.record("No value: \(outcome)")
            return
        }
        let truth = try #require(gauge.reading).value
        #expect(abs(value - truth) <= 0.03 * (gauge.scale.maximum - gauge.scale.minimum))
        #expect(level == .low)
        #expect(caveat == .needleEstimated)
        let needles = Self.needles(events)
        #expect(needles.count == 1)
        #expect(needles.first?.isEstimated == true)
    }

    /// A clear needle away from the hands is the model's, not an estimate.
    @Test func pipelineKeepsAClearModelNeedle() async throws {
        var gauge = Self.coveredTip
        gauge.setpointHands.removeFirst()
        let (outcome, events) = try await Self.read(
            gauge, model: NeedleDetection(angle: gauge.needleAngle!, confidence: 0.9))
        guard case .value(_, _, _, _, _, let caveat) = outcome else {
            Issue.record("No value: \(outcome)")
            return
        }
        #expect(caveat == nil)
        #expect(Self.needles(events).map(\.isEstimated) == [false])
    }

    /// Without setpoint hands nothing is estimated: a missing needle stays missing.
    @Test func pipelineDoesNotEstimateWithoutHands() async throws {
        var gauge = GaugeParameters()
        gauge.needleFraction = 0.4
        let (outcome, events) = try await Self.read(gauge, model: nil)
        guard case .noReading(let reason, _) = outcome else {
            Issue.record("A value: \(outcome)")
            return
        }
        #expect(reason == .needleNotFound)
        #expect(Self.needles(events).isEmpty)
    }
}
