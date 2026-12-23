import CoreGraphics
import Foundation

/// Red and green marks stuck on a dial to show the limits of the wanted range, usually as
/// arrows. They look like needles to the models, so they are painted over before the needle is
/// looked for.
///
/// A coloured patch counts as such a mark only if it stays away from the centre: every needle,
/// even a red one, starts there.
enum LimitMarks {
    /// Patches that come closer to the centre than this, in dial radii, are kept.
    static let innermost = 0.25

    /// - Parameters:
    ///   - center: Pixels.
    ///   - radius: Dial radius in pixels.
    /// - Returns: The image with the marks painted in the colour of the dial around them, or `nil`
    ///   if there are none.
    static func removed(from image: CGImage, center: CGPoint, radius: Double) -> CGImage? {
        guard var dial = DialColours(image, center: center, radius: radius) else { return nil }
        let (columns, rows, cells) = (dial.columns, dial.rows, dial.cells)

        // Patches of one colour that keep away from the centre.
        var marked = [Bool](repeating: false, count: columns * rows)
        var seen = [Bool](repeating: false, count: columns * rows)
        for start in cells.indices where cells[start] != 0 && !seen[start] {
            var patch = [start], queue = [start]
            seen[start] = true
            var nearest = Double.infinity
            while let index = queue.popLast() {
                let (row, column) = (index / columns, index % columns)
                let middle = dial.middle(ofCell: index)
                nearest = min(nearest, hypot(middle.x - center.x, middle.y - center.y) / radius)
                for (dr, dc) in [(0, 1), (0, -1), (1, 0), (-1, 0)] {
                    let (r, c) = (row + dr, column + dc)
                    guard r >= 0, r < rows, c >= 0, c < columns else { continue }
                    let next = r * columns + c
                    if !seen[next], cells[next] == cells[start] {
                        seen[next] = true
                        patch.append(next)
                        queue.append(next)
                    }
                }
            }
            if nearest > innermost { for index in patch { marked[index] = true } }
        }
        guard marked.contains(true) else { return nil }
        return dial.painted(marked)
    }
}

/// The dial of an image in RGBA, divided into cells small enough to follow a thin arrow, with
/// the red or green colour of each cell. Used to paint coloured marks in the colour of the dial.
struct DialColours {
    private(set) var pixels: [UInt8]
    let rowBytes: Int
    let minX: Int, maxX: Int, minY: Int, maxY: Int
    /// Side of a cell, in pixels.
    let cell: Int
    let columns: Int, rows: Int
    /// 1 where most of a cell is red, 2 where green, if a quarter of it has that colour, else 0.
    private(set) var cells: [Int]

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let info = CGImageAlphaInfo.noneSkipLast.rawValue

    /// - Parameters:
    ///   - center: Pixels.
    ///   - radius: Dial radius in pixels.
    init?(_ image: CGImage, center: CGPoint, radius: Double) {
        let (width, height) = (image.width, image.height)
        guard radius > 8, width > 2, height > 2 else { return nil }
        rowBytes = width * 4
        var pixels = [UInt8](repeating: 0, count: rowBytes * height)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: Self.space, bitmapInfo: Self.info)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        self.pixels = pixels

        // Only the dial.
        let reach = 1.15 * radius
        minX = max(0, Int(center.x - reach))
        maxX = min(width, Int(center.x + reach))
        minY = max(0, Int(center.y - reach))
        maxY = min(height, Int(center.y + reach))
        guard maxX - minX > 8, maxY - minY > 8 else { return nil }
        cell = max(2, Int(radius / 80))
        columns = (maxX - minX + cell - 1) / cell
        rows = (maxY - minY + cell - 1) / cell

