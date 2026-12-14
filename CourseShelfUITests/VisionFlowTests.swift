import XCTest

#if os(visionOS)
// Vision Pro 雙視窗流程（規格 F2–F7、測試案例 1–10）
final class VisionFlowTests: ShelfUITestCase {
    // 案例 1＋2：開片 → 播放器視窗與控制欄出現 → 控制欄關閉 → 兩者都消失、網頁還在
    func testOpenAndCloseFromControls() {
        launch()
        playVideo(0)
        waitUntil(20, "播放器視窗沒出現") { playerWindowCount == 1 }
        waitUntil(15, "控制欄沒出現") { controls.exists && title.exists }
        waitUntil(15, "影片沒出現") { videoCount == 1 }
        pauseForScreenshot()

        closeButton.tap()
        waitUntil(10, "播放器視窗沒關掉") { playerWindowCount == 0 }
        waitUntil(10, "控制欄沒消失") { !controls.exists }
        XCTAssertTrue(web.exists, "網頁不見了")
        XCTAssertEqual(videoCount, 0, "關閉後還有影片")
        pauseForScreenshot()
    }
}
#endif
