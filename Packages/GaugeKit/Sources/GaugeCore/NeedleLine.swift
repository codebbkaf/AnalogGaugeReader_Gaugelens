import CoreGraphics
import Foundation

/// How clearly a line runs from the centre of the dial in a given direction, which tells a
/// needle from a direction where there is none.
enum NeedleLine {
    /// A grey copy of an image whose longer side is at most 512 pixels, which is enough to see a
    /// needle and fast to sample.
    struct Grey {
        let pixels: [UInt8]
        let width: Int
        let height: Int
        /// Size of the copy relative to the image.
        let reduction: Double

        init?(_ image: CGImage) {
            reduction = min(1, 512 / Double(max(image.width, image.height)))
            width = max(1, Int(Double(image.width) * reduction))
            height = max(1, Int(Double(image.height) * reduction))
            var pixels = [UInt8](repeating: 0, count: width * height)
            let (width, height) = (width, height)
            let isDrawn = pixels.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
                else { return false }
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard isDrawn else { return nil }
            self.pixels = pixels
        }
    }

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
        guard let grey = Grey(image) else { return angles.map { _ in 0 } }
        return contrast(in: grey, center: center, radius: radius, angles: angles, reach: reach)
    }

    /// What a direction is compared with.
    enum Comparison {
        /// The directions 12° to either side: a thin line stands out, a broad one hardly.
        case beside
        /// The usual brightness of the dial at that distance, the median over all `angles`, which
        /// should then go all the way round: a broad tail stands out over its whole width.
        case dial
    }

    /// The same, on a grey copy made once for many calls. `center` and `radius` are in pixels of
    /// the original image.
    static func contrast(
        in grey: Grey, center: CGPoint, radius: Double, angles: [Double],
        reach: ClosedRange<Double> = 0.25...0.75, against comparison: Comparison = .beside
    ) -> [Double] {
        let (pixels, width, height) = (grey.pixels, grey.width, grey.height)
        let reduction = grey.reduction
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
        if comparison == .dial {
            let lines = angles.map(ray)
            let known = lines.compactMap { $0 }.sorted()
            guard !known.isEmpty else { return angles.map { _ in 0 } }
            let dial = known[known.count / 2]
            return lines.map { line in line.map { abs($0 - dial) / 255 } ?? 0 }
        }
        return angles.map { angle in
            guard let line = ray(angle) else { return 0 }
            let beside = [-12.0, 12].compactMap { ray(angle + $0) }
            guard !beside.isEmpty else { return 0 }
            return abs(line - beside.reduce(0, +) / Double(beside.count)) / 255
        }
    }
}
