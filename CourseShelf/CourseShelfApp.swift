import AVFoundation
import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    #if os(visionOS)
    func application(_ application: UIApplication, didDiscardSceneSessions sessions: Set<UISceneSession>) {
        EventLog.log("discardSessions", sessions.map { $0.persistentIdentifier.sessionTag }.joined(separator: ","))
        let hub = PlayerHub.shared
        hub.mainSessions.subtract(sessions.map(\.persistentIdentifier))
        guard let id = hub.playerSessionID, sessions.contains(where: { $0.persistentIdentifier == id }) else { return }
        hub.windowGone(hub.liveWindow, force: true, reason: "discardSessions")
    }
    #endif

    // 背景下載全部完成時系統叫醒 App，把完成通知交給下載中心
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        MainActor.assumeIsolated { DownloadCenter.shared.backgroundCompletion = completionHandler }
    }
}

@main
struct CourseShelfApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage("shelf.server") private var server = ""

    #if os(visionOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif

    init() {
        #if os(visionOS)
        EventLog.launch()
        _ = PlayerHub.shared
        if uiTestHooks, ProcessInfo.processInfo.environment["UITEST_RESET_SERVER"] == "1" {
            UserDefaults.standard.removeObject(forKey: "shelf.server")
        }
        #endif
        _ = DownloadCenter.shared
        // 鎖定、切到別的 App 時聲音繼續播
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        #if os(visionOS)
        WindowGroup(id: "main", for: String.self) { _ in
            ZStack {
                if server.isEmpty {
                    ServerSetupView { _ in }.frame(minWidth: 900)
                } else {
                    RootView().id(server).frame(minWidth: 900, minHeight: 500)
                }
            }
            .background { SceneReader(role: "main", value: "main").allowsHitTesting(false) }
            .onAppear {
                let hub = PlayerHub.shared
                hub.reopenMainFor = nil
                hub.mainEverAppeared = true
                hub.mainWindowCount += 1
                EventLog.log("mainAppear", "mainWindowCount=\(hub.mainWindowCount)")
            }
            .onDisappear {
                PlayerHub.shared.mainWindowCount -= 1
                EventLog.log("mainDisappear", "mainWindowCount=\(PlayerHub.shared.mainWindowCount)")
            }
        } defaultValue: { "main" }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .onChange(of: server) { _, _ in PlayerHub.shared.close(reason: "serverChange") }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                ProgressSync.flush()
                NotesSync.flush()
                FavoriteSync.flush()
            }
        }

        WindowGroup(id: "player", for: String.self) { $value in
            PlayerWindowRoot(value: value)
        }
        .restorationBehavior(.playerWindow)
        .defaultSize(width: 1280, height: 720)
        // 播放器視窗開在主視窗右邊，不要疊在主視窗前面擋住網頁和控制欄
        .defaultWindowPlacement { _, context in
            if let main = context.windows.first(where: { $0.id == "main" }) {
                WindowPlacement(.trailing(main))
            } else {
                WindowPlacement()
            }
        }
        #else
        WindowGroup {
            if server.isEmpty {
                ServerSetupView { _ in }
            } else {
                RootView().id(server)
            }
        }
        #endif
    }
}

// 自動操作測試的掛鉤開關：只有測試程式帶 UITEST_HOOKS=1 啟動時才會出現測試用按鈕
let uiTestHooks = ProcessInfo.processInfo.environment["UITEST_HOOKS"] == "1"

#if os(visionOS)

private extension String {
    // 模擬器的 persistentIdentifier 可能共用 bundle ID 前綴。
    var sessionTag: String { count > 12 ? "\(prefix(6))…\(suffix(6))" : self }
}

private extension SceneRestorationBehavior {
    static var playerWindow: Self {
        if #available(visionOS 26, *) { return .disabled }
        return .automatic
    }
}

@MainActor final class PlayerHub: ObservableObject {
    static let shared = PlayerHub()
    static let uiTestSystemClose = Notification.Name("PlayerHub.uiTestSystemClose")
    static let uiTestDismissPlayer = Notification.Name("PlayerHub.uiTestDismissPlayer")

    struct Session {
        let generation: Int
        let videoID: String
        let model: PlayerModel
        let startTask: Task<Void, Never>

        @MainActor func stop() {
            startTask.cancel()
            model.stop()
        }
    }

