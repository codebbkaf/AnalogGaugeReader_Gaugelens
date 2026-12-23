import CoreGraphics
import Foundation
import GaugeFixtures
import Testing

@testable import GaugeCore

/// Measures the three ways of reading on `GaugeTestSet.setpointHands`: how many readings are
/// within 3% of the scale, and how many took a red or green setpoint hand for the needle.
///
/// Run with `TEST_RUNNER_GAUGE_SETPOINT_REPORT=1` in the Release configuration (see
/// `progress.txt`); each method is its own test, so that each run fits in a time limit.
@Suite(.serialized) struct SetpointReportTests {
    static let isEnabled = ProcessInfo.processInfo.environment["GAUGE_SETPOINT_REPORT"] == "1"
    private static let folder = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../NeedleModels").standardized

    private static func model(_ kind: NeedleModel.Kind) -> NeedleModel {
        NeedleModel(
            kind,
            modelURL: folder.appending(
                path: kind == .gaugelens ? "GaugelensPoints.mlmodelc" : "GaugePose.mlmodelc"))
    }

    @Test(.enabled(if: isEnabled, "set TEST_RUNNER_GAUGE_SETPOINT_REPORT=1"))
    func gaugelens() async throws {
        try await Self.measure("gaugelens", NeedleModelMethod(Self.model(.gaugelens)))
    }

    @Test(.enabled(if: isEnabled, "set TEST_RUNNER_GAUGE_SETPOINT_REPORT=1"))
    func mv2npp() async throws {
        try await Self.measure("mv2npp", NeedleModelMethod(Self.model(.pose)))
    }

    @Test(.enabled(if: isEnabled, "set TEST_RUNNER_GAUGE_SETPOINT_REPORT=1"))
    func checked() async throws {
        try await Self.measure(
            "checked",
            NeedleModelMethod(Self.model(.gaugelens), checkedBy: Self.model(.pose)))
    }

    /// The outcome of one image, in fractions of the full scale.
    struct Result {
        var kind: SetpointScene.Kind
        var error: Double?
        /// Distance to the nearest setpoint hand's value.
        var setpointError: Double?
        var isHeavyTail = false
        /// The alternative's error, when the method gave two candidates.
        var alternativeError: Double?

        var isCorrect: Bool { (error ?? 1) <= 0.03 }
        var isSetpoint: Bool { (setpointError ?? 1) <= 0.03 }
    }

    static func measure(_ name: String, _ method: some GaugeReadingMethod) async throws {
        try await method.prepare()
        var results: [Result] = []
        for (index, scene) in GaugeTestSet.setpointHandScenes.enumerated() {
            let gauge = scene.parameters
            let truth = try #require(gauge.reading)
            let span = gauge.scale.maximum - gauge.scale.minimum
            let outcome = try await method.read(GaugeFixture(gauge).cgImage)
            var result = Result(kind: scene.kind)
            let text: String
            switch outcome {
            case .value(let value, _, let confidence, _, _, let caveat, let alternative):
                result.error = abs(value - truth.value) / span
                result.setpointError = gauge.setpointHands
                    .map { abs(value - $0.value) / span }.min()
                result.alternativeError = alternative.map { abs($0.value - truth.value) / span }
                text = String(
                    format: "%.3f (truth %.3f, err %.1f%%, setpoint err %.1f%%) %@%@",
                    value, truth.value, 100 * result.error!, 100 * (result.setpointError ?? 1),
                    "\(confidence)", caveat.map { " caveat \($0.rawValue)" } ?? "")
                    + (alternative.map {
                        String(format: " alternative %.3f (err %.1f%%)", $0.value,
                               100 * result.alternativeError!)
                    } ?? "")
            case .noReading(let reason, let numbers):
                text = "no reading: \(reason.rawValue), \(numbers) numbers"
            }
            result.isHeavyTail = gauge.needleStyle == .heavyTail
            results.append(result)
            print(
                "SETPOINT \(name) \(String(format: "%02d", index)) \(scene.kind.rawValue)"
                    + " \(gauge.needleStyle.rawValue): \(text)"
                    + (result.isCorrect ? " OK" : result.isSetpoint ? " SETPOINT" : ""))
        }
        func line(_ label: String, _ subset: [Result]) -> String {
            let correct = subset.filter(\.isCorrect).count
            let setpoint = subset.filter(\.isSetpoint).count
            let setpointOnly = subset.filter { $0.isSetpoint && !$0.isCorrect }.count
            let values = subset.filter { $0.error != nil }.count
            let pairs = subset.filter { $0.alternativeError != nil }
            let eitherRight = pairs.filter { $0.isCorrect || $0.alternativeError! <= 0.03 }.count
            return "SETPOINT SUMMARY \(name) \(label): within 3% \(correct)/\(subset.count),"
                + " equals a setpoint ±3% \(setpoint) (of which wrong \(setpointOnly)),"
                + " values \(values), two candidates \(pairs.count) (one right \(eitherRight))"
        }
        await method.release()
        print(line("all", results))
        print(line("heavyTail", results.filter(\.isHeavyTail)))
        for kind in SetpointScene.Kind.allCases {
            print(line(kind.rawValue, results.filter { $0.kind == kind }))
        }
        #expect(results.count == GaugeTestSet.setpointHands.count)
    }
}
