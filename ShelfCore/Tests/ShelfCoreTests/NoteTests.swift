import Foundation
import ShelfCore
import XCTest

final class NoteTests: XCTestCase {
    private func bookmark(_ current: Double) -> Note {
        Note.bookmark(video: "v", course: "c", videoTitle: "Video", courseTitle: "Course",
                      current: current, parts: [Part(start: 2, title: "A"), Part(start: 10, title: "B")], nowMs: 100)
    }

    func testIDsAreUnpaddedBase64URL() {
        let ids = Set((0..<32).map { _ in NoteID.make() })
        XCTAssertEqual(ids.count, 32)
        for id in ids {
            XCTAssertNotNil(id.range(of: "^[A-Za-z0-9_-]{22}$", options: .regularExpression))
            let base64 = id.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            XCTAssertEqual(Data(base64Encoded: base64 + "==")?.count, 16)
        }
    }

    func testBookmarkUsesRoundedRewoundPosition() {
        let note = bookmark(12.94)
        XCTAssertEqual(note.id.count, 22)
        XCTAssertEqual(note, Note(id: note.id, video: "v", course: "c", scope: "time", at: 9.9,
                                  part_title: "A", text: "", shot: "none", shot_error: "", created_at: 100,
                                  updated_at: 100, deleted: false, video_title: "Video", course_title: "Course"))
        XCTAssertEqual(bookmark(12.96).part_title, "B")
        XCTAssertEqual(bookmark(1).at, 0)
        XCTAssertEqual(bookmark(1).part_title, "")
    }

    func testChangesAdvanceTimestampAndPreserveOtherFields() {
        let note = bookmark(10)
        var expected = note
        expected.text = "edit"
        expected.updated_at = 101
        let edited = note.editing(text: "edit", nowMs: 90)
        XCTAssertEqual(edited, expected)
        expected.deleted = true
        expected.updated_at = 102
        XCTAssertEqual(edited.deleting(nowMs: 101), expected)
        XCTAssertEqual(note.editing(text: "later", nowMs: 200).updated_at, 200)
        XCTAssertEqual(note.deleting(nowMs: 200).updated_at, 200)
    }

    func testRequestBodyExcludesOnlyServerFields() throws {
        var note = bookmark(12.94).editing(text: "備註", nowMs: 120).deleting(nowMs: 130)
        note.shot = "failed"
        note.shot_error = "error"
        note.orphan = true
        var expected = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(note)) as? [String: Any])
        for key in ["shot", "shot_error", "orphan"] { expected[key] = nil }
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: note.requestBody()) as? NSDictionary)
        XCTAssertEqual(body, expected as NSDictionary)
    }
}
