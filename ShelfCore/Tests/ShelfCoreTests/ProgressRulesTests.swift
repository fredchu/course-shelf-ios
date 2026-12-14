import XCTest
import ShelfCore

final class ProgressRulesTests: XCTestCase {
    func testGateUsesLastAcceptedPositionInEitherDirection() {
        var gate = SendGate(last: 10)
        XCTAssertFalse(gate.take(10.99))
        XCTAssertTrue(gate.take(11))
        XCTAssertFalse(gate.take(10.01))
        XCTAssertTrue(gate.take(10))
        XCTAssertTrue(gate.take(20))
    }

    func testRemoteMustBeNewerAndMoreThanTwoSecondsAway() {
        func remote(_ position: Double, at time: Double) -> Double? {
            ProgressRules.newerElsewhere(localPosition: 10, localAt: 5, remotePosition: position, remoteAt: time)
        }
        XCTAssertNil(remote(15, at: 4))
        XCTAssertNil(remote(15, at: 5))
        XCTAssertNil(remote(12, at: 6))
        XCTAssertNil(remote(9, at: 6))
        XCTAssertEqual(remote(12.01, at: 6), 12.01)
        XCTAssertEqual(remote(7, at: 6), 7)
    }

    func testResumeTarget() {
        for position in [-1.0, 0, 95, 99, 100, 101] {
            XCTAssertEqual(ProgressRules.resumeTarget(position: position, duration: 100), 0)
        }
        XCTAssertEqual(ProgressRules.resumeTarget(position: 94.99, duration: 100), 94.99)
        XCTAssertEqual(ProgressRules.resumeTarget(position: 1, duration: 5), 0)
    }

    func testFavoriteUsesCumulativeSecondsPerRate() {
        var tracker = RateTracker()
        XCTAssertNil(tracker.favorite)
        tracker.add(rate: 1.5, seconds: 9.5)
        tracker.add(rate: 1, seconds: 8)
        XCTAssertNil(tracker.favorite)
        tracker.add(rate: 1.5, seconds: 0.5)
        XCTAssertEqual(tracker.favorite, 1.5)
        tracker.add(rate: 1, seconds: 3)
        XCTAssertEqual(tracker.favorite, 1)
    }
}
