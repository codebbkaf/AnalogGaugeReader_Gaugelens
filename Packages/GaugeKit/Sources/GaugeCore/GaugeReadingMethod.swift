import CoreGraphics

/// What one way of reading a gauge has to say about a photo.
public enum MethodOutcome: Sendable, Hashable {
    case value(Double, unit: String, confidence: ReadingConfidence, isOutOfRange: Bool)
    case noReading(PartialGaugeAnalysis.Reason)
}

/// One complete way of reading a gauge, from photo to value.
public protocol GaugeReadingMethod: Sendable {
    /// Loads what is needed, so that `read` can be timed without it.
    func prepare() async throws
    /// `image` must already be upright.
    func read(_ image: CGImage) async throws -> MethodOutcome
    /// Frees the memory. The method can be used again afterwards.
    func release() async
}

/// Takes the needle from the model and the scale from the printed numbers.
public struct NeedleModelMethod: GaugeReadingMethod {
    private let model: NeedleModel
    private let pipeline: GaugeReadingPipeline

    public init(_ model: NeedleModel) {
        self.model = model
        pipeline = GaugeReadingPipeline(
            reader: PrintedScaleReader(needleFinder: model), needleFinder: model)
    }

    public func prepare() async throws {
        await TextFinder.warmUp()
        try await model.prepare()
    }

    public func read(_ image: CGImage) async throws -> MethodOutcome {
        switch try await pipeline.read(image) {
        case .reading(let analysis):
            .value(
                analysis.reading.value, unit: analysis.reading.unit,
                confidence: analysis.confidence, isOutOfRange: analysis.reading.isOutOfRange)
        case .needsCalibration(let partial): .noReading(partial.reason)
        }
    }

    public func release() async { await model.unload() }
}
