import CoreGraphics
import Foundation

extension CircularScale {
    /// An end of the scale that a model found, with the value it must have.
    struct ModelEnd: Sendable, Hashable {
        var value: Double
        /// Direction from the centre, in the `GaugeAngle` convention.
        var angle: Double
        var isStart: Bool
    }

    /// Largest difference in degrees between where a number is and where even spacing puts it.
    private static let pivotTolerance = 5.0
    private static let largestSweep = 345.0
    /// Largest distance of an end's value from a whole number of steps, in steps.
    private static let endTolerance = 0.2

    /// The scale around a centre that a model found, for when too few numbers were read to find
    /// the centre from them. Three numbers that agree are enough, or two that agree with both
    /// ends of the scale that the model found.
    ///
    /// - Returns: The scale, and the ends of it that fit, which are not among its numbers.
    static func around(
        _ geometry: DialGeometry, in numbers: [PrintedNumber]
    ) -> (scale: CircularScale, ends: [ModelEnd])? {
        let (px, py) = (Double(geometry.pivot.x), Double(geometry.pivot.y))
        func direction(_ x: Double, _ y: Double) -> Double {
            GaugeAngle.normalized(atan2(x - px, py - y) * 180 / .pi)
        }
        let seen = numbers.compactMap { number -> Seen? in
            let distance = hypot(number.x - px, number.y - py)
            guard distance > 0.2 * geometry.radius, distance < 1.05 * geometry.radius
            else { return nil }
            return Seen(number: number, angle: direction(number.x, number.y), distance: distance)
        }

        var best: [Seen]?
        var bestError = Double.infinity
        for a in seen {
            for b in seen where b.number.value > a.number.value {
                // Values grow clockwise on nearly every dial.
                let sweep = GaugeAngle.normalized(b.angle - a.angle)
                guard sweep > 3 else { continue }
                let slope = sweep / (b.number.value - a.number.value)
                let members = Self.members(
                    of: seen, through: a, slope: slope, distance: (a.distance + b.distance) / 2)
                guard let low = members.first, let high = members.last,
                      slope * (high.number.value - low.number.value) <= largestSweep
                else { continue }
                let error = members.reduce(0) { total, member in
                    total + pow(Self.offset(of: member, through: a, slope: slope), 2)
                }
                if members.count > best?.count ?? 0
                    || members.count == best?.count && error < bestError {
                    (best, bestError) = (members, error)
                }
            }
        }
        guard let members = best, members.count >= 2,
              var scale = CircularScale(pivot: (px, py), members) else { return nil }

        let ends = [(geometry.start, true), (geometry.end, false)].compactMap { point, isStart in
            point.flatMap { scale.end(at: direction($0.x, $0.y), isStart: isStart) }
        }
        guard members.count >= 3 || ends.count == 2 else { return nil }
        // An end may be one of the numbers that were read, and is then not needed.
        let extra = ends.filter { end in !scale.numbers.contains { $0.value == end.value } }
        if let first = ends.first(where: \.isStart), let last = ends.first(where: { !$0.isStart }),
           scale.slope * (last.value - first.value) > largestSweep {
            return nil
        }
        scale.deviation = (bestError / Double(members.count)).squareRoot() * .pi / 180
        return (scale, extra)
    }

    private struct Seen {
        var number: PrintedNumber
        var angle: Double
        var distance: Double
    }

    /// Degrees from where even spacing through `a` puts the number.
    private static func offset(of seen: Seen, through a: Seen, slope: Double) -> Double {
        let expected = a.angle + slope * (seen.number.value - a.number.value)
        return (seen.angle - expected).remainder(dividingBy: 360)
    }

    /// The best number for each value that lies where even spacing puts it, lowest first.
    private static func members(
        of seen: [Seen], through a: Seen, slope: Double, distance: Double
    ) -> [Seen] {
        var chosen: [Double: (seen: Seen, offset: Double)] = [:]
        for candidate in seen where candidate.distance > 0.75 * distance
            && candidate.distance < 1.33 * distance {
            let offset = abs(offset(of: candidate, through: a, slope: slope))
            if offset < pivotTolerance,
               offset < chosen[candidate.number.value]?.offset ?? .infinity {
                chosen[candidate.number.value] = (candidate, offset)
            }
        }
        return chosen.values.map(\.seen).sorted { $0.number.value < $1.number.value }
    }

    /// A least squares line through the numbers' directions.
    private init?(pivot: (x: Double, y: Double), _ members: [Seen]) {
        guard let first = members.first, let last = members.last,
              last.number.value > first.number.value else { return nil }
        let rough = GaugeAngle.normalized(last.angle - first.angle)
            / (last.number.value - first.number.value)
        // Unwrapped, so that the directions grow steadily with the values.
        let points = members.map { member in
            (value: member.number.value,
             angle: first.angle + rough * (member.number.value - first.number.value)
                + Self.offset(of: member, through: first, slope: rough))
        }
        let count = Double(points.count)
        let meanValue = points.reduce(0) { $0 + $1.value } / count
        let meanAngle = points.reduce(0) { $0 + $1.angle } / count
        let spread = points.reduce(0) { $0 + pow($1.value - meanValue, 2) }
        guard spread > 0 else { return nil }
        let slope = points.reduce(0) { $0 + ($1.value - meanValue) * ($1.angle - meanAngle) }
            / spread
        guard slope > 0 else { return nil }
        let distances = members.map(\.distance).sorted()
        self.init(
            x: pivot.x, y: pivot.y, radius: distances[distances.count / 2],
            zero: meanAngle - slope * meanValue, slope: slope,
            numbers: members.map(\.number), deviation: 0)
    }

    /// The end of the scale in this direction, if it lies a whole number of steps beyond the
    /// numbers, at most three, and the whole scale still fits in one turn.
    private func end(at angle: Double, isStart: Bool) -> ModelEnd? {
        guard let first = numbers.first, let last = numbers.last, step > 0 else { return nil }
        let base = isStart ? first : last
        let gap = isStart
            ? GaugeAngle.normalized(self.angle(of: first.value) - angle)
            : GaugeAngle.normalized(angle - self.angle(of: last.value))
        // Just past the number on the other side: that number is the end.
        if gap > 360 - Self.pivotTolerance {
            return ModelEnd(value: base.value, angle: angle, isStart: isStart)
        }
        guard gap <= Self.largestSweep - slope * (last.value - first.value) else { return nil }
        let steps = gap / slope / step
        // More numbers missing than that, and the numbers that were read are more likely to be
        // the wrong ones.
        guard abs(steps - steps.rounded()) < Self.endTolerance, steps.rounded() <= 3
        else { return nil }
        let value = base.value + (isStart ? -1 : 1) * steps.rounded() * step
        return ModelEnd(value: value, angle: angle, isStart: isStart)
    }
}
