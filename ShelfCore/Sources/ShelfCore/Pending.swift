public struct ProgressEntry: Codable, Equatable, Sendable {
    public let video: String
    public let position: Double
    public let length: Double
    public let watched_at: Double

    public init(video: String, position: Double, length: Double, watched_at: Double) {
        self.video = video
        self.position = position
        self.length = length
        self.watched_at = watched_at
    }
}

public struct Pending: Codable, Equatable, Sendable {
    public private(set) var progress: [String: ProgressEntry] = [:]

    public private(set) var notes: [String: Note] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        progress = try container.decodeIfPresent([String: ProgressEntry].self, forKey: .progress) ?? [:]
        notes = try container.decodeIfPresent([String: Note].self, forKey: .notes) ?? [:]
    }

    public mutating func add(_ entry: ProgressEntry) {
        if let current = progress[entry.video], current.watched_at > entry.watched_at {
            return
        }
        progress[entry.video] = entry
    }

    public mutating func add(_ note: Note) {
        if let current = notes[note.id], current.updated_at > note.updated_at { return }
        notes[note.id] = note
    }

    public mutating func sent(_ note: Note) {
        guard notes[note.id]?.updated_at == note.updated_at else { return }
        notes[note.id] = nil
    }

    public mutating func sent(_ entry: ProgressEntry) {
        guard progress[entry.video]?.watched_at == entry.watched_at else { return }
        progress[entry.video] = nil
    }

    public var isEmpty: Bool { progress.isEmpty && notes.isEmpty }
}
