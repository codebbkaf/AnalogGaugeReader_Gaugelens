# PRD：辨識過程即時標示，與紅綠設定指針遮蔽時的讀值推估

## 1. 簡介

本功能用於 `AnalogGaugeReader_Gaugelens` App（只有 gaugelens、mv2npp-gauge-pose 與兩者互相檢查三種做法）。

使用者辨識失敗時，看不出問題出在哪一個階段：是沒讀到刻度數字、圓心找錯、找錯指針，還是換算錯。本功能在照片上即時畫出每個階段的結果，讓使用者自己判斷是哪一段失敗。

另一個問題是有些錶頭除了黑色指針，還有從圓心伸出的**紅色與綠色設定指針**，用來標出目標數值的上下限（例如電接點壓力錶，見 `reference/analog_with_arrow_note.png`）。這兩根設定指針常會蓋住黑色指針的尖端，而且和指針一樣從圓心出發，所以現有的紅綠標示去除規則（`LimitMarks`：只塗掉沒碰到圓心的色塊）對它們無效。

本功能要做到：

1. 產生大量帶有紅綠設定指針與紅綠箭頭的合成錶頭，用來測試。
2. 找指針前排除設定指針，不把它們當成指針。
3. 指針尖端被蓋住時，用圓心與指針仍看得見的部分（靠近軸心的一段、尾端）推估指針角度，再換算讀值。
4. 指針的頭尾分不清楚時，算出兩個可能的讀值（指針方向與相反方向），讓使用者自己選。

## 2. 目標

- 每種做法在辨識過程中，照片上依序出現：讀到的數字、錶盤範圍、圓心、刻度起訖點、紅綠設定指針、指針尖端與指針線、讀值。
- 提供至少 60 張自動產生、答案已知的紅綠設定指針遮蔽測試圖，同時存成 PNG，可匯入模擬器或手機。
- 在這組測試圖上，「互相檢查」做法的讀值（含推估）誤差在全刻度 3% 以內的比例至少 80%。
- 頭尾分不清楚而給出兩個候選讀值時，其中一個誤差在 3% 以內的比例至少 90%。
- 既有的合成遮擋測試與 11 張參考照片的結果不變差。

## 3. 名詞

- **設定指針**：從圓心伸出的紅色或綠色細長指針，表示上限或下限。不是讀值用的指針。
- **紅綠箭頭貼紙**：貼在錶面或玻璃上、沒有碰到圓心的紅綠箭頭。現有 `LimitMarks` 已處理。
- **推估讀值**：指針尖端看不見時，由圓心和指針看得見的部分推算出的讀值。一律標為「信心：低」並註明「推估」。
- **頭尾不明**：指針兩端看起來都像尖端（例如尾端又粗又長，或尖端被遮住），無法確定哪一端指著讀值。此時給出兩個候選讀值：指針方向與其相反方向（+180°）各換算一個。
- **辨識過程（trace）**：辨識時各階段產生的位置資料，供畫面標示用。
- **Typecheck**：`export DEVELOPER_DIR=/Applications/Xcode_27_1.app/Contents/Developer; xcodebuild build -project AnalogGaugeReader_Gaugelens.xcodeproj -scheme AnalogGaugeReader_Gaugelens -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/glr-app` 成功。
- **Tests pass**：`cd Packages/GaugeKit && xcodebuild test -scheme GaugeKit -destination 'platform=macOS' -derivedDataPath /tmp/glr-debug` 顯示 `** TEST SUCCEEDED **`。
- **模擬器驗證**：iOS App 沒有瀏覽器，以 UI 測試在模擬器截圖取代 dev-browser（做法見第 7 節）。

## 4. 使用者故事

### US-001：產生帶有紅綠設定指針的合成錶頭
**描述：** 身為開發者，我要能產生帶有紅綠設定指針與箭頭、答案已知的錶頭影像，才能測試遮蔽情況。

