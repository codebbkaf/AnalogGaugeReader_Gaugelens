import CoreGraphics
import Foundation
import GaugeFixtures
import Testing

@testable import GaugeCore

/// A needle whose tip and tail look alike gives two candidate values (US-008).
@Suite struct TipCandidatesTests {
    // MARK: CheckedNeedle

    private static func needle(_ angle: Double, _ confidence: Double) -> NeedleDetection {
        NeedleDetection(angle: angle, confidence: confidence)
    }

    /// Two models half a turn apart, and both ends reach about as far out: either may be the tip.
    @Test func oppositeModelsWithAlikeEndsAreUncertain() throws {
        let both = try #require(CheckedNeedle.combined(
            Self.needle(30, 0.9), Self.needle(205, 0.7)) { angles, _ in
                angles.map { $0 == 30 ? 0.2 : 0.15 }
            })
        #expect(both.angle == 30)
        #expect(!both.isTipCertain)
    }

    @Test func oppositeModelsWithOneClearTipAreCertain() throws {
        let both = try #require(CheckedNeedle.combined(
            Self.needle(30, 0.9), Self.needle(212, 0.7)) { angles, _ in
                angles.map { $0 == 212 ? 0.31 : 0.2 }
            })
        #expect(both.angle == 212)
        #expect(both.isTipCertain)
        let neither = try #require(CheckedNeedle.combined(
            Self.needle(30, 0.9), Self.needle(212, 0.7)) { angles, _ in angles.map { _ in 0 } })
        #expect(!neither.isTipCertain)
    }

    /// Models that disagree by other than half a turn saw different lines, not the two ends.
    @Test func otherDisagreementsAreNotAboutTheTip() throws {
        let both = try #require(CheckedNeedle.combined(
            Self.needle(100, 0.5), Self.needle(200, 0.99)) { angles, _ in
                angles.map { $0 == 100 ? 0.2 : 0.18 }
            })
        #expect(both.isTipCertain)
    }

    // MARK: In the pipeline

    private final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [RecognitionEvent] = []
        var all: [RecognitionEvent] { lock.withLock { stored } }
        func add(_ event: RecognitionEvent) { lock.withLock { stored.append(event) } }
    }

    /// - Parameter image: The gauge's picture, if already drawn.
    private static func read(
        _ gauge: GaugeParameters, finder: any NeedleFinding, image: CGImage? = nil
    ) async throws -> (MethodOutcome, [RecognitionEvent]) {
        let events = Events()
        let outcome = try await GaugeReadingPipeline(
            reader: TrueDial(gauge: gauge), needleFinder: finder)
            .read(image ?? GaugeFixture(gauge).cgImage) { events.add($0) }
        return (MethodOutcome(outcome), events.all)
    }

    private static func needles(
        _ events: [RecognitionEvent]
    ) -> [(angle: Double, candidate: NeedleCandidate?)] {
        events.compactMap { event in
            guard case .needle(_, _, let angle, _, _, let candidate) = event else { return nil }
            return (angle, candidate)
        }
    }

    private static func finder(_ detection: NeedleDetection?, of gauge: GaugeParameters) -> FixedNeedle {
        var finder = FixedNeedle(of: gauge)
        finder.detection = detection
        return finder
    }

    /// Both directions lie on the scale: two values, low confidence, the reason, and a needle
    /// event for each candidate.
    @Test func bothDirectionsOnTheScaleGiveTwoCandidates() async throws {
        var gauge = GaugeParameters()
        gauge.needleFraction = 0.1  // 252°; the other end points at 72°, 0.767 of the scale.
        let angle = try #require(gauge.needleAngle)
        let (outcome, events) = try await Self.read(gauge, finder: Self.finder(
            NeedleDetection(angle: angle, confidence: 0.3, isTipCertain: false), of: gauge))

        guard case .value(let value, _, let confidence, _, _, let caveat, let alternative)
            = outcome
        else {
            Issue.record("No value: \(outcome)")
            return
        }
        #expect(abs(value - 1) < 0.05)
        #expect(confidence == .low)
        #expect(caveat == .tipUncertain)
        let other = try #require(alternative)
        #expect(abs(other.value - 7.667) < 0.05)
        #expect(abs(other.angle - 72) < 0.01)
        #expect(other.isInRange)
        let needles = Self.needles(events)
        #expect(needles.map(\.candidate) == [.a, .b])
        #expect(needles.map(\.angle) == [angle, 72])
    }

    /// The other direction a little past the end of the scale is still a candidate, but out of
    /// range.
    @Test func justPastTheEndIsStillACandidate() async throws {
        var gauge = GaugeParameters()
        gauge.needleFraction = 93.6 / 270  // 318.6°; the other end at 138.6°, 3.6° past 135°.
        let angle = try #require(gauge.needleAngle)
        let (outcome, _) = try await Self.read(gauge, finder: Self.finder(
            NeedleDetection(angle: angle, confidence: 0.3, isTipCertain: false), of: gauge))
        guard case .value(_, _, _, _, _, _, let alternative?) = outcome else {
            Issue.record("No alternative: \(outcome)")
            return
        }
        #expect(!alternative.isInRange)
        #expect(alternative.value > 10 && alternative.value < 10.5)
    }

    /// A needle does not point into the gap: that settles which end is the tip.
    @Test(arguments: [0.0, 180.0])
    func theGapSettlesTheTip(offset: Double) async throws {
        var gauge = GaugeParameters()
        gauge.needleFraction = 0.5  // 0°; the other end at 180°, in the middle of the gap.
        let angle = GaugeAngle.normalized(try #require(gauge.needleAngle) + offset)
        let (outcome, events) = try await Self.read(gauge, finder: Self.finder(
            NeedleDetection(angle: angle, confidence: 0.3, isTipCertain: false), of: gauge))
        guard case .value(let value, _, _, _, _, let caveat, let alternative) = outcome else {
            Issue.record("No value: \(outcome)")
            return
        }
        #expect(abs(value - 5) < 0.05)
        #expect(alternative == nil)
        #expect(caveat != .tipUncertain)
        let needles = Self.needles(events)
        #expect(needles.count == 1)
        #expect(needles.first?.candidate == nil)
        #expect(abs(GaugeAngle.normalized(needles.first?.angle ?? 99)) < 0.01)
    }

    // MARK: Acceptance on the synthetic sets

    /// Outcomes of an image in the two ways a needle's tip becomes uncertain: no model needle,
    /// so that the needle is estimated where setpoint hands are found, and two models that
    /// point at opposite ends, settled by the photo.
    private static func outcomes(_ gauge: GaugeParameters) async throws -> [MethodOutcome] {
        let angle = try #require(gauge.needleAngle)
        let opposite = CheckedNeedle(
            Self.finder(NeedleDetection(angle: angle, confidence: 0.9), of: gauge),
            Self.finder(
                NeedleDetection(angle: GaugeAngle.normalized(angle + 180), confidence: 0.7),
                of: gauge))
        let image = GaugeFixture(gauge).cgImage
        return [
            try await Self.read(
                gauge, finder: IgnoringLimitMarks(Self.finder(nil, of: gauge)), image: image).0,
            try await Self.read(gauge, finder: IgnoringLimitMarks(opposite), image: image).0,
        ]
    }

    /// `outcomes` of every gauge, in order, read side by side.
    private static func outcomes(
        of gauges: [GaugeParameters]
    ) async throws -> [[MethodOutcome]] {
        try await withThrowingTaskGroup(of: (Int, [MethodOutcome]).self) { group in
            for (index, gauge) in gauges.enumerated() {
                group.addTask { (index, try await Self.outcomes(gauge)) }
            }
            var all = [[MethodOutcome]](repeating: [], count: gauges.count)
            for try await (index, outcomes) in group { all[index] = outcomes }
            return all
        }
    }

    /// Acceptance: of the heavy-tail images that get two candidates, at least 90% have one of
    /// them within 3% of the full scale.
    @Test func heavyTailCandidatesIncludeTheRightValue() async throws {
        var (pairs, right) = (0, 0)
        var lines: [String] = []
        let gauges = GaugeTestSet.setpointHands.filter { $0.needleStyle == .heavyTail }
        for (index, (gauge, outcomes)) in zip(gauges, try await Self.outcomes(of: gauges))
            .enumerated()
        {
            let truth = try #require(gauge.reading).value
            let span = gauge.scale.maximum - gauge.scale.minimum
            for (way, outcome) in outcomes.enumerated() {
                guard case .value(let value, _, _, _, _, _, let alternative?) = outcome else {
                    continue
                }
                pairs += 1
                let errors = [value, alternative.value].map { abs($0 - truth) / span }
                if errors.min()! <= 0.03 { right += 1 }
                lines.append(String(
                    format: "%02d way %d truth %.2f A %.2f B %.2f", index, way, truth, value,
                    alternative.value))
            }
        }
        print("CANDIDATES heavyTail \(right)/\(pairs)\n" + lines.joined(separator: "\n"))
        #expect(pairs > 0)
        #expect(Double(right) >= 0.9 * Double(pairs))
    }

    /// Acceptance: the standard needle with its tip in view gets no second candidate in at least
    /// 90% of the readings.
    @Test func clearTipsGetOneValue() async throws {
        let scenes = GaugeTestSet.setpointHandScenes
            .filter { $0.parameters.needleStyle == .standard && $0.kind != .coveringTip }
            .map(\.parameters)
        var (values, single) = (0, 0)
        var lines: [String] = []
        let gauges = scenes + GaugeTestSet.standard
        for (index, (gauge, outcomes)) in zip(gauges, try await Self.outcomes(of: gauges))
            .enumerated()
        {
            for (way, outcome) in outcomes.enumerated() {
                guard case .value(let value, _, _, _, _, _, let alternative) = outcome else {
                    continue
                }
                values += 1
                if let alternative {
                    lines.append(String(
                        format: "%03d way %d A %.2f B %.2f truth %.2f", index, way, value,
                        alternative.value, gauge.reading?.value ?? .nan))
                } else {
                    single += 1
                }
            }
        }
        print("CANDIDATES clear: one value \(single)/\(values)\n" + lines.joined(separator: "\n"))
        #expect(values > 0)
        #expect(Double(single) >= 0.9 * Double(values))
    }
}
