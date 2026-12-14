# Vision Pro 版：操作流程規格與測試計畫

狀態：第 2 版（已依 pi 審查修訂），待第二份審查。iPhone 版行為不變（見「F12 iPhone 不退步」）。

## 背景與已知問題

同一個 App 同時支援 iPhone 與 Vision Pro（`project.yml` 的 `supportedDestinations: [iOS, visionOS]`）。目前 Vision Pro 版：

- 字幕做成影片的字幕軌（`SubtitleTrack.swift`），視窗與全螢幕都只有一個字幕，已實機驗過。
- 點影片會開一個只放影片的「播放器視窗」，主視窗用 `.overlay` 把整個網頁蓋上控制畫面（標題、書籤、備註、段落）。
- **實機回報的錯誤**：按播放器視窗的系統關閉鈕，或主視窗控制畫面左上角的往下箭頭，只有影片消失，回不到原本在看的網頁（接著看、課程頁等）。
- 設計缺口：控制畫面蓋住整個網頁，看影片時沒辦法逛課架、換片。

## 設計決定（第 2 版，依 pi 審查 B1–B3、M1–M11 修訂）

1. **主視窗永遠看得到網頁。** 有影片在播時，主視窗變成左右兩欄：左邊網頁（原樣可操作，右下浮動鈕只在左欄內），右邊「播放控制欄」（420pt，可捲動）。沒有影片時網頁佔滿。主視窗最小寬度 900pt；不再用蓋住整頁的 overlay。
2. **播放器視窗只有一個，只放影片**（系統播放器＋2× 標示＋錯誤訊息），黑底，預設 1280×720。
3. **三種生命週期分開管理**（解 B1、B3）：
   - **播放工作階段**（session）：`PlayerHub` 持有 `session = (generation, videoID, model, startTask)`。影片的啟動工作（`model.start()`）由 hub 建立與取消，**不掛在任何視窗的 `.task` 上**；`.video`、`.controls` 兩種畫面只顯示、不啟動、不停止。`.all`（iPhone）維持現在的 `.task { start }` 與 `onDisappear { stop }`，一行都不改。
   - **播放器視窗**：每開一個新視窗就給一個新的視窗值（`UUID().uuidString`），hub 記住 `liveWindow`（目前那個視窗的值）。`openWindow(id: "player", value: 新值)`。
   - **畫面**：`.id(session.generation)`，不是 `.id(PlayRequest)`。
4. **播放器視窗自己管自己的去留**（解 B2、M2、M3）：視窗根節點（穩定的容器，不隨換片重建）在 `onAppear` 與 hub 狀態變化時比對：自己的值 ≠ `hub.liveWindow` → 用自己環境裡的 `dismissWindow()` 把自己關掉。這同時處理：控制欄按關閉、系統還原出來的孤兒視窗（App 重開後 hub 是空的）、舊視窗晚到的事件。根節點 `onDisappear` → `hub.windowGone(myValue)`：只有 `myValue == hub.liveWindow` 且 `!model.nativeFullScreen` 才結束工作階段；值不同（舊視窗）一律忽略。
5. **關閉一律走 `hub.close()`**：取消啟動工作、`model.stop()`（照現有規則送最後進度）、session = nil、`liveWindow = nil`（播放器視窗看到後自己關）、`closedCount += 1`。冪等。
6. **換片**：同一支（比 `videoID`，不比時間點）→ 只把播放器視窗叫到前面（`openWindow` 同一個值）。不同支 → 舊 session 停掉，新 session（generation + 1），沿用 `liveWindow`；沒有 `liveWindow` 才開新視窗。
7. **網頁重新整理**：主視窗 `.task(id: hub.closedCount)` 等 1.5 秒，**若這時沒有 session** 才重新整理（換片或又開影片就不整理；task 被下一次取代時自動取消）。
8. **回前景同步**（M6）：visionOS 在 App 層用 `scenePhase`（整個 App 的前景狀態）觸發 `ProgressSync.flush()`、`NotesSync.flush()`，不依賴主視窗存在。
9. **主視窗找回來**（M1）：主視窗 `WindowGroup(id: "main")`。播放器視窗左下角加一個小鈕「課架」（visionOS 的 ornament），按了 `openWindow(id: "main")`。F6 列為模擬器必測。
10. **播放失敗看得到**（M7）：`PlayerModel` 監看 `currentItem.status == .failed` 與播放途中失敗，設 `model.error`。播放器視窗與控制欄都顯示錯誤文字；關閉流程照 F5。這條 iPhone 也受益（只多顯示錯誤，不改其他行為）。

