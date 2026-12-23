import CoreGraphics
import Foundation
import GaugeFixtures
import ImageIO
import Testing

@testable import GaugeCore

/// Checks that the setpoint-hand work did not make older cases worse: 30 synthetic dials
/// (`GaugeTestSet.make(count: 30, seed: 77)`) under five kinds of obstruction, and a folder of
/// photos. Both are opt-in, run in Release (see `progress.txt`):
///
/// - `TEST_RUNNER_GAUGE_OCCLUSION_REPORT=1`: prints `OCCLUSION <method> <kind> NN: …` and
///   `OCCLUSION SUMMARY` lines (within 3% of the full scale).
/// - `TEST_RUNNER_GAUGE_REFERENCE_DIR=<folder>`: prints `REFERENCE <method> <file>: …` for every
///   PNG/JPEG in the folder. The photos have no recorded answers; compare two runs.
///
/// Only APIs that existed before US-003 are used, so this file also compiles on older commits
/// to measure "before".
@Suite(.serialized) struct RegressionReportTests {
    static let environment = ProcessInfo.processInfo.environment
    static let occlusionEnabled = environment["GAUGE_OCCLUSION_REPORT"] == "1"
    static let referenceFolder = environment["GAUGE_REFERENCE_DIR"]

    private static let models = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../NeedleModels").standardized

    private static func model(_ kind: NeedleModel.Kind) -> NeedleModel {
        NeedleModel(
            kind,
            modelURL: models.appending(
                path: kind == .gaugelens ? "GaugelensPoints.mlmodelc" : "GaugePose.mlmodelc"))
    }

    static func method(_ name: String) -> NeedleModelMethod {
        switch name {
        case "gaugelens": NeedleModelMethod(model(.gaugelens))
        case "mv2npp": NeedleModelMethod(model(.pose))
        default: NeedleModelMethod(model(.gaugelens), checkedBy: model(.pose))
        }
    }

    // MARK: Occlusion

    enum Obstruction: String, CaseIterable {
        case none, needleOverNumber, scaleHidden, tipHidden, hubHidden
    }

    @Test(.enabled(if: occlusionEnabled, "set TEST_RUNNER_GAUGE_OCCLUSION_REPORT=1"))
    func occlusionGaugelens() async throws { try await Self.occlusion("gaugelens") }

    @Test(.enabled(if: occlusionEnabled, "set TEST_RUNNER_GAUGE_OCCLUSION_REPORT=1"))
    func occlusionMv2npp() async throws { try await Self.occlusion("mv2npp") }

    @Test(.enabled(if: occlusionEnabled, "set TEST_RUNNER_GAUGE_OCCLUSION_REPORT=1"))
    func occlusionChecked() async throws { try await Self.occlusion("checked") }

