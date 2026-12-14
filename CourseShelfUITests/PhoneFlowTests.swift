#if !os(visionOS)
import XCTest

final class PhoneFlowTests: ShelfUITestCase {
    private var bookmark: XCUIElement { app.buttons["player.bookmark"] }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func openVideo() {
        launch()
        playVideo(0)
        waitUntil(20, "直向播放器或控制鈕沒出現") {
            videoCount == 1 && bookmark.exists && closeButton.exists
        }
        pauseForScreenshot()
    }

    func testFavoriteToggle() {
        openFavoriteVideo()
        tapFavorite(expect: true)
        tapFavorite(expect: false)
    }

    func testPhoneOpenAndClose() {
        openVideo()
        closeButton.tap()
        waitUntil(10, "關閉後沒有回到網頁") {
            videoCount == 0 && !bookmark.exists && web.exists
        }
        pauseForScreenshot()
    }

    func testPhoneRotate() {
        openVideo()
        XCUIDevice.shared.orientation = .landscapeLeft
        waitUntil(10, "橫向沒有切換到純影片版面") {
            app.frame.width > app.frame.height && videoCount == 1 && !bookmark.exists
        }
        pauseForScreenshot()
        XCUIDevice.shared.orientation = .portrait
        waitUntil(10, "轉回直向後影片或控制鈕沒回來") {
            app.frame.height > app.frame.width && videoCount == 1 && bookmark.exists && closeButton.exists
        }
        pauseForScreenshot()
    }
}
#endif