    @Published private(set) var session: Session?
    @Published private(set) var liveWindow: String?
    @Published private(set) var closedCount = 0
    @Published var mainWindowCount = 0
    @Published var mainEverAppeared = false
    @Published var strayAppear = 0
    #if DEBUG
    @Published var nextMark = 1
    #endif
    var playerSessionID: String?
    var reopenMainFor: String?
    private(set) var lastCloseReason = "none"
    var mainMissing: Bool {
        mainWindowCount == 0 || !UIApplication.shared.connectedScenes.contains {
            mainSessions.contains($0.session.persistentIdentifier)
        }
    }
    // 主視窗的 scene；判斷「播放器斷線時主視窗還在前景」用，不能拿系統全螢幕自己開的 scene 來算
    var mainSessions = Set<String>()

    private init() {
        let events: [(Notification.Name, String)] = [
            (UIScene.willConnectNotification, "sceneConnect"), (UIScene.didActivateNotification, "sceneActivate"),
            (UIScene.willDeactivateNotification, "sceneDeactivate"), (UIScene.didEnterBackgroundNotification, "sceneBackground"),
            (UIScene.willEnterForegroundNotification, "sceneForeground"), (UIScene.didDisconnectNotification, "sceneDisconnect")
        ]
        for (name, event) in events {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let scene = note.object as? UIScene else { return }
                    self?.sceneEvent(event, scene)
                }
            }
        }
    }

    private func sceneEvent(_ event: String, _ scene: UIScene) {
        let id = scene.session.persistentIdentifier
        let scenes = UIApplication.shared.connectedScenes
        let states = scenes.map { scene in
            let state: String
            switch scene.activationState {
            case .foregroundActive: state = "foregroundActive"
            case .foregroundInactive: state = "foregroundInactive"
            case .background: state = "background"
            default: state = "unattached"
            }
            return "\(scene.session.persistentIdentifier.sessionTag):\(state)"
        }.sorted().joined(separator: ",")
        let name = scene.session.configuration.name ?? ""
        let role = mainSessions.contains(id) ? "main" :
            (id == playerSessionID ? "player" : (["main", "player"].contains(name) ? name : "?"))
        EventLog.log(event, "session=\(id.sessionTag) role=\(role) scenes=[\(states)]")
        if event == "sceneDisconnect" { mainSessions.remove(id) }
        // Vision Pro 的影片一載入系統就報「進入全螢幕」且不再報結束，force: false 會永遠被全螢幕保護擋掉（12-14 紀錄）。
        // 改看主視窗：播放器斷線當下主視窗在前景＝使用者關了播放器；主視窗不在前景就不關，保住背景續播。
        if event == "sceneDisconnect", id == playerSessionID, scenes.contains(where: {
            $0 !== scene && mainSessions.contains($0.session.persistentIdentifier)
                && ($0.activationState == .foregroundActive || $0.activationState == .foregroundInactive)
        }) {
            windowGone(liveWindow, force: true, reason: "disconnect")
        }
    }
    private var generation = 0

    func play(_ req: PlayRequest) -> String {
        reopenMainFor = nil
        let target = liveWindow ?? UUID().uuidString
        defer { EventLog.log("play", "video=\(req.id) window=\(target.prefix(6)) generation=\(generation)") }
        if liveWindow == nil { liveWindow = target }
        if session?.videoID == req.id, session?.model.error == nil { return target }

        session?.stop()
        generation += 1
        let model = PlayerModel(videoID: req.id, startAt: req.at)
        session = Session(generation: generation, videoID: req.id, model: model,
                          startTask: Task { await model.start() })
        return target
    }

    func close(reason: String) {
        reopenMainFor = reason == "fullScreenX" && mainMissing ? liveWindow : nil
        guard session != nil || liveWindow != nil else { return }
        EventLog.log("close", "reason=\(reason)")
        session?.stop()
        if uiTestHooks { lastCloseReason = reason }
        session = nil
        liveWindow = nil
        playerSessionID = nil
        closedCount += 1
    }

    func isLive(_ value: String?) -> Bool { value != nil && value == liveWindow }

    func windowGone(_ value: String?, force: Bool, reason: String = "disappear") {
        let closing = isLive(value) && (force || session?.model.nativeFullScreen != true)
        EventLog.log("windowGone", "window=\(value?.prefix(6) ?? "?") force=\(force) closed=\(closing)")
        if closing { close(reason: reason) }
    }
}

#if DEBUG
private struct MarkButton: View {
    @ObservedObject private var hub = PlayerHub.shared
    var body: some View {
        Button("記號 \(hub.nextMark)") {
            EventLog.log("mark", String(hub.nextMark))
            hub.nextMark += 1
        }.accessibilityIdentifier("debug.mark")
    }
}
#endif

