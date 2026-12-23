import Foundation
import GaugeCore

public struct GaugeColor: Codable, Sendable, Hashable {
    /// sRGB components in `0...1`.
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let black = GaugeColor(red: 0.08, green: 0.08, blue: 0.08)
    public static let white = GaugeColor(red: 0.95, green: 0.95, blue: 0.95)
    public static let red = GaugeColor(red: 0.82, green: 0.1, blue: 0.1)
    public static let blue = GaugeColor(red: 0.1, green: 0.25, blue: 0.75)
    public static let orange = GaugeColor(red: 0.95, green: 0.5, blue: 0.08)
    public static let yellow = GaugeColor(red: 0.95, green: 0.85, blue: 0.15)
    /// The saturated red and green of setpoint hands and limit stickers.
    public static let setpointRed = GaugeColor(red: 0.86, green: 0.16, blue: 0.08)
    public static let setpointGreen = GaugeColor(red: 0.16, green: 0.62, blue: 0.2)
}

/// The colour of a setpoint hand or limit sticker.
public enum LimitColor: String, Codable, Sendable, Hashable, CaseIterable {
    case red, green

    public var gaugeColor: GaugeColor { self == .red ? .setpointRed : .setpointGreen }
}

/// A red or green hand that starts at the centre and marks an upper or lower limit, as on an
/// electric contact pressure gauge. It is drawn over the needle.
public struct SetpointHand: Codable, Sendable, Hashable {
    public enum Tip: String, Codable, Sendable, Hashable {
        /// Tapers evenly from the hub to a point.
        case pointed
        /// A thin shaft that ends in a wide triangular head.
        case arrow
    }

    public var color: LimitColor
    /// The scale value it points at.
    public var value: Double
    /// From the centre to the point, in dial radii (`0.3...1`).
    public var length: Double
    /// Width at the hub (pointed) or of the shaft (arrow), in dial radii (`0.01...0.06`).
    public var width: Double
    public var tip: Tip

    public init(color: LimitColor, value: Double, length: Double, width: Double, tip: Tip) {
        self.color = color
        self.value = value
        self.length = length
        self.width = width
        self.tip = tip
    }

    /// Length of an arrow head, in dial radii.
    public var headLength: Double { min(0.18, length * 0.4) }
    /// Width of an arrow head at its base, in dial radii.
    public var headWidth: Double { max(0.09, width * 3) }
}

/// A red or green arrow sticker on the dial or glass. It never reaches the centre.
public struct LimitArrow: Codable, Sendable, Hashable {
    public var color: LimitColor
    /// Direction from the dial centre to the middle of the arrow, in the `GaugeAngle` convention.
    public var angle: Double
    /// Distance from the dial centre to the middle of the arrow, in dial radii.
    public var distance: Double
    /// Length of the arrow, in dial radii (`0.1...0.5`).
    public var size: Double
    /// The direction the arrow points, in the `GaugeAngle` convention.
    public var heading: Double

    public init(color: LimitColor, angle: Double, distance: Double, size: Double, heading: Double) {
        self.color = color
        self.angle = angle
        self.distance = distance
        self.size = size
        self.heading = heading
    }

    /// The closest the arrow comes to the dial centre, in dial radii; its half width is
    /// `0.2 * size`.
    public var innerReach: Double { max(0, distance - hypot(size / 2, size * 0.2)) }
}

/// The shape of the needle.
public enum NeedleStyle: String, Codable, Sendable, Hashable {
    /// A tapered tip to 0.8 radii, with an optional straight `needleTail`.
    case standard
    /// A long thin tip to 0.9 radii and a heavy triangular tail of 0.4 radii that ends in a
    /// point, so that both ends look alike (see `reference/analog_with_arrow_note.png`).
    case heavyTail
}

/// The numbers printed on a dial.
public struct GaugeScale: Codable, Sendable, Hashable {
    public var minimum: Double
    public var maximum: Double
    /// Number of equal intervals between numbered marks.
    public var majorDivisions: Int
    /// Number of small intervals inside each numbered interval.
    public var minorDivisions: Int
    public var unit: String

