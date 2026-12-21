import CoreGraphics
import Foundation
import GaugeFixtures
import Testing

@testable import GaugeCore

@Suite struct PrintedScaleReaderTests {
    private static func gauge(_ fraction: Double?, minimum: Double = 0) -> GaugeParameters {
        var gauge = GaugeParameters()
        gauge.needleFraction = fraction
        gauge.scale.minimum = minimum
        gauge.scale.majorDivisions = Int(10 - minimum)
        return gauge
    }

    /// The numbers of a gauge, except the ones left out, and more text.
    private static func words(
        of gauge: GaugeParameters, without missing: Set<Double> = [], and more: [String] = ["bar"],
        distance: Double = 0.7
    ) -> [PrintedText] {
        let (width, height) = (Double(gauge.width), Double(gauge.height))
        let center = (x: gauge.center.x * width, y: gauge.center.y * height)
        return gauge.marks.filter { !missing.contains($0.value) }.map { mark in
            let (radians, reach) = (mark.angle * .pi / 180, distance * gauge.radius * width)
            return PrintedText(
                text: "\(Int(mark.value))", x: center.x + reach * sin(radians),
                y: center.y - reach * cos(radians))
        } + more.map { PrintedText(text: $0, x: center.x, y: center.y + 60) }
    }

    private func read(
        _ gauge: GaugeParameters, _ words: [PrintedText]
    ) async throws -> GaugeReadingOutcome {
        try await GaugeReadingPipeline(
            reader: PrintedScaleReader(needleFinder: FixedNeedle(of: gauge)) { _ in words },
            needleFinder: FixedNeedle(of: gauge)
        ).read(GaugeFixture(gauge).cgImage)
    }

    private func reading(_ outcome: GaugeReadingOutcome) -> GaugeReading? {
        if case .reading(let analysis) = outcome { analysis.reading } else { nil }
    }

    @Test func readsWhatIsPrinted() async throws {
        let gauge = Self.gauge(0.63)
        let result = reading(try await read(gauge, Self.words(of: gauge)))
        #expect(abs(try #require(result).value - 6.3) < 0.05)
        #expect(result?.unit == "bar")
    }

    @Test func realTextRecognitionReadsAFixture() async throws {
        let gauge = Self.gauge(0.63)
        let outcome = try await GaugeReadingPipeline(
            reader: PrintedScaleReader(needleFinder: FixedNeedle(of: gauge)),
            needleFinder: FixedNeedle(of: gauge)
        ).read(GaugeFixture(gauge).cgImage)
        #expect(abs(try #require(reading(outcome)).value - 6.3) < 0.1)
    }

    @Test func strayNumbersAreIgnored() async throws {
        let gauge = Self.gauge(0.63)
        var words = Self.words(of: gauge)
        words += [(3, 40, 40), (7, 470, 250), (2024, 250, 300), (9, 200, 260)].map {
            PrintedText(text: "\($0.0)", x: Double($0.1), y: Double($0.2))
        }
        let result = reading(try await read(gauge, words))
        #expect(abs(try #require(result).value - 6.3) < 0.05)
    }