## 操作流程（做了什麼 → 應該看到什麼）

### F1 第一次打開
- 沒設過伺服器 → 主視窗顯示伺服器設定畫面；輸入網址按「連線」→ 主視窗顯示課架首頁網頁。沒有播放器視窗。

### F2 開影片
- 在網頁點任一影片（首頁「接著看」、課程頁、搜尋結果）→
  - 開出播放器視窗（或把已開的叫到前面），從上次進度開始播，有字幕軌。
  - 主視窗右邊出現播放控制欄：關閉鈕、標題、課程名、下載鈕、書籤、備註、段落／備註分頁。左邊網頁仍在原頁、可操作。
- 從「已下載」清單點影片 → 同上（清單收起）。

### F3 播放中操作
- 控制欄點段落 → 播放器跳到該段開頭，段落清單標出目前段。
- 按「書籤」→ 在目前時間點記一筆書籤，出現提示，可復原。
- 按「備註」→ 影片暫停，開備註編輯；存檔後在備註分頁看得到，時間點正確。
- 點備註的時間 → 播放器跳到那裡。
- 控制欄下載鈕 → 照 iPhone 版流程（確認容量 → 下載 → 進度 → 可取消／刪除）。
- 播放器視窗捏住影片 0.4 秒 → 2 倍速，上方出現「2×」；放開回原速、標示消失。
- 播放器視窗按系統全螢幕 → 全螢幕播放、字幕照常；退出後回播放器視窗，控制欄還在、影片沒停。

### F4 換片
- 播放中在左邊網頁點另一支影片 → 舊影片進度送出；同一個播放器視窗換新影片從其進度開始；控制欄換成新影片；不會有兩個播放器視窗、不會有兩個聲音。
- 點同一支正在播的影片（不管網頁帶的時間點）→ 不重新載入，只把播放器視窗叫到前面。
- 快速連點 A → B → A、影片還在載入時換片：最後只剩一個工作階段在播最後點的那支，只有一個聲音。

### F5 關閉（三個入口，結果相同）
- (a) 控制欄的關閉鈕；(b) 播放器視窗的系統關閉鈕；(c) 播放器視窗被系統收掉（例如使用者把它關掉）。
- 結果：影片停、聲音停；符合現有回報條件時送出最後進度（沒送成的留在待送佇列）；播放器視窗不見；主視窗控制欄消失、網頁佔滿並停在原本那一頁；約 1.5 秒後若仍沒有影片在播，網頁重新整理（進度同步成功的話「接著看」是新的）。
- 之後再點影片 → 照 F2 重新開出播放器視窗。
- 關閉後**立刻**點另一支影片（舊視窗還在關的動畫中）→ 新影片照常開出新視窗；舊視窗晚到的消失事件不可把新影片關掉。
- 播放器在系統全螢幕時，視窗內容消失不算關閉；全螢幕中按關閉（若系統允許）→ 照 F5 結果。

### F6 主視窗被關掉、播放器視窗還開著
- 影片繼續播。主視窗關掉時不可停影片，也不可中斷正在載入的影片（啟動工作屬於 hub）。
- 按播放器視窗下方的「課架」小鈕 → 主視窗重新開出來，網頁回來，右邊控制欄也回來（hub 還有影片）。
- 從 App 圖示打開時系統可能只把播放器視窗叫到前面：這是系統行為，「課架」小鈕是保證的入口。

### F6b App 被系統結束後重開
- 系統可能把播放器視窗一起還原。hub 是空的 → 這個播放器視窗發現自己不是 `liveWindow`，自己關掉；不可留下黑窗。主視窗正常顯示網頁。

### F7 主視窗的其他功能在播放中照常
- 右下浮動鈕「已下載」「下載這門課」可開；開著時不影響播放。
- 網頁的「已下載」分頁 → 開 App 的已下載清單（同 iPhone）。

