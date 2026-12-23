import GaugeCore
import SwiftUI

/// The photo with what one method has found so far drawn over it.
struct TracedPhoto: View {
    let image: CGImage
    let events: [RecognitionEvent]
    /// Which of two needle candidates is chosen; drawn solid, the other dashed.
    var selectedCandidate: NeedleCandidate = .a

    var body: some View {
        Image(image, scale: 1, label: Text("儀表照片"))
            .resizable()
            .scaledToFit()
            .overlay {
                TraceOverlay(
                    events: events, imageSize: Self.size(of: image),
                    selectedCandidate: selectedCandidate)
            }
    }

    static func size(of image: CGImage) -> CGSize {
        CGSize(width: image.width, height: image.height)
    }
}

/// Draws recognition events over an aspect-fit image of `imageSize` that fills this view's
/// width or height.
struct TraceOverlay: View {
    let events: [RecognitionEvent]
    let imageSize: CGSize
    var selectedCandidate: NeedleCandidate = .a

    var body: some View {
        Canvas { context, size in
            let picture = TraceGeometry(imageSize: imageSize, in: size)
            Self.draw(TraceSummary(events), picture, selected: selectedCandidate, in: &context)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let used = Color.blue
    private static let unused = Color.gray
    private static let dial = Color.white
    private static let center = Color.yellow
    private static let scaleEnd = Color.purple
    private static let needle = Color.orange
    private static let dashes: [CGFloat] = [6, 4]

    private static func draw(
        _ trace: TraceSummary, _ picture: TraceGeometry, selected: NeedleCandidate,
        in context: inout GraphicsContext
    ) {
        if let area = trace.dialArea {
            stroke(Path(picture.rect(area.bounds)), dial, width: 1, in: &context)
            if let crop = area.crop {
                stroke(Path(picture.rect(crop)), dial, width: 1, dashed: true, in: &context)
            }
        }
        for number in trace.numbers {
            let box = picture.rect(number.box).insetBy(dx: -2, dy: -2)
            if number.isUsed {
                stroke(Path(box), used, width: 2, in: &context)
                label(
                    number.value.formatted(.number.precision(.fractionLength(0...2))), used,
                    at: CGPoint(x: box.midX, y: box.minY), anchor: .bottom, in: &context)
            } else {
                stroke(Path(box), unused, width: 1, dashed: true, in: &context)
            }
        }
        if let center = trace.center {
            let point = picture.point(center)
            let reach = trace.handReach(picture)
            for hand in trace.hands {
                var line = Path()
                line.move(to: point)
                line.addLine(to: picture.point(from: point, angle: hand.angle, distance: reach))
                stroke(line, hand.color == .red ? .red : .green, width: 3, dashed: true, in: &context)
            }
        }
        if let ends = trace.scaleEnds {
            dot(picture.point(ends.start), scaleEnd, radius: 5, in: &context)
            label("起", scaleEnd, at: picture.point(ends.start), anchor: .topLeading, in: &context)
            dot(picture.point(ends.end), scaleEnd, radius: 5, in: &context)
            label("終", scaleEnd, at: picture.point(ends.end), anchor: .topLeading, in: &context)
        }
        for needle in trace.needles {
            let pivot = picture.point(needle.pivot)
            let tip = picture.point(needle.tip)
            var line = Path()
            line.move(to: pivot)
            line.addLine(to: tip)
            // Two candidates: both dashed, the chosen one solid.
            let dashed = needle.candidate.map { $0 != selected } ?? needle.isEstimated
            stroke(line, Self.needle, width: 3, dashed: dashed, in: &context)
            dot(tip, Self.needle, radius: 5, in: &context)
            var tags: [String] = []
            if let candidate = needle.candidate { tags.append(candidate.title) }
            if needle.isEstimated { tags.append("推估") }
            if !tags.isEmpty {
                label(tags.joined(separator: " "), Self.needle, at: tip, anchor: .bottomLeading, in: &context)
            }
        }
        if let center = trace.center {
            dot(picture.point(center), Self.center, radius: 5, in: &context)
        }
    }

    /// A thin dark edge under every mark, so that it shows on light and dark dials alike.
    private static func stroke(
        _ path: Path, _ color: Color, width: CGFloat, dashed: Bool = false,
        in context: inout GraphicsContext
    ) {
        let dash = dashed ? dashes : []
        context.stroke(
            path, with: .color(.black.opacity(0.6)),
            style: StrokeStyle(lineWidth: width + 2, lineCap: .round, dash: dash))
        context.stroke(
            path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
    }

    private static func dot(
        _ point: CGPoint, _ color: Color, radius: CGFloat, in context: inout GraphicsContext
    ) {
        let circle = Path(ellipseIn: CGRect(
            x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius))
        context.fill(circle, with: .color(color))
        context.stroke(circle, with: .color(.black.opacity(0.6)), lineWidth: 1)
    }

    private static func label(
        _ text: String, _ color: Color, at point: CGPoint, anchor: UnitPoint,
        in context: inout GraphicsContext
    ) {
        let resolved = context.resolve(
            Text(text).font(.caption2.bold()).foregroundStyle(.white))
        let size = resolved.measure(in: CGSize(width: 200, height: 50))
        let origin = CGPoint(
            x: point.x - anchor.x * (size.width + 6), y: point.y - anchor.y * (size.height + 2))
        let background = CGRect(origin: origin, size: CGSize(width: size.width + 6, height: size.height + 2))
        context.fill(Path(roundedRect: background, cornerRadius: 3), with: .color(color.opacity(0.85)))
        context.draw(resolved, at: CGPoint(x: background.midX, y: background.midY))
    }
}

/// Maps normalized image coordinates to a view that shows the image aspect-fit.
struct TraceGeometry {
    /// Where the image is in the view.
    let frame: CGRect

    init(imageSize: CGSize, in size: CGSize) {
        guard imageSize.width > 0, imageSize.height > 0 else {
            frame = CGRect(origin: .zero, size: size)
            return
        }
        let scale = min(size.width / imageSize.width, size.height / imageSize.height)
        let fitted = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        frame = CGRect(
            x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2,
            width: fitted.width, height: fitted.height)
    }

    func point(_ point: NormalizedPoint) -> CGPoint {
        CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height)
    }

    func rect(_ rect: NormalizedRect) -> CGRect {
        let start = point(NormalizedPoint(x: rect.minX, y: rect.minY))
        let end = point(NormalizedPoint(x: rect.maxX, y: rect.maxY))
        return CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y)
    }

    /// - Parameter angle: In the `GaugeAngle` convention: 0° at 12 o'clock, clockwise.
    func point(from start: CGPoint, angle: Double, distance: CGFloat) -> CGPoint {
        let radians = angle * .pi / 180
        return CGPoint(x: start.x + distance * sin(radians), y: start.y - distance * cos(radians))
    }
}

/// The latest of each kind of event; every needle, because a reading may have two candidates.
struct TraceSummary {
    struct Needle {
        var pivot: NormalizedPoint
        var tip: NormalizedPoint
        var isEstimated: Bool
        var candidate: NeedleCandidate?
    }

