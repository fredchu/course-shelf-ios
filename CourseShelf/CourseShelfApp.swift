import AVFoundation
import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    #if os(visionOS)
    func application(_ application: UIApplication, didDiscardSceneSessions sessions: Set<UISceneSession>) {
        let hub = PlayerHub.shared
        guard let id = hub.playerSessionID, sessions.contains(where: { $0.persistentIdentifier == id }) else { return }
        hub.windowGone(hub.liveWindow, force: true)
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
            .onAppear { PlayerHub.shared.mainWindowCount += 1 }
            .onDisappear { PlayerHub.shared.mainWindowCount -= 1 }
        } defaultValue: { "main" }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .onChange(of: server) { _, _ in PlayerHub.shared.close() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                ProgressSync.flush()
                NotesSync.flush()
            }
        }

        WindowGroup(id: "player", for: String.self) { $value in
            PlayerWindowRoot(value: value)
        }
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
private let uiTestHooks = ProcessInfo.processInfo.environment["UITEST_HOOKS"] == "1"

#if os(visionOS)

@MainActor final class PlayerHub: ObservableObject {
    static let shared = PlayerHub()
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
    var playerSessionID: String?
    private var generation = 0

    func play(_ req: PlayRequest) -> String {
        let target = liveWindow ?? UUID().uuidString
        if liveWindow == nil { liveWindow = target }
        if session?.videoID == req.id, session?.model.error == nil { return target }

        session?.stop()
        generation += 1
        let model = PlayerModel(videoID: req.id, startAt: req.at)
        session = Session(generation: generation, videoID: req.id, model: model,
                          startTask: Task { await model.start() })
        return target
    }

    func close() {
        guard session != nil || liveWindow != nil else { return }
        session?.stop()
        session = nil
        liveWindow = nil
        playerSessionID = nil
        closedCount += 1
    }

    func isLive(_ value: String?) -> Bool { value != nil && value == liveWindow }

    func windowGone(_ value: String?, force: Bool) {
        guard isLive(value), force || session?.model.nativeFullScreen != true else { return }
        close()
    }
}

// 只追蹤播放器所屬的 scene；進背景斷線並不代表使用者關窗。
private struct PlayerSceneReader: UIViewRepresentable {
    let value: String?

    final class Reader: UIView {
        var value: String?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recordSession()
        }

        func recordSession() {
            guard PlayerHub.shared.isLive(value), let scene = window?.windowScene else { return }
            PlayerHub.shared.playerSessionID = scene.session.persistentIdentifier
        }
    }

    func makeUIView(context: Context) -> Reader { Reader() }
    func updateUIView(_ view: Reader, context: Context) {
        view.value = value
        view.recordSession()
    }
}

private struct PlayerWindowRoot: View {
    let value: String?
    @ObservedObject private var hub = PlayerHub.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        ZStack {
            Color.black
            if hub.isLive(value), let s = hub.session {
                PlayerScreen(model: s.model, role: .video).id(s.generation)
            }
        }
        .background { PlayerSceneReader(value: value).allowsHitTesting(false) }
        // 測試用：影片載入後系統播放器接管整個視窗、附加列在模擬器也按不到，改由主視窗的測試鈕通知這裡關窗
        .onReceive(NotificationCenter.default.publisher(for: PlayerHub.uiTestDismissPlayer)) { _ in
            if uiTestHooks { dismissWindow() }
        }
        // 測試用：附加列的「課架」鈕在模擬器按不到；主視窗關掉 3 秒後，改由這裡發同一個開主視窗指令
        .task(id: hub.mainWindowCount) {
            guard uiTestHooks, ProcessInfo.processInfo.environment["UITEST_REOPEN_MAIN"] == "1",
                  hub.mainWindowCount == 0, hub.isLive(value) else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled, hub.mainWindowCount == 0 { openWindow(id: "main", value: "main") }
        }
        // 測試用：主視窗關掉 1 秒後開一個不是活視窗的播放器視窗，模擬實機殘留的舊視窗（規格 R2）
        .task(id: hub.mainWindowCount) {
            guard uiTestHooks, ProcessInfo.processInfo.environment["UITEST_STRAY_AFTER_MAIN_CLOSE"] == "1",
                  hub.mainWindowCount == 0, hub.isLive(value) else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, hub.mainWindowCount == 0 { openWindow(id: "player", value: UUID().uuidString) }
        }
        .ornament(attachmentAnchor: .scene(.bottom)) {
            Button("課架") { openWindow(id: "main", value: "main") }
                .accessibilityIdentifier("player.openMain")
                .padding(8)
                .glassBackgroundEffect()
        }
        .onAppear { reconcileWindow() }
        .onChange(of: hub.liveWindow) { _, _ in reconcileWindow() }
        .onChange(of: hub.mainWindowCount) { _, _ in reconcileWindow() }
        .onDisappear { hub.windowGone(value, force: false) }
    }

    private func reconcileWindow() {
        guard !hub.isLive(value) else { return }
        if hub.mainWindowCount > 0 {
            dismissWindow()
        } else {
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
                onPlay: { request = $0 },
                onCourse: { courseID = $0 },
                onSaved: { if request == nil { showOffline = true } },
                onOffline: { if request == nil { showOffline = true } }
            )
            .ignoresSafeArea(edges: .bottom)

            VStack(spacing: 12) {
                if uiTestHooks {
                    #if os(visionOS)
                    Button { dismissWindow() } label: { floatingIcon("xmark") }
                        .accessibilityLabel("關閉主視窗")
                        .accessibilityIdentifier("test.dismissMainWindow")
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
                    #endif
                    ForEach(0..<2, id: \.self) { n in
                        Button { NotificationCenter.default.post(name: ShelfWebView.uiTestClick, object: n) } label: {
                            floatingIcon("\(n + 1).circle")
                        }
                        .accessibilityLabel("測試：點第 \(n + 1) 支影片")
                        .accessibilityIdentifier("test.play.\(n)")
                    }
                }
                if let courseID {
                    Button { showCourse = true } label: {
                        floatingIcon("square.and.arrow.down.on.square")
                    }
                    .accessibilityLabel("下載這門課")
                    .sheet(isPresented: $showCourse) { CourseDownloadSheet(courseID: courseID) }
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
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                ProgressSync.flush()
                NotesSync.flush()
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
