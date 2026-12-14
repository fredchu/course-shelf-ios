import Combine
import Foundation
import ShelfCore
import UIKit

// 一支影片的書籤與備註：跟伺服器 /api/notes 同步，沒網路先存手機
@MainActor
final class NotesStore: ObservableObject {
    let video: VideoDetail
    @Published private(set) var notes: [Note] = []      // 沒刪掉的，依 at 排序
    @Published private(set) var shotting: Set<String> = []   // 正在截圖的備註 id

    private var subscription: AnyCancellable?

    init(video: VideoDetail) {
        self.video = video
        subscription = NotificationCenter.default.publisher(for: NotesSync.changed)
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    private var nowMs: Int { Int(Date().timeIntervalSince1970 * 1000) }

    private func refresh() {
        notes = NotesSync.cache.values.filter { $0.video == video.id && !$0.deleted }.sorted {
            ($0.at, $0.created_at, $0.id) < ($1.at, $1.created_at, $1.id)
        }
    }

    func load() async {
        if let remote = try? await ShelfAPI.notes(video: video.id) {
            NotesSync.mergeServer(remote)
        }
    }

    private func bookmark(current: Double) -> Note {
        Note.bookmark(video: video.id, course: video.course, videoTitle: video.title,
                      courseTitle: video.course_title, current: current, parts: video.parts, nowMs: nowMs)
    }

    @discardableResult private func save(_ note: Note) -> Note {
        NotesSync.save(note)
        return note
    }

    @discardableResult func addBookmark(current: Double) -> Note {
        save(bookmark(current: current))
    }

    @discardableResult func addNote(current: Double, text: String) -> Note {
        save(bookmark(current: current).editing(text: text, nowMs: nowMs))
    }

    func edit(_ note: Note, text: String) {
        save((NotesSync.cache[note.id] ?? note).editing(text: text, nowMs: nowMs))
    }

    func delete(_ note: Note) {
        save((NotesSync.cache[note.id] ?? note).deleting(nowMs: nowMs))
    }

    func requestShot(_ note: Note) async {
        guard shotting.insert(note.id).inserted else { return }
        defer { shotting.remove(note.id) }
        await NotesSync.flushNow()
        guard NotesSync.cache[note.id]?.deleted != true else { return }
        let result: ShelfAPI.Shot
        if NotesSync.pending.notes[note.id] != nil {
            result = .init(shot: "failed", shot_error: "offline")
        } else {
            do {
                result = try await ShelfAPI.requestShot(note.id)
            } catch {
                result = .init(shot: "failed", shot_error: error.localizedDescription)
            }
        }
        NotesSync.updateShot(note.id, result)
    }

    func shotURL(_ note: Note) -> URL { Shelf.base.appending(path: "api/notes/shot/\(note.id).jpg") }
}

// 所有影片共用的備註待送佇列與快取，App 打開、回前景時補送
@MainActor
enum NotesSync {
    private static let cacheKey = "notes.cache.v1"
    private static let pendingKey = "notes.pending.v1"
    fileprivate private(set) static var cache: [String: Note] = load(cacheKey) ?? [:]
    fileprivate private(set) static var pending: Pending = load(pendingKey) ?? Pending()
    private static var flushing: Task<Void, Never>?

    static let changed = Notification.Name("NotesSync.changed")

    private static func saveCache() {
        save(cache, cacheKey)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    fileprivate static func updateShot(_ id: String, _ result: ShelfAPI.Shot) {
        guard var latest = cache[id] else { return }
        latest.shot = result.shot
        latest.shot_error = result.shot_error
        cache[id] = latest
        saveCache()
    }

    fileprivate static func mergeServer(_ notes: [Note]) {
        for remote in notes {
            let cached = cache[remote.id]
            let queued = pending.notes[remote.id]
            var merged = remote
            if var local = [queued, cached].compactMap({ $0 }).max(by: { $0.updated_at < $1.updated_at }),
               local.updated_at > remote.updated_at || (local.updated_at == remote.updated_at && queued != nil) {
                local.shot = remote.shot
                local.shot_error = remote.shot_error
                local.orphan = remote.orphan
                merged = local
            }
            if let cached, cached.updated_at == remote.updated_at, cached.shot == "ok", remote.shot == "none" {
                merged.shot = "ok"
                merged.shot_error = cached.shot_error
            }
            cache[remote.id] = merged
        }
        saveCache()
    }

    static func save(_ note: Note) {
        cache[note.id] = note
        saveCache()
        pending.add(note)
        save(pending, pendingKey)
        flush()
    }

    static func flushNow() async {
        await flushing?.value
        flush()
        await flushing?.value
    }

    static func flush() {
        guard flushing == nil, !pending.notes.isEmpty else { return }
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        func endTask() {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask { endTask() }
        flushing = Task { @MainActor in
            defer {
                flushing = nil
                endTask()
            }
            while !pending.notes.isEmpty {
                for note in pending.notes.values {
                    do {
                        let remote = try await ShelfAPI.saveNote(note)
                        mergeServer([remote])
                    } catch let error as HTTPStatusError where (400..<500).contains(error.code) {
                        if error.code == 408 || error.code == 429 { return }
                        if cache[note.id]?.updated_at == note.updated_at {
                            cache[note.id] = nil
                            saveCache()
                        }
                    } catch {
                        return
                    }
                    pending.sent(note)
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