private final class WindowBinding {
    var id: String?
    var visible = false
    var requestedMain = false
    var rescue: Task<Void, Never>?
}

private struct SceneReader: UIViewRepresentable {
    let role: String
    let value: String?
    var binding: WindowBinding? = nil

    final class Reader: UIView {
        var source: SceneReader?
        private var recorded = Set<String>()
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recordSession()
        }

        func recordSession() {
            guard let source, let scene = window?.windowScene else { return }
            let id = scene.session.persistentIdentifier
            source.binding?.id = id
            if source.role == "player", PlayerHub.shared.isLive(source.value) { PlayerHub.shared.playerSessionID = id }
            if source.role == "main" { PlayerHub.shared.mainSessions.insert(id) }
            if recorded.insert(id).inserted {
                EventLog.log("sceneBind", "session=\(id.sessionTag) role=\(source.role) window=\(source.value?.prefix(6) ?? "?")")
            }
        }
    }

    func makeUIView(context: Context) -> Reader { Reader() }
    func updateUIView(_ view: Reader, context: Context) {
        view.source = self
        view.recordSession()
    }
}

private struct PlayerWindowRoot: View {
    let value: String?
    @ObservedObject private var hub = PlayerHub.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var binding = WindowBinding()
    private var info: String { "window=\(value?.prefix(6) ?? "?") live=\(hub.isLive(value))" }

    var body: some View {
        ZStack {
            Color.black
            if hub.isLive(value), let s = hub.session {
                PlayerScreen(model: s.model, role: .video).id(s.generation)
            }
        }
        .background { SceneReader(role: "player", value: value, binding: binding).allowsHitTesting(false) }
        // 測試用：影片載入後系統播放器接管整個視窗、附加列在模擬器也按不到，改由主視窗的測試鈕通知這裡關窗
        .onReceive(NotificationCenter.default.publisher(for: PlayerHub.uiTestDismissPlayer)) { _ in
            if uiTestHooks { dismissWindow() }
        }
        // 測試用：附加列的「課架」鈕在模擬器按不到；主視窗關掉指定秒數後，改由這裡發同一個開主視窗指令
        .task(id: hub.mainWindowCount) {
            guard uiTestHooks, let seconds = Int(ProcessInfo.processInfo.environment["UITEST_REOPEN_MAIN"] ?? ""), seconds > 0,
                  hub.mainWindowCount == 0, hub.isLive(value) else { return }
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled, hub.mainWindowCount == 0 { openWindow(id: "main", value: "main") }
        }
        .task(id: hub.mainWindowCount) {
            guard uiTestHooks, hub.mainWindowCount == 0, hub.isLive(value),
                  let seconds = Int(ProcessInfo.processInfo.environment["UITEST_SYSTEM_CLOSE_AFTER_MAIN_CLOSE"] ?? ""),
                  seconds > 0 else { return }
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, hub.mainWindowCount == 0, hub.isLive(value) else { return }
            NotificationCenter.default.post(name: PlayerHub.uiTestSystemClose, object: nil)
        }
        // 測試用：主視窗關掉 1 秒後開一個不是活視窗的播放器視窗，模擬實機殘留的舊視窗（規格 R2）
        .task(id: hub.mainWindowCount) {
            guard uiTestHooks, ProcessInfo.processInfo.environment["UITEST_STRAY_AFTER_MAIN_CLOSE"] == "1",
                  hub.mainWindowCount == 0, hub.isLive(value) else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, hub.mainWindowCount == 0 { openWindow(id: "player", value: UUID().uuidString) }
        }
        .ornament(attachmentAnchor: .scene(.bottom)) {
            HStack {
                Button("課架") {
                    EventLog.log("tapOpenMain")
                    openWindow(id: "main", value: "main")
                }.accessibilityIdentifier("player.openMain")
                #if DEBUG
                MarkButton()
                #endif
            }.padding(8).glassBackgroundEffect()
        }
        .onAppear {
            binding.visible = true
            EventLog.log("playerAppear", info)
            if uiTestHooks, !hub.isLive(value) { hub.strayAppear += 1 }
            reconcileWindow()
        }
        .onChange(of: hub.mainEverAppeared) { _, _ in reconcileWindow() }
        .onChange(of: hub.liveWindow) { _, _ in reconcileWindow() }
        .onChange(of: hub.mainWindowCount) { _, _ in reconcileWindow() }
        .onDisappear {
            binding.visible = false
            binding.rescue?.cancel()
            binding.rescue = nil
            EventLog.log("playerDisappear", info)
            hub.windowGone(value, force: false)
        }
    }

