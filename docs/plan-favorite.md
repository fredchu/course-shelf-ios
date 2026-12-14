# 播放畫面加「收藏」星星（iPhone＋Vision Pro）

> 2026-12-14。Fred 回報：iPhone App 沒有收藏按鈕可以按。
> 原因：網頁版的收藏鈕只在播放頁（`web/src/pages/Watch.tsx` 那顆星星）；原生 App 把播放頁換成自己的
> `PlayerScreen`，沒有把收藏鈕搬過來。伺服器收藏功能本身沒壞，網頁左側「收藏」清單頁也還能看。
>
> 第 2 版：併入 pi 審查（P1-1 舊回應蓋掉新狀態、P1-2 開片補送、P1-3 測試假通過與殘留、P2-1～P2-5）
> 與 agy 審查（同樣抓到舊回應、補送、測試殘留；另補 408 暫時錯誤、星星狀態要在 `detail` 設好前就位、
> 無障礙標籤本地化、網址編碼）。

## 要做到什麼

1. 播放畫面標題列，「下載」鈕的左邊加一顆星星鈕。iPhone 直向畫面、Vision Pro 控制欄視窗都有（兩邊共用
   `PlayerScreen` 的標題列 `HStack`，標題列在打橫的 iPhone 與 Vision Pro 純影片視窗本來就不顯示，照舊）。
2. 沒收藏：空心星 `star`。已收藏：實心星 `star.fill`。按一下切換，畫面立刻變，不等伺服器回。
3. 送到伺服器：`POST /api/favorites/<影片 id>`，body `{"on": true|false}`，跟網頁版同一個介面。
4. 沒網路：選擇先記在手機（同一支只留最後一次的選擇），回前景、開片、按星星時補送。
5. 伺服器明確拒絕（4xx）：丟掉這筆，星星退回「最後確認的狀態」（跟網頁版直接按被拒時回復原狀一樣）。
6. 星星顯示的狀態，依序取第一個有的：
   1. 排隊還沒送的選擇（`pending`）。
   2. 最後確認的伺服器狀態（`known`）：送成功、或可信地從伺服器讀到時更新。
   3. 這次拿到的 `detail.fav`（網路或下載時存的 `detail.json`）。
   4. 都沒有：沒收藏。
   舊伺服器、舊 `detail.json` 沒有 `fav` 欄位＝沒提供資訊，不是 false：不能解碼失敗，也不能拿來蓋掉 `known`。
7. `detail` 還沒載入完（`model.detail == nil`）時星星不能按（`.disabled`），跟下載鈕一樣。

## 怎麼做

### ShelfCore（純邏輯，有單元測試）

新檔 `ShelfCore/Sources/ShelfCore/FavoriteQueue.swift`：

```swift
public struct FavoriteQueue: Codable, Equatable, Sendable {
    public private(set) var pending: [String: Bool] = [:]   // 使用者最新、還沒確認的選擇
    public private(set) var known: [String: Bool] = [:]     // 最後確認的伺服器狀態
    public private(set) var revision: [String: Int] = [:]   // 每支影片本機改過幾次（每次 toggle +1）
    public init() {}
    public init(from decoder: Decoder) throws               // 每個欄位 decodeIfPresent ?? [:]，舊資料、{} 都能解

    // 按星星
    public mutating func toggle(_ video: String, to on: Bool)       // pending[video]=on；revision[video]+=1

    // 送出成功：known=on（伺服器已確認）；pending 只有等於 on 才移除（送出途中又改了就留著）
    public mutating func sent(_ video: String, _ on: Bool)

    // 送出被拒：pending 只有等於 on 才移除；known 不動（星星退回 known）
    public mutating func rejected(_ video: String, _ on: Bool)

    // 讀伺服器前先拿票；讀回來時把票交回
    public func ticket(_ video: String) -> Ticket                   // 記下當時的 revision 與「當時有沒有 pending」
    // 從伺服器讀到 fav：只有「拿票時沒 pending、拿票後沒改過（revision 相同）、現在也沒 pending」才採用 known[video]=on
    public mutating func learned(_ video: String, _ on: Bool, ticket: Ticket)

    public func state(_ video: String, fallback: Bool) -> Bool      // pending ?? known ?? fallback
    public var isEmpty: Bool { pending.isEmpty }
    public struct Ticket: Equatable, Sendable { … }
}
```

