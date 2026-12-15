import XCTest

#if os(visionOS)
// Vision Pro 雙視窗流程（規格 F2–F7、測試案例 1–10）
final class VisionFlowTests: ShelfUITestCase {
    private var webCount: Int { app.webViews.matching(identifier: "shelf.web").count }

    // 播放器視窗下方附加列的「課架」鈕在模擬器按不到，影片載入後視窗內容也被系統播放器接管。
    // 主視窗開著時改按主視窗的 test.openMain（同一個開視窗指令）；主視窗關掉時用 activate() 重新點開 App。
    // 真正的「課架」鈕列人工驗收。
    private var openMainButton: XCUIElement { app.buttons["test.openMain"] }

    private func openVideo() {
        launch()
        playVideo(0)
        waitUntil(20, "播放器視窗沒出現") { playerWindowCount == 1 }
        waitUntil(15, "控制欄或示範片標題沒出現") {
            controls.exists && title.exists && title.label == "20261001 範例講座：開場"
        }
        waitUntil(15, "影片沒出現") { videoCount == 1 }
        pauseForScreenshot()
    }

    private func checkClosed() {
        waitUntil(10, "播放器視窗沒關掉") { playerWindowCount == 0 }
        waitUntil(10, "控制欄沒消失") { !controls.exists }
        XCTAssertEqual(webCount, 1, "主視窗網頁數量錯誤")
        XCTAssertEqual(videoCount, 0, "關閉後還有影片")
        pauseForScreenshot()
    }

    private func waitForRail(_ text: String) {
        waitUntil(15, "側欄沒有顯示 \(text)") {
            web.links.matching(NSPredicate(format: "label CONTAINS %@", text)).count > 0
        }
    }

