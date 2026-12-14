import Foundation

// 備註與書籤（伺服器 /api/notes 的資料格式）
public struct Note: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var video: String
    public var course: String
    public var scope: String          // "time" | "part"
    public var at: Double
    public var part_title: String
    public var text: String
    public var shot: String           // "none" | "ok" | "failed"
    public var shot_error: String
    public var created_at: Int        // 毫秒
    public var updated_at: Int        // 毫秒
    public var deleted: Bool
    public var video_title: String
    public var course_title: String
    public var orphan: Bool?

    public init(id: String, video: String, course: String, scope: String, at: Double, part_title: String, text: String,
                shot: String, shot_error: String, created_at: Int, updated_at: Int, deleted: Bool,
                video_title: String, course_title: String, orphan: Bool? = nil) {
        self.id = id; self.video = video; self.course = course; self.scope = scope; self.at = at
        self.part_title = part_title; self.text = text; self.shot = shot; self.shot_error = shot_error
        self.created_at = created_at; self.updated_at = updated_at; self.deleted = deleted
        self.video_title = video_title; self.course_title = course_title; self.orphan = orphan
    }
}

public enum NoteID {
    public static func make() -> String {
        let bytes = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        return bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

public extension Note {
    static func bookmark(video: String, course: String, videoTitle: String, courseTitle: String,
                         current: Double, parts: [Part], nowMs: Int) -> Note {
        let at = max(0, ((current - 3) * 10).rounded() / 10)
        let title = Parts.index(at: at, in: parts).map { parts[$0].title } ?? ""
        return Note(id: NoteID.make(), video: video, course: course, scope: "time", at: at,
             part_title: title, text: "", shot: "none",
             shot_error: "", created_at: nowMs, updated_at: nowMs, deleted: false, video_title: videoTitle, course_title: courseTitle)
    }

    func deleting(nowMs: Int) -> Note {
        var copy = self
        copy.deleted = true
        copy.updated_at = max(nowMs, updated_at + 1)
        return copy
    }

    func editing(text: String, nowMs: Int) -> Note {
        var copy = self
        copy.text = text
        copy.updated_at = max(nowMs, updated_at + 1)
        return copy
    }

    private struct RequestBody: Encodable {
        let id, video, course, scope: String
        let at: Double
        let part_title, text: String
        let created_at, updated_at: Int
        let deleted: Bool
        let video_title, course_title: String
    }

    func requestBody() throws -> Data {
        try JSONEncoder().encode(RequestBody(
            id: id, video: video, course: course, scope: scope, at: at,
            part_title: part_title, text: text, created_at: created_at,
            updated_at: updated_at, deleted: deleted, video_title: video_title,
            course_title: course_title
        ))
    }
}
