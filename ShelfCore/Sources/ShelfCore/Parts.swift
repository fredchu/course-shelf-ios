public struct Part: Codable, Equatable, Sendable {
    public let start: Int
    public let title: String
    public init(start: Int, title: String) { self.start = start; self.title = title }
}

public enum Parts {
    public static func index(at t: Double, in parts: [Part]) -> Int? {
        parts.lastIndex { Double($0.start) <= t }
    }
}
