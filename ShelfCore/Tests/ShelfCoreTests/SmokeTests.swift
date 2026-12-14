import XCTest
@testable import ShelfCore

final class SmokeTests: XCTestCase {
    func testBuilds() { XCTAssertNotNil(CueIndex([])) }
}
