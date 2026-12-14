import Foundation
import ShelfCore
import UIKit

// 進度先記在手機上再送：送不出去（沒網路）就排隊，回前景或下次送成功時補送。
// 另外記住每支影片這台最後看到哪，沒網路打開已下載的影片時從這裡接著播
@MainActor
enum ProgressSync {
    private static let pendingKey = "progress.pending.v1"
    private static let lastKey = "progress.last.v1"
    private static var pending: Pending = load(pendingKey) ?? Pending()
    private static var last: [String: ProgressEntry] = load(lastKey) ?? [:]
    private static var flushing = false

    static func remember(_ entry: ProgressEntry) {
        if let current = last[entry.video], current.watched_at >= entry.watched_at { return }
        last[entry.video] = entry
        save(last, lastKey)
    }

    static func submit(_ entry: ProgressEntry) {
        if (last[entry.video]?.watched_at ?? -1) <= entry.watched_at {
            last[entry.video] = entry
            save(last, lastKey)
        }
        pending.add(entry)
        save(pending, pendingKey)
        flush()
    }

    // 這台記得的最後位置
    static func lastLocal(_ video: String) -> ProgressEntry? { last[video] }

    static func flush() {
        guard !flushing, !pending.isEmpty else { return }
        flushing = true
        // 暫停中進背景時 App 可能馬上被凍結，先跟系統要一點時間把進度送完
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func endTask() {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask { endTask() }
        Task { @MainActor in
            defer {
                flushing = false
                endTask()
            }
            while !pending.isEmpty {
                for entry in pending.progress.values {
                    do {
                        try await ShelfAPI.saveProgress(entry.video, position: entry.position, length: entry.length, at: entry.watched_at)
                    } catch let error as HTTPStatusError where (400..<500).contains(error.code) {
                        // 這筆被伺服器拒絕，略過後繼續送下一筆
                    } catch {
                        return
                    }
                    pending.sent(entry)
                    save(pending, pendingKey)
                }
            }
        }
    }

    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
}
