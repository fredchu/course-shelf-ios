# Vision Pro 版：操作流程規格與測試計畫

狀態：第 5 版定案（兩階段：先做簡單修正＋事件紀錄，實機紀錄回來再設計關窗邏輯）；待審查。第 4 版已實作並通過模擬器測試。iPhone 版行為不變（見「F12 iPhone 不退步」）。

## 背景與已知問題

同一個 App 同時支援 iPhone 與 Vision Pro（`project.yml` 的 `supportedDestinations: [iOS, visionOS]`）。目前 Vision Pro 版：

- 字幕做成影片的字幕軌（`SubtitleTrack.swift`），視窗與全螢幕都只有一個字幕，已實機驗過。
- 點影片會開一個只放影片的「播放器視窗」，主視窗用 `.overlay` 把整個網頁蓋上控制畫面（標題、書籤、備註、段落）。
- **實機回報的錯誤**：按播放器視窗的系統關閉鈕，或主視窗控制畫面左上角的往下箭頭，只有影片消失，回不到原本在看的網頁（接著看、課程頁等）。
- 設計缺口：控制畫面蓋住整個網頁，看影片時沒辦法逛課架、換片。

## 設計決定（第 3 版）

1. **主視窗永遠看得到網頁。** 有影片在播時，主視窗變成左右兩欄：左邊網頁（原樣可操作，右下浮動鈕只在左欄內），右邊「播放控制欄」（420pt；沿用現有 `VStack`＋下方 `List` 自己捲動，**不要**外包 `ScrollView`）。沒有影片時網頁佔滿。不再用蓋住整頁的 overlay。
   - visionOS 主視窗：`WindowGroup(id: "main", for: String.self) { … } defaultValue: { "main" }`，固定一個值，所以永遠只有一個主視窗；`.defaultSize(width: 1280, height: 800)`、`.windowResizability(.contentMinSize)`，根內容 `.frame(minWidth: 900, minHeight: 500)`（伺服器設定畫面不套最小寬度以外的限制）。以上全在 `#if os(visionOS)`；iPhone 的 `WindowGroup` 不動。
2. **播放器視窗只有一個，只放影片**（系統播放器＋2× 標示＋錯誤訊息），黑底，預設 1280×720。
3. **三種生命週期分開管理**（解 B1、B3）：
   - **播放工作階段**（session）：`PlayerHub` 持有 `session = (generation, videoID, model, startTask)`。影片的啟動工作（`model.start()`）由 hub 建立與取消，**不掛在任何視窗的 `.task` 上**；`.video`、`.controls` 兩種畫面只顯示、不啟動、不停止。`.all`（iPhone）維持現在的 `.task { start }` 與 `onDisappear { stop }`，一行都不改。
   - **播放器視窗**：每開一個新視窗就給一個新的視窗值（`UUID().uuidString`），hub 記住 `liveWindow`（目前那個視窗的值）。`openWindow(id: "player", value: 新值)`。
   - **畫面**：`.id(session.generation)`，不是 `.id(PlayRequest)`。
4. **播放器視窗自己管自己的去留**：
   - 「活視窗」的定義：`value != nil && value == hub.liveWindow`。`value` 為 `nil` 一律不是活視窗。
   - **只有活視窗才顯示影片**：`if 是活視窗, let s = hub.session { PlayerScreen(model: s.model, role: .video).id(s.generation) } else { Color.black }`。舊視窗在關閉動畫中、還原出來的孤兒視窗，都不會接上新影片，所以同一個 `AVPlayer` 永遠只掛在一個播放畫面上。
   - 根節點 `.onAppear`、`.onChange(of: hub.liveWindow)`、`.onChange(of: hub.mainWindowCount)`：不是活視窗 → 若 `hub.mainWindowCount > 0` 就 `dismissWindow()` 關自己；若 `== 0`（只剩這個視窗）先 `openWindow(id: "main", value: "main")` 並**等** `mainWindowCount` 變成大於 0（由上面的 onChange 觸發），再確認自己仍不是活視窗才關。`mainWindowCount` 是 `@Published`。
   - 根節點 `.onDisappear` → `hub.windowGone(value, force: false)`；只有活視窗且不在系統全螢幕中才結束工作階段。
   - **全螢幕中被關**：根節點用一個小 `UIViewRepresentable` 讀到自己的 `windowScene.session.persistentIdentifier`，活視窗時記到 `hub.playerSessionID`。`AppDelegate.application(_:didDiscardSceneSessions:)` 裡若包含 `hub.playerSessionID` → `hub.windowGone(liveWindow, force: true)`。只認「session 被丟棄」，**不用** `didDisconnectNotification`（背景時系統也會斷線，那不是關閉）。這條無法在模擬器自動測，列人工驗收。
5. **關閉一律走 `hub.close()`**：開頭 `guard session != nil || liveWindow != nil else { return }`（冪等，不會重複加 `closedCount`）；取消啟動工作、`model.stop()`（照現有規則送最後進度）、`session = nil`、`liveWindow = nil`（播放器視窗看到後自己關）、`closedCount += 1`。
6. **換片**：
   - 同一支且沒有錯誤（`session.videoID == req.id && session.model.error == nil`，不比時間點）→ 不重建。
   - 其他情況（不同支，或同一支但上次失敗要重試）→ 舊 session 取消啟動工作並 `stop()`，建新 session（generation + 1）。
   - 兩種情況都**一律**呼叫 `openWindow(id: "player", value: target)`，`target` = `liveWindow`，沒有就產新 UUID 並設成 `liveWindow`。同一個值的視窗系統會叫到前面，不會開第二個。
7. **網頁重新整理**：`RootView` 記 `@State handledCloseCount`（初值為出現當下的 `hub.closedCount`）。`.task(id: hub.closedCount)`：`closedCount == handledCloseCount` 直接結束（不會在剛打開時亂整理）；否則等 1.5 秒，更新 `handledCloseCount`，確認沒被取消且 `hub.session == nil` 才重新整理。
8. **回前景同步**：visionOS 在 App 層用 `scenePhase`（整個 App 的前景狀態）觸發 `ProgressSync.flush()`、`NotesSync.flush()`；`RootView` 原本的 scenePhase 處理包進 `#if !os(visionOS)`，避免重複。
9. **主視窗找回來**：播放器視窗的 ornament（視窗下方的附加列）放一顆「課架」鈕（`player.openMain`），按了 `openWindow(id: "main", value: "main")`：主視窗開著就叫到前面，關了就重建。`hub.mainWindowCount` 由主視窗根節點 `onAppear`／`onDisappear` 加減。
10. **播放失敗看得到**：`PlayerModel` 觀察 `currentItem.status`，`.failed` 時設 `error`；`failedToPlayToEndTimeNotification` 綁 `object: 目前的 item`、`.receive(on: .main)`、`guard !stopped` 後設 `error`。播放器視窗與控制欄都顯示錯誤文字。iPhone 也受益（只多顯示錯誤）。
11. **快速換片不打架**：`PlayerModel.start()` 每個 `await` 之後都 `guard !stopped else { return }`；`Task.isCancelled` 的檢查**只在 visionOS**（`#if os(visionOS)`）加，因為 iPhone 的 `.task` 在進系統全螢幕時會被取消，加了會讓 iPhone 卡在啟動一半；`catch` 在已停止或已取消時不設錯誤；seek 完成回呼與 `updateNowPlaying()` 也先檢查 `!stopped`；`stop()` 清掉 `nowPlayingBase`。這些對 iPhone 只有防呆作用。
12. **更換伺服器**：`CourseShelfApp` 的 `server` 改變時（visionOS）先 `PlayerHub.shared.close()`。

## 第 5 版定案：兩階段（12-14，取代下面兩節草稿）