        // The colour of most of each cell, if a quarter of it has that colour.
        cells = [Int](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                var counts = [0, 0, 0]
                let x0 = minX + column * cell, y0 = minY + row * cell
                for y in y0..<min(maxY, y0 + cell) {
                    for x in x0..<min(maxX, x0 + cell) { counts[colour(x, y)] += 1 }
                }
                let size = cell * cell
                let best = counts[1] >= counts[2] ? 1 : 2
                if counts[best] * 4 >= size { cells[row * columns + column] = best }
            }
        }
    }

    /// 1 for red, 2 for green, 0 for anything else.
    func colour(_ x: Int, _ y: Int) -> Int {
        let index = y * rowBytes + x * 4
        let (r, g, b) = (Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]))
        if r > 120, r - max(g, b) > 70 { return 1 }
        if g > 90, g - max(r, b) > 45 { return 2 }
        return 0
    }

    /// The middle of a cell, in pixels.
    func middle(ofCell index: Int) -> CGPoint {
        CGPoint(
            x: Double(minX + (index % columns) * cell + cell / 2),
            y: Double(minY + (index / columns) * cell + cell / 2))
    }

    /// Calls `body` with every pixel of a cell.
    func forEachPixel(inCell index: Int, _ body: (Int, Int) -> Void) {
        let x0 = minX + (index % columns) * cell, y0 = minY + (index / columns) * cell
        for y in y0..<min(maxY, y0 + cell) {
            for x in x0..<min(maxX, x0 + cell) { body(x, y) }
        }
    }

    /// Paints the coloured pixels of the marked cells, and the faintly coloured ones of their
    /// neighbours, which hold the edges, in the colour of the dial around them. A dark needle
    /// across a marked cell stays.
    ///
    /// - Parameters:
    ///   - spread: How many cells around a marked one hold its edges.
    ///   - tint: Which pixels count as faintly coloured, for painting and for leaving out of the
    ///     dial's colour. By default, clearly tinted ones, and only in the neighbours.
    mutating func painted(
        _ marked: [Bool], spread: Int = 1, tint: ((Int, Int, Int) -> Bool)? = nil
    ) -> CGImage? {
        func rgb(_ i: Int) -> (Int, Int, Int) { (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2])) }
        // The colour of the dial in each cell, from what is left of it, or from the neighbours.
        var background = [(Double, Double, Double)?](repeating: nil, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                var (r, g, b, count) = (0.0, 0.0, 0.0, 0)
                let x0 = minX + column * cell, y0 = minY + row * cell
                for y in y0..<min(maxY, y0 + cell) {
                    for x in x0..<min(maxX, x0 + cell) where colour(x, y) == 0 {
                        let index = y * rowBytes + x * 4
                        if let tint {
                            let (pr, pg, pb) = rgb(index)
                            if tint(pr, pg, pb) { continue }
                        }
                        r += Double(pixels[index])
                        g += Double(pixels[index + 1])
                        b += Double(pixels[index + 2])
                        count += 1
                    }
                }
                if count * 2 >= cell * cell, !marked[row * columns + column] {
                    let n = Double(count)
                    background[row * columns + column] = (r / n, g / n, b / n)
                }
            }
        }
        for _ in 0..<40 where background.contains(where: { $0 == nil }) {
            let known = background
            for index in known.indices where known[index] == nil {
                let (row, column) = (index / columns, index % columns)
                var (r, g, b, count) = (0.0, 0.0, 0.0, 0.0)
                for (dr, dc) in [(0, 1), (0, -1), (1, 0), (-1, 0)] {
                    let (nr, nc) = (row + dr, column + dc)
                    guard nr >= 0, nr < rows, nc >= 0, nc < columns,
                          let near = known[nr * columns + nc] else { continue }
                    (r, g, b, count) = (r + near.0, g + near.1, b + near.2, count + 1)
                }
                if count > 0 { background[index] = (r / count, g / count, b / count) }
            }
        }

        for index in marked.indices where marked[index] {
            let (row, column) = (index / columns, index % columns)
            for dr in -spread...spread {
                for dc in -spread...spread {
                    let (r, c) = (row + dr, column + dc)
                    guard r >= 0, r < rows, c >= 0, c < columns,
                          let fill = background[r * columns + c] else { continue }
                    let x0 = minX + c * cell, y0 = minY + r * cell
                    for y in y0..<min(maxY, y0 + cell) {
                        for x in x0..<min(maxX, x0 + cell) {
                            let i = y * rowBytes + x * 4
                            let (pr, pg, pb) = rgb(i)
                            // Coloured, also faintly at an edge; a dark needle across it stays.
                            let isColoured = tint?(pr, pg, pb)
                                ?? (pr - max(pg, pb) > 35 || pg - max(pr, pb) > 25)
                            if dr == 0 && dc == 0 ? colour(x, y) != 0 || isColoured : isColoured {
                                pixels[i] = UInt8(fill.0)
                                pixels[i + 1] = UInt8(fill.1)
                                pixels[i + 2] = UInt8(fill.2)
                            }
                        }
                    }
                }
            }
        }
        let (width, height) = (rowBytes / 4, pixels.count / rowBytes)
        return pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: rowBytes, space: Self.space, bitmapInfo: Self.info)?.makeImage()
        }
    }
}

/// Looks for the needle after painting over limit marks, so that they cannot be taken for it.
public struct IgnoringLimitMarks: NeedleFinding {
    private let finder: any NeedleFinding

    public init(_ finder: any NeedleFinding) {
        self.finder = finder
    }

    public func findNeedle(
        in image: CGImage, center: NormalizedPoint, radius: Double
    ) async throws -> NeedleDetection? {
        let width = Double(image.width)
        let cleaned = LimitMarks.removed(
            from: image, center: CGPoint(x: center.x * width, y: center.y * Double(image.height)),
            radius: radius * width) ?? image
        return try await finder.findNeedle(in: cleaned, center: center, radius: radius)
    }

    public func locateDial(in image: CGImage) async throws -> DialGeometry? {
        try await finder.locateDial(in: image)
    }
}
