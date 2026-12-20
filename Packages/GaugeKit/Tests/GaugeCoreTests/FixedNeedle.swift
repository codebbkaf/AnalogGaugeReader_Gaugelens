import CoreGraphics
import GaugeCore
import GaugeFixtures

/// Says where the needle of a synthetic gauge really is, in place of a model.
struct FixedNeedle: NeedleFinding {
    var detection: NeedleDetection?

    init(of gauge: GaugeParameters, confidence: Double = 1) {
        detection = gauge.needleAngle.map { NeedleDetection(angle: $0, confidence: confidence) }
    }

    func findNeedle(
        in image: CGImage, center: NormalizedPoint, radius: Double
    ) async throws -> NeedleDetection? { detection }
}
