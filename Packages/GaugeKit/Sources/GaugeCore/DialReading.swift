import CoreGraphics

/// Reads the printed parts of a dial: where it is, its numbers, unit and range.
public protocol DialReading: Sendable {
    /// `image` must already be upright. The result may be partial: what could not be read is
    /// `nil` or left out. Throws `CancellationError` when cancelled.
    func readDial(in image: CGImage) async throws -> DialObservation
    /// The same, and reports what it finds on the way: numbers, dial area, centre and the ends
    /// of the scale, in that order.
    func readDial(
        in image: CGImage, onEvent: RecognitionEventHandler?
    ) async throws -> DialObservation
}

extension DialReading {
    /// For readers that have nothing to report.
    public func readDial(
        in image: CGImage, onEvent: RecognitionEventHandler?
    ) async throws -> DialObservation {
        try await readDial(in: image)
    }
}
