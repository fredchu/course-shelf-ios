import AVFoundation
import Combine
import MediaPlayer
import ShelfCore
import UIKit

@MainActor
final class PlayerModel: ObservableObject {
    let videoID: String
    let player = AVPlayer()
    @Published var detail: VideoDetail?
    @Published var favorite = false
    // 自己按星星的次數（觸感回饋只跟著按的動作，不跟著伺服器讀回來的狀態）
    @Published var favoriteTaps = 0
    @Published var favoriteRejected = false
    @Published var error: String?
    @Published var subtitle: String?
    // Vision Pro：字幕已做成影片的字幕軌、由系統播放器畫，App 自己就不再畫
    @Published var nativeSubtitles = false
    #if os(visionOS)
    @Published private(set) var speed: Float = 1
    @Published var partIndex: Int? {
        didSet {
            if oldValue != partIndex, let item = player.currentItem { applyExternalMetadata(to: item) }
        }
    }
    #else
    @Published var partIndex: Int?
    #endif
    @Published var boosting = false
    @Published var nativeFullScreen = false
    private var rateBeforeBoost: Float = 1

    private let startAt: Double?
    private var cues = CueIndex([])
    private var gate = SendGate(last: -1)
    // 這台最後一次存的位置與時間，回前景時拿來比後台是不是別台較新
    private var localPosition = 0.0
    private var localAt = 0.0
    private var rates = RateTracker()
    private var lastTick: Double?
    private var lastSent = Date.distantPast
    private var timeObserver: Any?
    private var bag = Set<AnyCancellable>()
    private var commands: [(MPRemoteCommand, Any)] = []
    // 續播跳轉完成前不送進度：這時位置還是 0，送出去會把別台的進度蓋成 0
    private var ready = false
    private var stopped = false

