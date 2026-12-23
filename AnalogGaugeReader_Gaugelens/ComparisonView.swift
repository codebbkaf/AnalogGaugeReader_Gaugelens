import GaugeCore
import SwiftUI

/// Reads one photo with each method in turn and shows all results.
struct ComparisonView: View {
    let photo: GaugePhoto
    let methods: [ReadingMethod]
    let model: MethodComparisonModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // Two columns on a phone in landscape, to leave room for the results.
        let columns = verticalSizeClass == .compact
            ? [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)]
            : [GridItem(.flexible(), alignment: .top)]
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(methods) { method in
                    MethodResultView(
                        method: method, state: model.states[method.id] ?? .waiting,
                        image: photo.image, trace: model.traces[method.id] ?? [])
                }
            }
            .frame(maxWidth: verticalSizeClass == .compact ? 800 : 480)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) {
            Group {
                if model.isRunning {
                    Button(role: .cancel) {
                        model.cancel()
                        dismiss()
                    } label: {
                        Text("取消").frame(maxWidth: .infinity)
                    }
                } else {
                    Button(action: start) { Text("重新辨識").frame(maxWidth: .infinity) }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .frame(maxWidth: 480)
            .padding()
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
        .navigationTitle(model.isRunning ? "辨識中" : "辨識結果")
        .navigationBarTitleDisplayMode(.inline)
        // While it runs, 取消 is the way back.
        .navigationBarBackButtonHidden(model.isRunning)
        .onAppear(perform: start)
        .onDisappear { model.cancel() }
    }

    private func start() {
        model.start(photo.image, methods.map { ($0.id, $0.make()) })
    }
}

private struct MethodResultView: View {
    let method: ReadingMethod
    let state: MethodComparisonModel.State
    let image: CGImage
    /// What the method has found so far; drawn as soon as it arrives.
    let trace: [RecognitionEvent]
    @State private var isPhotoEnlarged = false
    /// The candidate the user tapped; `nil` means the method's own choice, A.
    @State private var chosenCandidate: NeedleCandidate?

    private var selectedCandidate: NeedleCandidate { chosenCandidate ?? .a }

    private var isFinished: Bool {
        if case .finished = state { true } else { false }
    }

    /// The two candidate values when the needle's tip and tail look alike.
    private var candidates: (a: Double, b: MethodOutcome.Alternative, unit: String)? {
        guard case .finished(let outcome, _, _) = state,
              case .value(let value, let unit, _, _, _, _, let alternative?) = outcome
        else { return nil }
        return (value, alternative, unit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { isPhotoEnlarged = true } label: {
                TracedPhoto(image: image, events: trace, selectedCandidate: selectedCandidate)
                    .frame(maxWidth: .infinity)
                    .clipShape(.rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(method.name) 的辨識過程標示")
            .accessibilityHint("全螢幕檢視，可用兩指縮放")
            VStack(alignment: .leading, spacing: 6) {
                Text(method.name).font(.headline)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if let candidates {
                candidatePicker(candidates)
            }
            TraceLegend()
        }
        .padding()
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
        .fullScreenCover(isPresented: $isPhotoEnlarged) {
            TracedPhotoViewer(
                title: method.name, image: image, events: trace,
                selectedCandidate: selectedCandidate)
        }
        // A new reading starts with the method's own choice again.
        .onChange(of: isFinished) { _, finished in
            if !finished { chosenCandidate = nil }
        }
    }

    private func candidatePicker(
        _ candidates: (a: Double, b: MethodOutcome.Alternative, unit: String)
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("指針頭尾不易分辨，請選擇指針尖端所指的讀值")
                .font(.subheadline)
            HStack(spacing: 10) {
                candidateButton(.a, value: candidates.a, unit: candidates.unit)
                candidateButton(.b, value: candidates.b.value, unit: candidates.unit)
            }
            if !candidates.b.isInRange {
                note("B 的方向略超出刻度範圍。")
            }
        }
    }

    private func candidateButton(_ candidate: NeedleCandidate, value: Double, unit: String) -> some View {
        let isSelected = candidate == selectedCandidate
        let text = "\(candidate.title)：\(Self.formatted(value, unit: unit))"
        return Button {
            chosenCandidate = candidate
        } label: {
            Label(text, systemImage: isSelected ? "checkmark.circle.fill" : "circle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(isSelected ? .orange : .secondary)
        .accessibilityLabel(text)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private static func formatted(_ value: Double, unit: String) -> String {
        let number = value.formatted(.number.precision(.fractionLength(0...2)))
        return unit.isEmpty ? number : "\(number) \(unit)"
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .waiting:
            note("等待中")
        case .preparing:
            progress("載入模型…")
        case .reading:
            progress("辨識中…")
        case .finished(let outcome, let loading, let reading):
            result(outcome)
            note("辨識 \(Self.seconds(reading)) · 載入 \(Self.seconds(loading))")
        case .failed(let error):
            failure("無法執行")
            note(Self.explanation(of: error))
        }
    }

    @ViewBuilder private func result(_ outcome: MethodOutcome) -> some View {
        switch outcome {
        case .value(
            let value, let unit, let confidence, let isOutOfRange, let disagreement, let caveat,
            let alternative):
            // The user may have picked the other end of the needle.
            let choseB = alternative != nil && selectedCandidate == .b
            let shown = choseB ? alternative!.value : value
            let outOfRange = choseB ? !alternative!.isInRange : isOutOfRange
            // An estimated needle is never a measured reading; say so next to the number.
            let estimated = caveat == .needleEstimated ? "（推估）" : ""
            Text(Self.formatted(shown, unit: unit) + estimated).font(.title.bold())
            if let chosenCandidate, alternative != nil {
                note("使用者選擇（\(chosenCandidate.title)）")
            }
            if unit.isEmpty { note("沒有讀到單位") }
            if outOfRange { note("指針超出刻度範圍") }
            note("信心：\(confidence.title)")
            if let caveat {
                note(caveat.guessExplanation)
                advice(caveat.advice(numbersFound: nil))
            } else if let disagreement {
                advice("兩個模型的指針方向相差 \(Int(disagreement.rounded()))°，已選照片中較明顯的指針線，請自行確認。")
            } else if confidence == .low {
                advice("若指針壓住數字或錶盤有東西擋住，可換個角度，或等指針移開再拍一張。")
            }
        case .noReading(let reason, let numbersFound):
            failure("讀不到數值")
            note(reason.explanation)
            advice(reason.advice(numbersFound: numbersFound))
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func failure(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle").font(.title3.bold())
    }

    /// What to do differently when taking the next photo.
    private func advice(_ text: String) -> some View {
        Label(text, systemImage: "camera.viewfinder")
            .font(.subheadline)
            .foregroundStyle(.orange)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary)
    }

    private static func seconds(_ duration: Duration) -> String {
        "\((duration / .seconds(1)).formatted(.number.precision(.fractionLength(1)))) 秒"
    }

    private static func explanation(of error: any Error) -> String {
        switch error {
        case is GaugeReadingError: "無法讀取這張照片的內容。請選擇其他照片。"
        default: "發生錯誤：\(error.localizedDescription)"
        }
    }
}

extension ReadingConfidence {
    fileprivate var title: String {
        switch self {
        case .high: "高"
        case .medium: "中"
        case .low: "低，請自行確認指針位置"
        }
    }
}

extension PartialGaugeAnalysis.Reason {
    fileprivate var explanation: String {
        switch self {
        case .dialNotFound: "照片中找不到錶盤。"
        case .tooFewMarks: "能確認的刻度數字太少，無法換算讀值。"
        case .needleNotFound: "找不到明確的指針。"
        case .needleBeyondMarks: "指針所在的位置沒有讀到足夠的刻度數字。"
        case .needleEstimated: "看不到指針尖端，無法確認讀值。"
        case .tipUncertain: "指針頭尾不易分辨，無法確認讀值。"
        }
    }

    /// Why a value with low confidence is only a guess.
    fileprivate var guessExplanation: String {
        switch self {
        case .dialNotFound, .tooFewMarks: "能確認的刻度數字太少，數值僅供參考。"
        case .needleNotFound: "指針不明確，數值是依最可能的指針位置推算。"
        case .needleBeyondMarks: "指針超出讀到的刻度數字，數值是依刻度間距往外推算。"
        case .needleEstimated: "指針尖端被遮住，依圓心與指針看得見的部分推估"
        case .tipUncertain: "指針頭尾不易分辨，數值是依較可能的一端推算，另一端的讀值也可能正確。"
        }
    }

    /// - Parameter numbersFound: `nil` if not known.
    fileprivate func advice(numbersFound: Int?) -> String {
        switch self {
        case .dialNotFound, .tooFewMarks:
            let found = switch numbersFound {
            case nil: "能確認的刻度數字太少"
            case 0: "沒有讀到刻度數字"
            case let count?: "只讀到 \(count) 個刻度數字"
            }
            return "\(found)。請拍完整、正面的錶盤，靠近一點，避免反光或數字被擋住。"
        case .needleNotFound:
            return "請避免擋住指針尖端和中心軸，或換個角度再拍一張。"
        case .needleBeyondMarks:
            return "請拍下完整的刻度，包含最前面和最後面的數字。"
        case .needleEstimated:
            return "若可以，請從其他角度拍，讓指針尖端露出來"
        case .tipUncertain:
            return "請對照照片確認指針尖端（細長的一端）所指的位置。"
        }
    }
}
