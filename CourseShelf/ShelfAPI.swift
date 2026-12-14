import Foundation
import ShelfCore

enum Shelf {
    private static var server: String {
        UserDefaults.standard.string(forKey: "shelf.server") ?? ""
    }

    static var base: URL {
        (isConfigured ? URL(string: server) : nil) ?? URL(string: "http://127.0.0.1:8850")!
    }

    static var isConfigured: Bool { !server.isEmpty }

    static func save(_ url: URL) {
        let value = url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        UserDefaults.standard.set(value, forKey: "shelf.server")
    }

    static func normalize(_ text: String) -> URL? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.contains("://") { value = "https://" + value }
        while value.hasSuffix("/") { value.removeLast() }
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty,
              url.port.map({ (1...65535).contains($0) }) ?? true,
              url.query == nil, url.fragment == nil else { return nil }
        return url
    }

    static func check(_ url: URL) async throws {
        let request = URLRequest(url: url.appending(path: "api/home"), timeoutInterval: 10)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw HTTPStatusError(code: http.statusCode) }
        guard let home = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              home["courses"] != nil else { throw URLError(.cannotParseResponse) }
    }

    static func media(_ id: String, _ asset: String) -> URL {
        base.appending(path: "api/media/\(id)/\(asset)")
    }
}

struct VideoDetail: Codable {
    let id: String
    let title: String
    let course: String
    let course_title: String
    let fav: Bool?
    let has_sub: Bool
    let has_small: Bool
    let position: Double
    let length: Double
    let watched_at: Double
    let parts: [Part]
    let download_bytes: Int64?   // 離線下載會用掉的容量；舊伺服器或舊的 detail.json 沒有
}

// 容量給人看：「215 MB」「1.2 GB」
func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

// 手機還剩多少空間（系統願意給 App 放重要檔案的量）
func freeSpace() -> Int64? {
    try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        .volumeAvailableCapacityForImportantUsage
}

struct CourseInfo: Decodable { let title: String }
struct CourseVideo: Decodable, Identifiable {
    let id: String
    let title: String
    let duration_hint: String?
    let download_bytes: Int64?
}
struct CourseChapter: Decodable {
    let title: String?
    let videos: [CourseVideo]
}
struct CourseDetail: Decodable {
    let course: CourseInfo
    let chapters: [CourseChapter]
}

struct HTTPStatusError: Error { let code: Int }

enum ShelfAPI {
    static func course(_ id: String) async throws -> CourseDetail {
        let url = Shelf.base.appending(path: "api/courses").appending(component: id)
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 15))
        try check(response)
        return try JSONDecoder().decode(CourseDetail.self, from: data)
    }

    static func video(_ id: String, timeout: TimeInterval? = nil) async throws -> VideoDetail {
        var request = URLRequest(url: Shelf.base.appending(path: "api/videos/\(id)"))
        if let timeout { request.timeoutInterval = timeout }
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)
        return try JSONDecoder().decode(VideoDetail.self, from: data)
    }

    static func setFavorite(_ id: String, on: Bool) async throws {
        let url = Shelf.base.appending(path: "api/favorites").appending(component: id)
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(["on": on])
        let (_, response) = try await URLSession.shared.data(for: request)
        try check(response)
    }

    static func subtitles(_ id: String) async throws -> [Cue] {
        let (data, response) = try await URLSession.shared.data(from: Shelf.media(id, "sub.vtt"))
        try check(response)
        return Subtitles.parse(String(decoding: data, as: UTF8.self))
    }

    static func saveProgress(_ id: String, position: Double, length: Double, at: Double) async throws {
        var request = URLRequest(url: Shelf.base.appending(path: "api/progress/\(id)"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["position": position, "length": length, "watched_at": at])
        let (_, response) = try await URLSession.shared.data(for: request)
        try check(response)
    }

    static func notes(video: String) async throws -> [Note] {
        struct Response: Decodable { let notes: [Note] }
        let url = Shelf.base.appending(path: "api/notes").appending(queryItems: [
            URLQueryItem(name: "video", value: video),
            URLQueryItem(name: "include_deleted", value: "true")
        ])
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 4))
        try check(response)
        return try JSONDecoder().decode(Response.self, from: data).notes
    }

    static func saveNote(_ note: Note) async throws -> Note {
        struct Response: Decodable { let note: Note }
        var request = URLRequest(url: Shelf.base.appending(path: "api/notes/\(note.id)"), timeoutInterval: 10)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try note.requestBody()
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)
        return try JSONDecoder().decode(Response.self, from: data).note
    }

    struct Shot: Decodable {
        let shot: String
        let shot_error: String
    }

    static func requestShot(_ id: String) async throws -> Shot {
        var request = URLRequest(url: Shelf.base.appending(path: "api/notes/\(id)/shot"), timeoutInterval: 70)
        request.httpMethod = "POST"
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)
        return try JSONDecoder().decode(Shot.self, from: data)
    }

    private static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw HTTPStatusError(code: http.statusCode)
        }
    }
}