    private func reconcileWindow() {
        // 只有按叉叉的視窗負責叫回主視窗；等 mainAppear 後才關自己。
        if let value, !hub.isLive(value), value == hub.reopenMainFor, hub.mainMissing {
            guard !binding.requestedMain else { return }
            binding.requestedMain = true
            EventLog.log("playerDecide", "reopenMain \(info)")
            openWindow(id: "main", value: "main")
            return
        }
        if hub.isLive(value) {
            EventLog.log("playerDecide", "stay \(info)")
        } else if hub.mainWindowCount > 0 || hub.mainEverAppeared {
            EventLog.log("playerDecide", "dismissSelf \(info)")
            guard binding.visible, binding.rescue == nil else { return }
            let id = binding.id
            binding.rescue = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                defer { binding.rescue = nil }
                guard binding.visible else { return }
                let detail = "session=\(id?.sessionTag ?? "?") \(info)"
                guard let id, id == binding.id, !hub.isLive(value), id != hub.playerSessionID,
                      let scene = UIApplication.shared.connectedScenes.first(where: { $0.session.persistentIdentifier == id }) else {
                    EventLog.log("dismissRescueSkip", detail)
                    return
                }
                EventLog.log("dismissNoEffect", detail)
                UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
            }
            dismissWindow()
        } else {
            EventLog.log("playerDecide", "openMain \(info)")
            openWindow(id: "main", value: "main")
        }
    }
}
#endif

struct PlayRequest: Identifiable, Hashable {
    let id: String
    let at: Double?
}

struct RootView: View {
    #if !os(visionOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif
    @State private var request: PlayRequest?
    @State private var reloadToken = 0
    @State private var courseID: String?
    @ObservedObject private var downloads = DownloadCenter.shared
    @State private var showCourse = false
    @State private var showOffline = false
    @State private var pendingOfflineID: String?
    #if os(visionOS)
    @ObservedObject private var hub = PlayerHub.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var handledCloseCount = PlayerHub.shared.closedCount
    #endif