為什麼要票（pi P1-1）：離線按收藏 → 回網路開片時同時發 GET 與補送 POST → GET 先在伺服器讀到舊的 false、
POST 先回來 `sent(true)` → GET 的回應才到。沒有票的話 false 會蓋掉剛確認的 true。拿票時有 pending 的回應一律不採用。

新測試 `ShelfCore/Tests/ShelfCoreTests/FavoriteQueueTests.swift`，至少（每個都直接檢查 `pending`、`known`，不只看 `state`）：

- toggle 後 state 回傳新值、isEmpty 為 false。
- sent 相同值 → pending 清掉、known＝新值。
- 送 true 途中改 false → sent(true) 後 pending=false 留著、known=true、state=false。
- rejected → pending 清掉、known 不變、state 退回 known（或 fallback）。
- rejected 舊值（途中又改了）→ pending 留著。
- learned：沒排隊、票有效 → known 更新。
- learned：拿票時有 pending → 不採用（P1-1 的情境：toggle → 拿票 → sent → learned(false) 後 known 仍為 true）。
- learned：拿票後又 toggle → 不採用。
- `pending=false`、`known=true`、fallback=true → false。
- 都沒有 → 回 fallback。
- toggle 後編碼再解碼，pending、known、revision 都保留；`{}` 解碼不失敗。
- true → false → true 快速連按，只留最後一次。

### App

- `ShelfAPI.swift`
  - `VideoDetail` 加 `let fav: Bool?`（可省略，舊伺服器、舊 `detail.json` 沒有）。
  - 加 `static func setFavorite(_ id: String, on: Bool) async throws`：網址用
    `Shelf.base.appending(path: "api/favorites").appending(component: id)`（比照 `course(_:)`，id 會被安全編碼）；
    POST、`content-type: application/json`、body `{"on": on}`、timeout 10 秒、用既有的 `check(response)`。
- 新檔 `CourseShelf/FavoriteSync.swift`：`@MainActor enum FavoriteSync`，照 `ProgressSync` 的寫法：
  - UserDefaults 鍵 `favorite.queue.v1` 存 `FavoriteQueue`；每次改動存檔並發 `FavoriteSync.changed`（object 帶影片 id）。
  - 對外：`state(_:fallback:)`、`toggle(_:to:)`（存檔後 `flush()`）、`ticket(_:)`、`learned(_:_:ticket:)`、`flush()`。
  - `flush()`：同一時間只跑一個；**外層 `while !queue.isEmpty` 一直送到空**（照 `ProgressSync.flush` 的雙層迴圈，
    送出途中新增或改掉的選擇也會送到，pi P2-3）；每一筆：
    - 成功 → `sent`。
    - HTTP 4xx 但不是 408、429 → `rejected`。
    - 其他錯誤（沒網路、5xx、408、429、逾時）→ 停，留著下次送。
    - 每筆處理完存檔、發通知。
  - 跟 ProgressSync 一樣，flush 期間跟系統要背景時間（`beginBackgroundTask`），送完或停下就結束。
- `PlayerModel.swift`
  - `@Published var favorite = false`。
  - `start()`：在現有 `ProgressSync.flush()` 旁邊加 `FavoriteSync.flush()`（pi P1-2）；
    在發 `ShelfAPI.video` **之前** `let favTicket = FavoriteSync.ticket(videoID)`；
    拿到 `d` 後：若 `fromNetwork` 且 `d.fav != nil` → `FavoriteSync.learned(videoID, d.fav!, ticket: favTicket)`；
    然後**在 `detail = d` 之前、中間沒有 `await`**設 `favorite = FavoriteSync.state(videoID, fallback: d.fav ?? false)`
    （`detail` 一設好星星就能按；若 `favorite` 還是預設 false，第一下會按反。agy 審查 3）。
  - `init` 裡訂閱 `FavoriteSync.changed`（只訂一次，在 model 不在 view；object 是自己的 videoID 才處理）：
    重算 `favorite = FavoriteSync.state(videoID, fallback: detail?.fav ?? false)`。Vision Pro 兩個視窗共用同一個 model，
    純影片視窗沒有星星，不會不同步。
  - 現有回前景的 sink（`PlayerModel.swift` 裡 `ProgressSync.flush(); Task { await self?.checkElsewhere() }` 那行）加 `FavoriteSync.flush()`。
    `checkElsewhere()` 讀到的 detail 不用來更新收藏（不必做）。
  - `func toggleFavorite()`：`guard detail != nil, !stopped`；`FavoriteSync.toggle(videoID, to: !favorite)`（通知會把 `favorite` 更新；
    也可以先直接設 `favorite.toggle()` 讓畫面立刻變，兩者結果一致）；visionOS 下 `EventLog.log("tapFavorite", on ? "on" : "off")`。