### 為什麼改
- 三輪審查（agy F1–F9、pi F10–F17、agy M1–M4）每輪都找到新的中等以上問題。「scene 帳本」設計越補越複雜。
- 根本原因：設計建立在**沒驗證過的前提**上（實機關窗時系統會發哪些通知、順序如何）。模擬器測不到，論壇說法也互相矛盾。
- Apple 不支援在 Vision Pro 實機上跑介面自動測試。實機這段只能靠人操作，所以要讓 App 自己記錄實際發生的事。
- 做法：**第一階段**只做簡單、確定的修正，加上「事件紀錄」。Fred 照清單在實機操作一次，主 session 把紀錄抓回來自動檢查。**第二階段**再依實機紀錄的事實，決定關窗邏輯要不要加強。
- 下面「第 5 版修正」「第 5 版補充」兩節保留當歷史；有衝突以本節為準。`SceneBook` 帳本、`WindowFate`、`reconcileDisconnected` **都不做**。

### 第一階段要做的事（全部只在 visionOS，iPhone 零變動）

**A. 事件紀錄（行車紀錄器）**
- 新檔 `CourseShelf/EventLog.swift`：`enum EventLog { static func log(_ event: String, _ detail: String = "") }`。
  - 寫到 App 資料夾的 `Documents/vision-events.log`，一行一筆：`本地時間(時:分:秒.毫秒)\t事件\t細節`。
  - 寫檔在一個專用的序列佇列做，不卡畫面。每次 App 啟動先寫一行 `launch`，帶版本與編譯時間。
  - 檔案超過 2 MB 時，把舊檔改名成 `vision-events.old.log`（覆蓋舊的），再開新檔。
- 要記的事件（事件名用英文代號，方便程式檢查；細節放 sessionID 前 6 碼、視窗值前 6 碼）：
  - 每個 scene：`sceneConnect`、`sceneActivate`、`sceneDeactivate`、`sceneBackground`、`sceneForeground`、`sceneDisconnect`。在 `PlayerHub` 的初始化監聽 `UIScene` 的這六個通知。細節要帶：sessionID、這個 scene 是主視窗或播放器（看 `session.configuration`／根視圖無法判斷時寫 `?`）、當下所有 scene 的 `activationState` 清單。
  - `discardSessions`（`didDiscardSceneSessions`，帶所有 sessionID）。
  - 主視窗：`mainAppear`、`mainDisappear`（帶 `mainWindowCount`）。
  - 播放器視窗：`playerAppear`、`playerDisappear`（帶視窗值、是否活視窗）、`playerDecide`（`reconcileWindow` 的決定：`stay`／`dismissSelf`／`openMain`）。
  - `PlayerHub`：`play`（影片 id、視窗值、generation）、`close`（呼叫來源，用參數 `reason: String` 帶入）、`windowGone`（視窗值、force、有沒有真的關）。
  - `PlayerModel`：`modelStart`、`modelStop`、`rate`（每次 `rate` 或 `defaultRate` 改變，帶兩個值）、`fullScreenBegin`、`fullScreenEnd`。
  - 使用者按鈕：`tapClose`（控制欄關閉）、`tapSpeed2x`（帶按之前的 `rate/defaultRate`）、`tapDownload`、`tapOpenMain`（播放器附加列的「課架」鈕）、`mark`（見下）。
  - `sceneBind`（審查 M2）：主視窗與**每個**播放器視窗（含非活視窗）都放一個 reader，拿到自己的 scene 時記一筆 `sceneBind`，帶 sessionID、角色（`main`／`player`）、視窗值。同一個 reader 同一個 sessionID 只記一次。這樣斷線通知能對回是哪個視窗。
- `PlayerHub.shared` 在 visionOS 的 `CourseShelfApp.init()` 主動建立（`_ = PlayerHub.shared`），才不會漏掉最早的 scene 通知。
- **步驟記號鈕**：只在 Debug 編譯（`#if DEBUG`）出現，識別碼 `debug.mark`，**兩個地方都放、共用同一個序號**（存在 `PlayerHub`）：
  - 主視窗右下（測試鈕那一區）。
  - 播放器視窗的附加列，放在「課架」鈕旁邊（主視窗關掉時也按得到）。
  - 按一下寫一行 `mark`（帶序號）並把序號加 1，按鈕上顯示下一個序號。Fred 每做完清單的一步就按一次，紀錄就能按步驟切開。
- **抓回電腦的工具** `~/bin/vision-events-pull <新資料夾>`（主 session 自己寫，不派工）：用 `xcrun devicectl device copy from --domain-type appDataContainer` 把兩個紀錄檔抓下來，再印出每個 `mark` 之間的事件摘要。
- **自動檢查腳本** `scripts/check-vision-events.py`（主 session 寫）：讀紀錄，依實機清單逐步檢查，印出「第 N 步：通過／不通過＋原因」。

**B. 播放器視窗不還原（取代 R2 的大部分修法）**
- 播放器的 `WindowGroup` 加 `.restorationBehavior(.disabled)`。App 重開時不會還原舊播放器視窗，殘留視窗的來源少掉一大半。主視窗維持原本的還原行為。

**C. 主視窗不再被叫回來（R2＋R6）**
- `PlayerHub` 新增 `mainEverAppeared: Bool`（主視窗 `onAppear` 時設 true，不再改回 false）。
- `PlayerWindowRoot.reconcileWindow()` 改成：
  - 活視窗 → 不動。
  - 不是活視窗，而且 `hub.mainWindowCount > 0` **或** `hub.mainEverAppeared` → `dismissWindow()` 關自己。
  - 不是活視窗，主視窗從沒出現過（App 剛啟動、只還原出播放器）→ 照舊開主視窗。
- 意思是：**使用者自己關掉主視窗之後，任何播放器視窗都不准把它叫回來。**
- 加 `.onChange(of: hub.mainEverAppeared)` 觸發重新判斷。
- 關自己之後 1 秒，如果這個視圖還在畫面上（`onDisappear` 沒來），記一筆 `dismissNoEffect`，再呼叫 `UIApplication.shared.requestSceneSessionDestruction(那個 session, options: nil)`。
  - 呼叫 `dismissWindow()` 的當下先記住自己的 sessionID（由 reader 取得，不限活視窗）。
  - 1 秒後動手前重新確認（審查 M1）：這個 sessionID 的 scene 還在 `connectedScenes` 裡；這個視窗仍不是活視窗；這個 sessionID 不等於 `hub.playerSessionID`。任一條不符就取消，記 `dismissRescueSkip`。

**D. 關閉條關播放器（R1，簡單版）**
- `PlayerHub` 監聽 `UIScene.didDisconnectNotification`，在主執行緒同步處理：
  - 斷線的 scene 的 sessionID 等於 `hub.playerSessionID`，**而且**當下有其他 scene 在前景（`foregroundActive` 或 `foregroundInactive`）→ `windowGone(liveWindow, force: false)`，`close` 的 reason 寫 `disconnect`。
  - 其他情況只記錄，不動作。
- **12-14 紀錄修正**（模擬器事件紀錄第一次使用就抓到）：
  - Vision Pro 上影片一載入，系統就報 `fullScreenBegin`，之後從不報 `fullScreenEnd`（30 次播放都一樣）。所以 `nativeFullScreen` 永遠是 true，上面 `force: false` 的關閉永遠被「全螢幕中不關」擋掉（紀錄：`sceneDisconnect role=player` 後 `windowGone force=false closed=false`）。
  - 模擬器看不出來，是因為緊接著來的 `discardSessions` 用 `force: true` 關掉了；實機上這個通知不一定馬上來，這就是 R1 聲音繼續播的原因。
  - 每次播放還會多連上一個角色不明的 scene，推測是系統播放器自己的畫面，所以「有其他前景 scene」不能當成「主視窗在前景」。
  - 改法：`PlayerHub.mainSessions` 記主視窗的 sessionID（主視窗 reader 登記、斷線移除）。播放器斷線當下，有**主視窗**在前景 → `windowGone(liveWindow, force: true, reason: "disconnect")`；主視窗不在前景就不關。
- 已知沒處理的情況（第二階段看紀錄再決定）：主視窗也在背景時關播放器、全螢幕中關閉、播放器是最後一個視窗。這三種都要在實機清單裡操作一次，看紀錄實際發生了什麼。

**E. 全螢幕標題（R3，簡化版）**
- ShelfCore 新增純函式 `PlayerTitles.make(videoTitle:courseTitle:parts:partIndex:) -> (title: String, subtitle: String?)`：
  - 副標題：`partIndex` 有效 → 「n. 段落標題」（n 從 1 開始）；否則課程名稱不空 → 課程名稱；否則 nil。
