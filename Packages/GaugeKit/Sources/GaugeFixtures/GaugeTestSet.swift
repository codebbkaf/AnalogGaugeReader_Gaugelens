import Foundation
import GaugeCore

public enum GaugeTestSet {
    /// The fixed set that accuracy is measured on. Do not change it to improve a result:
    /// numbers recorded in `progress.txt` and `docs/evaluation.md` refer to these images.
    public static let standard = make(count: 72, seed: 20_261_218)

    /// Varied, in-range gauges. Every option of every property is used about equally often.
    public static func make(count: Int, seed: UInt64) -> [GaugeParameters] {
        var generator = SeededGenerator(seed: seed)

        /// The options repeated to `count` items, in random order.
        func deck<Option>(_ options: [Option]) -> [Option] {
            (0..<count).map { options[$0 % options.count] }.shuffled(using: &generator)
        }
        /// Random numbers spread evenly over the range, in random order.
        func spread(_ range: ClosedRange<Double>) -> [Double] {
            (0..<count).map { index in
                let position = (Double(index) + .random(in: 0..<1, using: &generator)) / Double(count)
                return range.lowerBound + (range.upperBound - range.lowerBound) * position
            }.shuffled(using: &generator)
        }

        let scales = deck(self.scales)
        let sizes = deck([(512, 512), (640, 480), (480, 640), (768, 768)])
        let radii = spread(0.33...0.44)
        let offsetsX = spread(-1...1)
        let offsetsY = spread(-1...1)
        let sweeps = deck([180.0, 220, 270, 270, 290])
        let tilts = spread(-5...5)
        let needles = spread(0...1)
        let needleColors = deck([0, 1, 2, 3])
        let needleWidths = spread(0.025...0.07)
        let tails = deck([0, 0.15, 0.25, 0.35])
        let dark = deck([false, true])
        let backgrounds = spread(0.2...0.9)
        let noises = deck([0, 0.02, 0.04, 0.07])
        let brightnesses = spread(0.5...1.25)
        let blurs = deck([0, 0.8, 1.5, 2.2])

        return (0..<count).map { index in
            var gauge = GaugeParameters()
            (gauge.width, gauge.height) = sizes[index]
            let (width, height) = (Double(gauge.width), Double(gauge.height))
            let radius = radii[index] * min(width, height)
            gauge.radius = radius / width
            // Keep the whole bezel, 1.08 radii, inside the image.
            gauge.center = NormalizedPoint(
                x: 0.5 + offsetsX[index] * (0.5 - 1.08 * radius / width),
                y: 0.5 + offsetsY[index] * (0.5 - 1.08 * radius / height))
            gauge.scale = scales[index]
            gauge.sweep = sweeps[index]
            // The gap is at the bottom, give or take a slightly tilted dial.
            gauge.startAngle = GaugeAngle.normalized(360 - gauge.sweep / 2 + tilts[index])
            gauge.needleFraction = needles[index]
            gauge.isDark = dark[index]
            let colors: [GaugeColor] = gauge.isDark
                ? [.white, .red, .orange, .yellow] : [.black, .red, .orange, .blue]
            gauge.needleColor = colors[needleColors[index]]
            gauge.needleWidth = needleWidths[index]
            gauge.needleTail = tails[index]
            gauge.background = backgrounds[index]
            gauge.noise = noises[index]
            gauge.brightness = brightnesses[index]
            gauge.blur = blurs[index]
            gauge.seed = generator.next()
            return gauge
        }
    }

    /// Gauges with red and green setpoint hands, and sometimes limit stickers. Fixed like
    /// `standard`: do not change it to improve a result.
    public static let setpointHands = setpointHandScenes.map(\.parameters)

    /// `setpointHands` with the situation each image was made for.
    public static let setpointHandScenes = makeSetpointHands(count: 70, seed: 20_261_223)