    var numbers: [TracedNumber] = []
    var dialArea: (bounds: NormalizedRect, crop: NormalizedRect?)?
    var center: NormalizedPoint?
    var scaleEnds: (start: NormalizedPoint, end: NormalizedPoint)?
    var hands: [TracedHand] = []
    var needles: [Needle] = []

    init(_ events: [RecognitionEvent]) {
        for event in events {
            switch event {
            case .numbers(let numbers): self.numbers = numbers
            case .dialArea(let bounds, let crop): dialArea = (bounds, crop)
            case .center(let point, _): center = point
            case .scaleEnds(let start, let end): scaleEnds = (start, end)
            case .setpointHands(let hands): self.hands = hands
            case .needle(let pivot, let tip, _, _, let isEstimated, let candidate):
                needles.append(Needle(
                    pivot: pivot, tip: tip, isEstimated: isEstimated, candidate: candidate))
            case .value: break
            }
        }
    }

    /// How far a setpoint hand is drawn from the centre: to the dial's edge if it is known.
    func handReach(_ picture: TraceGeometry) -> CGFloat {
        guard let center else { return 0 }
        let point = picture.point(center)
        if let bounds = dialArea?.bounds {
            let box = picture.rect(bounds)
            return 0.9 * min(box.width, box.height) / 2
        }
        if let scaleEnds {
            let end = picture.point(scaleEnds.start)
            return hypot(end.x - point.x, end.y - point.y)
        }
        return 0.4 * min(picture.frame.width, picture.frame.height)
    }
}

/// What the colours over the photo mean.
struct TraceLegend: View {
    var body: some View {
        let items: [(String, Color, Bool)] = [
            ("採用的數字", .blue, false), ("未採用的數字", .gray, true),
            ("錶盤範圍", .white, false), ("裁切範圍", .white, true),
            ("圓心", .yellow, false), ("刻度起訖", .purple, false),
            ("設定指針（紅）", .red, true), ("設定指針（綠）", .green, true),
            ("指針", .orange, false), ("推估的指針", .orange, true),
        ]
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], spacing: 4) {
            ForEach(items, id: \.0) { title, color, dashed in
                HStack(spacing: 6) {
                    LegendSwatch(color: color, isDashed: dashed)
                    Text(title).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("圖例")
    }
}

private struct LegendSwatch: View {
    let color: Color
    let isDashed: Bool

    var body: some View {
        Canvas { context, size in
            var line = Path()
            line.move(to: CGPoint(x: 1, y: size.height / 2))
            line.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2))
            context.stroke(
                line, with: .color(.black.opacity(0.6)),
                style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: isDashed ? [5, 3] : []))
            context.stroke(
                line, with: .color(color),
                style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: isDashed ? [5, 3] : []))
        }
        .frame(width: 22, height: 10)
    }
}

/// The traced photo full screen, to zoom in with two fingers; a double tap resets the zoom.
struct TracedPhotoViewer: View {
    let title: String
    let image: CGImage
    let events: [RecognitionEvent]
    var selectedCandidate: NeedleCandidate = .a
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        NavigationStack {
            TracedPhoto(image: image, events: events, selectedCandidate: selectedCandidate)
                .scaleEffect(scale)
                .offset(offset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
                .contentShape(.rect)
                .gesture(zoom.simultaneously(with: pan))
                .onTapGesture(count: 2) {
                    withAnimation {
                        scale = 1
                        lastScale = 1
                        offset = .zero
                        lastOffset = .zero
                    }
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    TraceLegend()
                        .padding()
                        .background(.bar)
                }
        }
    }

    private var zoom: some Gesture {
        MagnifyGesture()
            .onChanged { scale = min(max(lastScale * $0.magnification, 1), 8) }
            .onEnded { _ in lastScale = scale }
    }

    private var pan: some Gesture {
        DragGesture()
            .onChanged {
                guard scale > 1 else { return }
                offset = CGSize(
                    width: lastOffset.width + $0.translation.width,
                    height: lastOffset.height + $0.translation.height)
            }
            .onEnded { _ in lastOffset = offset }
    }
}

extension NeedleCandidate {
    /// How a candidate is named on the photo and its button.
    var title: String {
        switch self {
        case .a: "A"
        case .b: "B"
        }
    }
}
