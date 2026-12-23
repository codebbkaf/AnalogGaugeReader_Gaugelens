import Foundation
import GaugeCore
import GaugeFixtures
import Testing

/// Pixels that differ between two renderings of the same gauge, in dial coordinates.
private struct Difference {
    struct Pixel {
        /// Position in the pixel array.
        let index: Int
        /// In dial radii from the centre.
        let distance: Double
        /// In the `GaugeAngle` convention.
        let angle: Double
        /// Colour in the first rendering.
        let red, green, blue: Int
        /// Sum of the channel differences.
        let change: Int
    }

    let pixels: [Pixel]

    init(_ first: GaugeParameters, _ second: GaugeParameters, threshold: Int = 30) {
        let a = GaugeFixture(first).pixels
        let b = GaugeFixture(second).pixels
        let radius = first.radius * Double(first.width)
        var pixels: [Pixel] = []
        for y in 0..<first.height {
            for x in 0..<first.width {
                let offset = (y * first.width + x) * 4
                let change = (0..<3).reduce(0) { $0 + abs(Int(a[offset + $1]) - Int(b[offset + $1])) }
                guard change > threshold else { continue }
                let dx = Double(x) + 0.5 - first.center.x * Double(first.width)
                let dy = Double(y) + 0.5 - first.center.y * Double(first.height)
                pixels.append(Pixel(
                    index: y * first.width + x,
                    distance: hypot(dx, dy) / radius,
                    angle: GaugeAngle.normalized(atan2(dx, -dy) * 180 / .pi),
                    red: Int(a[offset]), green: Int(a[offset + 1]), blue: Int(a[offset + 2]),
                    change: change))
            }
        }
        self.pixels = pixels
    }

    /// Mean direction of the pixels in the band, weighted by distance.
    func direction(in band: ClosedRange<Double>) -> Double? {
        var (x, y) = (0.0, 0.0)
        for pixel in pixels where band.contains(pixel.distance) {
            x += pixel.distance * sin(pixel.angle * .pi / 180)
            y += pixel.distance * cos(pixel.angle * .pi / 180)
        }
        return hypot(x, y) > 0 ? GaugeAngle.normalized(atan2(x, y) * 180 / .pi) : nil
    }
}

private func clean(_ gauge: GaugeParameters) -> GaugeParameters {
    var clean = gauge
    (clean.noise, clean.blur, clean.brightness) = (0, 0, 1)
    return clean
}

private func angleError(_ a: Double, _ b: Double) -> Double {
    abs((a - b).remainder(dividingBy: 360))
}

private func isRedOrGreen(_ pixel: Difference.Pixel) -> Bool {
    // The thresholds `LimitMarks` uses.
    pixel.red - max(pixel.green, pixel.blue) > 35 || pixel.green - max(pixel.red, pixel.blue) > 25
}

/// The share of strongly changed pixels that are red or green. Antialiased edges, which mix
/// with what lies below, are left out.
private func colouredShare(_ pixels: [Difference.Pixel]) -> Double {
    let solid = pixels.filter { $0.change > 150 }
    return Double(solid.filter(isRedOrGreen).count) / Double(max(1, solid.count))
}

