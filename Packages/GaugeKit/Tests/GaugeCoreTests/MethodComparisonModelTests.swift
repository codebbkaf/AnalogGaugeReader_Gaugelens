import CoreGraphics
import Foundation
import GaugeFixtures
import Testing

@testable import GaugeCore

/// What the methods did, in order.
private actor Journal {
    private(set) var entries: [String] = []
    private var isOpen = true
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func add(_ entry: String) { entries.append(entry) }
    func close() { isOpen = false }
    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
    func pass() async {
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }
}

/// Ignores cancellation, like work that is already running on the GPU.
private struct FakeMethod: GaugeReadingMethod {
    struct Failure: Error {}
    let name: String
    let journal: Journal
    var fails = false
    /// Reported before waiting for the journal to be open.
    var events: [RecognitionEvent] = []
    /// Reported after that.
    var lateEvents: [RecognitionEvent] = []

    func prepare() async throws {
        await journal.add("\(name) prepare")
        if fails { throw Failure() }
    }
    func read(
        _ image: CGImage, onEvent: RecognitionEventHandler?
    ) async throws -> MethodOutcome {
        await journal.add("\(name) read")
        for event in events { onEvent?(event) }
        await journal.pass()
        for event in lateEvents { onEvent?(event) }
        return .value(1, unit: name, confidence: .high, isOutOfRange: false)
    }
    func release() async { await journal.add("\(name) release") }
}

@MainActor @Suite(.timeLimit(.minutes(5))) struct MethodComparisonModelTests {
    private let image = GaugeFixture(GaugeParameters()).cgImage

    private func wait(_ condition: () async -> Bool) async throws {
        while !(await condition()) { try await Task.sleep(for: .milliseconds(2)) }
    }

    @Test func runsOneAfterTheOtherAndGoesOnAfterAFailure() async throws {
        let journal = Journal()
        let model = MethodComparisonModel()
        model.start(image, [
            ("a", FakeMethod(name: "a", journal: journal)),
            ("b", FakeMethod(name: "b", journal: journal, fails: true)),
            ("c", FakeMethod(name: "c", journal: journal)),
        ])
        #expect(model.isRunning)
        #expect(model.states.count == 3)
        try await wait { !model.isRunning }
        #expect(await journal.entries == [
            "a prepare", "a read", "a release", "b prepare", "b release",
            "c prepare", "c read", "c release",
        ])
        for name in ["a", "c"] {
            guard case .finished(let outcome, _, _) = model.states[name] else {
                Issue.record("\(name): \(String(describing: model.states[name]))")
                continue
            }
            #expect(outcome == .value(1, unit: name, confidence: .high, isOutOfRange: false))
        }
        guard case .failed(let error) = model.states["b"] else {
            Issue.record("\(String(describing: model.states["b"]))")
            return
        }
        #expect(error is FakeMethod.Failure)
    }

    @Test func cancellingStopsTheRestAndANewRunWaitsForTheOld() async throws {
        let journal = Journal()
        await journal.close()
        let model = MethodComparisonModel()
        model.start(image, [
            ("a", FakeMethod(name: "a", journal: journal)),
            ("b", FakeMethod(name: "b", journal: journal)),
        ])
        try await wait { await journal.entries.last == "a read" }
        model.cancel()
        #expect(!model.isRunning)
        #expect(model.states.isEmpty)

        model.start(image, [("c", FakeMethod(name: "c", journal: journal))])
        try await Task.sleep(for: .milliseconds(50))
        #expect(await journal.entries == ["a prepare", "a read"])
        await journal.open()
        try await wait { !model.isRunning }
        #expect(await journal.entries == [
            "a prepare", "a read", "a release", "c prepare", "c read", "c release",
        ])
        #expect(Set(model.states.keys) == ["c"])
    }

    private static let threeEvents: [RecognitionEvent] = [
        .center(NormalizedPoint(x: 0.5, y: 0.5), source: .printedNumbers),
        .scaleEnds(start: NormalizedPoint(x: 0.2, y: 0.8), end: NormalizedPoint(x: 0.8, y: 0.8)),
        .needle(
            pivot: NormalizedPoint(x: 0.5, y: 0.5), tip: NormalizedPoint(x: 0.7, y: 0.3),
            angle: 45, confidence: 0.9, isEstimated: false),
    ]

    @Test func keepsTheEventsOfEachMethodInOrderAndEmptiesThemOnANewRun() async throws {
        let journal = Journal()
        let model = MethodComparisonModel()
        model.start(image, [
            ("a", FakeMethod(name: "a", journal: journal, events: Self.threeEvents)),
            ("b", FakeMethod(name: "b", journal: journal, lateEvents: [Self.threeEvents[0]])),
        ])
        try await wait { !model.isRunning }
        #expect(model.traces["a"] == Self.threeEvents)
        #expect(model.traces["b"] == [Self.threeEvents[0]])

        await journal.close()
        model.start(image, [("c", FakeMethod(name: "c", journal: journal))])
        #expect(model.traces.isEmpty)
        await journal.open()
        try await wait { !model.isRunning }
        #expect(model.traces.isEmpty)
    }

    @Test func eventsAfterCancellingAreNotAdded() async throws {
        let journal = Journal()
        await journal.close()
        let model = MethodComparisonModel()
        model.start(image, [
            ("a", FakeMethod(
                name: "a", journal: journal, events: Array(Self.threeEvents.prefix(2)),
                lateEvents: [Self.threeEvents[2]])),
        ])
        try await wait { model.traces["a"]?.count == 2 }
        model.cancel()
        await journal.open()
        try await wait { await journal.entries.last == "a release" }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.traces["a"] == Array(Self.threeEvents.prefix(2)))
    }
}
