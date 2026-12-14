# 播放畫面加「收藏」星星（iPhone＋Vision Pro）

> 2026-12-14。Fred 回報：iPhone App 沒有收藏按鈕可以按。
> 原因：網頁版的收藏鈕只在播放頁（`web/src/pages/Watch.tsx` 那顆星星）；原生 App 把播放頁換成自己的
> `PlayerScreen`，沒有把收藏鈕搬過來。伺服器收藏功能本身沒壞，網頁左側「收藏」清單頁也還能看。

## 要做到什麼

1. 播放畫面標題列，「下載」鈕的左邊加一顆星星鈕。iPhone 直向畫面、Vision Pro 控制欄視窗都有（兩邊共用
   `PlayerScreen` 的標題列 `HStack`，標題列在打橫的 iPhone 與 Vision Pro 純影片視窗本來就不顯示，照舊）。
2. 沒收藏：空心星 `star`。已收藏：實心星 `star.fill`。按一下切換，畫面立刻變，不等伺服器回。
3. 送到伺服器：`POST /api/favorites/<影片 id>`，body `{"on": true|false}`，跟網頁版同一個介面。
   伺服器回 `{"fav": on}`；收藏清單依收藏時間排序，伺服器自己記時間。
4. 沒網路：選擇先記在手機（同一支只留最後一次的選擇），回前景、下次開片、下次按星星時補送。
   跟網頁版 `offline.ts` 的 `queueFavorite` 做法一樣。
5. 打開播放畫面時星星的狀態：
   - 有排隊還沒送的選擇 → 用排隊的。
   - 否則用伺服器 `/api/videos/<id>` 回來的 `fav`。
   - 沒網路、用下載時存的 `detail.json` 開片 → 用「這台最後知道的狀態」（每次從伺服器讀到 `fav`、每次送成功都更新），
     沒有才用 `detail.json` 的 `fav`，再沒有當作沒收藏。
   - 舊伺服器、舊 `detail.json` 沒有 `fav` 欄位：不能解碼失敗，當作沒收藏。
6. `detail` 還沒載入完（`model.detail == nil`）時星星不能按（`.disabled`），跟下載鈕一樣。

## 怎麼做

### ShelfCore（純邏輯，有單元測試）

新檔 `ShelfCore/Sources/ShelfCore/FavoriteQueue.swift`：

```swift
public struct FavoriteQueue: Codable, Equatable, Sendable {
    public private(set) var pending: [String: Bool] = [:]   // 還沒送上去的選擇
    public private(set) var known: [String: Bool] = [:]     // 這台最後知道的狀態
    public init() {}
    public mutating func toggle(_ video: String, to on: Bool)        // pending[video]=on, known[video]=on
    public mutating func sent(_ video: String, _ on: Bool)           // 只有 pending[video]==on 才移除；known[video]=on
    public mutating func learned(_ video: String, _ on: Bool)        // 從伺服器讀到：pending 有這支就不動 known（排隊的比較新），否則 known[video]=on
    public func state(_ video: String, fallback: Bool) -> Bool       // pending ?? known ?? fallback
    public var isEmpty: Bool { pending.isEmpty }
}
```

`sent` 的比較是為了「送出途中使用者又按一次」：送出 true 的途中改成 false，回來不能把 false 刪掉。

新測試 `ShelfCore/Tests/ShelfCoreTests/FavoriteQueueTests.swift`，至少：

- toggle 後 state 回傳新值、isEmpty 為 false。
- sent 相同值 → pending 清掉、known 保留新值。
- 送出途中改了 → sent(舊值) 不清 pending，state 仍是新值。
- learned 在沒排隊時更新 known；有排隊時不蓋掉。
- 都沒有 → 回 fallback。
- 舊格式 JSON（只有 `{}`）解碼不失敗。（`Codable` 解碼缺欄位要給預設值，照 `Pending` 的 `init(from:)` 寫法。）

### App

- `ShelfAPI.swift`
  - `VideoDetail` 加 `let fav: Bool?`（可省略，舊伺服器、舊 `detail.json` 沒有）。
  - 加 `static func setFavorite(_ id: String, on: Bool) async throws`：POST、`content-type: application/json`、
    timeout 10 秒、用既有的 `check(response)`。