**驗收條件：**
- [ ] `GaugeParameters`（`GaugeFixtures`）新增 `setpointHands: [SetpointHand]`，每根有：顏色（紅／綠）、指向的數值、長度（0.3–1.0 個錶盤半徑）、寬度（0.01–0.06 個錶盤半徑）、尖端形狀（細尖／三角箭頭）
- [ ] `GaugeParameters` 新增 `limitArrows: [LimitArrow]`，畫出沒有碰到圓心的紅綠箭頭貼紙，大小 0.1–0.5 個錶盤半徑
- [ ] 設定指針畫在黑色指針之上，從圓心出發，與 `reference/analog_with_arrow_note.png` 相似
- [ ] `GaugeParameters` 新增指針樣式 `needleStyle`：既有樣式，以及「粗尾」樣式：尾端是又粗又長的三角形（約 0.4 半徑），尖端細長，如 `analog_with_arrow_note.png`（該圖細長、指向 0 附近的左下端是尖端）
- [ ] 新增 `GaugeTestSet.setpointHands`：固定亂數種子、至少 60 張，涵蓋：設定指針遠離指針、緊貼指針（±3% 全刻度）、蓋住指針尖端、粗細與長短各種組合、同時有箭頭貼紙，其中至少 15 張使用「粗尾」指針
- [ ] 沒有設定指針與箭頭的既有圖片，像素與現在完全相同（有測試比對既有一張圖）
- [ ] Typecheck passes
- [ ] Tests pass

### US-002：匯出測試圖並量測各做法
**描述：** 身為開發者，我要把測試圖存成 PNG 並一次量測所有做法，才能看到改善前後的差異。

**驗收條件：**
- [ ] 設定環境變數 `TEST_RUNNER_GAUGE_SETPOINT_OUTPUT=<資料夾>` 時，測試把 `GaugeTestSet.setpointHands` 的每張圖存成 PNG，並寫出 `answers.csv`（檔名、正確讀值、單位、指針角度）
- [ ] 產生的 PNG 與 `answers.csv` 放進專案的 `TestImages/setpoint-hands/`，並提交，供匯入模擬器或手機相簿
- [ ] 設定 `TEST_RUNNER_GAUGE_SETPOINT_REPORT=1` 時，量測三種做法在這組圖上的結果，印出每張圖的讀值或失敗原因，以及每種做法的「誤差 3% 以內」張數
- [ ] 未設定這兩個環境變數時，測試略過，不拖慢一般測試
- [ ] 在 `progress.txt` 記錄這次量測的基準數字（改善前）
- [ ] Typecheck passes
- [ ] Tests pass

### US-003：辨識過程資料（trace）
**描述：** 身為開發者，我要讓辨識的每個階段回報它找到的位置，畫面才能畫出來。

**驗收條件：**
- [ ] `GaugeCore` 新增 `RecognitionEvent`（`Sendable`），所有座標都用正規化影像座標（`NormalizedPoint`、`NormalizedRect`）。事件包括：
  - `numbers([TracedNumber])`：每個讀到的數字的值、方框，以及是否被刻度採用
  - `dialArea(NormalizedRect, crop: NormalizedRect?)`：錶盤範圍，以及重新辨識數字時的裁切範圍
  - `center(NormalizedPoint, source)`：圓心，來源為刻度數字或模型
  - `scaleEnds(start:end:)`：刻度起點與終點
  - `setpointHands([TracedHand])`：設定指針的顏色與角度
  - `needle(pivot:tip:angle:confidence:isEstimated:)`：指針軸心、尖端、角度、信心、是否為推估
  - `value(MethodOutcome)`：讀值
- [ ] `GaugeReadingPipeline.read(_:onEvent:)` 與 `PrintedScaleReader` 以 `@Sendable (RecognitionEvent) -> Void` 回報事件，依發生順序送出；不傳時行為與現在相同
- [ ] `NeedleDetection` 新增可選的 `pivot`、`tip`（正規化座標），`NeedleModel` 與 `CheckedNeedle` 都要填
- [ ] 測試：用一張合成錶頭跑完整流程，事件順序正確，圓心與指針尖端的座標和正確答案相差不超過 0.05 個錶盤半徑
- [ ] Typecheck passes
- [ ] Tests pass

### US-004：比較模型保存每種做法的過程
**描述：** 身為使用者，我要在辨識進行中就看到每種做法目前找到什麼。

**驗收條件：**
- [ ] `GaugeReadingMethod.read` 增加事件回報參數，`NeedleModelMethod` 把 pipeline 的事件轉送出去
- [ ] `MethodComparisonModel` 新增 `traces: [String: [RecognitionEvent]]`，在主執行緒依序累加；重新辨識時清空
- [ ] 取消辨識後不再加入新事件
- [ ] 測試：用假的 method 送出三個事件，`traces` 依序含這三個；取消後送出的事件不會出現
- [ ] Typecheck passes
- [ ] Tests pass

