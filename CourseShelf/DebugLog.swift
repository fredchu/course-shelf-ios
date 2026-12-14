import Foundation

// 除錯紀錄：送到課架伺服器的 /api/bglog（網頁版背景播放紀錄同一處），手機不接線也查得到。
// 查法：curl -s "<課架網址>/api/bglog?tail=200" | grep " ios "
@MainActor
enum DebugLog {
    private static var buffer: [String] = []
    private static var scheduled = false
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func log(_ text: String) {
        guard UserDefaults.standard.bool(forKey: "debug.log") else { return }
        buffer.append("\(clock.string(from: Date())) ios \(text)")
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { send() }
    }

    private static func send() {
        scheduled = false
        let lines = Array(buffer.prefix(500))
        buffer.removeFirst(lines.count)
        var request = URLRequest(url: Shelf.base.appending(path: "api/bglog"), timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["lines": lines])
        URLSession.shared.dataTask(with: request).resume()
    }
}
