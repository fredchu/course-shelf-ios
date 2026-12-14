import XCTest

// 自動操作測試的共用底：對本機示範課架 http://127.0.0.1:8850 啟動 App、開片、判斷視窗。
// 規格與第 0 步實測結果：docs/plan-vision.md「自動操作測試」。
class ShelfUITestCase: XCTestCase {
    let app = XCUIApplication()

    var isVision: Bool {
        #if os(visionOS)
        return true
        #else
        return false
        #endif
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func launch(resetServer: Bool = false) {
        if resetServer {
            app.launchEnvironment["UITEST_RESET_SERVER"] = "1"
        } else {
            app.launchArguments = ["-shelf.server", "http://127.0.0.1:8850"]
        }
        app.launchEnvironment["UITEST_HOOKS"] = "1"
        app.launch()
        if !resetServer {
            XCTAssertTrue(web.waitForExistence(timeout: 20), "主視窗網頁沒出現")
            sleep(2)
        }
    }

    var web: XCUIElement { app.webViews["shelf.web"] }
    var controls: XCUIElement { app.descendants(matching: .any)["player.controls"] }
    var title: XCUIElement { app.staticTexts["player.title"] }
    var closeButton: XCUIElement { app.buttons["player.close"].firstMatch }

    // 播放器視窗：visionOS 看 ornament 上的測試鈕（視窗在它就在）
    var playerWindowCount: Int { app.buttons.matching(identifier: "test.dismissPlayerWindow").count }

    // 正在顯示的影片數：visionOS 數系統播放鈕；iPhone 數 player.video
    var videoCount: Int {
        if isVision {
            return app.buttons.matching(identifier: "UIA.LinearMediaKit.PlaybackControls.toggle-playback").count
        }
        return app.descendants(matching: .any).matching(identifier: "player.video").count
    }

    // 讓網頁自己點第 n 支不同的影片（visionOS 模擬器點不到網頁連結）
    func playVideo(_ n: Int) {
        app.buttons["test.play.\(n)"].tap()
    }

    func waitUntil(_ timeout: TimeInterval = 15, _ message: String, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return }
            usleep(300_000)
        }
        XCTFail(message)
    }

    // 主 session 從外面截圖用：關鍵狀態停一下
    func pauseForScreenshot() { sleep(2) }
}