### F8 背景與回前景
- 主視窗或播放器視窗不在前面時，影片照常播（系統允許的範圍）；App 回前景時送出待送的進度與備註。用 App 層的 scenePhase，只剩播放器視窗時也要送。單一視窗失焦或進背景都不等於關閉。

### F9 離線
- 已下載的影片：沒網路也能從「已下載」清單開播，字幕軌照樣有（用下載的字幕檔）。

### F10 錯誤
- 影片資料載入失敗、影片檔播放失敗（`AVPlayerItem.status == .failed`）、播放途中失敗 → 控制欄與播放器視窗都顯示錯誤文字（例如「載入失敗：…」）；關閉流程照 F5。只剩播放器視窗時，播放器視窗的錯誤文字就是唯一說明。

### F11 不可出現的狀況（測試要檢查）
- 兩個播放器視窗。
- 影片停了但播放器視窗還在且全黑沒有任何說明（關閉後必須消失）。
- 控制欄還在但影片已停（關閉後必須一起消失）。
- 回不到網頁、網頁被蓋住。

### F12 iPhone 不退步
- iPhone 版維持現狀：點影片全螢幕蓋上播放畫面（影片＋控制），往下箭頭關閉回網頁並重新整理；打橫只剩影片；按住 2 倍速；段落標示與右側段落清單；字幕貼在影片上。`#if os(visionOS)` 以外的行為一律不改。

## 實作要點

- `CourseShelfApp.swift`（visionOS 部分全在 `#if os(visionOS)` 內）
  - `PlayerHub`（`@MainActor`、`ObservableObject`）：
    - `@Published session: Session?`（`generation`、`videoID`、`model`、`startTask`）、`@Published liveWindow: String?`、`@Published closedCount: Int`。
    - `play(_ req:, open: OpenWindowAction)`：同 `videoID` → 有 `liveWindow` 就 `open(id: "player", value: liveWindow)` 叫前景。不同 → 舊 session `startTask.cancel()`＋`model.stop()`；建新 session、`startTask = Task { await model.start() }`；`liveWindow` 為空就產新值再 `open`。
    - `close()`：冪等；取消啟動工作、`stop()`、`session = nil`、`liveWindow = nil`、`closedCount += 1`。
    - `windowGone(_ value:)`：`value == liveWindow` 且 session 不在系統全螢幕中 → `close()`；否則忽略。
  - `WindowGroup(id: "main")`：主視窗。visionOS 版面 `HStack(spacing: 0) { 左欄 ZStack(網頁＋浮動鈕); if let s = hub.session { 控制欄 PlayerScreen(model: s.model, role: .controls).id(s.generation).frame(width: 420) } }`，`.frame(minWidth: 900)`。拿掉 overlay 與 `PlayerHub.closed` 通知。`.task(id: hub.closedCount)` 處理 1.5 秒重新整理（第 7 條）。
  - `WindowGroup(id: "player", for: String.self)`：根節點 `PlayerWindowRoot(value:)`，內容 `if let s = hub.session { PlayerScreen(model: s.model, role: .video).id(s.generation) } else { Color.black }`，加 ornament「課架」鈕。根節點 `.onAppear` 與 `.onChange(of: hub.liveWindow)`：自己的值 ≠ `hub.liveWindow` → `dismissWindow()`。`.onDisappear` → `hub.windowGone(value)`。
  - App 層 `scenePhase`（visionOS）→ `.active` 時 flush 進度與備註。iPhone 的 `RootView` scenePhase 處理不動。
- `PlayerScreen.swift`
  - `Role` 維持 `.all / .video / .controls`。`.task { start }` 與 `onDisappear { stop }` 只在 `.all` 執行（`.video`、`.controls` 都不碰工作階段）。
  - `.controls` 版面適合 420pt 窄欄：標題列（關閉鈕呼叫 `PlayerHub.shared.close()`）、書籤備註鈕、錯誤訊息、分頁清單；不出現影片。
  - `.video` 版面：只有影片，黑底填滿；`model.error` 不為空時在影片上顯示錯誤文字。
