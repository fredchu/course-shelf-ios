import Foundation
import ShelfCore
import XCTest

final class PendingTests: XCTestCase {
    private let older = ProgressEntry(video: "a", position: 50, length: 100, watched_at: 10)
    private let newer = ProgressEntry(video: "a", position: 20, length: 100, watched_at: 10.5)
    private let other = ProgressEntry(video: "b", position: 5, length: 80, watched_at: 10)
    private var pending = Pending()

    private let note = Note.bookmark(video: "a", course: "c", videoTitle: "V", courseTitle: "C",
                                     current: 5, parts: [], nowMs: 10)

    func testNotesKeepLatestPerIDAndReplaceOnTie() {
        var second = note
        second.id = "second"
        let edited = note.editing(text: "new", nowMs: 20)
        pending.add(note)
        pending.add(second)
        pending.add(edited)
        pending.add(note)
        pending.sent(note)
        XCTAssertEqual(pending.notes, [note.id: edited, second.id: second])
        let replacement = note.deleting(nowMs: 20)
        pending.add(replacement)
        XCTAssertEqual(pending.notes[note.id], replacement)
        pending.sent(edited)
        XCTAssertEqual(pending.notes, [second.id: second])
    }

    func testMixedQueueRoundTripAndEmptiness() throws {
        pending.add(note)
        pending.add(older)
        let data = try JSONEncoder().encode(pending)
        XCTAssertEqual(try JSONDecoder().decode(Pending.self, from: data), pending)
        pending.sent(older)
        XCTAssertFalse(pending.isEmpty)
        pending.sent(note)
        XCTAssertTrue(pending.isEmpty)
    }

    func testLegacyProgressOnlyJSON() throws {
        let data = try JSONEncoder().encode(["progress": ["a": older]])
        let decoded = try JSONDecoder().decode(Pending.self, from: data)
        XCTAssertEqual(decoded.progress, ["a": older])
        XCTAssertTrue(decoded.notes.isEmpty)
    }

    func testAddToEmpty() {
        pending.add(older)
        XCTAssertEqual(pending.progress, ["a": older])
    }

    func testOlderAddIgnored() {
        pending.add(newer)
        pending.add(older)
        XCTAssertEqual(pending.progress["a"], newer)
    }

    func testNewerAddReplacesOnlySameVideo() {
        pending.add(older)
        pending.add(other)
        pending.add(newer)
        XCTAssertEqual(pending.progress, ["a": newer, "b": other])
    }

    func testEqualTimestampReplaces() {
        let replacement = ProgressEntry(video: "a", position: 60, length: 100, watched_at: 10)
        pending.add(older)
        pending.add(replacement)
        XCTAssertEqual(pending.progress["a"], replacement)
    }

    func testSentRemovesMatchingVideoAndTimestamp() {
        pending.add(older)
        pending.add(other)
        pending.sent(ProgressEntry(video: "a", position: 40, length: 100, watched_at: 10))
        XCTAssertEqual(pending.progress, ["b": other])
    }

    func testStaleSentKeepsNewerEntry() {
        pending.add(newer)
        pending.sent(older)
        XCTAssertEqual(pending.progress["a"], newer)
    }

    func testSentForUnknownVideoDoesNothing() {
        pending.add(older)
        pending.sent(other)
        XCTAssertEqual(pending.progress, ["a": older])
    }

    func testIsEmpty() {
        XCTAssertTrue(pending.isEmpty)
        pending.add(older)
        XCTAssertFalse(pending.isEmpty)
        pending.sent(older)
        XCTAssertTrue(pending.isEmpty)
    }

    func testJSONRoundTripPreservesWatchedAtKey() throws {
        pending.add(newer)
        pending.add(other)
        let data = try JSONEncoder().encode(pending)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let progress = try XCTUnwrap(json["progress"] as? [String: [String: Any]])
        XCTAssertEqual(progress["a"]?["watched_at"] as? Double, newer.watched_at)
        XCTAssertEqual(try JSONDecoder().decode(Pending.self, from: data), pending)
    }
}