    private var shelf: some View {
        ZStack(alignment: .bottomTrailing) {
            ShelfWebView(
                reloadToken: reloadToken,
                savedJSON: downloads.webSavedJSON,
                onPlay: { request = $0 },
                onCourse: { courseID = $0 },
                onSaved: { if request == nil { showOffline = true } },
                onOffline: { if request == nil { showOffline = true } }
            )
            .ignoresSafeArea(edges: .bottom)

            VStack(spacing: 12) {
                if uiTestHooks {
                    #if os(visionOS)
                    HStack {
                        Button { NotificationCenter.default.post(name: PlayerHub.uiTestSystemClose, object: nil) } label: {
                            floatingIcon("xmark.circle")
                        }
                        .accessibilityLabel("模擬全螢幕叉叉")
                        .accessibilityIdentifier("test.systemClose")
                        Button { dismissWindow() } label: { floatingIcon("xmark") }
                            .accessibilityLabel("關閉主視窗")
                            .accessibilityIdentifier("test.dismissMainWindow")
                    }
                    .background {
                        Text(verbatim: hub.lastCloseReason).foregroundStyle(.clear)
                            .accessibilityIdentifier("test.lastCloseReason")
                    }
                    Button { NotificationCenter.default.post(name: PlayerHub.uiTestDismissPlayer, object: nil) } label: {
                        floatingIcon("rectangle.badge.xmark")
                    }
                    .accessibilityLabel("關閉播放器視窗")
                    .accessibilityIdentifier("test.dismissPlayerWindow")
                    Button { openWindow(id: "main", value: "main") } label: { floatingIcon("rectangle.stack") }
                        .accessibilityLabel("叫出課架主視窗")
                        .accessibilityIdentifier("test.openMain")
                    // 系統目前連著的視窗數（主視窗＋播放器視窗）。關窗時畫面不一定收到消失通知，只有這個數字準
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        Text("\(UIApplication.shared.connectedScenes.count)")
                            .font(.caption2)
                            .accessibilityIdentifier("test.sceneCount")
                    }
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        let player = hub.session?.model.player
                        Text(verbatim: "\(player?.rate ?? 0)/\(player?.defaultRate ?? 0)")
                            .font(.caption2).accessibilityIdentifier("test.rate")
                    }
                    Text("\(hub.strayAppear)").font(.caption2).accessibilityIdentifier("test.strayAppear")
                    #endif
                    ForEach(0..<2, id: \.self) { n in
                        HStack {
                            Button {
                                NotificationCenter.default.post(name: ShelfWebView.uiTestClick, object: n, userInfo: ["course": true])
                            } label: { floatingIcon("book") }
                            .accessibilityIdentifier("test.course.\(n)")
                            Button { NotificationCenter.default.post(name: ShelfWebView.uiTestClick, object: n) } label: {
                                floatingIcon("\(n + 1).circle")
                            }
                            .accessibilityLabel("測試：點第 \(n + 1) 支影片")
                            .accessibilityIdentifier("test.play.\(n)")
                        }
                    }
                }
                #if os(visionOS) && DEBUG
                MarkButton()
                #endif
                if let courseID {
                    Button { showCourse = true } label: {
                        floatingIcon("square.and.arrow.down.on.square")
                    }
                    .accessibilityLabel("下載這門課")
                    .sheet(isPresented: $showCourse) {
                        CourseDownloadSheet(courseID: courseID)
                            .overlay(alignment: .bottomLeading) {
                                if uiTestHooks {
                                    Text(verbatim: String(downloads.saved.count))
                                        .accessibilityIdentifier("test.savedCount")
                                        .allowsHitTesting(false)
                                }
                            }
                    }
                }
                Button { showOffline = true } label: {
                    floatingIcon("arrow.down.circle.fill")
                        .overlay { downloadProgress }
                }
                .accessibilityLabel("已下載")
            }
            .padding(.trailing, 20)
            .padding(.bottom, 20)
        }
    }

    private var layout: some View {
        #if os(visionOS)
        HStack(spacing: 0) {
            shelf
            if let s = hub.session {
                PlayerScreen(model: s.model, role: .controls)
                    .id(s.generation)
                    .frame(width: 420)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("player.controls")
            }
        }
        .tint(Theme.tint)
        .onChange(of: request) { _, req in
            guard let req else { return }
            request = nil
            openWindow(id: "player", value: hub.play(req))
        }
        .task(id: hub.closedCount) { [count = hub.closedCount] in
            guard count != handledCloseCount else { return }
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            handledCloseCount = count
            guard !Task.isCancelled, hub.session == nil else { return }
            reloadToken += 1
        }
        #else
        shelf
        .tint(Theme.tint)
        .onAppear {
            ProgressSync.flush()
            NotesSync.flush()
            FavoriteSync.flush()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                ProgressSync.flush()
                NotesSync.flush()
                FavoriteSync.flush()
            }
        }
        #endif
    }

    var body: some View {
        layout
        .sheet(isPresented: $showOffline, onDismiss: {
            if let id = pendingOfflineID {
                pendingOfflineID = nil
                request = PlayRequest(id: id, at: nil)
            }
        }) {
            OfflineListView { id in
                pendingOfflineID = id
                showOffline = false
            }
        }
        #if !os(visionOS)
        // 關掉播放畫面時最後一筆進度還在送，等一下再重新整理網頁，首頁才看得到新進度
        .fullScreenCover(item: $request, onDismiss: {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if request == nil { reloadToken += 1 }
            }
        }) { req in
            PlayerScreen(videoID: req.id, startAt: req.at)
        }
        #endif
    }

    // 下載中：「已下載」鈕底部進度（全部下載中影片的平均），右上角標還剩幾支
    @ViewBuilder
    private var downloadProgress: some View {
        let ids = downloads.active
        if !ids.isEmpty {
            let done = ids.map { downloads.state($0).progress }.reduce(0, +) / Double(ids.count)
            ZStack(alignment: .topTrailing) {
                Color.white.opacity(0.25)
                    .frame(height: 4)
                    .overlay(alignment: .leading) {
                        Theme.manilaLit.scaleEffect(x: min(max(done, 0), 1), anchor: .leading)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .animation(.linear(duration: 0.3), value: done)
                Text("\(ids.count)")
                    .font(Theme.numeric(12, bold: true))
                    .foregroundStyle(Theme.manilaInk)
                    .environment(\.colorScheme, .light)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Theme.manilaLit, in: RoundedRectangle(cornerRadius: Theme.radiusSmall))
                    .offset(x: 6, y: -6)
            }
            .accessibilityLabel("下載中 \(ids.count) 支，\(Int(done * 100))%")
        }
    }

    private func floatingIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 24))
            .foregroundStyle(.white)
            .frame(width: 52, height: 52)
            .background(Theme.green, in: RoundedRectangle(cornerRadius: Theme.radius))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
    }
}
