import CoreGraphics
import Foundation
import GaugeFixtures
import Testing

@testable import GaugeCore

@Suite struct SetpointHandsTests {
    private static func pixels(_ gauge: GaugeParameters) -> (center: CGPoint, radius: Double) {
        (CGPoint(x: gauge.center.x * Double(gauge.width), y: gauge.center.y * Double(gauge.height)),
         gauge.radius * Double(gauge.width))
    }

    private static func difference(_ a: Double, _ b: Double) -> Double {
        let d = abs(GaugeAngle.normalized(a - b))
        return min(d, 360 - d)
    }

    /// The colour at `distance` dial radii in direction `angle`.
    private static func colour(
        _ image: CGImage, _ gauge: GaugeParameters, at angle: Double, _ distance: Double
    ) -> [UInt8] {
        let (center, radius) = pixels(gauge)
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

    /// A black needle at 0.3 of the scale, a red pointed hand at 7 and a green arrow at 2.
    private static var twoHands: GaugeParameters {
        var gauge = GaugeParameters()
        gauge.needleFraction = 0.3
        gauge.setpointHands = [
            SetpointHand(color: .red, value: 7, length: 0.85, width: 0.03, tip: .pointed),
            SetpointHand(color: .green, value: 1.5, length: 0.7, width: 0.015, tip: .arrow),
        ]
        return gauge
    }

    @Test func findsRedAndGreenHandsAndPaintsThemOut() throws {
        let gauge = Self.twoHands
        let image = GaugeFixture(gauge).cgImage
        let (center, radius) = Self.pixels(gauge)

        let lines = SetpointHands.find(in: image, center: center, radius: radius)
        #expect(lines.count == 2)
        for hand in gauge.setpointHands {
            let color: TracedHand.Color = hand.color == .red ? .red : .green
            let found = try #require(lines.first { $0.color == color })
            #expect(Self.difference(found.angle, gauge.angle(ofValue: hand.value)) <= 3)
            #expect(abs(found.length - hand.length) <= 0.1)
        }
        let hands = SetpointHands.setpoints(among: lines, in: image, center: center, radius: radius)
        #expect(hands.count == 2)

        let cleaned = try #require(
            SetpointHands.removed(hands, from: image, center: center, radius: radius))
        for hand in gauge.setpointHands {
            let angle = gauge.angle(ofValue: hand.value)
            for distance in stride(from: 0.15, through: hand.length - 0.05, by: 0.05) {
                #expect(Self.isColoured(Self.colour(image, gauge, at: angle, distance)))
                #expect(!Self.isColoured(Self.colour(cleaned, gauge, at: angle, distance)),
                        "\(hand.color) at \(distance)")
            }
        }
        // The black needle stays.
        let needle = Self.colour(cleaned, gauge, at: try #require(gauge.needleAngle), 0.5)
        #expect(needle.allSatisfy { $0 < 80 })

        // Through the pipeline's entry point.
        let excluded = SetpointHands.excluded(
            from: image, center: gauge.center, radius: gauge.radius)
        #expect(excluded.hands.count == 2)
    }

