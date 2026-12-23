import CoreGraphics
import Foundation
import GaugeFixtures
import Testing

@testable import GaugeCore

/// Keeps the events in the order they came, from any thread.
private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [RecognitionEvent] = []
    var events: [RecognitionEvent] { lock.withLock { stored } }

    func add(_ event: RecognitionEvent) { lock.withLock { stored.append(event) } }
}

@Suite struct RecognitionEventTests {
    private static let folder = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../../../../NeedleModels").standardized

    enum Finder: String, CaseIterable, Sendable { case gaugelens, pose, checked }

    /// Not square and off centre, so that mixed-up axes are noticed.
    private static let gauge: GaugeParameters = {
        var gauge = GaugeParameters()
        (gauge.width, gauge.height, gauge.radius) = (720, 600, 0.36)
        gauge.center = NormalizedPoint(x: 0.47, y: 0.52)
        gauge.needleFraction = 0.3
        return gauge
    }()

    private static func name(_ event: RecognitionEvent) -> String {
        switch event {
        case .numbers: "numbers"
        case .dialArea: "dialArea"
        case .center: "center"
        case .scaleEnds: "scaleEnds"
        case .setpointHands: "setpointHands"
        case .needle: "needle"
        case .value: "value"
        }
    }

    /// Distance between two normalized points in dial radii.
    private static func distance(_ a: NormalizedPoint, _ b: NormalizedPoint) -> Double {
        let (width, height) = (Double(gauge.width), Double(gauge.height))
        return hypot((a.x - b.x) * width, (a.y - b.y) * height) / (gauge.radius * width)
    }

    @Test(arguments: Finder.allCases)
    func fullReadingReportsEachStageInOrder(finder kind: Finder) async throws {
        let gaugelens = NeedleModel(
            .gaugelens, modelURL: Self.folder.appending(path: "GaugelensPoints.mlmodelc"))
        let pose = NeedleModel(.pose, modelURL: Self.folder.appending(path: "GaugePose.mlmodelc"))
        let models: [NeedleModel] = switch kind {
        case .gaugelens: [gaugelens]
        case .pose: [pose]
        case .checked: [gaugelens, pose]
        }
        for model in models { try await model.prepare() }
        let finder: any NeedleFinding = switch kind {
        case .gaugelens: gaugelens
        case .pose: pose
        case .checked: CheckedNeedle(gaugelens, pose)
        }
        let ignoring = IgnoringLimitMarks(finder)
        let pipeline = GaugeReadingPipeline(
            reader: PrintedScaleReader(needleFinder: ignoring), needleFinder: ignoring)
        let log = EventLog()
        let outcome = try await pipeline.read(GaugeFixture(Self.gauge).cgImage) { log.add($0) }
        for model in models { await model.unload() }

        let events = log.events
        #expect(
            events.map(Self.name)
                == ["numbers", "dialArea", "center", "scaleEnds", "needle", "value"],
            "\(events)")

        guard case .numbers(let numbers) = events.first else { return }
        let used = numbers.filter(\.isUsed)
        #expect(used.count >= 4, "\(numbers)")
        for number in used {
            let mark = try #require(Self.gauge.marks.first { $0.value == number.value })
            let radians = mark.angle * .pi / 180
            let box = number.box
            let (x, y) = ((box.minX + box.maxX) / 2, (box.minY + box.maxY) / 2)
            // The renderer prints numbers inside the ticks, at about 70% of the radius.
            let printed = NormalizedPoint(
                x: Self.gauge.center.x + 0.7 * Self.gauge.radius * sin(radians),
                y: Self.gauge.center.y - 0.7 * Self.gauge.radius * cos(radians)
                    * Double(Self.gauge.width) / Double(Self.gauge.height))
            #expect(Self.distance(NormalizedPoint(x: x, y: y), printed) < 0.12, "\(number)")
            #expect(box.maxX > box.minX && box.maxY > box.minY)
        }