    private func downloadFirstEpisode(course: Int, expectedCount: Int) {
        app.buttons["test.course.\(course)"].tap()
        let open = app.buttons["下載這門課"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let episode = app.buttons.matching(identifier: "下載這集").firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 15))
        episode.tap()
        let count = app.staticTexts["test.savedCount"]
        waitUntil(60, "單集下載未完成") { count.exists && count.label == String(expectedCount) }
        app.buttons["關閉"].tap()
        waitUntil(10, "課程下載清單未關閉") { !count.exists }
    }

    private func deleteDownloads(_ count: Int) {
        let buttons = app.buttons.matching(identifier: "刪除")
        for remaining in (1...count).reversed() {
            waitUntil(10, "找不到刪除動作") { buttons.count == remaining }
            buttons.firstMatch.tap()
        }
        let empty = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "還沒有下載的影片"))
        waitUntil(10, "刪除後未顯示空白說明") { empty.count > 0 }
    }

    func testWebRailShowsNativeDownloads() {
        app.launchEnvironment["UITEST_CLEAR_DOWNLOADS"] = "1"
        launch()
        waitForRail("空的")
        downloadFirstEpisode(course: 0, expectedCount: 1)
        waitForRail("1 支・")
        app.buttons["已下載"].tap()
        deleteDownloads(1)
        app.buttons["關閉"].tap()
        waitForRail("空的")
    }

    func testOfflineListGroupsByCourse() {
        app.launchEnvironment["UITEST_CLEAR_DOWNLOADS"] = "1"
        launch()
        downloadFirstEpisode(course: 0, expectedCount: 1)
        // 從相同的首頁連結順序選第二門課，保留第一門課的下載。
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "UITEST_CLEAR_DOWNLOADS")
        launch()
        downloadFirstEpisode(course: 1, expectedCount: 2)
        app.buttons["已下載"].tap()
        for index in 0..<2 {
            XCTAssertTrue(app.descendants(matching: .any)["offline.group.\(index)"].waitForExistence(timeout: 10))
        }
        let total = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "已下載 2 支，共"))
        XCTAssertTrue(total.firstMatch.waitForExistence(timeout: 10))
        deleteDownloads(2)
    }

    func testOpenAndCloseFromControls() {
        openVideo()
        closeButton.tap()
        checkClosed()
    }

    private func checkSystemClose() {
        checkClosed()
        let reason = app.staticTexts["test.lastCloseReason"]
        XCTAssertTrue(reason.exists)
        XCTAssertEqual(reason.label, "fullScreenX")
    }

    func testSystemCloseStopsPlayer() {
        openVideo()
        app.buttons["test.systemClose"].tap()
        checkSystemClose()
    }

    func testSystemCloseWithMainClosedReopensMain() {
        app.launchEnvironment["UITEST_SYSTEM_CLOSE_AFTER_MAIN_CLOSE"] = "6"
        openVideo()
        closeButton.tap()
        checkClosed()
        playVideo(0)
        waitUntil(20, "第二次開片失敗") { playerWindowCount == 1 && controls.exists && videoCount == 1 }
        app.buttons["test.dismissMainWindow"].tap()
        waitUntil(5, "主視窗沒關閉") { webCount == 0 && !controls.exists }
        XCTAssertEqual(videoCount, 1)
        waitUntil(25, "系統關閉後主視窗沒有回來") { webCount == 1 }
        checkSystemClose()
    }

    func testCloseFromPlayerWindow() {
        openVideo()
        app.buttons["test.dismissPlayerWindow"].tap()
        checkClosed()
    }

    private func switchVideo(closeFirst: Bool) {
        openVideo()
        if closeFirst { closeButton.tap() }
        playVideo(1)
        waitUntil(20, "換片後播放器視窗沒出現") { playerWindowCount == 1 }
        waitUntil(20, "新影片或控制欄沒出現") {
            controls.exists && title.exists && title.label == "20261015 範例講座：只有聲音" && videoCount == 1
        }
        let newTitle = title.label
        pauseForScreenshot()
        if closeFirst { sleep(1) } // 加上截圖停留共 3 秒，檢查舊視窗的延遲關閉沒有關掉新片
        XCTAssertEqual(title.label, newTitle)
        XCTAssertTrue(controls.exists)
        XCTAssertEqual(videoCount, 1)
    }

    func testSwitchVideo() {
        switchVideo(closeFirst: false)
    }

    func testCloseThenImmediatelyOpen() {
        switchVideo(closeFirst: true)
    }

    private var noteCount: Int? {
        let tabs = app.segmentedControls["player.tabs"]
        let notes = tabs.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "備註（")).firstMatch
        guard notes.exists else { return nil }
        return Int(notes.label.dropFirst(3).dropLast())
    }

    func testPartsAndBookmark() throws {
        openVideo()
        let part = app.buttons["part.row.1"]
        waitUntil(15, "第 2 段沒出現") { part.exists }
        part.tap()
        waitUntil(10, "第 2 段沒選取") { part.isSelected }
        pauseForScreenshot()

        waitUntil(15, "示範片備註尚未載入") { (noteCount ?? 0) >= 3 }
        let baseline = try XCTUnwrap(noteCount)
        app.buttons["player.bookmark"].tap()
        waitUntil(5, "書籤沒有新增一筆備註") { noteCount == baseline + 1 }
        pauseForScreenshot()
        app.buttons["player.bookmark.undo"].tap()
        waitUntil(10, "復原後備註數不符") { noteCount == baseline }
        pauseForScreenshot()
    }

    // 主視窗關掉 → 影片繼續播 → 3 秒後播放器視窗自己發「開主視窗」（測試模式代替按「課架」鈕）→ 主視窗接上同一支影片
    func testMainWindowClosedPlayerSurvives() {
        app.launchEnvironment["UITEST_REOPEN_MAIN"] = "3"
        openVideo()
        let original = title.label
        app.buttons["test.dismissMainWindow"].tap()
        waitUntil(3, "主視窗沒關閉") { webCount == 0 && !controls.exists }
        XCTAssertEqual(videoCount, 1, "主視窗關掉後影片不見了")
        waitUntil(20, "主視窗或原影片控制欄沒回來") {
            webCount == 1 && controls.exists && title.exists && title.label == original
        }
        pauseForScreenshot()
        XCTAssertEqual(playerWindowCount, 1)
        XCTAssertEqual(videoCount, 1)
    }

    // 主視窗關掉、什麼都不按：主視窗不能自己跳回來，影片繼續播（Fred 12-14 實機回報第 4 項）
    func testMainWindowClosedStaysClosed() {
        openVideo()
        app.buttons["test.dismissMainWindow"].tap()
        waitUntil(5, "主視窗沒關閉") { webCount == 0 }
        sleep(8)
        XCTAssertEqual(webCount, 0, "主視窗自己跳回來了")
        XCTAssertEqual(videoCount, 1, "影片不見了")
    }

    // 規格 R2：主視窗關掉後出現一個不是活視窗的播放器視窗（模擬實機殘留），主視窗不可被它叫回來
    func testStrayPlayerAfterMainClosed() {
        app.launchEnvironment["UITEST_STRAY_AFTER_MAIN_CLOSE"] = "1"
        app.launchEnvironment["UITEST_REOPEN_MAIN"] = "12"
        openVideo()
        let original = title.label
        app.buttons["test.dismissMainWindow"].tap()
        waitUntil(5, "主視窗沒關閉") { webCount == 0 && !controls.exists }
        XCTAssertFalse(web.waitForExistence(timeout: 8), "主視窗過早出現")
        XCTAssertEqual(webCount, 0, "殘留的播放器視窗把主視窗叫回來了")
        XCTAssertEqual(videoCount, 1, "影片不見了")
        waitUntil(15, "測試掛鉤沒有叫回主視窗與原影片") {
            webCount == 1 && controls.exists && title.exists && title.label == original
        }
        let stray = app.staticTexts["test.strayAppear"]
        XCTAssertTrue(stray.exists)
        XCTAssertGreaterThanOrEqual(Int(stray.label) ?? 0, 1)
        XCTAssertEqual(playerWindowCount, 1, "主視窗和原播放器以外還有殘留視窗")
        XCTAssertEqual(title.label, original)
    }

    func testFavoriteToggle() {
        openFavoriteVideo()
        tapFavorite(expect: true)
        tapFavorite(expect: false)
    }

    func testFavoriteSurvivesMainReopen() {
        app.launchEnvironment["UITEST_REOPEN_MAIN"] = "3"
        openFavoriteVideo()
        tapFavorite(expect: true)
        let original = title.label
        app.buttons["test.dismissMainWindow"].tap()
        waitUntil(3, "主視窗沒關閉") { webCount == 0 && !controls.exists }
        XCTAssertEqual(videoCount, 1)
        waitUntil(20, "重開主視窗後收藏狀態沒有保留") {
            webCount == 1 && controls.exists && title.exists && title.label == original &&
                favoriteButton.exists && favoriteButton.isSelected
        }
    }

    func testSpeedToggle() {
        openVideo()
        let speed = app.buttons["player.speed2x"]
        let rate = app.staticTexts["test.rate"]
        func rates() -> [Float] {
            guard rate.exists else { return [] }
            return rate.label.split(separator: "/").compactMap { Float($0) }
        }
        waitUntil(15, "影片沒有開始播或 2× 不可按") {
            (rates().first ?? 0) > 0 && speed.exists && speed.isHittable
        }
        let selected = speed.isSelected
        for next in [!selected, selected] {
            let target: Float = next ? 2 : 1
            speed.tap()
            waitUntil(10, "速度或選取狀態未切到 \(target)×") {
                rates() == [target, target] && speed.isSelected == next
            }
        }
    }

    func testDownloadShowsState() {
        openVideo()
        let download = app.buttons["player.download"]
        waitUntil(15, "下載鈕不可按") { download.exists && download.isEnabled && download.isHittable }
        // 上一輪測試中途失敗會留下已下載的影片：先刪掉，從乾淨狀態開始
        if download.label == "已下載" {
            download.tap()
            app.alerts.buttons["刪除"].tap()
            waitUntil(10, "清不掉上一輪留下的下載") { download.label == "下載" }
        }
        XCTAssertEqual(download.label, "下載")
        download.tap()
        let confirm = app.alerts.buttons["下載"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        waitUntil(30, "沒有顯示已下載") { download.exists && download.label == "已下載" }
        pauseForScreenshot()
        download.tap()
        let delete = app.alerts.buttons["刪除"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        waitUntil(10, "刪除後沒有回到下載") { download.exists && download.label == "下載" }
    }

    func testOpenMainWhileMainOpen() {
        openVideo()
        openMainButton.tap()
        pauseForScreenshot()
        XCTAssertEqual(webCount, 1)
        XCTAssertTrue(controls.exists)
        XCTAssertEqual(playerWindowCount, 1)
        XCTAssertEqual(videoCount, 1)
    }

    func testSameVideoTwice() {
        openVideo()
        let original = title.label
        playVideo(0)
        pauseForScreenshot()
        XCTAssertEqual(title.label, original)
        XCTAssertEqual(videoCount, 1)
    }

    func testFirstLaunchSetup() {
        launch(resetServer: true)
        let address = app.textFields.firstMatch
        waitUntil(10, "沒有出現網址輸入欄") { address.exists && address.isHittable }
        pauseForScreenshot()
        address.tap()
        address.typeText(server)
        app.buttons["連線"].tap()
        waitUntil(20, "連線後網頁沒出現") { webCount == 1 && !address.exists }
        pauseForScreenshot()
    }
}
#endif
