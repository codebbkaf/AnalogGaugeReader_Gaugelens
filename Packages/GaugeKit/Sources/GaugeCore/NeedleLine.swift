import CoreGraphics
import Foundation

/// How clearly a line runs from the centre of the dial in a given direction, which tells a
/// needle from a direction where there is none.
enum NeedleLine {
    /// - Parameters:
    ///   - center: Pixels.
    ///   - radius: Dial radius in pixels.
    ///   - angles: Directions in the `GaugeAngle` convention.
    ///   - reach: Part of the radius to look at. The tip of a needle reaches further out than
    ///     its tail, which is often wider and darker.
    /// - Returns: For each direction, how much darker or lighter it is than the directions beside
    ///   it, from 0 to 1.
    static func contrast(
        in image: CGImage, center: CGPoint, radius: Double, angles: [Double],
        reach: ClosedRange<Double> = 0.25...0.75
    ) -> [Double] {
        let reduction = min(1, 512 / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * reduction))
        let height = max(1, Int(Double(image.height) * reduction))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return angles.map { _ in 0 } }
        let (x0, y0, r) = (center.x * reduction, center.y * reduction, radius * reduction)

        /// Mean brightness along the middle part of a needle that points this way.
        func ray(_ angle: Double) -> Double? {
            let radians = angle * .pi / 180
            var (total, count) = (0.0, 0)
            for step in 0..<40 {
                let distance = r * (reach.lowerBound
                    + (reach.upperBound - reach.lowerBound) * Double(step) / 39)
                let x = Int((x0 + distance * sin(radians)).rounded())
                let y = Int((y0 - distance * cos(radians)).rounded())
                guard (0..<width).contains(x), (0..<height).contains(y) else { continue }
                total += Double(pixels[y * width + x])
                count += 1
            }
            return count > 10 ? total / Double(count) : nil
        }
        return angles.map { angle in
            guard let line = ray(angle) else { return 0 }
            let beside = [-12.0, 12].compactMap { ray(angle + $0) }
            guard !beside.isEmpty else { return 0 }
            return abs(line - beside.reduce(0, +) / Double(beside.count)) / 255
        }
    }
}