@Suite struct SetpointHandTests {
    /// FNV-1a of the pixels, recorded before setpoint hands, stickers and needle styles existed.
    @Test func existingImagesAreUnchanged() {
        func hash(_ bytes: [UInt8]) -> String {
            String(bytes.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 },
                   radix: 16)
        }
        #expect(hash(GaugeFixture(GaugeParameters()).pixels) == "d0a600190c554a6e")
        let expected = [
            0: "24f5c692adccb06b", 1: "3db6588bc52c96eb", 2: "d48382daa3a8a809",
            3: "265f48acc6f58e77", 5: "2ac3036ac3939b04", 8: "80ba008817b69cb9",
        ]
        for (index, value) in expected {
            #expect(hash(GaugeFixture(GaugeTestSet.standard[index]).pixels) == value, "\(index)")
        }
    }

    @Test func eachNewSettingChangesTheImage() {
        let base = GaugeFixture(GaugeParameters()).pixels
        let hand = SetpointHand(color: .red, value: 7, length: 0.9, width: 0.03, tip: .pointed)
        let changes: [(String, (inout GaugeParameters) -> Void)] = [
            ("heavy tail", { $0.needleStyle = .heavyTail }),
            ("setpoint hand", { $0.setpointHands = [hand] }),
            ("arrow sticker", {
                $0.limitArrows = [LimitArrow(color: .green, angle: 60, distance: 0.6, size: 0.3, heading: 0)]
            }),
        ]
        for (name, change) in changes {
            var gauge = GaugeParameters()
            change(&gauge)
            #expect(GaugeFixture(gauge).pixels != base, "\(name)")
        }
    }

    @Test func sameSeedGivesTheSameSet() {
        let again = GaugeTestSet.setpointHandScenes
        #expect(again == GaugeTestSet.setpointHandScenes)
        #expect(GaugeTestSet.setpointHands == again.map(\.parameters))
    }

    @Test func setIsVaried() throws {
        let scenes = GaugeTestSet.setpointHandScenes
        let set = scenes.map(\.parameters)
        #expect(set.count >= 60)
        #expect(Set(set).count == set.count)
        #expect(set.filter { $0.needleStyle == .heavyTail }.count >= 15)
        for kind in SetpointScene.Kind.allCases {
            #expect(scenes.filter { $0.kind == kind }.count >= 10, "\(kind)")
        }
        #expect(Set(set.map(\.scale)).count == 12)
        #expect(Set(set.map(\.isDark)).count == 2)
        #expect(set.contains { $0.setpointHands.count == 1 })

        let hands = set.flatMap(\.setpointHands)
        #expect(hands.allSatisfy { (0.3...1).contains($0.length) && (0.01...0.06).contains($0.width) })
        #expect(hands.map(\.length).min()! < 0.4 && hands.map(\.length).max()! > 0.95)
        #expect(hands.map(\.width).min()! < 0.015 && hands.map(\.width).max()! > 0.055)
        #expect(Set(hands.map(\.tip)).count == 2)
        #expect(Set(hands.map(\.color)).count == 2)

        let arrows = set.flatMap(\.limitArrows)
        #expect(arrows.count >= 20)
        #expect(arrows.allSatisfy { (0.1...0.5).contains($0.size) && $0.innerReach >= 0.15 })
        #expect(Set(arrows.map(\.color)).count == 2)

        for scene in scenes {
            let gauge = scene.parameters
            let needle = try #require(gauge.needleFraction)
            #expect(gauge.reading?.isOutOfRange == false)
            let span = gauge.scale.maximum - gauge.scale.minimum
            let offsets = gauge.setpointHands.map { abs(($0.value - gauge.scale.minimum) / span - needle) }
            #expect(gauge.setpointHands.allSatisfy {
                ($0.value - gauge.scale.minimum) / span > -1e-9 && ($0.value - gauge.scale.maximum) / span < 1e-9
            })
            switch scene.kind {
            case .farFromNeedle, .withStickers:
                #expect(offsets.allSatisfy { $0 >= 0.15 })
            case .besideNeedle:
                #expect(offsets.contains { (0.01 - 1e-9...0.03 + 1e-9).contains($0) })
            case .coveringTip:
                #expect(offsets.contains { $0 <= 0.004 })
            case .mixed:
                #expect(offsets.contains { $0 <= 0.03 + 1e-9 })
            }
            #expect(scene.kind == .withStickers || scene.kind == .mixed
                    ? !gauge.limitArrows.isEmpty : gauge.limitArrows.isEmpty)
        }
    }

    /// Finds each hand by removing it, so a hand drawn at the wrong angle, length or colour,
    /// or not from the centre, fails.
    @Test(arguments: GaugeTestSet.setpointHands)
    func handsStartAtTheCentreAndPointAtTheirValue(gauge: GaugeParameters) throws {
        let gauge = clean(gauge)
        for index in gauge.setpointHands.indices {
            let hand = gauge.setpointHands[index]
            // A hand of no width draws nothing but keeps the shared hub, so only this hand differs.
            var without = gauge
            (without.setpointHands[index].width, without.setpointHands[index].tip) = (0, .pointed)
            let difference = Difference(gauge, without)
            let band = 0.1...hand.length
            let along = difference.pixels.filter { band.contains($0.distance) }
            #expect(along.count > 10, "hand \(index) not drawn")
            let direction = try #require(difference.direction(in: band))
            let expected = gauge.angle(ofValue: hand.value)
            #expect(angleError(direction, expected) < 1, "hand \(index) at \(direction)°, not \(expected)°")
            // Every pixel lies within the hand's half width (or arrow head) of its centre line.
            let halfWidth = (hand.tip == .arrow ? max(hand.width, hand.headWidth) : hand.width) / 2 + 0.015
            let outside = along.filter {
                $0.distance > 0.15
                    && (angleError($0.angle, expected) > 90
                        || $0.distance * sin(angleError($0.angle, expected) * .pi / 180) > halfWidth)
            }
            #expect(outside.isEmpty, "hand \(index): \(outside.count) pixels off the hand")
            let reach = difference.pixels.map(\.distance).max() ?? 0
            // A pointed end fades out within a few pixels.
            #expect(reach > hand.length - 0.06 && reach < hand.length + 0.02, "hand \(index) reaches \(reach), not \(hand.length)")
            let colored = colouredShare(along)
            #expect(colored > 0.95, "hand \(index) \(hand) only \(colored) red or green")
            #expect(along.contains { $0.distance < 0.12 }, "hand \(index) does not start at the centre")
        }
    }

    @Test(arguments: GaugeTestSet.setpointHands.filter { !$0.limitArrows.isEmpty })
    func stickersDoNotReachTheCentre(gauge: GaugeParameters) {
        let gauge = clean(gauge)
        var without = gauge
        without.limitArrows = []
        let difference = Difference(gauge, without)
        #expect(difference.pixels.count > 50)
        #expect(difference.pixels.allSatisfy { $0.distance >= 0.12 })
        let colored = colouredShare(difference.pixels)
        #expect(colored > 0.98, "\(colored)")
    }

    /// The tip of a heavy-tail needle points at the stated angle, and its tail is broader
    /// than its tip.
    @Test(arguments: GaugeTestSet.setpointHands.filter { $0.needleStyle == .heavyTail })
    func heavyTailNeedlePointsAtTheStatedAngle(gauge: GaugeParameters) throws {
        var with = clean(gauge)
        (with.setpointHands, with.limitArrows) = ([], [])
        var without = with
        without.needleFraction = nil
        let difference = Difference(with, without)
        let angle = try #require(with.needleAngle)

        let direction = try #require(difference.direction(in: 0.45...1.2))
        #expect(angleError(direction, angle) < 0.5)
        let reach = difference.pixels.filter { angleError($0.angle, angle) < 20 }.map(\.distance).max()
        #expect(abs((reach ?? 0) - 0.9) < 0.03, "tip reaches \(reach as Any), angle \(angle), \(with)")

        let middle = difference.pixels.filter { (0.12...0.4).contains($0.distance) }
        let tail = middle.filter { angleError($0.angle, angle + 180) < 90 }.count
        let tip = middle.filter { angleError($0.angle, angle) < 90 }.count
        #expect(Double(tail) > 2 * Double(tip), "tail \(tail) pixels, tip \(tip)")
        #expect(difference.pixels.filter { angleError($0.angle, angle + 180) < 90 }
            .allSatisfy { $0.distance < 0.42 })
    }

    /// In the "covering the tip" images most of the outer needle is hidden, while some of the
    /// needle near the hub still shows.
    @Test(arguments: GaugeTestSet.setpointHandScenes.filter { $0.kind == .coveringTip }.map(\.parameters))
    func coveringHandHidesTheNeedleTip(gauge: GaugeParameters) throws {
        var bare = clean(gauge)
        (bare.setpointHands, bare.limitArrows) = ([], [])
        var empty = bare
        empty.needleFraction = nil
        let needle = Difference(bare, empty).pixels
        let changed = Set(Difference(bare, clean(gauge)).pixels.map(\.index))
        let angle = try #require(gauge.needleAngle)

        /// The share of the needle pixels in the band, on the tip side, that the hands cover.
        func covered(_ band: ClosedRange<Double>) -> Double {
            let part = needle.filter { band.contains($0.distance) && angleError($0.angle, angle) < 90 }
            return Double(part.filter { changed.contains($0.index) }.count) / Double(max(1, part.count))
        }
        let hidden = covered(gauge.needleReach - 0.12...1)
        #expect(hidden > 0.7, "only \(hidden) of the needle tip is hidden")
        let shown = 1 - covered(0.15...0.4)
        #expect(shown > 0.2, "only \(shown) of the needle near the hub shows")
    }
}