### US-005：在照片上即時畫出辨識過程
**描述：** 身為使用者，我要在每種做法的結果卡片上看到標示過的照片，才能判斷是哪一段失敗。

**驗收條件：**
- [ ] 每張結果卡片上方顯示該做法的照片縮圖（寬度與卡片同寬），並疊上標示；事件一到就畫上，不必等做完
- [ ] 標示樣式：
  - 被採用的數字：藍色框加數值；沒被採用的數字：灰色虛線框
  - 錶盤範圍：白色細框；裁切範圍：白色虛線框
  - 圓心：黃色實心圓點
  - 刻度起點與終點：紫色圓點，標「起」「終」
  - 設定指針：沿其方向畫紅色或綠色虛線
  - 指針：從軸心到尖端的橘色實線，尖端畫橘色圓點；推估的指針改用橘色虛線，標「推估」
- [ ] 卡片下方有圖例，說明每種顏色的意義
- [ ] 點縮圖可全螢幕放大檢視標示（可縮放）
- [ ] 照片長寬比不同時，標示位置仍與照片對齊（以 aspect-fit 換算座標）
- [ ] Typecheck passes
- [ ] 模擬器驗證：用 `TestImages/setpoint-hands/` 其中一張跑三種做法，截圖可看到圓心、數字框、指針線與設定指針虛線

### US-006：辨認並排除紅綠設定指針
**描述：** 身為使用者，我要讓程式不把紅綠設定指針當成指針。

**驗收條件：**
- [ ] `GaugeCore` 新增 `SetpointHands.find(in:center:radius:)`：找出從圓心向外、飽和紅色或綠色的細長線條，回傳每根的顏色、角度與長度
- [ ] 只有在以下任一情況才判定為設定指針，以免把紅色讀值指針排除：
  - 同時找到紅色與綠色各一根；或
  - 只找到一根有色線，但在其他方向另有明顯的深色指針（`NeedleLine` 對比高於設定值）
- [ ] 判定為設定指針後，找指針前把它們的有色像素塗成周圍錶面顏色（沿用 `LimitMarks` 的塗法），並把它們的角度傳給後續的推估（US-007）
- [ ] 回報 `setpointHands` 事件
- [ ] 測試：
  - 紅綠設定指針各一根的合成圖，兩根都被找到，角度誤差 3° 以內，塗掉後該處不再是紅或綠
  - 只有一根紅色讀值指針、沒有其他指針的合成圖，不被當成設定指針
- [ ] 在 `GaugeTestSet.setpointHands` 上，三種做法誤把設定指針當指針（讀值等於設定指針的值 ±3%）的張數比 US-002 基準少一半以上
- [ ] Typecheck passes
- [ ] Tests pass

### US-007：指針尖端被遮住時推估讀值
**描述：** 身為使用者，指針尖端被設定指針蓋住時，我仍要得到一個推估讀值。

**驗收條件：**
- [ ] `GaugeCore` 新增 `NeedleEstimate.angle(in:center:radius:excluding:)`：
  - 在塗掉設定指針後的影像上，每 1° 計算一次從圓心出發的深色線對比（`NeedleLine.contrast`），分兩段：靠近軸心（0.1–0.4 半徑）與外圈（0.4–0.95 半徑）
  - 排除設定指針角度 ±4° 以外的方向才列入候選
  - 指針線通過圓心，尾端在角度 +180° 的方向；尖端側被遮住時，由尾端方向加 180° 得到尖端角度
  - 尖端與尾端的分辨：外圈對比較高、伸得較遠的一側是尖端；兩側都看不到外圈時，採用模型給的方向中較接近的一側
  - 回傳角度、信心（0–1），以及 `isTipCertain`：兩側外圈對比相差不到 1.5 倍，或兩側外圈都看不到時為 `false`
- [ ] 以下情況改用推估：模型找不到指針、模型信心低於 0.1，或模型的指針角度落在設定指針角度 ±4° 內（可能把設定指針當成指針）
- [ ] 推估得到的讀值為 `MethodOutcome.value`，`confidence: .low`，`caveat` 為新的原因 `.needleEstimated`
- [ ] 回報 `needle(..., isEstimated: true)` 事件
- [ ] 測試：在 `GaugeTestSet.setpointHands` 中「蓋住指針尖端」的圖上，推估讀值誤差在全刻度 3% 以內的至少 80%
- [ ] Typecheck passes
- [ ] Tests pass

