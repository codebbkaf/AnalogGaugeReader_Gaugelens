import Foundation
import GaugeFixtures
import Testing

/// Writes `GaugeTestSet.setpointHands` as PNG files with an `answers.csv`, for
/// `TestImages/setpoint-hands/` and for importing into a simulator or a phone.
///
/// Run with `TEST_RUNNER_GAUGE_SETPOINT_OUTPUT=<directory> xcodebuild test ...`; xcodebuild
/// passes the variable to the tests without its `TEST_RUNNER_` prefix.
@Suite struct SetpointExportTests {
    static let output = ProcessInfo.processInfo.environment["GAUGE_SETPOINT_OUTPUT"]

    /// File name of image `index` of the set.
    static func fileName(_ index: Int) -> String { String(format: "setpoint-%02d.png", index) }

    @Test(.enabled(if: output != nil, "set TEST_RUNNER_GAUGE_SETPOINT_OUTPUT=<directory>"))
    func writesTheSetpointImages() throws {
        let directory = URL(filePath: try #require(Self.output))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var lines = ["file,value,unit,needleAngle,kind,needleStyle"]
        for (index, scene) in GaugeTestSet.setpointHandScenes.enumerated() {
            let gauge = scene.parameters
            let reading = try #require(gauge.reading)
            let name = Self.fileName(index)
            try GaugeFixture(gauge).writePNG(to: directory.appending(path: name))
            lines.append(
                [
                    name, Self.number(reading.value), reading.unit,
                    Self.number(reading.needleAngle), scene.kind.rawValue,
                    gauge.needleStyle.rawValue,
                ].joined(separator: ","))
        }
        try (lines.joined(separator: "\n") + "\n")
            .write(to: directory.appending(path: "answers.csv"), atomically: true, encoding: .utf8)
        #expect(lines.count == GaugeTestSet.setpointHands.count + 1)
    }

    private static func number(_ value: Double) -> String { String(format: "%.4f", value) }
}