- `PlayerModel.swift`：觀察 `player.currentItem?.status`，`.failed` 時設 `error`；`failedToPlayToEndTimeNotification` 也設 `error`（保留原有紀錄）。
- 測試用 `accessibilityIdentifier`：`shelf.web`、`player.controls`、`player.video`、`player.close`、`player.bookmark`、`player.note`、`player.tabs.parts`、`player.tabs.notes`、`player.title`（控制欄標題）、`part.row.<n>`（段落列，目前段加 `.isSelected` trait）、`notes.count`（備註分頁的筆數文字）、`player.openMain`（ornament 鈕）。
- 測試掛鉤：啟動環境變數 `UITEST_HOOKS=1` 時，播放器視窗多一顆隱形小鈕 `test.dismissPlayerWindow`，按了呼叫環境的 `dismissWindow()`（走真正的關窗，不直接呼叫 hub）。正式使用不會出現。

## 自動操作測試（XCUITest）

新增 UI 測試目標 `CourseShelfUITests`（`project.yml` 加 `bundle.ui-testing` 目標，`supportedDestinations: [iOS, visionOS]`，scheme `CourseShelf` 的 test action 包含它）。對本機示範課架 `http://127.0.0.1:8850`（範例課程：讀書會、講座、範例課程；`talk-opening`「範例講座：開場」有 3 個段落、字幕、3 筆備註）。

- 伺服器用啟動參數設定：`["-shelf.server", "http://127.0.0.1:8850"]`（跳過 F1；F1 另寫一個不帶參數、先清掉設定的測試）。啟動後先等 `shelf.web` 出現。
- **第 0 步（實作者必做）**：先寫一個暫時測試印出 `app.debugDescription`，確認 WKWebView 裡影片連結的實際元素類型與標籤、播放器視窗在階層裡怎麼找、系統關窗鈕找不找得到。依結果決定查詢寫法，並在回報中附上關鍵片段。
- 網頁元素一律限定在 `shelf.web` 底下找，必要時捲動，等 `isHittable` 再點。
- 判斷視窗：用「含有 `player.video` 的元素存在／消失」與「含有 `shelf.web` 的元素存在」判斷，不用 `app.windows.count`。
- 書籤測試先記下 `notes.count`，驗證加一；測完刪掉那筆，避免重跑累積。
- 每個測試在開片後、操作前、操作後各存一張截圖附件；失敗時附 `app.debugDescription`。

測試案例（visionOS）：
1. `testOpenVideo`：點影片 → `player.video` 出現、`player.controls` 出現、`player.title` 是該影片、網頁仍可點。
2. `testCloseFromControls`：按 `player.close` → `player.video` 與 `player.controls` 都消失、網頁仍在原頁。
3. `testCloseFromPlayerWindow`：用系統關窗鈕（找得到的話）或 `test.dismissPlayerWindow` → 同 2。報告寫明用了哪一種。
4. `testSwitchVideo`：在網頁點另一支 → `player.title` 換成新影片、`player.video` 只有一個。
5. `testCloseThenImmediatelyOpen`：按 `player.close` 後不等待，立刻點另一支 → 新影片的 `player.video` 與控制欄出現且 3 秒後仍在（B2 的回歸測試）。
6. `testPartsAndBookmark`：點 `part.row.1` → 該列有 selected trait；按書籤 → `notes.count` 加一。
7. `testMainWindowClosedPlayerSurvives`：開片後用掛鉤或系統方式關主視窗（做不到就寫明並列為人工驗收）→ `player.video` 仍在；按 `player.openMain` → `shelf.web` 與 `player.controls` 回來。

測試案例（iOS，確保不退步）：
8. `testPhoneOpenAndClose`：點影片 → `player.video`、`player.bookmark` 出現；按 `player.close` → 回網頁。
9. `testPhoneRotate`：開片後轉橫再轉直 → `player.video` 一直在、控制鈕回來。

人工驗收（模擬器做不到，交給實機）：捏住 2 倍速手感、系統全螢幕進出、真的聽有沒有兩個聲音、App 被系統結束後重開的還原（F6b）。

## 不做的事
- 不改伺服器、不改網頁。
- 不做沉浸式空間、3D、手勢以外的新互動。
- 不改 iPhone 版行為與版面。
