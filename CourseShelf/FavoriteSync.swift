import Foundation
import ShelfCore
import UIKit

@MainActor
enum FavoriteSync {
    static let changed = Notification.Name("FavoriteSync.changed")
    // 伺服器拒絕（星星會退回），讓播放畫面說一聲
    static let rejectedNote = Notification.Name("FavoriteSync.rejected")
    private static let key = "favorite.queue.v1"
    private static var queue = UserDefaults.standard.data(forKey: key)
        .flatMap { try? JSONDecoder().decode(FavoriteQueue.self, from: $0) } ?? FavoriteQueue()
    private static var flushing = false

    static func state(_ video: String, fallback: Bool) -> Bool {
        queue.state(video, fallback: fallback)
    }

    static func toggle(_ video: String, to on: Bool) {
        queue.toggle(video, to: on)
        save(video)
        flush()
    }

    static func ticket(_ video: String) -> FavoriteQueue.Ticket { queue.ticket(video) }

    static func learned(_ video: String, _ on: Bool, ticket: FavoriteQueue.Ticket) {
        let previous = queue.known[video]
        queue.learned(video, on, ticket: ticket)
        if previous != queue.known[video] { save(video) }
    }

    private static func save(_ video: String) {
        if let data = try? JSONEncoder().encode(queue) { UserDefaults.standard.set(data, forKey: key) }
        NotificationCenter.default.post(name: changed, object: video)
    }

    static func flush() {
        guard !flushing, !queue.isEmpty else { return }
        flushing = true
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
            // 每輪重新取出送出途中新增或改過的選擇。
            while !queue.isEmpty {
                for (video, on) in queue.pending {
                    do {
                        try await ShelfAPI.setFavorite(video, on: on)
                        queue.sent(video, on)
                    } catch let error as HTTPStatusError where (400..<500).contains(error.code) && error.code != 408 && error.code != 429 {
                        queue.rejected(video, on)
                        NotificationCenter.default.post(name: rejectedNote, object: video)
                    } catch {
                        return
                    }
                    save(video)
                }
            }
        }
    }
}
