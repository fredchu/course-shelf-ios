# 網頁顯示 App 的下載清單＋原生清單按課程分組（12-15 第 2 版；併入 agy 審查，第 1 版見 git 5923329）

## 問題（實機事實）

- Fred 12-15 回報：Vision Pro 主視窗網頁左側欄「已下載」寫「空的」，但他下載過好幾集（Fred 確認是側欄那個「空的」）。
- 12-15 從 Vision Pro 讀回 `Library/Application Support/offline/`：10 支影片，各有 `video.mp4`、`sub.vtt`、`detail.json`；`index.json` 也是 10 筆。下載本身正常。
- 原因：側欄的支數與容量（`web/src/App.tsx` rail）、卡片上的「已下載」標籤，都讀網頁 `offline.ts` 的 `useSaved()`，它讀 `localStorage['offline.videos']`＝瀏覽器自己的下載。App 裡影片由原生 `DownloadCenter` 下載，瀏覽器這份永遠是空的。
- 點側欄「已下載」本來就被攔下改開原生清單，那裡顯示正確。
- Fred 12-15 追加：原生「已下載」清單要按課程分組。

## 目標

- G1 App 裡，側欄「已下載」顯示 App 的支數與總容量（例：`10 支・870 MB`）；沒有下載才寫「空的」。（網頁寬度 ≤900px 時側欄本來就藏起容量，不變。）
- G2 首頁（含「接著看」主卡）、課程頁、收藏頁卡片的「已下載」標籤，依 App 清單顯示。
- G3 App 裡下載完成或刪除後，網頁不重新整理就更新（一兩秒內）。
- G4 網頁重新整理、換頁、導覽途中清單變動，都不會停在舊清單。
- G5 原生「已下載」清單按課程分組。
- 一般瀏覽器裡網頁行為完全不變。

## 網頁（`~/dev/course-shelf-public/web/src/`）

- W1 `offline.ts` 新增純函式 `export function nativeSaved(list: unknown): Record<string, Saved> | null`：
  - 非陣列 → `null`。
  - 逐筆：先確認是非 null 物件；`id` 為非空字串且不是 `__proto__`；`title`、`course`、`course_title` 為字串；`bytes`、`savedAt` 為有限數字且 `bytes >= 0`；`hasSub` 為布林。不合格的那筆丟掉，不拋錯。
  - 回傳用 `Object.create(null)` 以外的一般物件即可，但 key 已排除 `__proto__`。
- W2 拆兩個快照：
  - `localSnapshot()`＝原本 `snapshot()` 的 localStorage 邏輯，原名改掉。`publish`、`clearVideo`、`pruneLegacy`、`saveVideo`、`localSrc`、`localSub`、`localMeta` 一律改用它（瀏覽器下載帳本，與原生無關）。
  - `snapshot()`（只給 `useSaved()` 用）：`const raw = typeof window !== 'undefined' ? window.__shelfNativeSaved : undefined`；**只有 `Array.isArray(raw)`** 才走原生分支，否則回 `localSnapshot()`。原生分支依陣列參考快取（`nativeRaw`/`nativeSnapshot`），同一個陣列（含 `[]`）永遠回同一個物件；絕不回 `null`。
- W3 `export function isNative(): boolean`＝`typeof window !== 'undefined' && Array.isArray(window.__shelfNativeSaved)`。
- W4 模組載入時（有 `window` 才做）定義 `window.__shelfSetNativeSaved = (list) => { if (!Array.isArray(list)) return; window.__shelfNativeSaved = list; listeners.forEach(fn => fn()) }`。
- W5 型別：`declare global { interface Window { __shelfNativeSaved?: unknown; __shelfSetNativeSaved?: (list: unknown) => void } }`。
- W6 `pruneLegacy()` 開頭：`if (isNative()) return`。
- W7 `pages/Home.tsx`：`const onDevice = fresh || isNative() ? [] : Object.values(saved)`。App 裡不顯示「依瀏覽器進度的本機影片區」（App 有自己的離線清單與 `onOffline`），避免開啟時閃出 10 張「還沒看」卡又跳掉、離線時蓋掉快取首頁、測試點錯片。
- W8 `components/SaveButton.tsx`：已下載時的「已下載」標籤要在 `!offlineSupported` 判斷**之前**回傳；`!saved && isNative()` 時回 `null`（App 裡不顯示瀏覽器下載鈕，維持現狀）。一般瀏覽器行為不變。
- W9 單元測試（`offline.test.ts`，需要時用 vitest 的 `vi.stubGlobal('window', ...)` 或直接設 `globalThis.window`）：
  1. `nativeSaved`：非陣列→`null`；`[]`→`{}`；正常兩筆；`[null, 123, 壞欄位, 正常]` 不拋錯且只留正常那筆；`id: '__proto__'` 被丟掉。
  2. 同一個陣列參考連讀兩次 `useSaved` 用的快照，`Object.is` 相同（含 `[]`）。
  3. `__shelfSetNativeSaved(新陣列)` 會通知訂閱者、快照換成新內容；傳非陣列快照不變、不是 `null`。
  4. 沒有 `window.__shelfNativeSaved` 時走 localStorage（現有行為）。
- 不改：Saved 頁、`offlineSupported`、CSS、文案、伺服器。

