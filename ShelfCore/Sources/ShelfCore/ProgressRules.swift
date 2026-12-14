public struct SendGate: Sendable {
    private var last: Double

    public init(last: Double) { self.last = last }

    public mutating func take(_ position: Double) -> Bool {
        guard abs(position - last) >= 1 else { return false }
        last = position
        return true
    }
}

public enum ProgressRules {
    public static func newerElsewhere(localPosition: Double, localAt: Double, remotePosition: Double, remoteAt: Double) -> Double? {
        guard remoteAt > localAt, abs(remotePosition - localPosition) > 2 else { return nil }
        return remotePosition
    }

    public static func resumeTarget(position: Double, duration: Double) -> Double {
        position > 0 && position < duration - 5 ? position : 0
    }
}

public struct RateTracker: Sendable {
    private var totals: [Double: Double] = [:]

    public init() {}

    public mutating func add(rate: Double, seconds: Double) {
        totals[rate, default: 0] += seconds
    }

    public var favorite: Double? {
        guard let best = totals.max(by: { $0.value < $1.value }), best.value >= 10 else { return nil }
        return best.key
    }
}
