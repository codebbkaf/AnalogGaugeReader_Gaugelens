# 指針式儀表讀取（gaugelens / mv2npp-gauge-pose）

在 iPhone 上讀取指針式儀表的 App，完全離線執行。可選擇兩種做法，依序執行並列出各自的結果：

| 做法 | 找指針的模型 | 執行方式 | 模型大小 | 記憶體最高用量 |
|---|---|---|---|---|
| gaugelens | `NeedleModels/GaugelensPoints.mlmodelc` | Core ML | 31 MB | 約 0.3 GB |
| mv2npp-gauge-pose | `NeedleModels/GaugePose.mlmodelc` | Core ML，只用 CPU | 39 MB | 約 0.4 GB |

記憶體是在 Mac 上以長邊 3072 像素的照片量得，包含 Apple Vision 的文字辨識；iPhone 上的數字可能不同。
兩種做法依序執行，一次只載入一個模型。

兩種做法的模型都只負責找指針。刻度數字由 iOS 內建的 Apple Vision 讀取，再由程式換算成讀值。

### 使用的技術

- **gaugelens：關鍵點熱圖（heatmap）**。ResNet-18 卷積網路加三層上採樣（SimpleBaseline 架構），輸入裁切後的
  錶盤（256×256），輸出熱圖，熱圖最亮處就是指針的軸心與尖端。作者另有一個偵測錶盤的模型（D-FINE），
  這裡沒有使用，錶盤位置改由刻度數字推算。
- **mv2npp-gauge-pose：YOLO11s-pose**。單階段物件偵測加關鍵點，輸入整張照片（640×640），一次找出儀表與
  七個關鍵點，這裡只用其中的軸心與指針尖端。
- **共同部分**：Apple Vision 文字辨識（OCR）讀刻度數字，再以幾何計算推算圓心，並用內插把指針角度換算成讀值。

## 編譯

模型檔已包含在專案內，也沒有使用任何外部套件，所以編譯時不需要網路。

1. 用 Xcode 開啟 `AnalogGaugeReader_Gaugelens.xcodeproj`（以 Xcode 27.1 驗證；語法需要 Xcode 26 以上）。
2. 在 Signing & Capabilities 選擇自己的 Team，必要時修改 Bundle Identifier。
3. 選擇裝置或模擬器後執行。最低支援 iOS 17。

模擬器不需要簽章，也沒有相機，請從相簿選取照片。安裝到 iPhone 需要簽章；如果電腦無法連線到 Apple，
必須事先把開發憑證與包含該裝置的 provisioning profile 匯入電腦，並改用手動簽章。

## 測試

    cd Packages/GaugeKit
    xcodebuild test -scheme GaugeKit -destination 'platform=macOS'

## 目錄

- `AnalogGaugeReader_Gaugelens/`：App 畫面與相機
- `Packages/GaugeKit/`：讀取刻度、執行模型、換算讀值，以及測試
- `NeedleModels/`：已轉換並編譯好的 Core ML 模型，以及授權說明
- `scripts/`：記錄模型如何從 ONNX 轉換而來。編譯 App 不需要執行，執行時需要網路

## 已知限制

- 兩個模型都可能找錯指針，請把「信心」與讀值一起看。
- 照片中沒有清楚印出單位時，只會顯示數值。
- 相片很小時，mv2npp-gauge-pose 的結果不穩定。
- `GaugePose` 不可改用 GPU：在 iPhone 上 GPU 編譯會失敗並讓 App 閃退。

## 授權

- gaugelens：Apache License 2.0，見 `NeedleModels/GaugelensPoints-LICENSE.txt`。
- mv2npp-gauge-pose：模型頁面標示 MIT，但模型檔本身標示 Ultralytics YOLO11 的 AGPL-3.0。
  公開或散布前請先釐清，見 `NeedleModels/NOTICE.txt`。
