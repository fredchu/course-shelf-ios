import Foundation
import ShelfCore

// 離線下載：背景下載影片、字幕與影片資料到 Application Support/offline/<id>/
struct SavedVideo: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let course_title: String
    let bytes: Int64
    let savedAt: Double
}

@MainActor
final class DownloadCenter: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = DownloadCenter()

    enum State: Equatable {
        case none
        case queued
        case downloading(Double)   // 0...1
        case failed(String)
        case done

        var progress: Double {
            if case .downloading(let value) = self { return value }
            return 0
        }

        var isActive: Bool {
            switch self {
            case .queued, .downloading: return true
            default: return false
            }
        }
    }

    @Published private(set) var webSavedJSON = "[]"
    @Published private(set) var savedGroups: [SavedGroup] = []
    @Published private(set) var states: [String: State] = [:]
    @Published private(set) var saved: [SavedVideo] = []   // 新下載的在前

    // 系統在背景下載完成後叫醒 App 時給的完成通知，AppDelegate 交進來
    var backgroundCompletion: (() -> Void)?

    func state(_ id: String) -> State { states[id] ?? .none }

    private let root = URL.applicationSupportDirectory.appending(path: "offline")
    private var index: URL { root.appending(path: "index.json") }
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var waitingForRestore: [String: VideoDetail]? = [:]
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: "courseshelf.downloads")
        config.httpMaximumConnectionsPerHost = 2
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        return URLSession(configuration: config, delegate: self, delegateQueue: .main)
    }()

    private(set) var active: [String] = []
    private var titles: [String: String] = [:]
    private var queue: [String] = []
    private var lookup: Task<VideoDetail, Error>?

    func title(_ id: String) -> String? { titles[id] }

    func rememberTitles(_ videos: [CourseVideo]) {
        for video in videos { titles[video.id] = video.title }
    }

    func canStart(_ id: String) -> Bool {
        !state(id).isActive && !saved.contains { $0.id == id }
    }

    func startBatch(_ ids: [String]) {
        for id in ids where canStart(id) {
            guard directory(id) != nil else {
                states[id] = .failed(String(localized: "影片代號無效"))
                continue
            }
            active.append(id)
            queue.append(id)
            states[id] = .queued
        }
        guard lookup == nil else { return }
        processNext()
    }

    private func processNext() {
        guard let id = queue.first else { return }
        let request = Task { try await ShelfAPI.video(id, timeout: 15) }
        lookup = request
        Task {
            let result = await request.result
            lookup = nil
            defer { processNext() }
            // 取消後可能又加入同一支影片，舊請求的結果不能沿用。
            guard !request.isCancelled else { return }
            queue.removeFirst()
            guard state(id) == .queued else { return }
            do {
                let detail = try result.get()
                guard detail.id == id else { throw URLError(.cannotDecodeContentData) }
                start(detail)
            } catch {
                active.removeAll { $0 == id }
                states[id] = .failed(error.localizedDescription)
            }
        }
    }

    func cancelAll() {
        for id in active { cancel(id) }
    }

    private override init() {
        super.init()
        if uiTestHooks, ProcessInfo.processInfo.environment["UITEST_CLEAR_DOWNLOADS"] == "1" {
            try? FileManager.default.removeItem(at: root)
        }
        if let data = try? Data(contentsOf: index),
           let entries = try? JSONDecoder().decode([SavedVideo].self, from: data) {
            saved = entries.filter { videoFile($0.id) != nil }
            for entry in saved { states[entry.id] = .done }
        }
        refreshSavedCaches()
        session.getAllTasks { pending in
            DispatchQueue.main.async {
                for case let task as URLSessionDownloadTask in pending {
                    if let id = self.activeID(task) {
                        if let folder = self.directory(id),
                           let data = try? Data(contentsOf: self.pending(folder, task)) {
                            self.titles[id] = try? JSONDecoder().decode(VideoDetail.self, from: data).title
                        }
                        self.tasks[id] = task
                        self.progress(id, task)
                    } else if task.state == .running {
                        task.cancel()
                    }
                }
                let waiting = self.waitingForRestore ?? [:]
                self.waitingForRestore = nil
                for detail in waiting.values where self.tasks[detail.id] == nil {
                    self.start(detail)
                }
            }
        }
    }

    private func directory(_ id: String) -> URL? {
        guard !id.isEmpty, ![".", "..", "index.json"].contains(id.lowercased()),
              !id.contains("/"), !id.contains("|"), !id.contains("\0") else { return nil }
        return root.appending(component: id)
    }

    func start(_ detail: VideoDetail) {
        let id = detail.id
        guard let folder = directory(id) else {
            states[id] = .failed(String(localized: "影片代號無效"))
            return
        }
        if case .downloading = state(id) { return }
        guard !saved.contains(where: { $0.id == id }) else { return }
        titles[id] = detail.title
        if waitingForRestore != nil {
            waitingForRestore?[id] = detail
            return
        }
        do {
            if FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder)
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var offline = root
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try offline.setResourceValues(values)
            try enqueue(detail, asset: detail.has_small ? "small" : "video", folder: folder)
        } catch {
            fail(id, error)
        }
    }

    // 每個 task 各有一份暫存資料，重啟後也能辨識取消或重試前的舊回呼。
    private func pending(_ folder: URL, _ task: URLSessionTask) -> URL {
        folder.appending(path: "pending-\(task.taskIdentifier).json")
    }

    private func enqueue(_ detail: VideoDetail, asset: String, folder: URL) throws {
        let task = session.downloadTask(with: Shelf.media(detail.id, asset))
        task.taskDescription = "\(detail.id)|\(asset)"
        do {
            try JSONEncoder().encode(detail).write(to: pending(folder, task), options: .atomic)
        } catch {
            task.cancel()
            throw error
        }
        tasks[detail.id] = task
        progress(detail.id, task)
        task.resume()
    }

    private func activeID(_ task: URLSessionTask) -> String? {
        guard let id = task.taskDescription?.components(separatedBy: "|").first,
              let folder = directory(id) else { return nil }
        if let current = tasks[id] { return current.taskIdentifier == task.taskIdentifier ? id : nil }
        return FileManager.default.fileExists(atPath: pending(folder, task).path) ? id : nil
    }

    private func progress(_ id: String, _ task: URLSessionTask) {
        if !state(id).isActive { active.append(id) }
        let total = task.countOfBytesExpectedToReceive
        let fraction = total > 0 ? Double(task.countOfBytesReceived) / Double(total) : 0
        states[id] = .downloading(task.taskDescription == "\(id)|sub.vtt" ? 1 : min(1, max(0, fraction)))
    }

    private func fail(_ id: String, _ error: Error) {
        active.removeAll { $0 == id }
        tasks[id] = nil
        if let folder = directory(id) { try? FileManager.default.removeItem(at: folder) }
        states[id] = .failed(error.localizedDescription)
    }

    func cancel(_ id: String) {
        waitingForRestore?[id] = nil
        active.removeAll { $0 == id }
        if queue.first == id { lookup?.cancel() }
        queue.removeAll { $0 == id }
        if state(id) == .queued {
            states[id] = nil
            return
        }
        guard !saved.contains(where: { $0.id == id }), let folder = directory(id) else { return }
        tasks.removeValue(forKey: id)?.cancel()
        do {
            if FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder)
            }
            states[id] = nil
        } catch {
            states[id] = .failed(error.localizedDescription)
        }
    }

    private func saveIndex(_ entries: [SavedVideo]) throws {
        try JSONEncoder().encode(entries).write(to: index, options: .atomic)
        saved = entries
        refreshSavedCaches()
    }

    private func refreshSavedCaches() {
        let entries = saved.map { video in
            let hasSub = directory(video.id).map {
                FileManager.default.fileExists(atPath: $0.appending(path: "sub.vtt").path)
            } ?? false
            return NativeSavedScript.Entry(id: video.id, title: video.title,
                course: localDetail(video.id)?.course ?? "", course_title: video.course_title,
                bytes: video.bytes, savedAtSeconds: video.savedAt, hasSub: hasSub)
        }
        webSavedJSON = NativeSavedScript.json(entries)
        savedGroups = groupSaved(entries)
    }

    func remove(_ id: String) {
        guard let folder = directory(id), saved.contains(where: { $0.id == id }) else {
            cancel(id)
            return
        }
        do {
            if FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder)
            }
            try saveIndex(saved.filter { $0.id != id })
            states[id] = nil
        } catch {
            states[id] = .failed(error.localizedDescription)
        }
    }

    func localVideo(_ id: String) -> URL? {
        guard saved.contains(where: { $0.id == id }) else { return nil }
        return videoFile(id)
    }

    private func videoFile(_ id: String) -> URL? {
        guard let url = directory(id)?.appending(path: "video.mp4"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func localDetail(_ id: String) -> VideoDetail? {
        guard let folder = directory(id),
              let data = try? Data(contentsOf: folder.appending(path: "detail.json")) else { return nil }
        return try? JSONDecoder().decode(VideoDetail.self, from: data)
    }

    func localSubtitles(_ id: String) -> String? {
        guard let folder = directory(id) else { return nil }
        return try? String(contentsOf: folder.appending(path: "sub.vtt"), encoding: .utf8)
    }

    private func finish(_ task: URLSessionTask, location: URL?, error: Error?) {
        guard let id = activeID(task), let folder = directory(id) else { return }
        func move(at source: URL, to destination: URL) throws {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: source, to: destination)
        }
        let metadata = pending(folder, task)
        let video = folder.appending(path: "video.mp4")
        let subtitle = task.taskDescription == "\(id)|sub.vtt"
        do {
            let detail = try JSONDecoder().decode(VideoDetail.self, from: Data(contentsOf: metadata))
            guard detail.id == id else { throw URLError(.cannotDecodeContentData) }
            let status = (task.response as? HTTPURLResponse)?.statusCode
            if let location, let status, (200..<300).contains(status) {
                if subtitle {
                    try? move(at: location, to: folder.appending(path: "sub.vtt"))
                } else {
                    try move(at: location, to: video)
                    if detail.has_sub, (try? enqueue(detail, asset: "sub.vtt", folder: folder)) != nil {
                        try? FileManager.default.removeItem(at: metadata)
                        return
                    }
                }
            } else if !subtitle {
                throw error ?? URLError(.badServerResponse)
            }
            guard let size = try video.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
                throw URLError(.zeroByteResource)
            }
            try move(at: metadata, to: folder.appending(path: "detail.json"))
            let entry = SavedVideo(id: id, title: detail.title, course_title: detail.course_title,
                                   bytes: Int64(size), savedAt: Date().timeIntervalSince1970)
            try saveIndex([entry] + saved.filter { $0.id != id })
            tasks[id] = nil
            active.removeAll { $0 == id }
            states[id] = .done
        } catch {
            fail(id, error)
        }
    }

    // delegateQueue 是主佇列。同步移檔，避免回呼返回後 URLSession 刪除暫存檔。
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        MainActor.assumeIsolated { finish(downloadTask, location: location, error: nil) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        MainActor.assumeIsolated {
            if let id = activeID(downloadTask) { progress(id, downloadTask) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                didCompleteWithError error: Error?) {
        guard let error else { return }
        MainActor.assumeIsolated { finish(task, location: nil, error: error) }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            backgroundCompletion?()
            backgroundCompletion = nil
        }
    }
}
