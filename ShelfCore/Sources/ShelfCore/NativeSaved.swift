import Foundation

public enum NativeSavedScript {
    public struct Entry: Encodable {
        let id, title, course, course_title: String
        let bytes: Int64
        let savedAtSeconds: Double
        let hasSub: Bool

        public init(id: String, title: String, course: String, course_title: String,
                    bytes: Int64, savedAtSeconds: Double, hasSub: Bool) {
            self.id = id
            self.title = title
            self.course = course
            self.course_title = course_title
            self.bytes = bytes
            self.savedAtSeconds = savedAtSeconds
            self.hasSub = hasSub
        }

        private enum CodingKeys: CodingKey { case id, title, course, course_title, bytes, savedAt, hasSub }

        public func encode(to encoder: Encoder) throws {
            guard let milliseconds = Int64(exactly: (savedAtSeconds * 1000).rounded()) else {
                throw EncodingError.invalidValue(savedAtSeconds, .init(codingPath: encoder.codingPath, debugDescription: "Invalid timestamp"))
            }
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(id, forKey: .id)
            try c.encode(title, forKey: .title)
            try c.encode(course, forKey: .course)
            try c.encode(course_title, forKey: .course_title)
            try c.encode(bytes, forKey: .bytes)
            try c.encode(milliseconds, forKey: .savedAt)
            try c.encode(hasSub, forKey: .hasSub)
        }
    }

    public static func json(_ entries: [Entry]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(entries) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c", options: .literal)
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    public static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = url.host?.lowercased(), !host.isEmpty else { return nil }
        if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
        var result = "\(scheme)://\(host)"
        if let port = url.port, port != (scheme == "https" ? 443 : 80) { result += ":\(port)" }
        return result
    }

    public static func documentStartScript(json: String, origin: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        guard let data = try? encoder.encode(origin) else { return "" }
        return "if (location.origin === \(String(decoding: data, as: UTF8.self))) { window.__shelfNativeSaved = \(json); }"
    }
}

public struct SavedGroup: Identifiable {
    public let id: String
    public let title: String
    public let bytes: Int64
    public let ids: [String]
    public var count: Int { ids.count }
}

public func groupSaved(_ entries: [NativeSavedScript.Entry]) -> [SavedGroup] {
    let newest = entries.sorted { $0.savedAtSeconds > $1.savedAtSeconds }
    var order: [String] = []
    var groups: [String: [NativeSavedScript.Entry]] = [:]
    for entry in newest {
        let key = entry.course.isEmpty ? entry.course_title : entry.course
        if groups[key] == nil { order.append(key) }
        groups[key, default: []].append(entry)
    }
    return order.compactMap { key in
        guard let videos = groups[key], let first = videos.first else { return nil }
        return SavedGroup(id: key, title: first.course_title, bytes: videos.reduce(0) { $0 + $1.bytes }, ids: videos.map(\.id))
    }
}