## App（`~/dev/course-shelf-ios-public`）

### 資料（ShelfCore，可單元測試）

- A1 ShelfCore 新增純函式（例：`enum NativeSavedScript`）：
  - 輸入 `[Entry]`（`id, title, course, course_title, bytes: Int64, savedAtSeconds: Double, hasSub: Bool`）。
  - `json(_:) -> String`：`JSONEncoder` 編成陣列，`savedAt = Int64((savedAtSeconds * 1000).rounded())`；再把 `<` 換成 `<`、U+2028／U+2029 換成 ` `／` `。失敗回 `"[]"`。
  - `documentStartScript(json:origin:) -> String`：產生 `if (location.origin === <origin 字串的 JSON>) { window.__shelfNativeSaved = <json>; }`。
- A2 ShelfCore 單元測試：空清單；秒→整數毫秒；標題含引號、換行、斜線、`</script>`、U+2028 時，輸出用 `JSONSerialization` 解回後內容一致；`documentStartScript` 含來源檢查。

### DownloadCenter（`Downloads.swift`）

- A3 新增 `@Published private(set) var webSavedJSON = "[]"`。只在 `saved` 改變的地方重算一次：`init()` 讀完索引後、`saveIndex()`。重算時每筆：`course` 讀 `localDetail(id)?.course ?? ""`、`hasSub`＝資料夾有 `sub.vtt`。下載進度跳動時不重算（不讀檔）。

### ShelfWebView（`ShelfWebView.swift`）

- A4 新增參數 `savedJSON: String`；`RootView` 傳 `downloads.webSavedJSON`。
- A5 抽 `Coordinator` 方法 `installScripts(on controller:, savedJSON:)`：`removeAllUserScripts()` 後依序加「資料腳本（A1 `documentStartScript`，`.atDocumentStart`、只限主框架）」與 `interceptScript`。這是唯一管理使用者腳本的地方。
- A6 `makeUIView`：用 `installScripts` 取代直接加 `interceptScript`；設 `coordinator.lastSavedJSON = savedJSON`（和 `lastToken` 一起）。
- A7 `updateUIView` 順序：
  1. **先**處理清單：`savedJSON != coordinator.lastSavedJSON` → 更新 `lastSavedJSON`、`installScripts`。
  2. **再**處理 `reloadToken`（既有邏輯）。若這一輪觸發了 `load`/`reload`，不推送到舊頁（新頁會從文件開頭腳本拿到）。
  3. 清單有變、且沒觸發重新載入 → 呼叫 `coordinator.push(view)`。
- A8 `push(_ view:)`：`view.url` 與 `Shelf.base` 同源（scheme、host、port）才做；用 `callAsyncJavaScript("const v = JSON.parse(json); window.__shelfNativeSaved = v; if (window.__shelfSetNativeSaved) window.__shelfSetNativeSaved(v);", arguments: ["json": lastSavedJSON], in: nil, in: .page)`，不把 JSON 拼進 JS 字串。
- A9 `Coordinator` 實作 `webView(_:didFinish:)`：載入完成就 `push(webView)` 一次，補上「導覽途中清單變動」的空窗。

### 原生清單按課程分組（`OfflineList.swift`）

- C1 已下載區改成「每門課一段」：段標題＝課程名稱，旁邊寫這門課支數與容量。
- C2 分組代號：`DownloadCenter` 提供 `course(of id:)`（讀 `localDetail(id)?.course`，讀不到用該筆 `course_title`）；分組在 `saved` 改變時算好快取，畫面不在每次重繪時讀檔。
- C3 段的順序：該課最近一次下載越新越前；段內維持「新下載的在前」。
- C4 總計列（`已下載 N 支，共 X，手機還剩 Y`）保留，放在所有課程段之前；每一列不再重複課程名，只留容量。
- C5 下載中區、左滑刪除、點一列播放，行為不變。iPhone 與 Vision Pro 共用。

## 不做（NON-GOALS）

- 不把網頁下載鈕改成叫原生下載。
- 不改原生下載流程、索引格式、伺服器 API。
- 不改網頁 CSS 與文案。

## 測試

- 網頁：`npm test`、`npm run build`（`web/`）全過。
- ShelfCore：`swift test` 全過（含 A2）。
- visionOS UI 測試（示範伺服器要先換成新版網頁映像）：
  - 新增 `testWebRailShowsNativeDownloads`：不開播放器（網頁維持 1280pt 寬，側欄容量看得到）。先清掉殘留下載。從課程頁下載鈕（`CourseDownloadSheet`）下載一支 → 用 `web.links` 找 label 含 `1 支・` 的連結（容量在連結裡，不是 staticText）；再打開原生已下載清單刪除 → 不重新整理，`web.links` 回到含 `空的`。
  - 新增 `testOfflineListGroupsByCourse`：下載兩門不同課程各一支示範片 → 原生清單出現兩個課程段標題；全部刪掉後回到空白說明。
  - 既有全部 visionOS、iPhone UI 測試不退步。
- 實機（Fred）：Vision Pro 側欄顯示 `10 支・…`；課程頁已下載的集數有「已下載」標籤；原生清單按課程分段。

## 上線順序

1. 網頁先部署（舊版 App 不送清單，網頁行為不變，安全）。
2. 再裝新版 App 到 Vision Pro／iPhone。
