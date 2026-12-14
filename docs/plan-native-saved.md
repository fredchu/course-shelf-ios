# 網頁顯示 App 的下載清單（12-15 第 1 版）

## 問題（實機事實）

- Fred 12-15 回報：Vision Pro 主視窗網頁左側欄「已下載」寫「空的」，但他下載過好幾集。
- 12-15 從 Vision Pro 讀回 `Library/Application Support/offline/`：10 支影片，各有 `video.mp4`、`sub.vtt`、`detail.json`；`index.json` 也是 10 筆。下載本身正常。
- 原因：側欄的支數與容量（`web/src/App.tsx` rail）、課程卡片上的「已下載」標籤，都讀網頁 `offline.ts` 的 `useSaved()`。它讀 `localStorage['offline.videos']`，是瀏覽器自己的下載。App 裡影片由 `DownloadCenter`（原生）下載，瀏覽器這份永遠是空的。
- 點側欄「已下載」本來就被攔下改開原生清單（`ShelfWebView.swift` 的 `saved()`），那裡顯示正確。錯的只有網頁上的「數字與標籤」。

## 目標

在 App 裡，網頁認定的「已下載」＝ App 的 `DownloadCenter.saved`。一般瀏覽器裡行為完全不變。

- G1 側欄「已下載」顯示 App 的支數與總容量（例：`10 支・870 MB`），沒有下載才寫「空的」。
- G2 首頁、課程頁、收藏頁卡片上的「已下載」標籤，依 App 清單顯示。
- G3 App 裡下載完成或刪除後，網頁不用重新整理就更新（一兩秒內）。
- G4 網頁重新整理、換頁後仍正確。

## 做法

### 網頁（`~/dev/course-shelf-public/web/src/offline.ts`）

- W1 新增純函式 `export function nativeSaved(list: unknown): Record<string, Saved> | null`：
  - 不是陣列 → 回 `null`（＝不是 App）。
  - 是陣列 → 逐筆檢查：`id`、`title`、`course`、`course_title` 是字串，`bytes`、`savedAt` 是有限數字，`hasSub` 是布林；不合格的那筆丟掉。回 `{ [id]: Saved }`。空陣列回 `{}`（App 裡真的沒下載）。
- W2 `snapshot()` 開頭：若 `window.__shelfNativeSaved` 存在，回 `nativeSaved(...)` 的結果；同一個陣列物件只轉換一次（快取，避免 `useSyncExternalStore` 每次拿到新物件而無限重繪）。不存在 → 原本 localStorage 邏輯不動。
- W3 模組載入時（`typeof window !== 'undefined'`）定義 `window.__shelfSetNativeSaved = (list) => { window.__shelfNativeSaved = list; listeners.forEach(fn => fn()) }`。
- W4 型別宣告用 `declare global { interface Window { __shelfNativeSaved?: unknown; __shelfSetNativeSaved?: (list: unknown) => void } }`。
- W5 單元測試（`offline.test.ts`）：`nativeSaved` 的非陣列、空陣列、正常兩筆、壞欄位被丟掉各一案。
- 不改：`saveVideo`、`removeVideo`、`publish`、Saved 頁、`offlineSupported`、任何 CSS 與文案。

### App（`~/dev/course-shelf-ios-public`）

- A1 `Downloads.swift` 的 `DownloadCenter` 加 `func webSavedJSON() -> String`：把 `saved` 依序轉成 JSON 陣列，每筆
  `{id, title, course, course_title, bytes, savedAt, hasSub}`：
  - `course`：`localDetail(id)?.course ?? ""`。
  - `savedAt`：原生是秒，網頁要毫秒 → `savedAt * 1000`。
  - `hasSub`：該影片資料夾有 `sub.vtt` 檔。
  - 用 `JSONEncoder` 產生；失敗回 `"[]"`。
- A2 `ShelfWebView` 新增參數 `savedJSON: String`；`RootView` 傳 `downloads.webSavedJSON()`（`RootView` 已 `@ObservedObject` 觀察 `DownloadCenter`，`saved` 變了會重算）。
- A3 文件開頭注入：`makeUIView` 時，在 `interceptScript` 之前加一支 `.atDocumentStart`、只限主框架的腳本 `window.__shelfNativeSaved = <savedJSON>;`。這樣網頁模組第一次讀就拿得到，側欄不會先閃「空的」。
- A4 清單變動：`updateUIView` 比較 `coordinator.lastSavedJSON`；不同時
  1. 重建使用者腳本：`removeAllUserScripts()`，依序加回「資料腳本（新 JSON）」與 `interceptScript`（之後的重新整理拿到新值）。
  2. 對目前頁面執行 `window.__shelfNativeSaved = X; window.__shelfSetNativeSaved && window.__shelfSetNativeSaved(X);`（X＝新 JSON）。舊版網頁沒有這個函式也不會出錯。
- A5 iPhone 與 Vision Pro 共用這段，不分平台。

## 不做（NON-GOALS）

- 不把網頁的下載鈕改成叫原生下載（App 裡網頁播放頁本來就被原生取代）。
- 不改原生「已下載」清單畫面、下載流程、索引格式。
- 不改伺服器 API。

## 測試

- 網頁：`npm test`、`npm run build`（`web/`）全過。
- App：
  - `VisionFlowTests/testDownloadShowsState` 加：下載完成後，主視窗網頁裡出現含 `1 支・` 的文字；刪除後回到 `空的`。（示範伺服器要換成新版網頁的映像才會過。）
  - ShelfCore 單元、visionOS 全部、iPhone 全部 UI 測試不退步。
- 實機（Fred）：Vision Pro 側欄應顯示 `10 支・…`；課程頁已下載的那幾集卡片有「已下載」標籤。

## 上線順序

1. 網頁先部署到伺服器（App 舊版不送資料，網頁行為不變，安全）。
2. 再裝新版 App 到 Vision Pro／iPhone。