### US-008：頭尾不明時給出兩個候選讀值
**描述：** 身為使用者，程式分不清指針頭尾時，我要看到兩個可能的讀值，自己選對的那個。

**驗收條件：**
- [ ] `MethodOutcome.value` 新增 `alternative: Alternative?`，內容為另一個候選的讀值、指針角度（原角度 +180°）與它是否落在刻度範圍內
- [ ] 以下情況給出候選：`NeedleEstimate` 回傳 `isTipCertain == false`；或 `CheckedNeedle` 的兩個模型方向相差 180° ± 25°，且兩側外圈對比相差不到 1.5 倍
- [ ] 另一個方向落在刻度缺口（刻度範圍外超過 5% 全刻度）時不給候選，因為指針不會指在那裡
- [ ] 有候選時信心一律為低，`caveat` 為 `.needleEstimated` 或新的 `.tipUncertain`
- [ ] 回報兩個 `needle` 事件，分別標記候選 A、B
- [ ] 測試：
  - 粗尾指針的合成圖中，有給候選的圖裡，兩個值之一誤差在 3% 以內的至少 90%
  - 頭尾清楚的合成圖（既有樣式、尖端沒被遮住）不給候選的至少 90%
- [ ] Typecheck passes
- [ ] Tests pass

### US-009：畫面讓使用者選擇候選讀值
**描述：** 身為使用者，我要能在兩個候選讀值中點選正確的一個。

**驗收條件：**
- [ ] 有候選時，卡片顯示兩個按鈕「A：<讀值>」「B：<讀值>」與說明「指針頭尾不易分辨，請選擇指針尖端所指的讀值」；預設選 A（程式認為較可能的那個）
- [ ] 照片上兩個候選方向各畫一條橘色虛線，尖端標「A」「B」；被選的那條改為實線
- [ ] 點選後，卡片的大字讀值改為所選的值，並註明「使用者選擇」；重新辨識時恢復預設
- [ ] Typecheck passes
- [ ] 模擬器驗證：用一張粗尾指針的測試圖，截圖可見 A／B 兩個按鈕與兩條虛線；點 B 後大字讀值改變、B 線變實線

### US-010：畫面顯示推估讀值
**描述：** 身為使用者，我要清楚知道讀值是推估出來的。

**驗收條件：**
- [ ] `caveat == .needleEstimated` 時，讀值後面加「（推估）」，並顯示「指針尖端被遮住，依圓心與指針看得見的部分推估」
- [ ] 橘色提示：「若可以，請從其他角度拍，讓指針尖端露出來」
- [ ] 照片上的推估指針以虛線顯示（US-005 已定義樣式）
- [ ] Typecheck passes
- [ ] 模擬器驗證：用一張指針尖端被蓋住的測試圖，截圖可看到「（推估）」與虛線指針

### US-011：量測結果與文件
**描述：** 身為開發者，我要知道改善了多少，並讓後續的人知道怎麼使用。

**驗收條件：**
- [ ] 以 US-002 的量測重新跑 `GaugeTestSet.setpointHands`，在 README 列出三種做法改善前後的「誤差 3% 以內」張數，以及給出候選的張數與「其中一個正確」的張數
- [ ] 重跑既有 30 張合成遮擋測試與 `reference/` 11 張照片（若存在），結果不比改善前差；有變差的項目要列出並說明
- [ ] README 說明：辨識過程標示的顏色意義、設定指針的處理方式、推估的方法與限制、如何產生與匯入 `TestImages/setpoint-hands/`
- [ ] Typecheck passes
- [ ] Tests pass

## 5. 功能需求