    @Test func aRedNeedleAloneIsNotASetpointHand() {
        var gauge = GaugeParameters()
        gauge.needleFraction = 0.65
        gauge.needleColor = .setpointRed
        let image = GaugeFixture(gauge).cgImage
        let (center, radius) = Self.pixels(gauge)

        let lines = SetpointHands.find(in: image, center: center, radius: radius)
        #expect(lines.count == 1)
        #expect(SetpointHands.setpoints(
            among: lines, in: image, center: center, radius: radius).isEmpty)
        let excluded = SetpointHands.excluded(
            from: image, center: gauge.center, radius: gauge.radius)
        #expect(excluded.hands.isEmpty)
        #expect(excluded.image === image)
    }

    /// On a black dial, bold white print (a brand name above the hub) stands out as much as a
    /// needle would, but it does not run from the hub. An orange needle on such a dial was once
    /// painted out as a setpoint hand.
    @Test(arguments: [0.15, 0.4, 0.65, 0.9])
    func aRedNeedleAloneOnADarkDialWithBoldPrintIsNotASetpointHand(fraction: Double) throws {
        var gauge = GaugeParameters()
        gauge.isDark = true
        gauge.needleFraction = fraction
        gauge.needleColor = .orange
        let dial = GaugeFixture(gauge).cgImage
        let (center, radius) = Self.pixels(gauge)
        let context = try #require(CGContext(
            data: nil, width: dial.width, height: dial.height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(dial, in: CGRect(x: 0, y: 0, width: dial.width, height: dial.height))
        // Three white letters from 0.3 to 0.55 radii above the hub (bottom-left origin here).
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        let bottom = Double(dial.height) - center.y + 0.3 * radius
        for letter in -1...1 {
            context.fill(CGRect(
                x: center.x + (Double(letter) * 0.2 - 0.07) * radius, y: bottom,
                width: 0.14 * radius, height: 0.25 * radius))
        }
        let image = try #require(context.makeImage())

        let lines = SetpointHands.find(in: image, center: center, radius: radius)
        #expect(lines.map(\.color) == [.red])
        #expect(SetpointHands.setpoints(
            among: lines, in: image, center: center, radius: radius).isEmpty)
    }

    @Test func oneHandBesideAClearNeedleIsASetpointHand() {
        var gauge = GaugeParameters()
        gauge.needleFraction = 0.2
        gauge.setpointHands = [
            SetpointHand(color: .red, value: 8, length: 0.9, width: 0.04, tip: .pointed),
        ]
        let image = GaugeFixture(gauge).cgImage
        let excluded = SetpointHands.excluded(
            from: image, center: gauge.center, radius: gauge.radius)
        #expect(excluded.hands.map(\.color) == [.red])
    }

    @Test func aDialWithoutColourHasNoHands() {
        let gauge = GaugeParameters()
        let (center, radius) = Self.pixels(gauge)
        #expect(SetpointHands.find(
            in: GaugeFixture(gauge).cgImage, center: center, radius: radius).isEmpty)
    }

    @Test func thePipelineReportsTheHandsAndHidesThemFromTheNeedleFinder() async throws {
        let gauge = Self.twoHands
        let finder = SeeingNeedle(FixedNeedle(of: gauge))
        let reader = PrintedScaleReader(needleFinder: finder) { _ in
            gauge.marks.map { mark in
                let radians = mark.angle * .pi / 180
                let distance = 0.68 * gauge.radius * Double(gauge.width)
                return PrintedText(
                    text: "\(Int(mark.value))",
                    x: gauge.center.x * Double(gauge.width) + distance * sin(radians),
                    y: gauge.center.y * Double(gauge.height) - distance * cos(radians))
            }
        }
        let events = EventBox()
        _ = try await GaugeReadingPipeline(reader: reader, needleFinder: finder)
            .read(GaugeFixture(gauge).cgImage) { events.add($0) }

        let names = events.all.map { event -> String in
            switch event {
            case .setpointHands: "setpointHands"
            case .needle: "needle"
            case .value: "value"
            default: "dial"
            }
        }
        let first = try #require(names.firstIndex(of: "setpointHands"))
        #expect(names.filter { $0 == "setpointHands" }.count == 1)
        #expect(names[..<first].allSatisfy { $0 == "dial" })
        #expect(Array(names[(first + 1)...]) == ["needle", "value"], "\(names)")
        guard case .setpointHands(let traced) = events.all[first] else { return }
        #expect(Set(traced.map(\.color)) == [.red, .green])
        for hand in gauge.setpointHands {
            let color: TracedHand.Color = hand.color == .red ? .red : .green
            let found = try #require(traced.first { $0.color == color })
            #expect(Self.difference(found.angle, gauge.angle(ofValue: hand.value)) <= 3)
        }

        // The finder's last image, the pipeline's own call, has no hands left.
        let seen = try #require(finder.images.last)
        for hand in gauge.setpointHands {
            for distance in stride(from: 0.2, through: hand.length - 0.1, by: 0.1) {
                #expect(!Self.isColoured(Self.colour(
                    seen, gauge, at: gauge.angle(ofValue: hand.value), distance)))
            }
        }
    }

    /// With the dial's true centre, the hands of `GaugeTestSet.setpointHands` are found where
    /// they point, and stickers are not taken for hands.
    @Test func findsTheHandsOfTheSetpointSet() throws {
        var (expected, found, extra, judged) = (0, 0, 0, 0)
        for (index, gauge) in GaugeTestSet.setpointHands.enumerated() {
            let image = GaugeFixture(gauge).cgImage
            let (center, radius) = Self.pixels(gauge)
            let lines = SetpointHands.find(in: image, center: center, radius: radius)
            var unmatched = lines
            for hand in gauge.setpointHands {
                expected += 1
                let color: TracedHand.Color = hand.color == .red ? .red : .green
                let angle = gauge.angle(ofValue: hand.value)
                if let match = unmatched.firstIndex(where: {
                    $0.color == color && Self.difference($0.angle, angle) <= 3
                }) {
                    found += 1
                    unmatched.remove(at: match)
                } else {
                    print("SETPOINT FIND \(index): missed \(hand.color) at \(angle), found \(lines)")
                }
            }
            extra += unmatched.count
            if !unmatched.isEmpty { print("SETPOINT FIND \(index): extra \(unmatched)") }
            let hands = SetpointHands.setpoints(among: lines, in: image, center: center, radius: radius)
            if !hands.isEmpty { judged += 1 } else { print("SETPOINT FIND \(index): not judged, lines \(lines)") }
        }
        print("SETPOINT FIND found \(found)/\(expected), extra \(extra), judged \(judged)/\(GaugeTestSet.setpointHands.count)")
        #expect(Double(found) >= 0.9 * Double(expected))
        #expect(extra <= 3)
        #expect(Double(judged) >= 0.9 * Double(GaugeTestSet.setpointHands.count))
    }
}

/// Keeps the events in the order they came, from any thread.
private final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [RecognitionEvent] = []
    var all: [RecognitionEvent] { lock.withLock { stored } }
    func add(_ event: RecognitionEvent) { lock.withLock { stored.append(event) } }
}

/// Remembers every image it was asked to look at.
private final class SeeingNeedle: NeedleFinding, @unchecked Sendable {
    private let finder: FixedNeedle
    private let lock = NSLock()
    private var stored: [CGImage] = []
    var images: [CGImage] { lock.withLock { stored } }

    init(_ finder: FixedNeedle) { self.finder = finder }

    func findNeedle(
        in image: CGImage, center: NormalizedPoint, radius: Double
    ) async throws -> NeedleDetection? {
        lock.withLock { stored.append(image) }
        return try await finder.findNeedle(in: image, center: center, radius: radius)
    }
}
