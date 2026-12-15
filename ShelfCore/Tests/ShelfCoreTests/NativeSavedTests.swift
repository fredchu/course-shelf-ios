import XCTest
import ShelfCore

final class NativeSavedTests: XCTestCase {
    private func entry(_ id: String, _ course: String, _ seconds: Double, title: String = "影片") -> NativeSavedScript.Entry {
        .init(id: id, title: title, course: course, course_title: "課程" + course,
              bytes: 17, savedAtSeconds: seconds, hasSub: true)
    }

    func testJSON() throws {
        XCTAssertEqual(NativeSavedScript.json([]), "[]")
        XCTAssertEqual(NativeSavedScript.json([entry("1", "a", .infinity)]), "[]")
        let title = "\"\n/\\</script>\u{2028}\u{2029}"
        let json = NativeSavedScript.json([entry("1", "a", 12.3456, title: title)])
        for raw in ["<", "\u{2028}", "\u{2029}"] { XCTAssertFalse(json.contains(raw)) }
        for escape in ["\\u003c", "\\u2028", "\\u2029"] { XCTAssertTrue(json.contains(escape)) }
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row["title"] as? String, title)
        XCTAssertEqual(row["savedAt"] as? Int64, 12346)
        XCTAssertEqual(row["course_title"] as? String, "課程a")
        XCTAssertEqual(row["hasSub"] as? Bool, true)
    }

    func testOriginAndScript() throws {
        for (url, expected) in [("HTTPS://NAS.Example.COM:443/foo", "https://nas.example.com"),
                                ("http://Example.com:80/", "http://example.com"),
                                ("http://127.0.0.1:8850/a?b", "http://127.0.0.1:8850"),
                                ("http://[::1]:8850/a", "http://[::1]:8850")] {
            XCTAssertEqual(NativeSavedScript.origin(of: try XCTUnwrap(URL(string: url))), expected)
        }
        XCTAssertNil(NativeSavedScript.origin(of: URL(fileURLWithPath: "/tmp")))
        let script = NativeSavedScript.documentStartScript(json: "[]", origin: "https://nas.example.com")
        XCTAssertTrue(script.contains("location.origin === \"https://nas.example.com\""))
        XCTAssertTrue(script.contains("window.__shelfNativeSaved = []"))
    }

    func testGroups() {
        XCTAssertTrue(groupSaved([]).isEmpty)
        let groups = groupSaved([entry("1", "a", 1), entry("4", "b", 4), entry("2", "b", 2), entry("3", "a", 3)])
        XCTAssertEqual(groups.map(\.title), ["課程b", "課程a"])
        XCTAssertEqual(groups.map(\.ids), [["4", "2"], ["3", "1"]])
        XCTAssertEqual(groups.map(\.count), [2, 2])
        XCTAssertEqual(groups.map(\.bytes), [34, 34])
        XCTAssertEqual(groupSaved([entry("1", "", 1), entry("2", "", 2)]).map(\.id), ["課程"])
    }
}
