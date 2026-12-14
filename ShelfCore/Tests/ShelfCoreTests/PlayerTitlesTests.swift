import XCTest
import ShelfCore

final class PlayerTitlesTests: XCTestCase {
    private let parts = [Part(start: 0, title: "開場"), Part(start: 10, title: "重點")]

    func testPartTakesPriorityAndUsesOneBasedNumber() {
        let result = PlayerTitles.make(videoTitle: "影片", courseTitle: "課程", parts: parts, partIndex: 1)
        XCTAssertEqual(result.title, "影片")
        XCTAssertEqual(result.subtitle, "2. 重點")
    }

    func testInvalidIndexFallsBackToCourse() {
        for index in [-1, parts.count] {
            let result = PlayerTitles.make(videoTitle: "影片", courseTitle: "課程", parts: parts, partIndex: index)
            XCTAssertEqual(result.subtitle, "課程")
        }
    }

    func testMissingIndexFallsBackToCourse() {
        let result = PlayerTitles.make(videoTitle: "影片", courseTitle: "課程", parts: parts, partIndex: nil)
        XCTAssertEqual(result.subtitle, "課程")
    }

    func testNoCourseOrPartOmitsSubtitle() {
        let result = PlayerTitles.make(videoTitle: "影片", courseTitle: "", parts: [], partIndex: nil)
        XCTAssertEqual(result.title, "影片")
        XCTAssertNil(result.subtitle)
    }
}
