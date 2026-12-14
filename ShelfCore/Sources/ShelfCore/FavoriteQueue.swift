public struct FavoriteQueue: Codable, Equatable, Sendable {
    public private(set) var pending: [String: Bool] = [:]
    public private(set) var known: [String: Bool] = [:]
    public private(set) var revision: [String: Int] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        pending = try values.decodeIfPresent([String: Bool].self, forKey: .pending) ?? [:]
        known = try values.decodeIfPresent([String: Bool].self, forKey: .known) ?? [:]
        revision = try values.decodeIfPresent([String: Int].self, forKey: .revision) ?? [:]
    }

    public var isEmpty: Bool { pending.isEmpty }

    public func state(_ video: String, fallback: Bool) -> Bool {
        pending[video] ?? known[video] ?? fallback
    }

    public mutating func toggle(_ video: String, to on: Bool) {
        pending[video] = on
        revision[video, default: 0] += 1
    }

    public mutating func sent(_ video: String, _ on: Bool) {
        known[video] = on
        if pending[video] == on { pending[video] = nil }
    }

    public mutating func rejected(_ video: String, _ on: Bool) {
        if pending[video] == on { pending[video] = nil }
    }

    public struct Ticket: Equatable, Sendable {
        fileprivate let revision: Int
        fileprivate let hadPending: Bool
    }

    public func ticket(_ video: String) -> Ticket {
        Ticket(revision: revision[video] ?? 0, hadPending: pending[video] != nil)
    }

    public mutating func learned(_ video: String, _ on: Bool, ticket: Ticket) {
        // 讀取時還在補送，或讀取途中改過，都不能用舊回應覆蓋新選擇。
        guard !ticket.hadPending, ticket.revision == (revision[video] ?? 0), pending[video] == nil else { return }
        known[video] = on
    }
}