    init(videoID: String, startAt: Double?) {
        self.videoID = videoID
        self.startAt = startAt
        NotificationCenter.default.publisher(for: FavoriteSync.changed)
            .sink { [weak self] note in
                guard let self, note.object as? String == self.videoID else { return }
                self.favorite = FavoriteSync.state(self.videoID, fallback: self.detail?.fav ?? false)
            }.store(in: &bag)
        NotificationCenter.default.publisher(for: FavoriteSync.rejectedNote)
            .sink { [weak self] note in
                guard let self, note.object as? String == self.videoID else { return }
                self.favoriteRejected = true
            }.store(in: &bag)
        let environment = ProcessInfo.processInfo.environment
        if environment["UITEST_HOOKS"] == "1", environment["UITEST_MUTE"] == "1" {
            player.isMuted = true
        }
        #if os(visionOS)
        player.publisher(for: \.defaultRate, options: [.initial, .new])
            .removeDuplicates()
            .handleEvents(receiveOutput: { [weak player] speed in
                EventLog.log("rate", "rate=\(player?.rate ?? 0) defaultRate=\(speed)")
            })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.speed = $0 }.store(in: &bag)
        player.publisher(for: \.rate, options: [.new]).removeDuplicates()
            .sink { [weak player] rate in
                EventLog.log("rate", "rate=\(rate) defaultRate=\(player?.defaultRate ?? 0)")
            }.store(in: &bag)
        #endif
    }

    func toggleFavorite() {
        guard detail != nil, !stopped else { return }
        let on = !favorite
        favoriteTaps += 1
        favoriteRejected = false
        #if os(visionOS)
        EventLog.log("tapFavorite", on ? "on" : "off")
        #endif
        FavoriteSync.toggle(videoID, to: on)
    }

    #if os(visionOS)
    func toggleSpeed2x() {
        EventLog.log("tapSpeed2x", "rate=\(player.rate) defaultRate=\(player.defaultRate)")
        let playing = player.rate > 0
        let target: Float = player.defaultRate == 2 ? 1 : 2
        player.defaultRate = target
        if playing { player.rate = target }
    }

    private func applyExternalMetadata(to item: AVPlayerItem) {
        guard let detail else { return }
        let titles = PlayerTitles.make(videoTitle: detail.title, courseTitle: detail.course_title,
                                       parts: detail.parts, partIndex: partIndex)
        func metadata(_ id: AVMetadataIdentifier, _ text: String) -> AVMetadataItem {
            let entry = AVMutableMetadataItem()
            entry.identifier = id
            entry.extendedLanguageTag = "und"
            entry.value = text as NSString
            return entry
        }
        var entries = [metadata(.commonIdentifierTitle, titles.title)]
        if let subtitle = titles.subtitle { entries.append(metadata(.iTunesMetadataTrackSubTitle, subtitle)) }
        item.externalMetadata = entries
    }
    #endif

    var currentTime: Double {
        let s = player.currentTime().seconds
        return s.isFinite ? s : 0
    }

    private var rateKey: String { "rate.\(detail?.course ?? "")" }
    private var position: Double { player.currentTime().seconds.isFinite ? player.currentTime().seconds : 0 }
    private var length: Double {
        let d = player.currentItem?.duration.seconds ?? .nan
        return d.isFinite && d > 0 ? d : (detail?.length ?? 0)
    }

    // 退出播放器自己的全螢幕時畫面重新出現、.task 會再跑一次：只開一次
    private var started = false

    private var canContinueStart: Bool {
        guard !stopped else { return false }
        #if os(visionOS)
        return !Task.isCancelled
        #else
        // iPhone 進系統全螢幕時 SwiftUI 會取消 .task，但播放仍要繼續。
        return true
        #endif
    }

    func start() async {
        DebugLog.log("開啟影片 \(videoID) 已開過=\(started)")
        guard !started, canContinueStart else { return }
        started = true
        #if os(visionOS)
        EventLog.log("modelStart", videoID)
        #endif
        do {
            ProgressSync.flush()
            FavoriteSync.flush()
            let downloads = DownloadCenter.shared
            // 有網路用後台的最新資料；沒網路但下載過，就用下載時存的資料
            let d: VideoDetail
            let timeout: TimeInterval? = downloads.localVideo(videoID) != nil && downloads.localDetail(videoID) != nil ? 4 : nil
            var fromNetwork = true
            let favTicket = FavoriteSync.ticket(videoID)
            do { d = try await ShelfAPI.video(videoID, timeout: timeout) } catch {
                guard canContinueStart else { return }
                fromNetwork = false
                guard let saved = downloads.localDetail(videoID) else { throw error }
                d = saved
            }
            guard canContinueStart else { return }
            if fromNetwork, let fav = d.fav {
                FavoriteSync.learned(videoID, fav, ticket: favTicket)
            }
            favorite = FavoriteSync.state(videoID, fallback: d.fav ?? false)
            detail = d
            // 這台離線看過、還沒送上去的進度比後台新，就從這台的位置接著播
            var resumeAt = d.position
            localPosition = d.position
            localAt = d.watched_at
            if let mine = ProgressSync.lastLocal(videoID), mine.watched_at > d.watched_at {
                resumeAt = mine.position
                localPosition = mine.position
                localAt = mine.watched_at
            }
            // 下載過的一律播手機裡的檔案（有網路也是，省流量）
            let url = downloads.localVideo(videoID) ?? Shelf.media(d.id, d.has_small ? "small" : "video")
            // 鎖定、切到別的 App 時影片照樣播（Info.plist 已開背景聲音）
            player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
            #if os(visionOS)
            await loadCues(d)
            guard canContinueStart else { return }
            let (item, native) = await SubtitleTrack.item(url: url, cues: cues.all)
            guard canContinueStart else { return }
            nativeSubtitles = native
            applyExternalMetadata(to: item)
            player.replaceCurrentItem(with: item)
            #else
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            #endif
            let saved = UserDefaults.standard.double(forKey: rateKey)
            if saved > 0 { player.defaultRate = Float(saved) }
            let target = startAt ?? ProgressRules.resumeTarget(position: resumeAt, duration: d.length > 0 ? d.length : .infinity)
            if fromNetwork { ProgressSync.remember(ProgressEntry(video: videoID, position: d.position, length: d.length, watched_at: d.watched_at)) }
            observe()
            setUpRemote(title: d.title, course: d.course_title)
            loadArtwork(url: url, at: target)
            await player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            guard canContinueStart else { return }
            gate = SendGate(last: target)
            ready = true
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
            #if !os(visionOS)
            await loadCues(d)
            #endif
        } catch {
            guard canContinueStart else { return }
            self.error = String(localized: "載入失敗：\(error.localizedDescription)")
        }
    }

    private func loadCues(_ d: VideoDetail) async {
        if let text = DownloadCenter.shared.localSubtitles(videoID) {
            cues = CueIndex(Subtitles.parse(text))
        } else if d.has_sub, let list = try? await ShelfAPI.subtitles(d.id) {
            guard canContinueStart else { return }
            cues = CueIndex(list)
        }
    }

    func stop() {
        #if os(visionOS)
        EventLog.log("modelStop", videoID)
        #endif
        report()
        stopped = true
        player.currentItem?.cancelPendingSeeks()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let fav = rates.favorite { UserDefaults.standard.set(fav, forKey: rateKey) }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        for (command, target) in commands { command.removeTarget(target) }
        commands = []
        nowPlayingBase.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        bag.removeAll()
    }

    // 按住畫面 2 倍速：只在播放中生效，放開回到按下前的速度
    func boost(_ on: Bool) {
        if on {
            guard !boosting, player.rate > 0, player.rate < 2 else { return }
            rateBeforeBoost = player.rate
            boosting = true
            player.rate = 2
        } else {
            guard boosting else { return }
            boosting = false
            if player.rate == 2 { player.rate = rateBeforeBoost }
        }
    }

    // 跳到別台的位置時不回報（那是別台存的，不是這台看的）；跳轉被下一次跳轉打斷也不回報
    func seek(to seconds: Double, report reportAfter: Bool = true) {
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, !self.stopped else { return }
                self.updateNowPlaying()
                if finished && reportAfter { self.report() }
            }
        }
    }

    // 位置沒動（差不到 1 秒）不送：送了等於拿舊位置配新時間，會蓋掉別台剛存的進度
    func report() {
        let pos = position, len = length
        guard ready, !stopped, len > 0, gate.take(pos) else { return }
        let at = Date().timeIntervalSince1970
        localPosition = pos
        localAt = at
        lastSent = Date()
        ProgressSync.submit(ProgressEntry(video: videoID, position: pos, length: len, watched_at: at))
    }

    // 回前景且暫停中：別台看得比較新就跳過去
    func checkElsewhere() async {
        guard ready, player.timeControlStatus == .paused, let d = try? await ShelfAPI.video(videoID) else { return }
        guard !stopped, player.timeControlStatus == .paused else { return }
        if let to = ProgressRules.newerElsewhere(localPosition: localPosition, localAt: localAt, remotePosition: d.position, remoteAt: d.watched_at) {
            localPosition = to
            localAt = d.watched_at
            ProgressSync.remember(ProgressEntry(video: videoID, position: d.position, length: d.length, watched_at: d.watched_at))
            gate = SendGate(last: to)
            seek(to: to, report: false)
        }
    }

    private func observe() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        player.publisher(for: \.timeControlStatus).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] status in
            guard let self else { return }
            DebugLog.log("播放狀態 \(["暫停", "等待", "播放"][status.rawValue]) 位置 \(String(format: "%.1f", position)) 等待原因 \(player.reasonForWaitingToPlay?.rawValue ?? "-")")
            if status == .paused {
                if boosting { boosting = false }
                report()
            }
            updateNowPlaying()
        }.store(in: &bag)
        player.publisher(for: \.rate).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.updateNowPlaying() }.store(in: &bag)
        if let item = player.currentItem {
            item.publisher(for: \.status).removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] status in
                guard let self, !self.stopped else { return }
                DebugLog.log("影片狀態 \(status.rawValue) 錯誤 \(item.error?.localizedDescription ?? "-")")
                if status == .failed { self.playbackFailed(item.error) }
            }.store(in: &bag)
            NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] note in
                    guard let self, !self.stopped else { return }
                    self.playbackFailed((note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error) ?? item.error)
                }.store(in: &bag)
        }
        NotificationCenter.default.publisher(for: AVPlayerItem.playbackStalledNotification)
            .sink { _ in DebugLog.log("播放卡住（stalled）") }.store(in: &bag)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.report() }.store(in: &bag)
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in ProgressSync.flush(); FavoriteSync.flush(); Task { await self?.checkElsewhere() } }.store(in: &bag)
    }

    private func playbackFailed(_ cause: Error?) {
        error = cause.map { String(localized: "播放失敗：\($0.localizedDescription)") } ?? String(localized: "播放失敗")
        DebugLog.log(error ?? "播放失敗")
    }

    private func tick(_ t: Double) {
        guard t.isFinite else { return }
        let next = cues.text(at: t)
        if next != subtitle { subtitle = next }
        let part = Parts.index(at: t, in: detail?.parts ?? [])
        if part != partIndex { partIndex = part }
        if player.rate > 0 {
            // 按住加速的時間不算進這門課的慣用速度
            if !boosting, let lastTick, t > lastTick, t - lastTick < 2 * Double(player.rate) {
                rates.add(rate: Double(player.rate), seconds: (t - lastTick) / Double(player.rate))
            }
            if Date().timeIntervalSince(lastSent) >= 5 { report() }
        }
        lastTick = t
    }

    // 鎖定畫面與 AirPods：播放、暫停、快轉／倒轉 15 秒、拖動進度
    private func setUpRemote(title: String, course: String) {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            commands.append((command, command.addTarget(handler: action)))
        }
        on(center.playCommand) { [weak self] _ in guard let self else { return .commandFailed }; player.play(); return .success }
        on(center.pauseCommand) { [weak self] _ in guard let self else { return .commandFailed }; player.pause(); return .success }
        on(center.togglePlayPauseCommand) { [weak self] _ in
            guard let p = self?.player else { return .commandFailed }
            p.timeControlStatus == .paused ? p.play() : p.pause()
            return .success
        }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        on(center.skipForwardCommand) { [weak self] _ in guard let self else { return .commandFailed }; seek(to: position + 15); return .success }
        on(center.skipBackwardCommand) { [weak self] _ in guard let self else { return .commandFailed }; seek(to: position - 15); return .success }
        // AirPods 按兩下／三下送的是下一首／上一首，接成快轉／倒轉 15 秒
        on(center.nextTrackCommand) { [weak self] _ in guard let self else { return .commandFailed }; seek(to: position + 15); return .success }
        on(center.previousTrackCommand) { [weak self] _ in guard let self else { return .commandFailed }; seek(to: position - 15); return .success }
        on(center.changePlaybackPositionCommand) { [weak self] event in
            guard let self, let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            seek(to: e.positionTime)
            return .success
        }
        nowPlayingBase = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyAlbumTitle: course]
        updateNowPlaying()
    }

    private var nowPlayingBase: [String: Any] = [:]

    // 控制中心與鎖定畫面的圖：截續播位置那一格（從頭播就截第 1 分鐘，開頭常是黑畫面）
    private func loadArtwork(url: URL, at seconds: Double) {
        Task { [weak self] in
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 600, height: 600)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 5, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 5, preferredTimescale: 600)
            let time = CMTime(seconds: seconds > 1 ? seconds : 60, preferredTimescale: 600)
            var cg = try? await generator.image(at: time).image
            if cg == nil { cg = try? await generator.image(at: .zero).image }
            guard let cg else { return }
            let image = UIImage(cgImage: cg)
            guard let self, !self.stopped, !self.nowPlayingBase.isEmpty else { return }
            self.nowPlayingBase[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            self.updateNowPlaying()
        }
    }

    private func updateNowPlaying() {
        guard !stopped, !nowPlayingBase.isEmpty else { return }
        var info = nowPlayingBase
        info[MPMediaItemPropertyPlaybackDuration] = length
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = position
        info[MPNowPlayingInfoPropertyPlaybackRate] = player.rate
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = player.defaultRate
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