- FR-1：合成錶頭必須能畫出從圓心出發的紅色、綠色設定指針，以及不碰圓心的紅綠箭頭貼紙，大小、粗細、位置可設定。
- FR-2：必須有一組固定、至少 60 張、答案已知的設定指針測試圖，並以 PNG 與 `answers.csv` 提交到 `TestImages/setpoint-hands/`。
- FR-3：辨識流程必須依序回報：讀到的數字、錶盤範圍與裁切範圍、圓心、刻度起訖點、設定指針、指針（軸心、尖端、是否推估）、讀值。
- FR-4：每種做法的結果卡片必須在辨識進行中即時畫出已回報的標示，座標與照片對齊。
- FR-5：系統必須辨認紅綠設定指針，並在找指針前排除它們；只有一根紅色線且沒有其他指針時，不得排除。
- FR-6：指針尖端被遮住、模型找不到指針或找到的是設定指針時，系統必須以圓心與指針看得見的部分推估角度並換算讀值。
- FR-7：推估讀值必須標為「信心：低」並註明「推估」，照片上以虛線顯示推估的指針。
- FR-8：指針頭尾無法確定時，系統必須給出兩個候選讀值（相差 180° 的兩個方向），在照片上標出 A、B，並讓使用者點選；刻度缺口內的方向不列為候選。
- FR-9：所有新增的影像處理都在裝置上執行，不需要網路，不加入新的模型或外部套件。

## 6. 不做的事

- 不讀出紅綠設定指針代表的上下限數值，也不判斷讀值是否在範圍內（之後可另外做）。
- 不訓練或加入新的 AI 模型。
- 不改動原本 `AnalogGaugeReader` 專案。
- 不提供手動拖拉修正圓心或指針的功能。
- 不保存或分享標示過的照片。
- 不記住使用者在 A／B 之間的選擇，也不用它來調整判斷。

## 7. 設計與技術考量

- **專案**：`/Users/red/Documents/SourceCode/ios_project/demo/AnalogGaugeReader_Gaugelens`。純邏輯放在 `Packages/GaugeKit/Sources/GaugeCore`（不可匯入 SwiftUI／UIKit），測試用 Swift Testing；合成圖放在 `GaugeFixtures`。
- **現有元件**：
  - `GaugeReadingPipeline`、`PrintedScaleReader`（含 `CircularScale.around` 的模型圓心後備）
  - `NeedleModel`、`CheckedNeedle`、`NeedleLine.contrast`
  - `LimitMarks` 與 `IgnoringLimitMarks`、`NeedleModelMethod.guess(from:)`
  - `MethodComparisonModel`、`ComparisonView`
- **座標**：`radius` 是影像**寬度**的比例；角度用 `GaugeAngle`（0° 在 12 點鐘方向，順時針）。事件一律用正規化座標，畫面再換算。
- **效能**：辨識過程的回報不能讓每種做法慢超過 0.2 秒。`NeedleEstimate` 在 3072 像素照片上要在 0.3 秒內完成（先縮到長邊 512 像素再算）。
- **模擬器驗證**：沒有點擊工具。在 /tmp 用 `xcodegen` 建一個空的主程式加 UI 測試 target，以 `XCUIApplication(bundleIdentifier: "com.hyerdesign.seven.dash.AnalogGaugeReader-Gaugelens")` 操作，用 `XCUIScreen.main.screenshot()` 存截圖。模擬器用 `xcrun simctl create "tmp" "iPhone 17" com.apple.CoreSimulator.SimRuntime.iOS-27-0` 建立，用 `simctl addmedia` 放入測試圖，用完刪除。
- **量測**：Core ML 模型在 Mac 上連續跑數分鐘，gaugelens 曾出現一次 Neural Engine 逾時（`e5rt`）；量測時若出現，記錄下來並重跑該張。
- **授權**：`TestImages/` 只放程式產生的圖片，不放網路照片。

## 8. 成功指標

- `GaugeTestSet.setpointHands` 上，「互相檢查」誤差 3% 以內（含推估）至少 80%。
- 「蓋住指針尖端」的圖，推估讀值誤差 3% 以內至少 80%。
- 給出兩個候選時，其中一個正確（3% 以內）至少 90%；頭尾清楚的圖誤給候選不超過 10%。
- 誤把設定指針當成指針的張數，比改善前少一半以上。
- 既有 30 張合成遮擋測試與 11 張參考照片，沒有任何一種做法變差。

## 9. 待確認問題

- 已確認：`reference/analog_with_arrow_note.png` 的尖端是細長、指向 0 附近的左下端。頭尾可能分不清楚，因此給兩個候選讓使用者選（US-008、US-009）。
- 實際錶頭的設定指針是否都是一紅一綠？是否有只裝一根、或兩根同色的情況？
- 推估讀值的誤差門檻 3% 是否合適，或需要更嚴格？