- 新檔 `CourseShelf/FavoriteSync.swift`：`@MainActor enum FavoriteSync`，照 `ProgressSync` 的寫法：
  - UserDefaults 鍵 `favorite.queue.v1` 存 `FavoriteQueue`。
  - `state(_ id:fallback:)`、`toggle(_ id:to:)`（存檔後 `flush()`）、`learned(_ id:_ on:)`。
  - `flush()`：一次只跑一個；逐筆送 pending；成功 → `sent`；4xx → 也當 `sent`（伺服器拒絕，丟掉，跟 ProgressSync 一樣）；
    其他錯誤（沒網路）→ 停，下次再送。每筆處理完存檔。
  - 狀態改變時發 `Notification`（`FavoriteSync.changed`），讓開著的播放畫面更新星星（例如補送後不必更新，但 learned 改了要更新）。
- `PlayerModel.swift`
  - `@Published var favorite = false`。
  - `start()` 拿到 `detail` 後：若 `fromNetwork` 且 `d.fav != nil` → `FavoriteSync.learned(videoID, d.fav!)`；
    然後 `favorite = FavoriteSync.state(videoID, fallback: d.fav ?? false)`。
  - `func toggleFavorite()`：`guard detail != nil`；`favorite.toggle()`；`FavoriteSync.toggle(videoID, to: favorite)`；
    visionOS 下 `EventLog.log("tapFavorite", favorite ? "on" : "off")`。
- `PlayerScreen.swift`
  - 標題列 `Spacer()` 與 `downloadButton` 之間加 `favoriteButton`：44×44 點擊範圍、`.font(.title3)`；
    顏色照下載鈕的規則：visionOS 用同一個固定深棕（按鈕底是黃色），iPhone 沒收藏用 `Theme.ink`、已收藏用 `Theme.tint`。
  - `accessibilityIdentifier("player.favorite")`（iPhone、visionOS 都加）；
    `accessibilityLabel` 沒收藏「收藏」、已收藏「已收藏」；已收藏加 `.isSelected`。
  - `.disabled(model.detail == nil)`。
- `CourseShelfApp.swift`：所有現在呼叫 `ProgressSync.flush()` 與 `NotesSync.flush()` 的回前景／開啟處，旁邊加 `FavoriteSync.flush()`。
- `Localizable.xcstrings`：新字串「收藏」「已收藏」照現有字串的方式加（有英文翻譯就補英文 Favourite／Favourited）。

### 自動測試（模擬器，iPhone 與 Vision Pro 都跑）

`CourseShelfUITests` 加 `testFavoriteToggle`（iPhone 放 `PhoneFlowTests`，Vision Pro 放 `VisionFlowTests`）：

1. 開第一支示範片，等 `player.favorite` 出現且可按。
2. 先清前一輪殘留：若 label 是「已收藏」，先按一次，等變「收藏」。
3. 按一次 → 等 label 變「已收藏」。
4. 測試程式自己 `GET http://127.0.0.1:8850/api/videos/<那支 id>`，等（最多 10 秒，重試）`fav == true`。
   影片 id 用 `prepareVideos` 的第一支規則；若無法從畫面得知 id，就兩支都查，至少一支 `fav == true`
   且跟按之前相比剛好多一支（實作時擇一可靠作法，寫在測試註解裡）。
5. 再按一次 → label 回「收藏」，伺服器 `fav == false`（收尾，不留殘留）。

`ShelfUITestCase` 可加共用小工具 `serverFav(_ id:) -> Bool?`。

## 不做（NON_GOALS）

- 不做 App 內的收藏清單頁（網頁的「收藏」頁照用）。
- 不改伺服器、不改網頁。
- 不動下載鈕、2× 鈕、關閉邏輯、事件紀錄的既有行為。
- 不在影片清單、離線清單加星星。

## 驗收

1. `cd ShelfCore && swift test` 全過（原 29 個＋新增）。
2. `~/bin/course-shelf-ios-uitest` 跑 iPhone 全套、visionOS 全套都過。
3. 截圖看星星：iPhone 淺色、深色各一張；Vision Pro 控制欄一張（黃底上看得清楚）。
4. 裝到 iPhone 與 Vision Pro，Fred 按星星後到網頁「收藏」頁看得到。
