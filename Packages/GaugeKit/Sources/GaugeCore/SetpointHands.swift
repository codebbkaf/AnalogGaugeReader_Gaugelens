import CoreGraphics
import Foundation

/// Red and green setpoint hands, as on an electric contact pressure gauge: they start at the
/// centre like the needle and mark the limits of the wanted range. `LimitMarks` keeps them,
/// because a red needle also starts at the centre, so they are found and judged here.
enum SetpointHands {
    /// A saturated red or green line running out from the centre.
    struct Hand: Sendable, Hashable {
        var color: TracedHand.Color
        /// In the `GaugeAngle` convention.
        var angle: Double
        /// From the centre to the farthest coloured point, in dial radii.
        var length: Double
    }

    /// Lines shorter than this, in dial radii, are not hands.
    static let shortest = 0.28
    /// How clearly a dark needle must show elsewhere (`NeedleLine.contrast`) before a single
    /// coloured line is taken for a setpoint hand rather than for a red or green needle.
    static let needleContrast = 0.25

    /// Every red or green line that runs from the centre outwards.
    ///
    /// - Parameters:
    ///   - center: Pixels.
    ///   - radius: Dial radius in pixels.
    static func find(in image: CGImage, center: CGPoint, radius: Double) -> [Hand] {
        // A copy whose longer side is at most 1024 pixels is enough for a thin hand.
        let reduction = min(1, 1024 / Double(max(image.width, image.height)))
        let width = max(1, Int(Double(image.width) * reduction))
        let height = max(1, Int(Double(image.height) * reduction))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        let r = radius * reduction
        guard isDrawn, r > 8 else { return [] }
        let (x0, y0) = (center.x * reduction, center.y * reduction)

        /// 1 for red, 2 for green, 0 for anything else. Averaged over 3 x 3 pixels against
        /// noise, and looser than `DialColours`, because a thin hand loses colour at its edges.
        func colour(_ x: Double, _ y: Double) -> Int {
            let (px, py) = (Int(x.rounded()), Int(y.rounded()))
            guard (1..<width - 1).contains(px), (1..<height - 1).contains(py) else { return 0 }
            var (red, green, blue) = (0, 0, 0)
            for dy in -1...1 {
                for dx in -1...1 {
                    let index = ((py + dy) * width + px + dx) * 4
                    red += Int(pixels[index])
                    green += Int(pixels[index + 1])
                    blue += Int(pixels[index + 2])
                }
            }
            (red, green, blue) = (red / 9, green / 9, blue / 9)
            if red - max(green, blue) > max(25, red / 6) { return 1 }
            if green - max(red, blue) > max(18, green / 8) { return 2 }
            return 0
        }

        let step = 0.5
        let angles = (0..<Int(360 / step)).map { Double($0) * step }
        let distances = stride(from: 0.06, through: 1.0, by: 0.015).map { $0 }
        // Across the line, so that a slightly wrong centre does not lose a thin hand.
        let across = [-0.016, -0.008, 0, 0.008, 0.016]
        // A hand passes here; an arrow sticker keeps further away from the centre.
        let inner = distances.filter { $0 <= 0.12 }.count

        /// For each colour, how far a line of that colour runs in each direction, or 0 if it
        /// does not start at the centre.
        var reaches = [[Double]](repeating: [], count: 3)
        for angle in angles {
            let radians = angle * .pi / 180
            let (dx, dy) = (sin(radians), -cos(radians))
            var hits = [[Bool]](repeating: [], count: 3)
            for distance in distances {
                var seen = [false, false, false]
                for offset in across {
                    seen[colour(x0 + r * (distance * dx - offset * dy),
                                y0 + r * (distance * dy + offset * dx))] = true
                }
                for code in 1...2 { hits[code].append(seen[code]) }
            }
            for code in 1...2 {
                reaches[code].append(Self.reach(of: hits[code], inner: inner, distances))
            }
        }

        var hands: [Hand] = []
        for (code, color) in [(1, TracedHand.Color.red), (2, .green)] {
            // Each run of directions that reach far enough is a hand, pointing where it reaches
            // farthest.
            let isLine = reaches[code].map { $0 >= shortest }
            guard let gapIndex = isLine.firstIndex(of: false) else { continue }
            var run: [Int] = []
            func close() {
                defer { run = [] }
                guard let longest = run.map({ reaches[code][$0] }).max() else { return }
                let tips = run.filter { reaches[code][$0] >= longest - 0.03 }
                let (x, y) = tips.reduce((0.0, 0.0)) { sum, index in
                    let radians = angles[index] * .pi / 180
                    return (sum.0 + sin(radians), sum.1 + cos(radians))
                }
                hands.append(Hand(
                    color: color, angle: GaugeAngle.normalized(atan2(x, y) * 180 / .pi),
                    length: longest))
            }
            for offset in 1...angles.count {
                let index = (gapIndex + offset) % angles.count
                if isLine[index] { run.append(index) } else { close() }
            }
        }

        // The edges of a wide hand, or a sticker beside it, can make runs of their own: keep the
        // longest line of a colour in each direction.
        var kept: [Hand] = []
        for hand in hands.sorted(by: { $0.length > $1.length }) where !kept.contains(where: {
            $0.color == hand.color && apart($0.angle, hand.angle) < 12
        }) {
            kept.append(hand)
        }
        return kept
    }

