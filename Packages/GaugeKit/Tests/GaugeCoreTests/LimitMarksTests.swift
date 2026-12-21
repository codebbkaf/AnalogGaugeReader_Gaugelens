import CoreGraphics
import GaugeFixtures
import Testing

@testable import GaugeCore

@Suite struct LimitMarksTests {
    private static let gauge = GaugeParameters()
    private static var center: CGPoint {
        CGPoint(x: gauge.center.x * Double(gauge.width), y: gauge.center.y * Double(gauge.height))
    }
    private static var radius: Double { gauge.radius * Double(gauge.width) }

    /// A bar from `inner` to `outer` dial radii in the direction `angle`.
    private static func image(
        bars: [(angle: Double, inner: Double, outer: Double, red: Double, green: Double)]
    ) -> CGImage {
        let base = GaugeFixture(gauge).cgImage
        let context = CGContext(
            data: nil, width: base.width, height: base.height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(base, in: CGRect(x: 0, y: 0, width: base.width, height: base.height))
        for bar in bars {
            let radians = bar.angle * .pi / 180
            func point(_ distance: Double) -> CGPoint {
                CGPoint(
                    x: center.x + distance * radius * sin(radians),
                    y: Double(base.height) - (center.y - distance * radius * cos(radians)))
            }
            context.setStrokeColor(CGColor(srgbRed: bar.red, green: bar.green, blue: 0.1, alpha: 1))
            context.setLineWidth(0.06 * radius)
            context.strokeLineSegments(between: [point(bar.inner), point(bar.outer)])
        }
        return context.makeImage()!
    }

    private static func colour(_ image: CGImage, at angle: Double, _ distance: Double) -> [UInt8] {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let radians = angle * .pi / 180
        let x = center.x + distance * radius * sin(radians)
        let y = center.y - distance * radius * cos(radians)
        context.draw(image, in: CGRect(
            x: -x.rounded(.down), y: -(Double(image.height) - y.rounded(.down) - 1),
            width: Double(image.width), height: Double(image.height)))
        return Array(pixel.prefix(3))
    }

    private static func isColoured(_ rgb: [UInt8]) -> Bool {
        let (r, g, b) = (Int(rgb[0]), Int(rgb[1]), Int(rgb[2]))
        return r - max(g, b) > 35 || g - max(r, b) > 25
    }

    @Test func arrowsAwayFromTheCentreArePaintedOver() throws {
        let image = Self.image(bars: [
            (angle: 300, inner: 0.4, outer: 0.9, red: 0.9, green: 0.1),
            (angle: 60, inner: 0.4, outer: 0.9, red: 0.1, green: 0.7),
        ])
        #expect(Self.isColoured(Self.colour(image, at: 300, 0.6)))
        let cleaned = try #require(
            LimitMarks.removed(from: image, center: Self.center, radius: Self.radius))
        #expect(!Self.isColoured(Self.colour(cleaned, at: 300, 0.6)))
        #expect(!Self.isColoured(Self.colour(cleaned, at: 60, 0.6)))
    }

    @Test func aRedNeedleIsKept() {
        let image = Self.image(bars: [(angle: 120, inner: 0, outer: 0.85, red: 0.9, green: 0.1)])
        #expect(LimitMarks.removed(from: image, center: Self.center, radius: Self.radius) == nil)
    }

    @Test func aDialWithoutColourIsLeftAlone() {
        let image = GaugeFixture(Self.gauge).cgImage
        #expect(LimitMarks.removed(from: image, center: Self.center, radius: Self.radius) == nil)
    }
}
