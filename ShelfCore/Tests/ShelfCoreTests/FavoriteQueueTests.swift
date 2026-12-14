import Foundation
import XCTest
import ShelfCore

final class FavoriteQueueTests: XCTestCase {
    private var queue = FavoriteQueue()
    private let id = "talk-opening"

    func testToggle() {
        queue.toggle(id, to: true)
        XCTAssertEqual(queue.pending[id], true)
        XCTAssertNil(queue.known[id])
        XCTAssertFalse(queue.isEmpty)
        XCTAssertTrue(queue.state(id, fallback: false))
    }

    func testSent() {
        queue.toggle(id, to: true)
        queue.sent(id, true)
        XCTAssertNil(queue.pending[id])
        XCTAssertEqual(queue.known[id], true)
        XCTAssertTrue(queue.isEmpty)
    }

    func testOlderSuccessKeepsNewChoice() {
        queue.toggle(id, to: true)
        queue.toggle(id, to: false)
        queue.sent(id, true)
        XCTAssertEqual(queue.pending[id], false)
        XCTAssertEqual(queue.known[id], true)
        XCTAssertFalse(queue.state(id, fallback: true))
    }

    func testRejectedRestoresKnown() {
        queue.learned(id, false, ticket: queue.ticket(id))
        queue.toggle(id, to: true)
        queue.rejected(id, true)
        XCTAssertNil(queue.pending[id])
        XCTAssertEqual(queue.known[id], false)
        XCTAssertFalse(queue.state(id, fallback: true))
    }

    func testRejectedWithoutKnown() {
        queue.toggle(id, to: false)
        queue.rejected(id, false)
        XCTAssertNil(queue.pending[id])
        XCTAssertNil(queue.known[id])
        XCTAssertTrue(queue.state(id, fallback: true))
    }

    func testOlderRejectionKeepsNewChoice() {
        queue.toggle(id, to: true)
        queue.toggle(id, to: false)
        queue.rejected(id, true)
        XCTAssertEqual(queue.pending[id], false)
        XCTAssertNil(queue.known[id])
    }

    func testValidTicketUpdatesKnown() {
        queue.learned(id, false, ticket: queue.ticket(id))
        let ticket = queue.ticket(id)
        queue.toggle("other", to: true)
        queue.learned(id, true, ticket: ticket)
        XCTAssertNil(queue.pending[id])
        XCTAssertEqual(queue.known[id], true)
    }

    func testReadDuringRetryCannotOverwriteSuccess() {
        queue.toggle(id, to: true)
        let ticket = queue.ticket(id)
        queue.sent(id, true)
        queue.learned(id, false, ticket: ticket)
        XCTAssertNil(queue.pending[id])
        XCTAssertEqual(queue.known[id], true)
    }

    func testToggleInvalidatesTicketEvenAfterSuccess() {
        let ticket = queue.ticket(id)
        queue.toggle(id, to: false)
        queue.learned(id, true, ticket: ticket)
        XCTAssertEqual(queue.pending[id], false)
        XCTAssertNil(queue.known[id])
        queue.sent(id, false)
        queue.learned(id, true, ticket: ticket)
        XCTAssertNil(queue.pending[id])
        XCTAssertEqual(queue.known[id], false)
    }

    func testFallback() {
        XCTAssertNil(queue.pending[id])
        XCTAssertNil(queue.known[id])
        XCTAssertTrue(queue.state(id, fallback: true))
        XCTAssertFalse(queue.state(id, fallback: false))
    }

    func testRoundTrip() throws {
        queue.learned(id, true, ticket: queue.ticket(id))
        queue.toggle(id, to: false)
        let data = try JSONEncoder().encode(queue)
        let restored = try JSONDecoder().decode(FavoriteQueue.self, from: data)
        XCTAssertEqual(restored.pending[id], false)
        XCTAssertEqual(restored.known[id], true)
        XCTAssertEqual(restored.revision[id], 1)
        XCTAssertEqual(restored, queue)
    }

    func testMissingFields() throws {
        let restored = try JSONDecoder().decode(FavoriteQueue.self, from: Data("{}".utf8))
        XCTAssertTrue(restored.pending.isEmpty)
        XCTAssertTrue(restored.known.isEmpty)
        XCTAssertTrue(restored.revision.isEmpty)
    }

    func testRapidToggles() {
        for on in [true, false, true] { queue.toggle(id, to: on) }
        XCTAssertEqual(queue.pending, [id: true])
        XCTAssertNil(queue.known[id])
        XCTAssertEqual(queue.revision[id], 3)
    }
}