    @Test func tooFewNumbersGiveNothing() async throws {
        let gauge = Self.gauge(0.63)
        let words = Self.words(of: gauge, without: [0, 1, 2, 3, 4, 5, 6, 7])
        let reader = PrintedScaleReader(needleFinder: FixedNeedle(of: gauge)) { _ in words }
        #expect(
            try await reader.readDial(in: GaugeFixture(gauge).cgImage)
                == DialObservation(printedNumberCount: 3))
    }

    @Test func aUnitThatIsNotPrintedStaysEmpty() async throws {
        let gauge = Self.gauge(0.63)
        let result = reading(try await read(gauge, Self.words(of: gauge, and: [])))
        #expect(abs(try #require(result).value - 6.3) < 0.05)
        #expect(result?.unit == "")
    }

    @Test func aMissingZeroIsAdded() async throws {
        let gauge = Self.gauge(0.04)
        let result = reading(try await read(gauge, Self.words(of: gauge, without: [0])))
        #expect(abs(try #require(result).value - 0.4) < 0.1)
        #expect(result?.isOutOfRange == false)
    }

    /// −2 and −1 were missed. Reporting 0 would be a confident mistake.
    @Test func aNeedleFarBeyondTheNumbersIsNotGivenTheLastNumber() async throws {
        let gauge = Self.gauge(0.07, minimum: -2)
        let outcome = try await read(gauge, Self.words(of: gauge, without: [-2, -1]))
        guard case .needsCalibration(let partial) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(partial.reason == .needleBeyondMarks)
    }

    @Test func aNeedleRestingJustBelowZeroReadsZero() async throws {
        let gauge = Self.gauge(-0.015)
        let result = reading(try await read(gauge, Self.words(of: gauge)))
        #expect(result?.value == 0 && result?.isOutOfRange == true)
    }

    @Test func readsDivisionsAfterTheLastNumber() async throws {
        let gauge = Self.gauge(0.94)
        let result = reading(try await read(gauge, Self.words(of: gauge, without: [10])))
        #expect(abs(try #require(result).value - 9.4) < 0.1)
        #expect(result?.isOutOfRange == false)
    }

    /// A dial indicator: 0 and 100 are the same place, at the top, and some numbers were missed.
    @Test(arguments: [(85.4, [0, 90]), (96, [90]), (3, [0, 10]), (42, [0, 90])] as [(Double, Set<Double>)])
    func readsAScaleThatGoesAllTheWayRound(value: Double, missing: Set<Double>) async throws {
        var gauge = GaugeParameters()
        gauge.startAngle = 0
        gauge.sweep = 359.9
        gauge.scale = GaugeScale(
            minimum: 0, maximum: 100, majorDivisions: 10, minorDivisions: 10, unit: "")
        gauge.needleFraction = value / 100
        let words = Self.words(of: gauge, without: missing.union([100]), and: ["0.01mm", "mm"])
        let result = reading(try await read(gauge, words))
        #expect(abs(try #require(result).value - value) < 0.5)
        #expect(result?.unit == "× 0.01 mm" && result?.isOutOfRange == false)
    }

    /// The inner scale is in kgf/cm² and the outer one in psi, on the same dial.
    @Test func twoScalesGetTheirUnitsFromTheirRatio() async throws {
        var outer = Self.gauge(0.5)
        outer.scale = GaugeScale(
            minimum: 0, maximum: 160, majorDivisions: 8, minorDivisions: 2, unit: "psi")
        var inner = outer
        inner.scale = GaugeScale(
            minimum: 0, maximum: 10, majorDivisions: 5, minorDivisions: 2, unit: "kgf/cm²")
        inner.sweep = outer.sweep * 10 * 14.2233 / 160
        let words = Self.words(of: outer, and: ["PSI", "kg/cm²"], distance: 0.85)
            + Self.words(of: inner, and: [], distance: 0.5)
        let result = reading(try await read(outer, words))
        #expect(abs(try #require(result).value - 80) < 1)
        #expect(result?.unit == "psi")
    }

    @Test(arguments: [
        ("20", [20.0]), ("-20", [20, -20]), ("--20", [20, -20]), ("_~20", [20, -20]),
        ("80-", [80]), ("O.6", [0.6]), ("10=", [10]), ("0,4", [0.4]), ("•10", [10]), ("-0", [0]),
    ])
    func numbersAreRecognized(text: String, values: [Double]) {
        #expect(PrintedText(text: text, x: 0, y: 0).numbers == values)
    }

    @Test func aMisreadNumberIsLeftOut() async throws {
        var gauge = Self.gauge(0.63)
        gauge.scale = GaugeScale(
            minimum: 0, maximum: 250, majorDivisions: 5, minorDivisions: 5, unit: "kPa")
        var words = Self.words(of: gauge, and: ["kPa"])
        words[5].text = "258"
        let result = reading(try await read(gauge, words))
        #expect(abs(try #require(result).value - 157.5) < 1)
    }

    /// −20 was missed and the needle is at −7: adding a 0 and reporting it would be wrong.
    @Test func zeroIsNotAssumedWhenTheNeedleIsBelowIt() async throws {
        let gauge = Self.gauge(0.05, minimum: -1)
        let outcome = try await read(gauge, Self.words(of: gauge, without: [-1, 0]))
        #expect(reading(outcome) == nil)
    }

    @Test(arguments: ["bar", "(7)00", "0-10mm", "-", "l", "1.2.3", "EN837-1"])
    func otherTextIsNotANumber(text: String) {
        #expect(PrintedText(text: text, x: 0, y: 0).numbers.isEmpty)
    }
}
