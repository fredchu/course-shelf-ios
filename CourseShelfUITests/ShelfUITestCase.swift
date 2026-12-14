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

    override func tearDown() {
        if let run = testRun, run.totalFailureCount > 0 {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "app.debugDescription"
            add(hierarchy)
        }
        super.tearDown()
    }

    let server = "http://127.0.0.1:8850"

    // 首頁只列未看完的影片。用一般播放進度讓兩支 75 秒的示範片依序出現在「接著看」。
    private func prepareVideos() {
        for id in ["talk-audio", "talk-opening"] {
            let saved = expectation(description: "準備 \(id) 進度")
            var request = URLRequest(url: URL(string: "\(server)/api/progress/\(id)")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try! JSONSerialization.data(withJSONObject: [
                "position": 16, "length": 75, "watched_at": Date().timeIntervalSince1970
            ])
            URLSession.shared.dataTask(with: request) { _, response, error in
                XCTAssertNil(error)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                saved.fulfill()
            }.resume()
            wait(for: [saved], timeout: 10)
        }
    }

    func launch(resetServer: Bool = false) {
        if resetServer {
            app.launchEnvironment["UITEST_RESET_SERVER"] = "1"
        } else {
            prepareVideos()
            app.launchArguments = ["-shelf.server", server]
        }
        app.launchEnvironment["UITEST_HOOKS"] = "1"
        app.launchEnvironment["UITEST_MUTE"] = "1"
        app.launch()
        if !resetServer {
            waitUntil(20, "主視窗網頁沒出現") { web.exists }
            // iPhone 模擬器實測偶爾首頁要超過 15 秒才出內容（網頁框在、裡面空白），放寬到 30 秒
            waitUntil(30, "首頁沒有示範片連結") {
                web.links.matching(NSPredicate(format: "label CONTAINS %@", "範例講座：開場")).count > 0
            }
        }
    }

    var web: XCUIElement { app.webViews["shelf.web"] }
    var controls: XCUIElement { app.descendants(matching: .any)["player.controls"] }
    var title: XCUIElement { app.staticTexts["player.title"] }
    var closeButton: XCUIElement { app.buttons["player.close"].firstMatch }

    // 播放器視窗數。實測兩個假象不能用：影片載入後 App 自己放在播放器視窗的東西測試看不到；
    // 視窗關掉後，畫面結構還會殘留舊視窗。改讀主視窗上測試專用的 test.sceneCount
    // （系統目前連著的視窗數），減掉主視窗 1 個。主視窗關著時讀不到，回傳 nil。
    var playerWindowCount: Int? {
        let label = app.staticTexts["test.sceneCount"]
        guard label.exists, let scenes = Int(label.label) else { return nil }
        return scenes - 1
    }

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
