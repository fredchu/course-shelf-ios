#if os(visionOS)
import Foundation

enum EventLog {
    private static let queue = DispatchQueue(label: "CourseShelf.vision-events", qos: .utility)
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    static func launch() {
        let now = Date()
        queue.async {
            let bundle = Bundle.main
            let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
            // Swift 沒有 __DATE__ / __TIME__，以可執行檔的最後修改時間標示建置時間。
            let built = try? bundle.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            append(now, "launch", "version=\(version) built=\(built?.ISO8601Format() ?? "?")")
        }
    }

    static func log(_ event: String, _ detail: String = "") {
        let now = Date()
        queue.async { append(now, event, detail) }
    }

    private static func append(_ date: Date, _ event: String, _ detail: String) {
        let files = FileManager.default
        let url = URL.documentsDirectory.appending(path: "vision-events.log")
        let old = URL.documentsDirectory.appending(path: "vision-events.old.log")
        let clean = detail.components(separatedBy: .newlines.union(.init(charactersIn: "\t"))).joined(separator: " ")
        let data = Data("\(clock.string(from: date))\t\(event)\t\(clean)\n".utf8)
        do {
            if files.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                let size = try handle.seekToEnd()
                if size + UInt64(data.count) <= 2 * 1024 * 1024 {
                    try handle.write(contentsOf: data)
                    return
                }
                if files.fileExists(atPath: old.path) { try files.removeItem(at: old) }
                try files.moveItem(at: url, to: old)
            }
            try data.write(to: url)
        } catch {
            NSLog("vision-events: %@", error.localizedDescription)
        }
    }
}
#endif