- `PlayerModel`（visionOS）新增 `applyExternalMetadata(to item: AVPlayerItem)`：
  - 用 `AVMutableMetadataItem`，識別碼 `.commonIdentifierTitle`、`.iTunesMetadataTrackSubTitle`，`extendedLanguageTag = "und"`，整個陣列重給。
- 時機：
  1. `start()` 裡，在 `replaceCurrentItem` 之前，對剛建好的 item 套一次（明確傳入 item）。
  2. `partIndex` 每次改變時，對 `player.currentItem` 再套一次（`partIndex` 的 `didSet` 內，`#if os(visionOS)`）。

**F. 速度（R4）**
- 系統播放器的速度選單**已經有了**（`PlayerScreen.swift` 的 `pvc.speeds`，0.75×～3×），不動。
- 控制欄（書籤、備註那一列）加「2×」鈕，識別碼 `player.speed2x`：
  - `PlayerModel` 新增 `@Published speed: Float`，在 `init` 用 KVO 觀察 `player.defaultRate`（`[.initial, .new]`）更新。
  - 按鈕：`speed == 2` 時呈選取狀態，加 `.isSelected` trait。
  - 按下呼叫 `toggleSpeed2x()`：`defaultRate == 2` → 設 1，否則設 2。正在播（`rate > 0`）時同時設 `rate`；暫停時只改 `defaultRate`。
- visionOS 拿掉影片上的捏住 2 倍速手勢（`makeHold()` 不加到 visionOS）與「2× ▶▶」標示，因為系統播放器接管後收不到。

**G. 下載鈕圖示（R5）**
- visionOS 的 `downloadButton` 四種狀態：圖示與進度圈一律 `Theme.ink`，進度圈底圈 `Theme.ink.opacity(0.3)`。
- 下載鈕加固定識別碼 `player.download`，測試靠它找，不靠「下載」這個字（確認彈窗也有「下載」）。

### 第一階段的模擬器測試
- **測試一律靜音**（12-14 Fred 要求：示範片的測試音在 Mac 上一直「嘟」）：`ShelfUITestCase` 啟動時帶 `UITEST_MUTE=1`；App 在 `UITEST_HOOKS=1` 且 `UITEST_MUTE=1` 時，`PlayerModel` 建立的 `AVPlayer` 一律 `isMuted = true`（iPhone、visionOS 都適用，只影響測試）。
- 單元測試（`swift test`，ShelfCore）：`PlayerTitles` 四種情況。既有 25 個要過。
- visionOS 介面測試：
  - 既有 9 個＋`testMainWindowClosedStaysClosed`＋`testStrayPlayerAfterMainClosed`（第 4 版會失敗，修好要過）。
  - `testStrayPlayerAfterMainClosed` 補強（審查 M4）：
    - `UITEST_REOPEN_MAIN` 改成帶秒數（`"3"`、`"12"`），舊測試 `testMainWindowClosedPlayerSurvives` 改用 `"3"`。
    - 這個測試同時設 `UITEST_REOPEN_MAIN=12`。前 8 秒主視窗不可出現；第 12 秒由測試掛鉤叫回主視窗後，讀主視窗測試標籤 `test.strayAppear`（`PlayerHub` 裡非活視窗 `onAppear` 的累計次數）必須 ≥ 1，`test.sceneCount` 必須是 2（主視窗＋原播放器，殘留的已關掉），標題仍是原影片。
  - `testSpeedToggle`：先等主視窗測試標籤 `test.rate`（`TimelineView` 每 0.5 秒更新，內容 `rate/defaultRate`）顯示 `rate > 0` → 記下按鈕選取狀態 → 按 → 等 `defaultRate` 與 `rate` 都變成目標值（原本不是 2 就變 2，是 2 就變 1）、選取狀態相反 → 再按 → 回到另一端。
  - `testDownloadShowsState`：按 `player.download`（等它可按）→ 按確認彈窗的「下載」（`app.alerts.buttons`）→ 等 `player.download` 的標籤變「已下載」→ 停 2 秒給主 session 截圖 → 按它 → 確認刪除 → 標籤回到「下載」。
- iPhone 介面測試：既有 2 個要過。
- 主 session 截圖確認：已下載狀態的圖示看得見、控制欄 2× 鈕。

### 實機操作清單（Fred 做，約 10 分鐘）
- 每做完一步，按主視窗右下的「記號」。全部做完告訴主 session，主 session 抓紀錄自動檢查。
- Fred 只需要回報「做完了」，以及有沒有哪一步做不到。
- 「記號」鈕在主視窗右下，也在播放器下方「課架」鈕旁邊；主視窗關著時按播放器那顆。
1. 從主畫面點課架圖示開 App（不要從電腦開）。按記號。
2. 點一支影片 → 等播放器出現在右邊並開始播。按記號。
3. 用播放器下方的系統關閉條關掉播放器。按記號。（R1：聲音要停）
4. 再點一支影片 → 等它開始播。按記號。
5. 用主視窗的叉叉關主視窗 → 等 10 秒 → 按播放器的記號。（R2＋R6：主視窗不可回來，影片繼續播）
6. 按播放器下方的「課架」叫回主視窗。按記號。
7. 主視窗叉叉再關一次 → 等 10 秒 → 按播放器的記號 → 按「課架」叫回來。（R6：第二次也不能自己回來）
8. 進全螢幕 → 看控制列有沒有影片標題和段落（R3，用眼睛看，回報有／沒有）→ 在全螢幕中直接關掉 → 按記號。（觀察用）
9. 再開一支影片，等它開始播 → 按控制欄的 2× → 按記號 → 再按一次 2× → 按記號。（R4）
10. 確認 2× 鈕是亮的（不亮就再按一次）→ 開系統播放器的「更多」→ 速度選 1.5× → 看 2× 鈕有沒有變不亮（R4，用眼睛看）→ 按記號。
11. 按下載 → 等下載完 → 看下載鈕的圖示（R5，用眼睛看）→ 按它刪除 → 按記號。
12. 長按主視窗叉叉，選「關閉課架 App」→ 從主畫面再開一次 → 等主視窗出現後再等 5 秒 → 按記號。（看有沒有殘留的播放器視窗跑出來）
- 自動檢查會看的（`check-vision-events.py`）；**缺少必要的事件一律判「沒驗到」，不判通過**：
  - 第 3 步：有 `sceneDisconnect`（播放器的 session），之後有 `close` 或 `modelStop`。
  - 第 5 步：有主視窗的 `sceneDisconnect` 或 `mainDisappear`（確定真的關了）；之後到記號前至少 10 秒，期間沒有 `mainAppear`、沒有 `playerDecide openMain`、沒有 `close`。
  - 第 6 步：有 `tapOpenMain`，之後有 `mainAppear`。
  - 第 7 步：同第 5 步，判斷範圍到記號為止（`tapOpenMain` 在記號之後）。
  - 第 9 步：每次 `tapSpeed2x` 依按之前的 `defaultRate` 算預期值（是 2 就變 1，否則變 2），之後 `rate` 與 `defaultRate` 都要變成預期值。
  - 第 12 步：有新的 `launch`、之後有 `mainAppear`，`mainAppear` 到記號至少 5 秒，期間沒有 `playerAppear`。
  - 全程沒有 `dismissNoEffect`；有的話記下來給第二階段。
  - 第 3、5、7、8 步期間，系統實際發了哪些 scene 通知，原樣列出給第二階段參考。

### 第二階段（看完紀錄再寫）
- 依紀錄決定：主視窗在背景時關播放器、全螢幕中關閉、最後一個視窗這三種情況要不要修、怎麼修。
- 用到的系統通知順序以紀錄為準，寫進規格當前提，再送審。

### 第二階段第 2 版（12-14 晚，依實機紀錄；併入 agy 審查，第 1 版見 git 5a50e9e）

Fred 回報：播影片時按影片上的叉叉，聲音還在；把影片和主視窗都關掉後，App 再也叫不出主視窗，要強制關閉。

