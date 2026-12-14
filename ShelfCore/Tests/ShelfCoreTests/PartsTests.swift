import XCTest
import ShelfCore

final class PartsTests: XCTestCase {
    func testLastPartStartingAtOrBeforeTime() throws {
        let data = Data(#"[{"start":3,"title":"Intro"},{"start":10,"title":"Main"}]"#.utf8)
        let parts = try JSONDecoder().decode([Part].self, from: data)
        XCTAssertEqual(parts, [Part(start: 3, title: "Intro"), Part(start: 10, title: "Main")])
        XCTAssertNil(Parts.index(at: 0, in: []))
        XCTAssertNil(Parts.index(at: 2.99, in: parts))
        XCTAssertEqual(Parts.index(at: 3, in: parts), 0)
        XCTAssertEqual(Parts.index(at: 9.99, in: parts), 0)
        XCTAssertEqual(Parts.index(at: 10, in: parts), 1)
        XCTAssertEqual(Parts.index(at: 100, in: parts), 1)
    }
}
