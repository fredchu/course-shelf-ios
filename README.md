# 課架 iPhone App（course-shelf-ios）

[課架 course-shelf](https://github.com/fredchu/course-shelf) 的 iPhone 原生 App：播放畫面用 iPhone 系統播放器，其他頁面直接用你的課架網站。

The native iPhone app for [course-shelf](https://github.com/fredchu/course-shelf): videos play in the system player, and every other page is your own course-shelf site.

| 播放 Player | 段落與備註 Parts & notes | 整門課下載 Course download |
|---|---|---|
| ![播放](docs/screenshots/player.png) | ![備註](docs/screenshots/notes.png) | ![下載](docs/screenshots/course-download.png) |

> 截圖用的是 course-shelf `scripts/make_sample.py` 產生的彩條範例片。
> Screenshots use the colour-bar sample videos from course-shelf's `scripts/make_sample.py`.

## 為什麼要 App Why an app

網頁版在 iPhone 上要靠瀏覽器的行為才能鎖定畫面繼續聽，解鎖時偶爾會跳回鎖定那一刻。App 用系統播放器，這些問題都沒有。

On iPhone the web version relies on browser quirks to keep playing with the screen locked, and can jump back when you unlock. The app uses the system player, so it doesn't.

## 能做什麼 Features

- **鎖定畫面、背景繼續播**；鎖定畫面與 AirPods 可以快轉、倒轉 15 秒。
  **Background and lock-screen playback**; skip ±15 s from the lock screen or AirPods.
- **跨裝置接著看**：進度存在你的課架伺服器，電腦網頁版和手機互相接得上；沒網路時先存在手機，連上再補送。
  **Resume anywhere** — progress lives on your server; offline progress is sent when you reconnect.
- **下載離線看**：單集、整章、整門課；下載前看得到會用掉多少容量；切到背景也會繼續下載。
  **Offline downloads** — one lesson, a chapter or a whole course, with sizes shown first; downloads continue in the background.
- **按住畫面兩倍速**，放開回原速；全螢幕也可以。
  **Hold for 2×** — release to go back to your speed, also in full screen.
- **段落**：點時間跳轉；打橫或全螢幕時點左上角的段落名稱，右邊打開段落清單。
  **Parts** — jump to a section; in landscape or full screen, tap the part name for a side list.
- **書籤與備註**：跟網頁版共用，可以請伺服器截圖。
  **Bookmarks and notes**, shared with the web app, with server-side screenshots.
- **打橫自動全螢幕、字幕、每門課記住慣用速度、深色模式、繁體中文與英文介面。**
  **Landscape full screen, subtitles, per-course speed, dark mode, Traditional Chinese and English UI.**

## ⚠️ 先讀這兩點 Read this first

1. **要先有自己架好的課架伺服器。** 這個 App 本身不放影片，只是連到你的伺服器。伺服器怎麼架見 [course-shelf](https://github.com/fredchu/course-shelf)。課架沒有登入，伺服器只能放在家用網路或 Tailscale 這類私人網路裡。
   **You need your own course-shelf server.** The app stores no videos of its own. course-shelf has no login, so keep the server on your home network or a private network such as Tailscale.
2. **不在 App Store 上。** 要用 Xcode 自己編、裝到自己的 iPhone。免費的 Apple 帳號也能裝，但 7 天要重裝一次；付費開發者帳號是一年。
   **Not on the App Store.** Build it with Xcode and install it on your own iPhone. A free Apple account works but the install expires after 7 days; a paid developer account lasts a year.

## 安裝 Install

需要：Mac、Xcode（以 Xcode 27.2 測試）、[XcodeGen](https://github.com/yonaskolb/XcodeGen)、iOS 17 以上的 iPhone（打開開發者模式）。在 iPhone 16 Plus、iOS 27.2.1 實機測試。
Requires a Mac, Xcode (tested with 27.2), XcodeGen, and an iPhone on iOS 17 or later with Developer Mode on. Tested on an iPhone 16 Plus running iOS 27.2.1.

```bash
brew install xcodegen
git clone https://github.com/fredchu/course-shelf-ios.git
cd course-shelf-ios
cp Config/Local.example.xcconfig Config/Local.xcconfig
# 編輯 Config/Local.xcconfig：填你的開發者團隊代號與套件代號
# Edit Config/Local.xcconfig: your development team ID and a bundle ID of your own
xcodegen generate
open CourseShelf.xcodeproj
```

在 Xcode 選你的 iPhone，按執行。第一次打開 App 會請你輸入課架網址，例如 `https://shelf.example.ts.net`。

Pick your iPhone in Xcode and press Run. On first launch the app asks for your course-shelf address.

開發者團隊代號在 Xcode → Settings → Accounts 裡你的帳號旁邊，或 Apple Developer 網站的 Membership 頁。
Your team ID is in Xcode → Settings → Accounts, or on the Membership page of the Apple Developer site.

## 程式結構 Layout

- `CourseShelf/`：App 本體（SwiftUI）。播放畫面 `PlayerScreen.swift`、網頁殼 `ShelfWebView.swift`、下載 `Downloads.swift`、進度補送 `ProgressSync.swift`、書籤備註 `NotesStore.swift`。
  The app (SwiftUI): player, web shell, downloads, progress queue, notes.
- `ShelfCore/`：不依賴畫面的邏輯（字幕解析、進度規則、段落、備註資料），用 `swift test` 測。
  UI-free logic (subtitles, progress rules, parts, notes) with tests: `cd ShelfCore && swift test`.
- `CourseShelf/Theme.swift`：顏色與字型，照課架網頁版的設計系統（借書卡與日期章）。
  Colours and type from course-shelf's design system.

## 除錯紀錄 Debug log

設定 → 「傳送播放除錯紀錄到伺服器」打開後，播放過程會送到你課架伺服器的 `/api/bglog`。只在回報播放問題時打開。

Settings → “Send playback debug log” posts playback events to your server's `/api/bglog`. Turn it on only when reporting a playback problem.

## 字型 Fonts

App 內附兩套開源字型（SIL Open Font License 1.1）：Noto Serif TC Black（標題）、Courier Prime（數字）。授權檔在 `CourseShelf/Fonts/`。

Bundles Noto Serif TC Black and Courier Prime under the SIL Open Font License 1.1; licences are in `CourseShelf/Fonts/`.

## 授權 License

MIT