**紀錄裡的事實**（`vision-events-pull` 22:42–22:53，共 3 次開 App，2 次強制關閉）：
- 影片一載入就有 `fullScreenBegin`；開始播放後 2–4 秒，系統多連一個自己的 scene（下稱「全螢幕 scene」）。
- 按影片上的系統叉叉＝`fullScreenEnd`，前後 2 秒內全螢幕 scene 斷線。共 5 次（22:48:22、22:48:49、22:49:57、22:50:05、22:50:45）；22:48:49 那次是先 `fullScreenEnd`、1.8 秒後才斷線，其餘是先斷線。
- 叉叉之後播放器視窗的 scene **沒有斷線**，還在前景。後 3 次叉叉當下正在播，之後聲音繼續（`rate` 沒變 0）。播放器只是從全螢幕退回視窗。
- 兩次強制關閉前都是同一個順序：開片 → 關主視窗（`mainDisappear mainWindowCount=0`，播放器 `stay`）→ 按叉叉 → 只剩一個播放器視窗。Vision Pro 的控制欄（關閉鈕、2×、下載）在主視窗裡，主視窗關了就沒有關閉鈕，只剩附加列的「課架」鈕。
- 兩次強制關閉前，剩下的播放器視窗都沒有 `sceneDisconnect`。本規格前面的調查也寫了：關掉「最後一個」視窗時系統只把 App 收到背景，跟摘下頭顯分不出來。
- App 退到背景（22:47:59、22:53:33 全部 `sceneBackground`）沒有 `fullScreenEnd`。兩次換片都發生在叉叉之後，**紀錄裡沒有「全螢幕中直接換片」**，這個情況要實機補驗。
- 已關掉的舊播放器視窗（22:50:14 斷線並 `discardSessions` 的 `D542E3`）之後沒收到 `playerDisappear`，換片、關主視窗時仍跑 `reconcileWindow`（`dismissSelf`、`dismissRescueSkip`）。
- 第 4 個記號之後 Fred 沒再按記號，12 步清單沒做完。

**改法**（只在 visionOS，全部包在 `#if os(visionOS)`；iPhone 的 `nativeFullScreen`、`closePanel()` 不動）：

- V1 系統叉叉＝關播放器。
  - `willEndFullScreenPresentation` 的 `coordinator.animate` 完成時，先記 `EventLog.log("fullScreenEndDone", "cancelled=\(context.isCancelled)")`。
  - 再呼叫 `finishFullScreenEnd(cancelled:)`：`guard !cancelled, let model = self.model, PlayerHub.shared.session?.model === model` 才 `PlayerHub.shared.close(reason: "fullScreenX")`。`model` 是 weak，要先 `guard let`，不可寫成兩邊都可能是 nil 的比較。
  - 關閉後跟按關閉鈕一樣：停片、主視窗收回控制欄、播放器視窗自己關掉。
- V2 叉叉時主視窗不在，就叫回主視窗，等主視窗出現後播放器才關自己。
  - `PlayerHub` 加 `reopenMainFor: String?`。`close(reason:)` 只有在 `reason == "fullScreenX"` 且主視窗不在時，把它設成被關的那個 `liveWindow`（在清空 `liveWindow` 之前記下）；其他原因一律設成 nil。
  - 「主視窗不在」＝`mainWindowCount == 0` 或已連線的 scene 裡沒有任何 `mainSessions` 的 scene（兩者任一）。
  - `PlayerWindowRoot.reconcileWindow` 最前面加一支：不是活視窗、`value == hub.reopenMainFor`、主視窗不在 → 只呼叫一次 `openWindow(id: "main", value: "main")`（用 `binding` 上的旗標防重複），**這時不 `dismissWindow()`**。主視窗 `onAppear` 讓 `mainWindowCount` 變 1，既有的 `.onChange(of: hub.mainWindowCount)` 再跑 `reconcileWindow`，落到原本的 `dismissSelf` 關掉自己。
  - 已關掉的舊視窗 `value` 不等於 `reopenMainFor`，照舊走原本的路，不會搶走叫回主視窗這件事。
  - 清空 `reopenMainFor` 的時機：`play(_:)` 第一行（在同片早退之前）、主視窗 `onAppear`、其他原因的 `close`。
  - 單獨關主視窗、殘留的舊播放器視窗出現，都**不**叫回主視窗（R2、`testMainWindowClosedStaysClosed`、`testStrayPlayerAfterMainClosed` 照舊）。
- 第 1 版的 V3（主視窗不在時用視窗列關播放器＝停片）**拿掉**：系統對「關最後一個視窗」不發斷線，跟摘下頭顯分不出來，做了會誤停背景播放。主視窗關掉後，要停片就按叉叉（V1＋V2 會把主視窗帶回來）或按附加列「課架」。
- V5 事件紀錄小修：`sceneEvent` 的 `role` 在 `mainSessions` 含這個 scene 時寫 `main`；`didDiscardSceneSessions` 同時把丟棄的 session 從 `mainSessions` 移除。

**風險與取捨**：
- 叉叉從「退回視窗」改成「關掉影片」。退回視窗那個樣子沒有控制欄（控制欄在主視窗），留著沒用處，Fred 的期待也是關掉。
- ⚠️ 還沒驗證：全螢幕中直接換片、全螢幕中再點同一支片，會不會先發 `fullScreenEnd` 而被 V1 關掉。V1 只關「現在這支」的 `model`；換片時舊畫面的 `model` 已不是現任，不會關。同片重點沿用同一個 `model`，若系統因此退出全螢幕會被關掉——列入實機清單，看 `fullScreenEndDone` 紀錄再決定。
- 主視窗關掉後，用視窗列關掉播放器視窗，聲音仍會在背景繼續（第 1 版 V3 拿掉的代價）。

**測試**（visionOS 模擬器；系統叉叉在模擬器按不到，改由測試通知直接叫實際播放畫面的 `finishFullScreenEnd(cancelled: false)`）：
- 測試通知 `PlayerHub.uiTestSystemClose`：播放畫面的 coordinator 收到後（只在 `UITEST_HOOKS=1`）呼叫 `finishFullScreenEnd(cancelled: false)`。觸發方式兩種：主視窗的測試鈕 `test.systemClose`；或啟動環境變數 `UITEST_SYSTEM_CLOSE_AFTER_MAIN_CLOSE=<秒>`，主視窗關掉指定秒數後由播放器視窗發通知（比照 `UITEST_REOPEN_MAIN`，因為主視窗關了就沒有測試鈕）。
- 新 `testSystemCloseStopsPlayer`：開片 → `test.systemClose` → 影片數 0、播放器視窗數 0、主視窗還在、控制欄收回。
- 新 `testSystemCloseWithMainClosedReopensMain`：先開片、用控制欄關閉一次（留下已關的舊視窗）→ 再開片 → 關主視窗 → 等掛鉤觸發 → 主視窗回來且只有 1 個（網頁數 1）、播放器視窗數 0、影片數 0、控制欄不在。
- 「停片」要有直接證據：主視窗加隱藏標籤 `test.lastCloseReason`（只在測試模式），斷言是 `fullScreenX`。
- 單元測試（若 `PlayerHub` 能在單元測試建起來；不能就寫明略過原因）：`cancelled == true` 不關、`model` 不是現任不關、`reopenMainFor` 只在 `fullScreenX`＋主視窗不在時設定、`play` 會清掉它。
- 既有 visionOS 全部測試、iPhone 測試、單元測試照跑，全過才裝機。
- 實機請 Fred 驗（每件做完按一次記號）：①主視窗開著，按叉叉 → 聲音停、播放器視窗關；②先關主視窗再按叉叉 → 聲音停、主視窗自己回來；③全螢幕播放中，從主視窗點另一支影片 → 新片正常播、沒被關；④全螢幕播放中，再點同一支影片 → 看會不會被關（記錄現象，不算失敗）。
- **實機結果（12-15 00:27–00:46，`030eda7`）**：①通過（叉叉當下 `close reason=fullScreenX`、`modelStop`，0.3 秒內播放器斷線）。②通過（`reopenMain` → 0.05 秒後 `mainAppear` → 0.2 秒後播放器斷線，沒有卡死）。③④**做不到**：Fred 回報全螢幕時看不到主視窗，所以「全螢幕中換片」不會發生，V1 的「同片重點被誤關」風險也跟著不存在。
  - 6 次 `fullScreenEnd` 都是 `cancelled=false` 並關掉影片。3 次是全螢幕 scene 先斷線（同一毫秒內），3 次是 `fullScreenEnd` 先、0.5–1 秒後全螢幕 scene 才斷線；全螢幕時只能看到影片，兩種都視為使用者離開全螢幕。
  - 已關掉的舊播放器視窗會一直累積，每次 `liveWindow` 變動都各跑一次 `dismissSelf`／`dismissRescueSkip`（最多看到 6 個）。目前沒有造成錯誤，只是紀錄變吵。