    static func makeSetpointHands(count: Int, seed: UInt64) -> [SetpointScene] {
        var generator = SeededGenerator(seed: seed &+ 1)
        func random(_ range: ClosedRange<Double>) -> Double {
            .random(in: range, using: &generator)
        }
        func coin() -> Bool { .random(using: &generator) }

        return make(count: count, seed: seed).enumerated().map { index, base in
            var gauge = base
            gauge.needleColor = gauge.isDark ? .white : .black
            gauge.needleFraction = random(0.08...0.92)
            // Every fourth gauge has a heavy tail; that gives 18 of 70.
            if index % 4 == 0 {
                gauge.needleStyle = .heavyTail
                gauge.needleWidth = random(0.03...0.05)
            }
            let span = gauge.scale.maximum - gauge.scale.minimum
            let needle = gauge.needleFraction!
            func value(_ fraction: Double) -> Double { gauge.scale.minimum + span * fraction }
            /// A fraction at least 15% of the scale away from the needle.
            func farFraction() -> Double {
                while true {
                    let fraction = random(0...1)
                    if abs(fraction - needle) >= 0.15 { return fraction }
                }
            }
            func hand(_ color: LimitColor, at fraction: Double) -> SetpointHand {
                SetpointHand(
                    color: color, value: value(fraction), length: random(0.3...1),
                    width: random(0.01...0.06), tip: coin() ? .pointed : .arrow)
            }
            /// A hand over the outer part of the needle: a thin shaft that lets the needle near the
            /// hub show, and a wide arrow head over the tip.
            func cover(_ color: LimitColor) -> SetpointHand {
                SetpointHand(
                    color: color, value: value(needle + random(-0.004...0.004)),
                    length: min(1, gauge.needleReach + random(0.04...0.1)),
                    width: random(0.01...0.018), tip: .arrow)
            }
            func near(_ color: LimitColor) -> SetpointHand {
                let offset = random(0.01...0.03) * (coin() ? 1 : -1)
                let fraction = needle + offset < 0 || needle + offset > 1 ? needle - offset : needle + offset
                return hand(color, at: fraction)
            }
            func arrows() -> [LimitArrow] {
                (0..<Int.random(in: 1...3, using: &generator)).map { _ in
                    let size = random(0.1...0.5)
                    let middle = hypot(size / 2, size * 0.2)
                    let lowest = middle + 0.15
                    return LimitArrow(
                        color: coin() ? .red : .green, angle: random(0...359.99),
                        distance: random(lowest...max(lowest, 1 - middle)), size: size,
                        heading: random(0...359.99))
                }
            }

            let first: LimitColor = coin() ? .red : .green
            let second: LimitColor = first == .red ? .green : .red
            let kind = SetpointScene.Kind.allCases[index % SetpointScene.Kind.allCases.count]
            switch kind {
            case .farFromNeedle:
                // Some gauges have only one hand fitted.
                gauge.setpointHands = [hand(first, at: farFraction())]
                if index % 3 != 0 { gauge.setpointHands.append(hand(second, at: farFraction())) }
            case .besideNeedle:
                gauge.setpointHands = [near(first), hand(second, at: farFraction())]
            case .coveringTip:
                gauge.setpointHands = [hand(second, at: farFraction()), cover(first)]
            case .withStickers:
                gauge.setpointHands = [hand(first, at: farFraction()), hand(second, at: farFraction())]
                gauge.limitArrows = arrows()
            case .mixed:
                gauge.setpointHands = [coin() ? near(first) : cover(first), hand(second, at: farFraction())]
                gauge.limitArrows = arrows()
            }
            return SetpointScene(kind: kind, parameters: gauge)
        }
    }

    private static let scales: [GaugeScale] = [
        scale(0, 10, 10, 5, "bar"), scale(-1, 5, 6, 5, "bar"), scale(0, 6, 6, 5, "bar"),
        scale(0, 1, 5, 4, "MPa"), scale(0, 1.6, 8, 4, "MPa"), scale(0, 250, 5, 5, "kPa"),
        scale(0, 160, 8, 4, "psi"), scale(0, 60, 6, 5, "psi"), scale(0, 100, 10, 5, "°C"),
        scale(-20, 120, 7, 4, "°C"), scale(-30, 50, 8, 5, "°C"), scale(0, 400, 8, 5, "V"),
    ]

    private static func scale(
        _ minimum: Double, _ maximum: Double, _ major: Int, _ minor: Int, _ unit: String
    ) -> GaugeScale {
        GaugeScale(
            minimum: minimum, maximum: maximum, majorDivisions: major, minorDivisions: minor,
            unit: unit)
    }
}

/// A gauge of `GaugeTestSet.setpointHands` and the situation it was made for.
public struct SetpointScene: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        /// Every hand at least 15% of the scale away from the needle.
        case farFromNeedle
        /// One hand 1–3% of the scale away from the needle.
        case besideNeedle
        /// One hand lies over the outer part of the needle.
        case coveringTip
        /// Hands away from the needle, plus 1–3 arrow stickers.
        case withStickers
        /// A hand beside or over the needle, plus 1–3 arrow stickers.
        case mixed
    }

    public let kind: Kind
    public let parameters: GaugeParameters
}