    /// Degrees between two directions, `0...180`.
    static func apart(_ a: Double, _ b: Double) -> Double {
        let difference = GaugeAngle.normalized(a - b)
        return min(difference, 360 - difference)
    }

    /// How far out a line runs, over gaps of up to three samples, in dial radii; 0 unless it
    /// starts at the centre and is mostly unbroken.
    private static func reach(of hits: [Bool], inner: Int, _ distances: [Double]) -> Double {
        guard hits.prefix(inner).filter({ $0 }).count * 2 > inner else { return 0 }
        var (last, gap, count) = (-1, 0, 0)
        for (index, hit) in hits.enumerated() {
            if hit {
                (last, gap, count) = (index, 0, count + 1)
            } else {
                gap += 1
                if gap > 3 { break }
            }
        }
        guard last >= 0, Double(count) >= 0.7 * Double(last + 1) else { return 0 }
        return distances[last]
    }

    /// The lines that are setpoint hands: red and green ones together, or lines of one colour
    /// when a dark needle shows clearly elsewhere and runs from the hub (`NeedleEstimate` finds
    /// it). A lone red line is the needle, also on a black dial with white print.
    ///
    /// - Parameters:
    ///   - center: Pixels.
    ///   - radius: Dial radius in pixels.
    static func setpoints(
        among lines: [Hand], in image: CGImage, center: CGPoint, radius: Double
    ) -> [Hand] {
        guard !lines.isEmpty else { return [] }
        if Set(lines.map(\.color)).count == 2 { return lines }
        // Without the coloured lines, is there still a needle?
        let rest = removed(lines, from: image, center: center, radius: radius) ?? image
        let angles = (0..<360).map(Double.init)
        let contrast = NeedleLine.contrast(in: rest, center: center, radius: radius, angles: angles)
        guard (contrast.max() ?? 0) >= needleContrast else { return [] }
        // White print on a black dial has that much contrast too; a needle also runs from the hub.
        let needle = NeedleEstimate.angle(
            in: rest, center: center, radius: radius, excluding: lines.map(\.angle))
        return needle == nil ? [] : lines
    }

    /// The image with the hands painted in the colour of the dial around them, the way
    /// `LimitMarks` does; a dark needle under them stays. `nil` if there was nothing to paint.
    static func removed(
        _ hands: [Hand], from image: CGImage, center: CGPoint, radius: Double
    ) -> CGImage? {
        guard !hands.isEmpty, var dial = DialColours(image, center: center, radius: radius)
        else { return nil }
        let hasRed = hands.contains { $0.color == .red }
        let hasGreen = hands.contains { $0.color == .green }
        /// Any tint of a hand's colour: a thin hand is mostly edge, and a faint trace of it is
        /// still a line to a model.
        func isTinted(_ r: Int, _ g: Int, _ b: Int) -> Bool {
            hasRed && r - max(g, b) > 8 || hasGreen && g - max(r, b) > 6
        }
        func isColoured(_ r: Int, _ g: Int, _ b: Int) -> Bool {
            hasRed && r - max(g, b) > 25 || hasGreen && g - max(r, b) > 18
        }
        var marked = [Bool](repeating: false, count: dial.columns * dial.rows)
        for index in marked.indices {
            let middle = dial.middle(ofCell: index)
            let (x, y) = ((middle.x - center.x) / radius, (middle.y - center.y) / radius)
            // Near a hand, which ends in an arrow head up to 0.09 radii wide on each side, or on
            // the hub that the hands share.
            let isNear = hypot(x, y) <= 0.1 || hands.contains { hand in
                let radians = hand.angle * .pi / 180
                let along = x * sin(radians) - y * cos(radians)
                let beside = abs(x * cos(radians) + y * sin(radians))
                return along >= -0.1 && along <= hand.length + 0.06 && beside <= 0.1
            }
            guard isNear else { continue }
            var hasColour = false
            dial.forEachPixel(inCell: index) { px, py in
                guard !hasColour else { return }
                let i = py * dial.rowBytes + px * 4
                let (r, g, b) = (Int(dial.pixels[i]), Int(dial.pixels[i + 1]), Int(dial.pixels[i + 2]))
                hasColour = isColoured(r, g, b)
            }
            marked[index] = hasColour
        }
        guard marked.contains(true) else { return nil }
        return dial.painted(marked, spread: 2, tint: isTinted)
    }

    /// Finds the setpoint hands and paints them out, so that the needle can be looked for.
    ///
    /// - Parameters:
    ///   - center: Normalized.
    ///   - radius: Fraction of the image width.
    /// - Returns: The image to look for the needle in, and the hands, empty if there are none.
    static func excluded(
        from image: CGImage, center: NormalizedPoint, radius: Double
    ) -> (image: CGImage, hands: [Hand]) {
        let pixelCenter = CGPoint(
            x: center.x * Double(image.width), y: center.y * Double(image.height))
        let pixelRadius = radius * Double(image.width)
        let lines = find(in: image, center: pixelCenter, radius: pixelRadius)
        let hands = setpoints(among: lines, in: image, center: pixelCenter, radius: pixelRadius)
        guard let cleaned = removed(hands, from: image, center: pixelCenter, radius: pixelRadius)
        else { return (image, hands) }
        return (cleaned, hands)
    }
}