    public init(
        minimum: Double, maximum: Double, majorDivisions: Int, minorDivisions: Int, unit: String
    ) {
        self.minimum = minimum
        self.maximum = maximum
        self.majorDivisions = majorDivisions
        self.minorDivisions = minorDivisions
        self.unit = unit
    }
}

/// Everything that determines a synthetic gauge image. Equal parameters give equal pixels.
public struct GaugeParameters: Codable, Sendable, Hashable {
    /// Image size in pixels.
    public var width = 512
    public var height = 512
    /// Centre of the dial.
    public var center = NormalizedPoint(x: 0.5, y: 0.5)
    /// Radius of the dial face, inside the bezel, as a fraction of the image width.
    public var radius = 0.42

    public var scale = GaugeScale(
        minimum: 0, maximum: 10, majorDivisions: 10, minorDivisions: 5, unit: "bar")
    /// Angle of the minimum value, in the `GaugeAngle` convention.
    public var startAngle = 225.0
    /// Degrees travelled clockwise from the minimum to the maximum value.
    public var sweep = 270.0

    /// Needle position: 0 is the minimum, 1 the maximum, anything else is off the scale.
    /// `nil` draws a dial without needle or hub.
    public var needleFraction: Double? = 0.5
    public var needleColor = GaugeColor.black
    /// Width of the needle at the hub, as a fraction of the dial radius.
    public var needleWidth = 0.04
    /// Length of the tail opposite the tip, as a fraction of the dial radius; 0 for none.
    public var needleTail = 0.0
    /// `needleTail` is ignored for `.heavyTail`.
    public var needleStyle = NeedleStyle.standard
    /// Drawn over the needle, in order.
    public var setpointHands: [SetpointHand] = []
    /// Drawn last, over everything else.
    public var limitArrows: [LimitArrow] = []

    public var isDark = false
    /// Grey level of the wall behind the gauge, in `0...1`.
    public var background = 0.6

    /// Standard deviation of the sensor noise, as a fraction of full brightness.
    public var noise = 0.0
    /// Multiplies every pixel; 1 leaves the image unchanged.
    public var brightness = 1.0
    /// Gaussian blur sigma in pixels.
    public var blur = 0.0
    /// Selects the noise pattern.
    public var seed: UInt64 = 0

    public init() {}

    /// Needle direction in `[0, 360)`.
    public var needleAngle: Double? {
        needleFraction.map { GaugeAngle.normalized(startAngle + sweep * $0) }
    }

    /// How far the needle tip reaches, in dial radii.
    public var needleReach: Double { needleStyle == .heavyTail ? 0.9 : 0.8 }

    /// Direction of a scale value in `[0, 360)`.
    public func angle(ofValue value: Double) -> Double {
        GaugeAngle.normalized(
            startAngle + sweep * (value - scale.minimum) / (scale.maximum - scale.minimum))
    }

    /// The numbered marks, from minimum to maximum.
    public var marks: [ScaleMark] {
        (0...scale.majorDivisions).map { index in
            let (done, total) = (Double(index), Double(scale.majorDivisions))
            return ScaleMark(
                // Dividing last keeps a zero mark exactly 0; otherwise it can print as "-0".
                value: (scale.minimum * (total - done) + scale.maximum * done) / total,
                angle: GaugeAngle.normalized(startAngle + sweep * done / total))
        }
    }

    public var calibration: GaugeCalibration {
        GaugeCalibration(center: center, radius: radius, unit: scale.unit, marks: marks)
    }

    /// The correct reading, computed from `needleFraction` rather than by `GaugeCalibration`,
    /// so that tests can compare the two. `nil` when there is no needle.
    public var reading: GaugeReading? {
        guard let needleFraction, let needleAngle else { return nil }
        // Off the scale, the correct value is the end that is nearer around the dial.
        let turn = 360 / sweep
        var fraction = needleFraction.truncatingRemainder(dividingBy: turn)
        if fraction < 0 { fraction += turn }
        let isOutOfRange = fraction > 1
        if isOutOfRange { fraction = fraction - 1 < turn - fraction ? 1 : 0 }
        return GaugeReading(
            value: value(at: fraction), unit: scale.unit, needleAngle: needleAngle,
            isOutOfRange: isOutOfRange)
    }

    private func value(at fraction: Double) -> Double {
        scale.minimum * (1 - fraction) + scale.maximum * fraction
    }
}
