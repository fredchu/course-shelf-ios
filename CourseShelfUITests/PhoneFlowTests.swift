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

    // 課程頁的星星：只收藏、不開播放器（不會動到「接著看」）
    func testCourseStarFavoritesWithoutPlaying() {
        let id = "talk-opening"
        addTeardownBlock { self.setServerFav(id, false) }
        setServerFav(id, false)
        launch()
        let course = web.links.matching(NSPredicate(format: "label == %@", "講座")).firstMatch
        waitUntil(15, "首頁沒有課程連結") { course.exists && course.isHittable }
        course.tap()
        // 網頁裡有開關狀態（aria-pressed）的按鈕，iOS 回報成 Switch
        let star = web.switches.matching(NSPredicate(format: "label CONTAINS %@", "收藏「20261001 範例講座：開場」")).firstMatch
        let end = Date().addingTimeInterval(20)
        while Date() < end && !(star.exists && star.isHittable) { usleep(300_000) }
        if !(star.exists && star.isHittable) {
            let tree = XCTAttachment(string: web.debugDescription)
            tree.name = "course-tree"
            tree.lifetime = .keepAlways
            add(tree)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "course-missing-star"
            shot.lifetime = .keepAlways
            add(shot)
            XCTFail("課程頁沒有星星")
            return
        }
        for on in [true, false] {
            star.tap()
            waitUntil(10, "伺服器沒收到收藏：\(on)") { serverFav(id) == on }
            XCTAssertEqual(videoCount, 0, "點星星不該開播放器")
            XCTAssertFalse(title.exists, "點星星不該開播放器")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = on ? "course-star-on" : "course-star-off"
            shot.lifetime = .keepAlways
            add(shot)
        }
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
