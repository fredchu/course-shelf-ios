import Foundation

public struct Cue: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let text: String
    public init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
}

public enum Subtitles {
    public static func parse(_ text: String) -> [Cue] {
        var input = text[...]
        if input.first == "\u{FEFF}" { input.removeFirst() }
        let lines = input.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let header = lines.first, header.split(whereSeparator: \.isWhitespace).first == "WEBVTT" else { return [] }
        let blocks = lines.split { $0.allSatisfy(\.isWhitespace) }
        return blocks.dropFirst().compactMap(parseBlock).sorted { $0.start < $1.start }
    }

    private static func parseBlock(_ block: ArraySlice<Substring>) -> Cue? {
        guard let first = block.first, let token = first.split(whereSeparator: \.isWhitespace).first,
              !["NOTE", "STYLE", "REGION"].contains(token) else { return nil }
        let lines = first.contains("-->") ? block : block.dropFirst()
        guard let timing = lines.first, lines.count > 1 else { return nil }
        let fields = timing.split(whereSeparator: \.isWhitespace)
        guard fields.count >= 3, fields[1] == "-->",
              let start = timestamp(fields[0]), let end = timestamp(fields[2]), end > start else { return nil }

        let text = lines.dropFirst().joined(separator: "\n")
            .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: "\u{00A0}")
            .replacingOccurrences(of: "&amp;", with: "&")
        return Cue(start: start, end: end, text: text)
    }

    private static func timestamp(_ value: Substring) -> Double? {
        var parts = value.split(separator: ":", omittingEmptySubsequences: false)
        var hours = 0
        if parts.count == 3 {
            let field = parts.removeFirst()
            guard field.count >= 2, field.allSatisfy(\.isNumber), let h = Int(field) else { return nil }
            hours = h
        }
        guard parts.count == 2 else { return nil }
        let seconds = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard seconds.count == 2, parts[0].count == 2, seconds[0].count == 2, seconds[1].count == 3,
              [parts[0], seconds[0], seconds[1]].allSatisfy({ $0.allSatisfy(\.isNumber) }),
              let m = Int(parts[0]), m < 60, let s = Int(seconds[0]), s < 60,
              let ms = Int(seconds[1]) else { return nil }
        return Double(hours) * 3600 + Double(m * 60 + s) + Double(ms) / 1000
    }
}

public struct CueIndex: Sendable {
    private let cues: [Cue]
    private let latestEnds: [Double]
    public var all: [Cue] { cues }

    public init(_ cues: [Cue]) {
        self.cues = cues.sorted { $0.start < $1.start }
        var latest = -Double.infinity
        latestEnds = self.cues.map { cue in
            latest = max(latest, cue.end)
            return latest
        }
    }

    public func text(at t: Double) -> String? {
        var low = 0, high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].start <= t { low = mid + 1 } else { high = mid }
        }
        // Earlier cues can outlast a shorter overlapping cue.
        while low > 0 && latestEnds[low - 1] > t {
            low -= 1
            if cues[low].end > t { return cues[low].text }
        }
        return nil
    }
}