- `PlayerScreen.swift`
  - 標題列 `Spacer()` 與 `downloadButton` 之間加 `favoriteButton`：44×44 點擊範圍、`.font(.title3)`；
    顏色照下載鈕的規則：visionOS 用同一個固定深棕（按鈕底是黃色），iPhone 沒收藏用 `Theme.ink`、已收藏用 `Theme.tint`。
  - `accessibilityIdentifier("player.favorite")`（iPhone、visionOS 都加）；
    `accessibilityLabel` 沒收藏「收藏」、已收藏「已收藏」；已收藏加 `.isSelected`。
    注意本地化：不要寫 `.accessibilityLabel(model.favorite ? "已收藏" : "收藏")`（會被推成 `String`、翻譯失效），
    要寫 `model.favorite ? String(localized: "已收藏") : String(localized: "收藏")`。
  - `.disabled(model.detail == nil)`。
- `CourseShelfApp.swift`：兩處（visionOS 主視窗 `scenePhase` 與 iPhone `onAppear`／`scenePhase`）呼叫 `ProgressSync.flush()`、
  `NotesSync.flush()` 的地方，旁邊加 `FavoriteSync.flush()`。
- `Localizable.xcstrings`：新字串「收藏」「已收藏」照現有字串的方式加（有英文翻譯就補英文 Favourite／Favourited）。
- 新增 Swift 檔後要 `xcodegen generate`（專案檔不進 git，`~/bin/course-shelf-ios-uitest` 會自己產生；實作者用
  `xcodebuild` 自測前先跑一次）。

已知限制（不做）：下載時拿到的 detail（`Downloads.swift`）不拿來更新 `known`；最壞情況是離線開片時星星顯示
這台最後確認的狀態，回網路開片就會更正。

### 自動測試（模擬器，iPhone 與 Vision Pro 都跑；兩套是分開跑，不會同時改同一支片）

`ShelfUITestCase` 加：

- `serverFav(_ id: String) -> Bool?`：同步 `GET http://127.0.0.1:8850/api/videos/<id>`，`cachePolicy` 不用快取，
  timeout 3 秒；HTTP 200 且 `fav` 是 Bool 才回值，否則回 `nil`。**`nil` 視為讀取失敗，不能當 false**。
- `setServerFav(_ id: String, _ on: Bool)`：測試自己 POST `/api/favorites/<id>`，等回 200（用來清場）。

`testFavoriteToggle`（iPhone 放 `PhoneFlowTests`，Vision Pro 放 `VisionFlowTests`）：

1. **清場在開 App 之前**：`setServerFav("talk-opening", false)`；並用 `addTeardownBlock` 註冊同一個清場，失敗中斷也會跑。
2. `launch()`、`playVideo(0)`，等 `title.label == "20261001 範例講座：開場"`（首頁「接著看」依觀看時間新到舊，
   `prepareVideos` 最後寫的是 `talk-opening`，所以第一支是它；id 寫死 `talk-opening`，註解寫明理由）。
3. 等 `player.favorite` `exists && isEnabled && isHittable`，且**沒有選取**（`isSelected == false`）。
4. 按一次 → 等 `isSelected == true`；再輪詢（每 0.5 秒、最多 10 秒，每次請求最多 3 秒）直到 `serverFav == true`。
5. 再按一次 → 等 `isSelected == false`；輪詢直到 `serverFav == false`。
6. 判斷狀態一律用 `isSelected`，不用文字（避免語系不同失敗）。

Vision Pro 另加一個情境測試 `testFavoriteSurvivesMainReopen`（沿用 `VisionFlowTests` 既有「關主視窗再開」的流程）：
收藏 → 關主視窗（保留影片視窗）→ 重開主視窗 → 星星仍是選取；最後清場同上。若既有流程做不到穩定的「關主視窗再開」，
可略過這個測試並在回報說明原因。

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
