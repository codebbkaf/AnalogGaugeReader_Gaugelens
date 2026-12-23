import CoreGraphics
import GaugeCore
import GaugeFixtures

/// What a perfect dial reader would report.
struct TrueDial: DialReading {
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
