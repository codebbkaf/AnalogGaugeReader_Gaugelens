import Foundation
import GaugeCore

/// The ways of reading a gauge that the user can choose from, in the order in which they run.
enum ReadingMethod: String, CaseIterable, Identifiable {
    case gaugelens, mv2npp

    var id: String { rawValue }

    var name: String {
        switch self {
        case .gaugelens: "gaugelens"
        case .mv2npp: "mv2npp-gauge-pose"
        }
    }

    /// The technique behind it.
    var detail: String {
        switch self {
        case .gaugelens: "關鍵點熱圖（Core ML）：ResNet-18 卷積網路找出指針軸心與尖端，刻度由 Apple Vision 文字辨識讀取"
        case .mv2npp: "YOLO11s-pose（Core ML）：YOLO 物件偵測加關鍵點，找出指針軸心與尖端，刻度由 Apple Vision 文字辨識讀取"
        }
    }

    /// Peak memory while reading a 3072-pixel photo, measured on a Mac with everything that the
    /// method loads, and the size of its model files.
    var resources: String {
        switch self {
        case .gaugelens: "記憶體約 0.3 GB · 模型 31 MB"
        case .mv2npp: "記憶體約 0.4 GB · 模型 39 MB"
        }
    }

    /// Nothing is loaded until the method is used.
    func make() -> any GaugeReadingMethod {
        switch self {
        case .gaugelens: Self.method(.gaugelens, "GaugelensPoints")
        case .mv2npp: Self.method(.pose, "GaugePose")
        }
    }

    private static func method(_ kind: NeedleModel.Kind, _ file: String) -> any GaugeReadingMethod {
        // Not `url(forResource:)`: if a file is missing, loading reports that itself.
        NeedleModelMethod(NeedleModel(
            kind, modelURL: Bundle.main.bundleURL.appending(path: "NeedleModels/\(file).mlmodelc")))
    }
}
