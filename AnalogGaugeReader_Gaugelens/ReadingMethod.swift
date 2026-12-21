import Foundation
import GaugeCore

/// The ways of reading a gauge that the user can choose from, in the order in which they run.
enum ReadingMethod: String, CaseIterable, Identifiable {
    case gaugelens, mv2npp, both

    var id: String { rawValue }

    var name: String {
        switch self {
        case .gaugelens: "gaugelens"
        case .mv2npp: "mv2npp-gauge-pose"
        case .both: "gaugelens + mv2npp 互相檢查"
        }
    }

    /// The technique behind it.
    var detail: String {
        switch self {
        case .gaugelens: "關鍵點熱圖（Core ML）：ResNet-18 卷積網路找出指針軸心與尖端，刻度由 Apple Vision 文字辨識讀取"
        case .mv2npp: "YOLO11s-pose（Core ML）：YOLO 物件偵測加關鍵點，找出指針軸心與尖端，刻度由 Apple Vision 文字辨識讀取"
        case .both: "兩個模型都找指針：方向一致時信心提高；不一致時，依照片中哪個方向的指針線較明顯來選，並標為低信心"
        }
    }

    /// Peak memory while reading a 3072-pixel photo, measured on a Mac with everything that the
    /// method loads, and the size of its model files.
    var resources: String {
        switch self {
        case .gaugelens: "記憶體約 0.3 GB · 模型 31 MB"
        case .mv2npp: "記憶體約 0.4 GB · 模型 39 MB"
        case .both: "記憶體約 0.6 GB（估計）· 模型 70 MB（與上面兩種共用）"
        }
    }

    /// Nothing is loaded until the method is used.
    func make() -> any GaugeReadingMethod {
        switch self {
        case .gaugelens: NeedleModelMethod(Self.model(.gaugelens, "GaugelensPoints"))
        case .mv2npp: NeedleModelMethod(Self.model(.pose, "GaugePose"))
        case .both:
            NeedleModelMethod(
                Self.model(.gaugelens, "GaugelensPoints"), checkedBy: Self.model(.pose, "GaugePose"))
        }
    }

    private static func model(_ kind: NeedleModel.Kind, _ file: String) -> NeedleModel {
        // Not `url(forResource:)`: if a file is missing, loading reports that itself.
        NeedleModel(
            kind, modelURL: Bundle.main.bundleURL.appending(path: "NeedleModels/\(file).mlmodelc"))
    }
}
