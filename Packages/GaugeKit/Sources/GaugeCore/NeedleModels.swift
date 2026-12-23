import CoreGraphics
import CoreML
import Foundation

/// Finds needles with one of the Core ML models in the `NeedleModels` folder.
public actor NeedleModel: NeedleFinding {
    public enum Kind: Sendable {
        /// `GaugelensPoints`: heatmaps of the needle's pivot and tip in a crop of the dial.
        case gaugelens
        /// `GaugePose`: a YOLO11 pose model that finds the gauge in the whole photo by itself.
        case pose

        /// Pixels along each side of the model's square input.
        fileprivate var side: Int {
            switch self {
            case .gaugelens: 256
            case .pose: 640
            }
        }

        private var computeUnits: MLComputeUnits {
            #if targetEnvironment(simulator)
            .cpuOnly
            #else
            switch self {
            case .gaugelens: .all
            // On an iPhone, compiling it for the GPU ends the app: "MLIR pass manager failed" in
            // MPSGraph, which cannot be caught. The Neural Engine has no 32-bit numbers.
            case .pose: .cpuOnly
            }
            #endif
        }

        fileprivate var configuration: MLModelConfiguration {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = computeUnits
            return configuration
        }
    }

    private let kind: Kind
    private let modelURL: URL
    private var model: MLModel?

    /// - Parameter modelURL: The compiled model, an `.mlmodelc` folder.
    public init(_ kind: Kind, modelURL: URL) {
        self.kind = kind
        self.modelURL = modelURL
    }

    /// Also runs the model once, because the first run takes much longer than the others.
    public func prepare() async throws {
        guard model == nil else { return }
        let shape = [1, 3, kind.side, kind.side]
        _ = try predict(MLShapedArray(repeating: 0, shape: shape))
    }

    /// Frees the model's memory. It is loaded again when needed.
    public func unload() {
        model = nil
    }

    public func findNeedle(
        in image: CGImage, center: NormalizedPoint, radius: Double
    ) async throws -> NeedleDetection? {
        let (width, height) = (Double(image.width), Double(image.height))
        let area = switch kind {
        case .gaugelens:
            Self.crop(around: CGPoint(x: center.x * width, y: center.y * height), radius * width)
        case .pose: Self.wholeImage(image)
        }
        guard let points = try points(in: image, area: area) else { return nil }
        var pivot = points.pivot
        let dialCenter = CGPoint(x: center.x * width, y: center.y * height)
        let pixels = radius * width
        // Something over the middle of the dial moves this model's pivot, but not its tip. The
        // centre that the printed numbers give is then better.
        if kind == .pose, hypot(pivot.x - dialCenter.x, pivot.y - dialCenter.y) > 0.15 * pixels,
           hypot(points.tip.x - dialCenter.x, points.tip.y - dialCenter.y) > 0.3 * pixels {
            pivot = dialCenter
        }
        let (dx, dy) = (points.tip.x - pivot.x, points.tip.y - pivot.y)
        guard hypot(dx, dy) > 1e-6 else { return nil }
        return NeedleDetection(
            angle: GaugeAngle.normalized(atan2(dx, -dy) * 180 / .pi),
            confidence: min(1, max(0, points.confidence)),
            pivot: NormalizedPoint(x: pivot.x / width, y: pivot.y / height),
            tip: NormalizedPoint(x: points.tip.x / width, y: points.tip.y / height))
    }

    public func locateDial(in image: CGImage) async throws -> DialGeometry? {
        guard let first = try points(in: image, area: Self.wholeImage(image)) else { return nil }
        switch kind {
        case .pose:
            guard let box = first.box, first.boxScore >= Self.minimumPointScore else { return nil }
            return DialGeometry(
                pivot: first.pivot, radius: max(box.width, box.height) / 2,
                start: first.start, end: first.end)
        case .gaugelens:
            // Trained on crops of a dial, so the whole photo gives only a rough place. The ends
            // of the scale tell its size, and a crop of that size gives the exact points.
            guard first.pivotScore >= Self.minimumPointScore, let start = first.start,
                  let end = first.end else { return nil }
            let ends = (hypot(start.x - first.pivot.x, start.y - first.pivot.y)
                + hypot(end.x - first.pivot.x, end.y - first.pivot.y)) / 2
            // The ends of the scale are at about 85% of the dial's radius.
            guard ends > 4, let second = try points(
                in: image, area: Self.crop(around: first.pivot, ends / 0.85))
            else { return nil }
            guard second.pivotScore >= Self.minimumPointScore else { return nil }
            let radius = [second.start, second.end].compactMap { $0 }
                .map { hypot($0.x - second.pivot.x, $0.y - second.pivot.y) / 0.85 }
            return DialGeometry(
                pivot: second.pivot,
                radius: radius.isEmpty ? ends / 0.85 : radius.reduce(0, +) / Double(radius.count),
                start: second.start, end: second.end)
        }
    }

    /// Below this, a point that the model gives is not used.
    static let minimumPointScore = 0.25

    /// The model trained on crops of 1.3 times the size of the dial.
    private static func crop(around center: CGPoint, _ radius: Double) -> CGRect {
        let half = 1.3 * radius
        return CGRect(x: center.x - half, y: center.y - half, width: 2 * half, height: 2 * half)
    }

    /// The whole photo, in the middle of a square.
    private static func wholeImage(_ image: CGImage) -> CGRect {
        let (width, height) = (Double(image.width), Double(image.height))
        let side = max(width, height)
        return CGRect(x: (width - side) / 2, y: (height - side) / 2, width: side, height: side)
    }

    /// What the model sees in a square part of the image, in pixels of the image.
    private func points(in image: CGImage, area: CGRect) throws -> Points? {
        guard area.width >= 1, area.width.isFinite,
              let input = Self.input(image, area: area, kind)
        else { return nil }
        let output = try predict(input)
        let points = switch kind {
        case .gaugelens: Self.heatmapPoints(output)
        case .pose: Self.posePoints(output)
        }
        let outputSide = kind == .gaugelens ? 64.0 : Double(kind.side)
        return points?.placed(in: area, outputSide: outputSide)
    }

    /// Not `async`, so that the model cannot be unloaded halfway.
    private func predict(_ input: MLShapedArray<Float>) throws -> [Float] {
        let features = try MLDictionaryFeatureProvider(
            dictionary: ["image": MLFeatureValue(shapedArray: input)])
        let result = try loadedModel().prediction(from: features)
        return result.featureValue(for: "output")?.shapedArrayValue(of: Float.self)?.scalars ?? []
    }

    private func loadedModel() throws -> MLModel {
        if let model { return model }
        let loaded = try MLModel(contentsOf: modelURL, configuration: kind.configuration)
        model = loaded
        return loaded
    }

    // MARK: Input

    /// A square part of the image, which may extend beyond it, in the model's size and colours.
    private static func input(
        _ image: CGImage, area: CGRect, _ kind: Kind
    ) -> MLShapedArray<Float>? {
        let side = kind.side
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            // As in training: black around a crop, gray beside a photo that is not square.
            let gray: CGFloat = kind == .pose ? 114.0 / 255 : 0
            context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.interpolationQuality = .high
            let scale = Double(side) / area.width
            // Core Graphics has its origin at the bottom.
            context.draw(image, in: CGRect(
                x: -area.minX * scale, y: Double(side) - (Double(image.height) - area.minY) * scale,
                width: Double(image.width) * scale, height: Double(image.height) * scale))
            return true
        }
        guard isDrawn else { return nil }

        let (mean, deviation): ([Float], [Float]) = kind == .gaugelens
            ? ([0.485, 0.456, 0.406], [0.229, 0.224, 0.225]) : ([0, 0, 0], [1, 1, 1])
        var scalars = [Float](repeating: 0, count: 3 * side * side)
        for channel in 0..<3 {
            for index in 0..<side * side {
                let value = Float(pixels[4 * index + channel]) / 255
                scalars[channel * side * side + index] = (value - mean[channel]) / deviation[channel]
            }
        }
        return MLShapedArray(scalars: scalars, shape: [1, 3, side, side])
    }

    // MARK: Output

    struct Points: Equatable {
        var pivot: CGPoint
        var tip: CGPoint
        var confidence: Double
        var pivotScore = 0.0
        /// Ends of the scale, `nil` where the model is unsure.
        var start: CGPoint?
        var end: CGPoint?
        /// The whole gauge, as the pose model sees it.
        var box: CGRect?
        var boxScore = 0.0

        /// From the model's output, a square of `outputSide`, to the image.
        func placed(in area: CGRect, outputSide: Double) -> Points {
            let scale = area.width / outputSide
            func place(_ point: CGPoint) -> CGPoint {
                CGPoint(x: area.minX + point.x * scale, y: area.minY + point.y * scale)
            }
            var placed = self
            placed.pivot = place(pivot)
            placed.tip = place(tip)
            placed.start = start.map(place)
            placed.end = end.map(place)
            placed.box = box.map { box in
                CGRect(origin: place(box.origin), size: CGSize(
                    width: box.width * scale, height: box.height * scale))
            }
            return placed
        }
    }

    /// Four 64 × 64 maps: pivot, tip, and both ends of the scale.
    static func heatmapPoints(_ scalars: [Float], side: Int = 64) -> Points? {
        guard scalars.count == 4 * side * side else { return nil }
        func peak(_ map: Int) -> (point: CGPoint, height: Double) {
            let values = scalars[map * side * side..<(map + 1) * side * side]
            let top = values.indices.max { values[$0] < values[$1] }! - values.startIndex
            // The centre of mass around the peak is more exact than the peak itself.
            var (x, y, total) = (0.0, 0.0, 0.0)
            for row in max(0, top / side - 2)...min(side - 1, top / side + 2) {
                for column in max(0, top % side - 2)...min(side - 1, top % side + 2) {
                    let weight = max(0, Double(values[values.startIndex + row * side + column]))
                    x += weight * Double(column)
                    y += weight * Double(row)
                    total += weight
                }
            }
            guard total > 0 else { return (CGPoint(x: top % side, y: top / side), 0) }
            return (
                CGPoint(x: x / total, y: y / total), Double(values[values.startIndex + top]))
        }
        let (pivot, tip, start, end) = (peak(0), peak(1), peak(2), peak(3))
        return Points(
            pivot: pivot.point, tip: tip.point, confidence: min(pivot.height, tip.height),
            pivotScore: pivot.height,
            start: start.height >= minimumPointScore ? start.point : nil,
            end: end.height >= minimumPointScore ? end.point : nil)
    }

    /// For each candidate: box (4), its score, then x, y and score of seven points, of which the
    /// first is the pivot, the second the tip, then the start and end of the scale and three points
    /// on its arc. All candidates' values of one kind come first.
    static func posePoints(_ scalars: [Float]) -> Points? {
        let rows = 26
        let count = scalars.count / rows
        guard count > 0, scalars.count == rows * count else { return nil }
        let best = (0..<count).max { scalars[4 * count + $0] < scalars[4 * count + $1] }!
        func value(_ row: Int) -> Double { Double(scalars[row * count + best]) }
        func point(_ index: Int) -> CGPoint? {
            let row = 5 + 3 * index
            return value(row + 2) >= minimumPointScore
                ? CGPoint(x: value(row), y: value(row + 1)) : nil
        }
        return Points(
            pivot: CGPoint(x: value(5), y: value(6)), tip: CGPoint(x: value(8), y: value(9)),
            confidence: min(value(4), value(7), value(10)), pivotScore: min(value(4), value(7)),
            start: point(2), end: point(3),
            box: CGRect(
                x: value(0) - value(2) / 2, y: value(1) - value(3) / 2,
                width: value(2), height: value(3)),
            boxScore: value(4))
    }
}