        for event in events {
            switch event {
            case .center(let center, let source):
                #expect(source == .printedNumbers)
                #expect(Self.distance(center, Self.gauge.center) <= 0.05, "\(center)")
            case .dialArea(let area, let crop):
                #expect(crop == nil)
                #expect(area.minX < Self.gauge.center.x && area.maxX > Self.gauge.center.x)
                #expect(area.minY < Self.gauge.center.y && area.maxY > Self.gauge.center.y)
            case .scaleEnds(let start, let end):
                // 0 at 225°, lower left; 10 at 135°, lower right.
                #expect(start.x < Self.gauge.center.x && start.y > Self.gauge.center.y)
                #expect(end.x > Self.gauge.center.x && end.y > Self.gauge.center.y)
            case .needle(let pivot, let tip, let angle, let confidence, let isEstimated, _):
                let truth = try #require(Self.gauge.needleAngle)
                let radians = truth * .pi / 180
                let reach = Self.gauge.needleReach * Self.gauge.radius
                let expectedTip = NormalizedPoint(
                    x: Self.gauge.center.x + reach * sin(radians),
                    y: Self.gauge.center.y - reach * cos(radians)
                        * Double(Self.gauge.width) / Double(Self.gauge.height))
                #expect(Self.distance(pivot, Self.gauge.center) <= 0.05, "pivot \(pivot)")
                #expect(Self.distance(tip, expectedTip) <= 0.05, "tip \(tip) \(expectedTip)")
                #expect(abs((angle - truth).remainder(dividingBy: 360)) < 3)
                #expect(confidence > 0 && !isEstimated)
            case .value(let value):
                #expect(value == MethodOutcome(outcome))
                guard case .value(let reading, _, _, _, _, _, _) = value else {
                    Issue.record("\(value)")
                    continue
                }
                #expect(abs(reading - 3) < 0.3)
            default: break
            }
        }
    }

    @Test func noDialStillEndsWithTheValue() async throws {
        let log = EventLog()
        let reader = PrintedScaleReader(needleFinder: FixedNeedle(of: Self.gauge)) { _ in [] }
        let pipeline = GaugeReadingPipeline(reader: reader, needleFinder: FixedNeedle(of: Self.gauge))
        _ = try await pipeline.read(GaugeFixture(Self.gauge).cgImage) { log.add($0) }
        #expect(log.events == [.numbers([]), .value(.noReading(.dialNotFound))])
    }

    @Test func needleWithoutPointsIsDrawnFromTheCentre() async throws {
        let log = EventLog()
        let image = GaugeFixture(Self.gauge).cgImage
        let finder = FixedNeedle(of: Self.gauge)
        let pipeline = GaugeReadingPipeline(
            reader: PrintedScaleReader(needleFinder: finder) { _ in
                Self.gauge.marks.map { mark in
                    let radians = mark.angle * .pi / 180
                    let distance = 0.7 * Self.gauge.radius * Double(Self.gauge.width)
                    return PrintedText(
                        text: "\(Int(mark.value))",
                        x: Self.gauge.center.x * Double(Self.gauge.width) + distance * sin(radians),
                        y: Self.gauge.center.y * Double(Self.gauge.height) - distance * cos(radians))
                }
            },
            needleFinder: finder)
        _ = try await pipeline.read(image) { log.add($0) }
        let needle = try #require(log.events.compactMap { event -> (NormalizedPoint, NormalizedPoint)? in
            if case .needle(let pivot, let tip, _, _, _, _) = event { return (pivot, tip) }
            return nil
        }.first)
        // The dial reader's centre and radius, which come from the printed numbers.
        #expect(Self.distance(needle.0, Self.gauge.center) <= 0.05)
        let radians = try #require(Self.gauge.needleAngle) * .pi / 180
        let direction = (
            x: (needle.1.x - needle.0.x) * Double(Self.gauge.width),
            y: (needle.1.y - needle.0.y) * Double(Self.gauge.height))
        #expect(abs(atan2(direction.x, -direction.y) - atan2(sin(radians), cos(radians))) < 0.01)
    }

    @Test func checkedNeedleKeepsThePointsOfTheModels() throws {
        let a = NeedleDetection(
            angle: 90, confidence: 0.5, pivot: NormalizedPoint(x: 0.5, y: 0.5),
            tip: NormalizedPoint(x: 0.9, y: 0.5))
        let b = NeedleDetection(
            angle: 92, confidence: 0.5, pivot: NormalizedPoint(x: 0.52, y: 0.5),
            tip: NormalizedPoint(x: 0.9, y: 0.52))
        let agreed = CheckedNeedle.combined(a, b) { _, _ in [] }
        let pivot = try #require(agreed?.pivot)
        let tip = try #require(agreed?.tip)
        #expect(abs(pivot.x - 0.51) < 1e-9 && abs(pivot.y - 0.5) < 1e-9)
        #expect(abs(tip.x - 0.9) < 1e-9 && abs(tip.y - 0.51) < 1e-9)

        let opposite = NeedleDetection(
            angle: 270, confidence: 0.9, pivot: NormalizedPoint(x: 0.5, y: 0.5),
            tip: NormalizedPoint(x: 0.1, y: 0.5))
        let disputed = CheckedNeedle.combined(a, opposite) { _, _ in [1, 0.2] }
        #expect(disputed?.angle == 90)
        #expect(disputed?.tip == a.tip && disputed?.pivot == a.pivot)
        #expect(CheckedNeedle.combined(nil, b) { _, _ in [] }?.tip == b.tip)
    }
}