    /// The gauge and the patch drawn over it.
    static func scene(_ base: GaugeParameters, _ obstruction: Obstruction) -> (GaugeParameters, CGImage) {
        var gauge = base
        if obstruction == .needleOverNumber {
            // Point at the nearest inner numbered mark, so the needle lies over its number.
            let divisions = Double(gauge.scale.majorDivisions)
            let mark = min(max(((gauge.needleFraction ?? 0.5) * divisions).rounded(), 1), divisions - 1)
            gauge.needleFraction = mark / divisions
        }
        let image = GaugeFixture(gauge).cgImage
        guard obstruction != .none, obstruction != .needleOverNumber else { return (gauge, image) }

        let (width, height) = (Double(image.width), Double(image.height))
        let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Top-left coordinates, like `NormalizedPoint`.
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(CGColor(gray: 0.35, alpha: 1))
        let center = CGPoint(x: gauge.center.x * width, y: gauge.center.y * height)
        let radius = gauge.radius * width
        func point(_ angle: Double, _ distance: Double) -> CGPoint {
            let radians = angle * .pi / 180
            return CGPoint(
                x: center.x + sin(radians) * distance * radius,
                y: center.y - cos(radians) * distance * radius)
        }
        func disc(_ middle: CGPoint, _ size: Double) {
            let r = size * radius
            context.fillEllipse(in: CGRect(x: middle.x - r, y: middle.y - r, width: 2 * r, height: 2 * r))
        }
        let needleAngle = gauge.needleAngle ?? 0
        switch obstruction {
        case .scaleHidden:
            // A third of the scale across from the needle, numbers and ticks.
            let fraction = ((gauge.needleFraction ?? 0.5) + 0.5).truncatingRemainder(dividingBy: 1)
            let middle = gauge.startAngle + gauge.sweep * fraction
            let half = gauge.sweep / 6
            let steps = 24
            let outer = (0...steps).map { point(middle - half + 2 * half * Double($0) / Double(steps), 1.1) }
            let inner = (0...steps).reversed().map {
                point(middle - half + 2 * half * Double($0) / Double(steps), 0.45)
            }
            context.addLines(between: outer + inner)
            context.closePath()
            context.fillPath()
        case .tipHidden:
            disc(point(needleAngle, 0.72), 0.15)
        case .hubHidden:
            disc(center, 0.18)
        case .none, .needleOverNumber:
            break
        }
        return (gauge, context.makeImage()!)
    }

    static func occlusion(_ name: String) async throws {
        let method = method(name)
        try await method.prepare()
        let gauges = GaugeTestSet.make(count: 30, seed: 77)
        var summary: [String] = []
        for obstruction in Obstruction.allCases {
            var correct = 0
            var values = 0
            for (index, base) in gauges.enumerated() {
                let (gauge, image) = scene(base, obstruction)
                let truth = try #require(gauge.reading)
                let span = gauge.scale.maximum - gauge.scale.minimum
                let outcome = try await method.read(image)
                let text: String
                if let value = value(of: outcome) {
                    values += 1
                    let error = abs(value - truth.value) / span
                    if error <= 0.03 { correct += 1 }
                    text = String(
                        format: "%.3f (truth %.3f, err %.1f%%)%@ %@", value, truth.value,
                        100 * error, error <= 0.03 ? " OK" : "", describe(outcome))
                } else {
                    text = "no value (truth \(truth.value)) \(describe(outcome))"
                }
                print("OCCLUSION \(name) \(obstruction.rawValue) \(String(format: "%02d", index)): \(text)")
            }
            summary.append(
                "OCCLUSION SUMMARY \(name) \(obstruction.rawValue): within 3% \(correct)/\(gauges.count), values \(values)")
        }
        await method.release()
        summary.forEach { print($0) }
    }

    // MARK: Reference photos

    @Test(.enabled(if: referenceFolder != nil, "set TEST_RUNNER_GAUGE_REFERENCE_DIR=<folder>"))
    func referencePhotos() async throws {
        let folder = URL(filePath: try #require(Self.referenceFolder))
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { ["png", "jpg", "jpeg"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
        for name in ["gaugelens", "mv2npp", "checked"] {
            let method = Self.method(name)
            try await method.prepare()
            for file in files {
                let source = try #require(
                    CGImageSourceCreateWithURL(folder.appending(path: file) as CFURL, nil))
                let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
                let outcome = try await method.read(image)
                print("REFERENCE \(name) \(file): \(Self.describe(outcome))")
            }
            await method.release()
        }
    }

    // MARK: Outcomes, without naming every associated value (their number changes by version)

    static func value(of outcome: MethodOutcome) -> Double? {
        guard case .value = outcome else { return nil }
        guard let payload = Mirror(reflecting: outcome).children.first?.value else { return nil }
        return Mirror(reflecting: payload).children.first?.value as? Double
    }

    static func describe(_ outcome: MethodOutcome) -> String {
        "\(outcome)".replacingOccurrences(of: "GaugeCore.", with: "")
    }
}