## 第 5 版修正（12-14 實機回報）

Fred 在 Vision Pro 實機照人工驗收清單測過。結果：開片、控制欄關閉、換片、全螢幕單一字幕、全螢幕關閉回網頁、播放器開在右邊，都正常。以下四項要修。第 2 版草稿經 agy 審查（4 blocker、3 major、2 minor），已全部採納改寫。

### R1 用系統關閉條關播放器視窗：影片不見，聲音繼續播
- **現象**：按播放器視窗下方系統的關閉條 → 視窗消失，但聲音繼續播，控制欄還在。
- **原因**（模擬器實測＋Apple 論壇）：
  - visionOS 關掉 App 的「非最後一個」視窗時，系統只切斷（disconnect）那個 scene。SwiftUI 不一定呼叫 `onDisappear`；`didDiscardSceneSessions` 也不一定立刻來，可能要等下次啟動。
  - 設計決定 4 只靠這兩條，所以 `hub.close()` 沒被呼叫。
  - 關掉「最後一個」視窗時，系統是把 App 收到背景，跟視窗離開視線約 61 秒被收到背景分不出來。
  - 參考：[論壇 839789](https://developer.apple.com/forums/thread/839789)、[論壇 747382](https://developer.apple.com/forums/thread/747382)、[Apple 文件：多 scene 的視窗生命週期](https://developer.apple.com/documentation/visionos/handling-the-window-life-cycle-with-multiple-scenes)。
- **修法**（修改設計決定 4 的「不用 didDisconnectNotification」；依 agy 審查 F1、F2、F3、F5 改寫）：
  - **scene 帳本**：新增純邏輯 `SceneBook`（放在 ShelfCore，可單元測試），由 `PlayerHub` 持有，取代單一的 `playerSessionID`：
    - `players: [sessionID: windowValue]`：每個播放器視窗都記，不只活視窗。`PlayerSceneReader` 在 `didMoveToWindow`、`updateUIView` 寫入「自己 scene 的 `session.persistentIdentifier` → 自己的視窗值」。
    - `mains: Set<sessionID>`：主視窗根節點放同類的 `MainSceneReader`（小 `UIViewRepresentable`）寫入。
    - `hub.mainWindowCount` 改成 `mains.count`（`@Published`），不再靠 `onAppear`／`onDisappear` 加減。主視窗 `onDisappear` 時也移除自己的 sessionID（集合重複移除沒關係）。
    - `hasConnectedLivePlayer(liveWindow:)`：`liveWindow != nil` 且 `players` 的值裡有它。
  - **斷線處理**：`PlayerHub` 用 `NotificationCenter.addObserver(forName: UIScene.didDisconnectNotification, object: nil, queue: nil)`。通知在主執行緒送出，處理器裡用 `MainActor.assumeIsolated` 同步處理，不另外切 `Task`，以免晚一拍：
    1. sessionID 在 `mains` → 移除。
    2. sessionID 在 `players` → 移除並取出**它自己的**視窗值 `v`。斷線當下 App 還有其他 scene 是前景（`foregroundActive` 或 `foregroundInactive`）時，才呼叫 `hub.windowGone(v, force: false)`。都不在前景，代表整個 App 進背景，不關，保住背景續播（F8）。
    3. 傳的是斷線 scene 自己的 `v`，不是 `hub.liveWindow`。舊視窗晚到的斷線因為 `isLive(v)` 是 false，不會關掉新影片。
  - **`didDiscardSceneSessions`**：同樣查帳本，用每個 session 自己的視窗值呼叫 `windowGone(v, force: true)`，再從帳本移除。
  - **全螢幕中關閉**（F5）：`force: false` 讓全螢幕中的斷線被忽略。另外在 `PlayerScreen` 的 `willEndFullScreenPresentation` 結束回呼裡，若 `hub.liveWindow != nil` 但 `hasConnectedLivePlayer` 是 false（活視窗已不在），就呼叫 `hub.close()`。實機要驗：全螢幕中直接關閉，聲音要停。
- **接受的限制**：播放器是 App 最後一個視窗時（主視窗已關），按關閉條等於 App 進背景，聲音會繼續播。這跟視窗離開視線時一樣，App 分不出來。要停就用系統的播放控制，或先叫回主視窗再關。列入人工驗收說明。

### R2 關掉主視窗、什麼都不按，主視窗自己又跳出來
- **現象**：播放中關掉主視窗 → 影片繼續播（正確），但主視窗自己又跳出來。
- **原因**：
  - 程式裡只有一個地方會自動開主視窗：「不是活視窗的播放器視窗」發現 `mainWindowCount == 0`，就先開主視窗（設計決定 4，原本是為 F6b 只剩孤兒視窗的情況）。
  - 模擬器乾淨狀態重現不出來，新測試 `testMainWindowClosedStaysClosed` 通過。所以實機上應該有殘留的舊播放器視窗。
  - 殘留最可能由 R1 造成：被關掉的視窗沒走 `close()`，或系統還原了舊版本留下的視窗。
- **修法**（依 agy 審查 F3、F6 改寫）：不是活視窗時，
  - **自己已不在任何連線中的 scene 上**（`PlayerSceneReader` 回報 `window?.windowScene` 為 nil，或自己的 sessionID 已不在帳本 `players`）→ 什麼都不做，絕不開主視窗。這擋住「已被關掉、但畫面還沒銷毀的幽靈視窗」之後又把主視窗叫出來。
  - `hub.mainWindowCount > 0`（帳本裡真的有主視窗）**或** `hasConnectedLivePlayer` → 直接 `dismissWindow()` 關自己。
  - 都沒有（只剩自己）→ 照舊先開主視窗，等 `mainWindowCount > 0` 再關自己（F6b 不變）。
  - 觸發點：`.onAppear`、`.onChange(of: hub.liveWindow)`、`.onChange(of: hub.mainWindowCount)`，外加帳本變化（`hub` 發布一個帳本版本號 `sceneBookVersion`，`.onChange` 它）。

### R3 全螢幕的系統控制列沒有影片與章節標題
- **修法**（只在 visionOS；依 agy 審查 F7、F8 改寫）：
  - **文字規則**放在 ShelfCore 的純函式 `PlayerTitles.make(videoTitle:courseTitle:parts:partIndex:) -> (title: String, subtitle: String?)`，可單元測試：
    - 標題＝影片標題。
    - 副標題：`partIndex` 有效 → 「\(n+1). 段落標題」，跟段落清單一樣，例如「2. 重點」。否則課程名稱不空 → 課程名稱。否則 nil。
  - `PlayerModel`（`#if os(visionOS)` 內 `import AVKit`）新增 `applyExternalMetadata()`：
    - 用 `AVMutableMetadataItem`，`identifier` 分別是 `.commonIdentifierTitle`、`.iTunesMetadataTrackSubTitle`，`value` 是字串，**`extendedLanguageTag = "und"`**（沒設的話系統可能不顯示）。
    - 每次都重給整個陣列 `item.externalMetadata = [...]`。
    - 開頭 `guard !stopped, let item = player.currentItem`。
  - **時機**：
    - `start()`：先算出續播目標時間 `target`，設 `partIndex = Parts.index(at: target, in: parts)`，在 `replaceCurrentItem` 之前對拿到的 item 套用。這裡統一處理，字幕軌項目、沒字幕、合成失敗退回原影片，三條路都經過這裡，不在 `SubtitleTrack` 另外設。
    - `partIndex` 每次真的改變時都套用。三個來源都要接：`tick()`、`seek` 完成回呼（暫停中點段落、點備註、回前景跳位）、`start()`。
  - iPhone 不動（F12）：所有新程式包在 `#if os(visionOS)`。
- 系統的章節清單（`navigationMarkerGroups`）在 visionOS SDK 找不到，不做。

### R4 「捏住 2 倍速」在 Vision Pro 沒作用
- **現象**：Fred 重測，眼睛看影片、捏住 1 秒以上，影片沒有任何反應。系統播放器接管了整個視窗，我們加在影片上的按住手勢收不到。
- **Fred 決定**：兩個都做。
  1. **系統速度選單**：`AVPlayerViewController.speeds` 設成 1×、1.25×、1.5×、2×（`AVPlaybackSpeed(rate:localizedName:)`）。系統「更多」選單裡就能選。
  2. **控制欄「2×」切換鈕**：放在書籤、備註那一列，識別碼 `player.speed2x`。按一下變 2 倍速，再按一下回 1 倍速。是 2 倍速時按鈕呈選取狀態，加 `.isSelected` trait。
- **同步方式**：
  - 兩邊都改 `AVPlayer.defaultRate`（系統選單的 `selectedSpeed` 會跟它自動同步）。正在播時，同時把 `rate` 設成一樣的值。
  - `PlayerModel` 新增 `@Published speed: Float`，由觀察 `player.defaultRate` 更新。按鈕狀態看 `speed == 2`，所以從系統選單選 2× 時，按鈕也會亮。
  - 播放、暫停後再播都用 `defaultRate`：把 `player.play()` 維持原樣（iOS 16、visionOS 起 `play()` 會用 `defaultRate`）。
- visionOS 拿掉影片上的按住 2 倍速手勢與「2×」標示，因為收不到。iPhone 不動（F12）。

### 第 5 版新增測試
- `testMainWindowClosedStaysClosed`（R2，已寫好並通過）：關主視窗後等 8 秒，主視窗不可自己回來，影片要繼續播。
- **單元測試（ShelfCore，`swift test`）**：
  - `SceneBook`：登記主視窗、播放器；播放器斷線且有其他前景 scene → 回傳「關閉視窗值 v」；沒有其他前景 scene → 不關；舊視窗值斷線不影響新的活視窗（`isLive` 由呼叫端判斷，帳本要回傳斷線 scene 自己的值）；主視窗斷線讓主視窗數減 1；重複斷線、未登記的 sessionID 都安全；`hasConnectedLivePlayer` 的真假。
  - `PlayerTitles.make`：有段落、段落索引越界或 nil 退回課程名、課程名空字串回 nil、格式「2. 重點」。
- **`testStrayPlayerAfterMainClosed`**（R2，取代原本設計的 `testStrayPlayerWindowClosesItself`；依 agy F4）：
  - 新增啟動參數 `UITEST_STRAY_AFTER_MAIN_CLOSE=1`（只在 `UITEST_HOOKS=1` 時有效）。主視窗關掉後 1 秒，活的播放器視窗呼叫 `openWindow(id: "player", value: 新 UUID)`，開出一個不是活視窗的播放器視窗。
  - 測試流程：開片 → 按 `test.dismissMainWindow` → 等 8 秒 → 主視窗不可回來（`webCount == 0`），影片仍是 1 支。
  - 第 4 版程式上這條必定失敗（幽靈視窗會開主視窗），修好才會過。
  - 已完成（12-14）：啟動參數與測試都寫好了。在第 4 版程式上跑，**確實失敗**（「殘留的播放器視窗把主視窗叫回來了」），等於在模擬器重現 Fred 實機的 R2。
- **防假陽性**：主視窗加測試專用標籤 `test.strayDismissCount`。`PlayerHub` 在「非活視窗因 R2 規則關掉自己」時加 1。
- **`testSpeedToggle`**（R4）：開片 → 按 `player.speed2x` → 按鈕變選取 → 再按 → 取消選取。（系統選單的同步列人工驗收。）
- R1：模擬器按不到系統關閉條，邏輯由 `SceneBook` 單元測試涵蓋，實際關閉列人工驗收。
- R3：系統控制列的文字不測（第 0 步發現影片載入後視窗內容被接管），文字規則由 `PlayerTitles` 單元測試涵蓋，顯示列人工驗收。
- 回歸：第 4 版全部 9 個 visionOS 測試、2 個 iPhone 測試、ShelfCore 既有 25 個單元測試都要過。

## 第 5 版補充：第 2 輪審查（pi，F10–F17）與 R5

**這一節覆蓋上面 R1–R4 與測試裡對應的條目**；有衝突時以這一節為準。

### 帳本生命週期（F10、F11、F12）
- `SceneBook` 分三種狀態：
  - `connectedPlayers: [sessionID: windowValue]`
  - `disconnectedPlayers: [sessionID: (windowValue, generation)]`：已斷線、還沒被丟棄
  - `mains: Set<sessionID>`
  - 斷線時從 connected 移到 disconnected，**不刪**。`didDiscardSceneSessions` 才真的刪。同一個 sessionID 重新連線，就從 disconnected 移回 connected。
- **登記條件**（F12）：`PlayerSceneReader`、`MainSceneReader` 寫入前，確認自己的 scene 在 `UIApplication.shared.connectedScenes` 裡，且 `activationState != .unattached`。不符合就不寫，所以已斷線的舊畫面不會把自己登記回去。
- **只在真的有變動時**，才把 `sceneBookVersion` 加 1 並發布，避免 `updateUIView → 發布 → updateUIView` 一直循環。
- **統一收斂函式** `hub.reconcileDisconnected()`：
  - 條件全部成立才呼叫 `close()`：
    1. `liveWindow != nil`。
    2. `liveWindow` 在 disconnected 裡，且不在 connected 裡。
    3. 登記時的 `generation == session.generation`（同一個播放世代）。
    4. 目前不在系統全螢幕中。
    5. 有任一 scene 在前景。
  - 呼叫時機：
    - 斷線通知處理完。
    - 任一 scene 進前景：`UIScene.didActivateNotification`、`UIScene.willEnterForegroundNotification`。
    - 全螢幕結束或取消進入全螢幕的回呼。
- 上面 R1 的「斷線當下有其他前景 scene 才 `windowGone`」改成：斷線 → 帳本更新 → 呼叫 `reconcileDisconnected()`。
- 這樣，主視窗在背景時關掉播放器（F10）：當下不關，主視窗回前景時收斂關閉。全螢幕中斷線（F11）：結束全螢幕時才收斂，而且會核對播放世代，不會關到新影片。
- `didDiscardSceneSessions`：對丟棄的 session 查 disconnected 或 connected 拿到自己的視窗值，`windowGone(v, force: true)`，再從帳本刪除。
- 上面 R1「全螢幕結束時若活視窗不在就 `close()`」那一條**刪除**，由 `reconcileDisconnected()` 取代。

### R2 去留判斷做成純函式（F12、F15）
- ShelfCore 新增 `WindowFate.decide(isLive:selfConnected:mainCount:hasConnectedLivePlayer:) -> .stay / .dismissSelf / .openMainThenWait / .doNothing`：
  - 活視窗 → `.stay`
  - 自己沒連線（幽靈）→ `.doNothing`
  - `mainCount > 0` 或 `hasConnectedLivePlayer` → `.dismissSelf`
  - 其他 → `.openMainThenWait`（F6b）
- `PlayerWindowRoot.reconcileWindow()` 只呼叫它，再照結果行動。`selfConnected` 由自己的 sessionID 在不在 `connectedPlayers` 決定。

### R3 metadata（F13、F16）
- `applyExternalMetadata(to item: AVPlayerItem)`：明確傳入 item。`start()` 對剛建立的 item **無條件**套用一次（不管 `partIndex` 有沒有變），之後 tick／seek 才用 `player.currentItem`。
- 所有段落更新共用 `syncPart(at time:)`：算段落 → 有變才更新 `partIndex` 並套 metadata。
- 呼叫點：
  - `tick()`。
  - 自訂 `seek` 完成回呼。
  - `start()` 的初始 seek 完成後，用實際 `currentTime` 再算一次。
  - `AVPlayerItem.timeJumpedNotification`（綁目前 item、主執行緒、`guard !stopped`）。這條接住系統進度條的拖曳。

### R4 速度（F14、F17）
- **系統速度選單已經存在**：`PlayerScreen.swift:443`，0.75×～3× 共 8 個，iPhone 與 Vision Pro 共用。不改選項，所以舊的保存速度（例如 1.75×）都對得上。
- visionOS 拿掉 `speedApplied` 那段初始化（`selectedSpeed` 本來就跟 `defaultRate` 自動同步），由 `start()` 還原保存速度到 `defaultRate`。
- `PlayerModel.speed` 用 KVO 觀察 `defaultRate`，`options: [.initial, .new]`，所以新影片一開就有正確初值。
- `toggleSpeed2x()`：`defaultRate == 2` 就設回 1，否則設 2。正在播（`rate > 0`）時同時設 `rate`；暫停、播完時只改 `defaultRate`，不自行開播。
- 主視窗測試專用標籤 `test.rate`，內容「rate/defaultRate」，給測試讀實際速度。
- `testSpeedToggle` 依初始狀態驗證：
  1. 讀 `test.rate` 與按鈕選取狀態。
  2. 按一次 → 選取狀態相反，`defaultRate` 變成 2（原本不是 2 時）或 1（原本是 2 時）。播放中時 `rate` 也一樣。
  3. 再按一次 → 回到原狀。

### R2 測試改寫（F15）
- `UITEST_REOPEN_MAIN` 改成帶秒數，例如 `"3"`、`"12"`；舊值 `"1"` 不再用。現有的 `testMainWindowClosedPlayerSurvives` 改用 `"3"`。
- `testStrayPlayerAfterMainClosed` 同時設 `UITEST_STRAY_AFTER_MAIN_CLOSE=1` 與 `UITEST_REOPEN_MAIN=12`：
  1. 開片 → 關主視窗 → 前 8 秒主視窗不可出現。
  2. 第 12 秒由測試開關叫回主視窗後，讀主視窗測試專用標籤 `test.strayLog`，必須記錄到 stray 有登記、有走 `.dismissSelf`、有斷線。
  3. `test.sceneCount == 2`，也就是主視窗加原本的播放器，stray 已經不在。
  4. 標題仍是原影片。
- `PlayerHub` 內記 `strayLog`（測試用，`UITEST_HOOKS=1` 才記）。
- 幽靈分支、F6b 分支：由 `WindowFate` 單元測試涵蓋。

### R5 下載完成後，控制欄的下載鈕看不到圖示（12-14 Fred 補充回報）
- **現象**：在影片頁下載完單集後，控制欄的下載鈕空白；按下去會問要不要刪除（這個行為正確）。
- **原因**：visionOS 的按鈕預設有底色，這個 App 的主色是黃色，所以按鈕是黃底。已下載的打勾圖示用 `Theme.tint`（黃色），黃底黃圖就看不見。下載中的進度圈也是 `Theme.tint`，失敗的重試圖示是 `Theme.warn`，對比都不夠。
- **修法**：visionOS 的 `downloadButton` 四種狀態，圖示與進度圈一律用 `Theme.ink`。下載中進度圈的底圈用 `Theme.ink.opacity(0.3)`。iPhone 不動。
- **測試** `testDownloadShowsState`（visionOS）：
  1. 開片 → 按下載鈕（`accessibilityLabel` 為「下載」）→ 確認。
  2. 等按鈕標籤變成「已下載」（示範片很小）。
  3. 按「已下載」→ 確認刪除 → 標籤回到「下載」，順便清掉下載，不影響其他測試。
  4. 主 session 在已下載狀態截圖，親眼確認圖示看得見。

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
- 點同一支正在播的影片（不管網頁帶的時間點）→ 不重新載入，只把播放器視窗叫到前面。上次載入失敗的話則重新載入。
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
- 系統可能把播放器視窗一起還原。hub 是空的 → 這個播放器視窗不是活視窗，不顯示影片並自己關掉；不可留下黑窗。若系統沒有一起還原主視窗，播放器視窗先開出主視窗再關自己，App 至少剩主視窗（網頁）。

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
    - `@Published session: Session?`（`generation`、`videoID`、`model`、`startTask`）、`@Published liveWindow: String?`、`@Published closedCount: Int`、`mainWindowCount: Int`。
    - `play(_ req:) -> String`：照設計決定 6，回傳要開的視窗值，呼叫端（主視窗或已下載清單所在的主視窗）用自己的 `openWindow(id: "player", value:)` 開。
    - `close()`：照設計決定 5。
    - `windowGone(_ value: String?, force: Bool)`：`value` 是活視窗，且 `force` 或不在系統全螢幕中 → `close()`；否則忽略。
  - 主視窗（設計決定 1）：版面 `HStack(spacing: 0) { 左欄 ZStack(網頁＋浮動鈕); if let s = hub.session { PlayerScreen(model: s.model, role: .controls).id(s.generation).frame(width: 420) } }`。拿掉 overlay 與 `PlayerHub.closed` 通知。根節點 `onAppear`／`onDisappear` 加減 `hub.mainWindowCount`。重新整理照設計決定 7。
  - 播放器視窗 `WindowGroup(id: "player", for: String.self)`：根節點 `PlayerWindowRoot(value: String?)` 照設計決定 4；ornament 放「課架」鈕。`.defaultSize(width: 1280, height: 720)`。
  - App 層 `scenePhase`（visionOS）照設計決定 8；`server` 改變照設計決定 12。
- `PlayerScreen.swift`
  - `Role` 維持 `.all / .video / .controls`。`.task { start }` 與 `onDisappear { stop }` 只在 `.all` 執行；`onDisappear` 先取消 `toastTask`（每種角色都做），再判斷要不要 stop。
  - 建 `NotesStore` 的 `.task(id: model.detail?.id)` 在 `.video` 不跑（播放器視窗不打備註 API）。
  - `.controls` 版面適合 420pt 窄欄：標題列（關閉鈕呼叫 `PlayerHub.shared.close()`）、書籤備註鈕、錯誤訊息、分頁清單；不出現影片。
  - `.video` 版面：只有影片，黑底填滿；`model.error` 不為空時在影片上顯示錯誤文字。外層背景 `landscape || role == .video ? .black : Theme.ground`。
- `PlayerModel.swift`：照設計決定 10、11。
- 測試用 `accessibilityIdentifier`：
  - UIKit 層直接設：`WKWebView.accessibilityIdentifier = "shelf.web"`、`AVPlayerViewController.view.accessibilityIdentifier = "player.video"`（不要掛在 SwiftUI 外層容器，以免子元件繼承造成重複）。
  - SwiftUI：`player.controls`（只掛在 visionOS 的控制欄容器，`.accessibilityElement(children: .contain)`）、`player.close`、`player.bookmark`、`player.bookmark.undo`（書籤提示條的「復原」）、`player.note`、`player.title`、`player.tabs`（掛在分段選擇器本體；筆數從按鈕標籤「備註（n）」讀）、`part.row.<n>`（**從 0 起算**，掛在段落的按鈕本身；目前段加 `.isSelected` trait）、`player.openMain`。
- 測試掛鉤（只在啟動環境變數 `UITEST_HOOKS=1` 時出現，正式使用看不到）：
  - 播放器視窗 ornament 多一顆**看得見、至少 44×44pt** 的按鈕 `test.dismissPlayerWindow`，按了呼叫環境的 `dismissWindow()`（走真正的關窗流程）。
  - 主視窗右下多一顆按鈕 `test.dismissMainWindow`，按了呼叫環境的 `dismissWindow()`。
  - 主視窗右下多兩顆按鈕 `test.play.0`、`test.play.1`：讓網頁自己點第 1、2 支不同的影片連結（`ShelfWebView.uiTestClick` 通知，iPhone 與 visionOS 都有）。
  - `UITEST_RESET_SERVER=1`（且 `UITEST_HOOKS=1`）時，`CourseShelfApp.init()` 清掉 `shelf.server`，給 F1 測試用。

## 自動操作測試（XCUITest）

新增 UI 測試目標 `CourseShelfUITests`（`project.yml`：`type: bundle.ui-testing`、`platform: auto`、`supportedDestinations: [iOS, visionOS]`、`TARGETED_DEVICE_FAMILY: "1,7"`、`TEST_TARGET_NAME: CourseShelf`、`GENERATE_INFOPLIST_FILE: YES`、依賴 `CourseShelf`；另加 `schemes: CourseShelf` 定義 build 與 test，test 包含 `CourseShelfUITests`）。對本機示範課架 `http://127.0.0.1:8850`（範例課程：讀書會、講座、範例課程；`talk-opening`「範例講座：開場」有 3 個段落、字幕、3 筆備註）。

- 伺服器用啟動參數設定：`["-shelf.server", "http://127.0.0.1:8850"]`，環境變數 `UITEST_HOOKS=1`。啟動後先等 `shelf.web` 出現。F1 另寫 `testFirstLaunchSetup`：帶 `UITEST_RESET_SERVER=1`、不帶伺服器參數，輸入網址按連線 → `shelf.web` 出現。
- **第 0 步結果（主 session 已在 visionOS 26.2 模擬器實測，12-14）**：
  - **網頁連結點不到**：WKWebView 裡的連結找得到（例如 `Link` 標籤「繼續播放 20261001 範例講座：開場」），但 `isHittable` 一律 false，`tap()` 失敗，座標點擊沒效果。改用測試鈕 `test.play.0`、`test.play.1`（主視窗右下，`UITEST_HOOKS=1` 才出現）：按了讓網頁自己點「第 n 支不同的影片連結」，後面網頁換頁 → App 攔截 → 開播放器的路線跟真的點一樣。iPhone 模擬器若點得到網頁連結就直接點，點不到也用同一組測試鈕。
  - **座標點擊在 visionOS 模擬器無效**；App 自己的 SwiftUI 按鈕用 `element.tap()` 正常。一律用 `tap()`。
  - **播放器視窗裡的東西測試看不到（12-14 追加實測）**：影片一載入，系統播放器就接管整個視窗。App 放在視窗裡的按鈕，附加列（ornament）的按鈕也一樣，在模擬器時有時無，而且按不到。所以：
    - 「從播放器視窗關閉」改按主視窗的 `test.dismissPlayerWindow`。它發通知，讓播放器視窗自己呼叫 `dismissWindow()`。
    - 「主視窗開著時按課架」改按主視窗的 `test.openMain`，發的是同一個 `openWindow(id:"main")`。
    - 「主視窗關掉後按課架」改用啟動參數 `UITEST_REOPEN_MAIN=1`：主視窗關掉 3 秒後，播放器視窗自己發同一個開主視窗指令。
    - 附加列上真正的「課架」鈕列人工驗收。
  - **播放器視窗數不能看畫面結構（12-14 追加實測）**：視窗關掉後，畫面結構還會殘留舊的 1280×720 視窗。關窗時 SwiftUI 也不一定呼叫 `onDisappear`。改讀主視窗測試專用的 `test.sceneCount`，它是系統目前連著的視窗數（`connectedScenes.count`），每 0.5 秒更新。播放器視窗數就是這個數字減 1。曾經用 `onDisappear` 計數，誤判成「視窗關不掉」，查證後是計數錯，App 沒錯。
  - **`player.video` 看不到**：系統播放器在 visionOS 換成自己的介面，`pvc.view` 的識別碼不會出現。判斷「有幾支影片在播」改數系統播放鈕 `UIA.LinearMediaKit.PlaybackControls.toggle-playback` 的數量（應為 1 或 0）。iPhone 上仍用 `player.video`（第 0 步沒測 iPhone，寫測試時先確認）。
  - **播放器視窗**：用 ornament 上的 `test.dismissPlayerWindow` 判斷存在與否（可行，已驗證）。系統視窗下方的關閉條在階層裡找不到 → 系統關閉鈕列人工驗收，自動測試用 `test.dismissPlayerWindow`。
  - **視窗會疊在一起**：播放器視窗原本開在主視窗正前方，擋住主視窗，點主視窗的按鈕會點到播放器。已加 `.defaultWindowPlacement`：播放器開在主視窗右邊（`WindowPlacement(.trailing(main))`）。這也是產品行為（實機上不再擋住網頁與控制欄）。
  - **測試程式不能截圖**（visionOS 的 `XCUIScreen` 不支援）：測試裡不要呼叫 `screenshot()`；截圖由主 session 在測試跑的時候用 `xcrun simctl io <裝置> screenshot` 從外面截。為了讓主 session 截得到，每個測試在關鍵狀態後 `sleep(2)`。
  - 已驗證可行的流程：`test.play.0` → 播放器視窗出現、控制欄出現、`player.title` 正確 → 按 `player.close` → 播放器視窗、控制欄都消失、`shelf.web` 還在。
- 網頁元素一律限定在 `shelf.web` 底下找，必要時捲動，等 `isHittable` 再點。
- 判斷視窗：
  - 播放器視窗是否存在：看 `test.dismissPlayerWindow`（掛在播放器視窗根節點的 ornament，不受活視窗條件影響，視窗在它就在）的數量：開片、換片、立即重開後必須剛好 1；關閉後必須 0。只看 `player.video` 消失不夠（不是活視窗時內容會變黑，但視窗可能還在）。
  - 播放內容：`player.video` 存在且只有 1 個。
  - 主視窗：`shelf.web` 存在且只有 1 個。
  - 不用 `app.windows.count`。
- 書籤測試：先等備註分頁標籤的筆數 ≥ 3（示範片的備註已載入），再記下基準值；按書籤後驗證加一；再按 `player.bookmark.undo` 復原，驗證回到基準值（不留垃圾，也測到復原）。
- 每個測試在開片後、操作前、操作後各存一張截圖附件；失敗時附 `app.debugDescription`。

測試案例（visionOS）：
1. `testOpenVideo`：點影片 → `player.video` 出現、`player.controls` 出現、`player.title` 是該影片、網頁仍可點。
2. `testCloseFromControls`：按 `player.close` → `player.video` 與 `player.controls` 都消失、網頁仍在原頁。
3. `testCloseFromPlayerWindow`：用系統關窗鈕（第 0 步找得到的話）或 `test.dismissPlayerWindow` → 同 2。報告寫明用了哪一種。
4. `testSwitchVideo`：在網頁點另一支 → `player.title` 換成新影片、`player.video` 只有一個。
5. `testCloseThenImmediatelyOpen`：按 `player.close` 後不等待，立刻點另一支 → 新影片的 `player.video` 與控制欄出現且 3 秒後仍在（B2 的回歸測試）。
6. `testPartsAndBookmark`：點 `part.row.1`（第 2 段）→ 該列有 selected trait；書籤照上面的步驟加一再復原。
7. `testMainWindowClosedPlayerSurvives`：開片後按 `test.dismissMainWindow` → `player.video` 仍在；按 `player.openMain` → `shelf.web` 與 `player.controls` 回來。
8. `testOpenMainWhileMainOpen`：主視窗開著時按 `player.openMain` → `shelf.web` 只有一個。
9. `testSameVideoTwice`：播放中在網頁再點同一支 → `player.title` 不變、`player.video` 只有一個。
10. `testFirstLaunchSetup`：見上。

測試案例（iOS，確保不退步）：
11. `testPhoneOpenAndClose`：點影片 → `player.video`、`player.bookmark` 出現；按 `player.close` → 回網頁。
12. `testPhoneRotate`：開片後轉橫再轉直 → `player.video` 一直在、控制鈕回來。`tearDown` 一律轉回直的。

人工驗收（模擬器做不到，交給實機）：捏住 2 倍速手感、系統全螢幕進出與全螢幕中關閉（session 丟棄的處理）、真的聽有沒有兩個聲音、App 被系統結束後重開的還原（F6b）、系統視窗關閉鈕（若第 0 步找不到）。

## 不做的事
- 不改伺服器、不改網頁。
- 不做沉浸式空間、3D、手勢以外的新互動。
- 不改 iPhone 版行為與版面。
