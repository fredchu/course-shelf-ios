import AVFoundation
import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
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

    init() {
        _ = DownloadCenter.shared
        // 鎖定、切到別的 App 時聲音繼續播
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }

    var body: some Scene {
        WindowGroup {
            if server.isEmpty {
                ServerSetupView { _ in }
            } else {
                RootView().id(server)
            }
        }
    }
}

struct PlayRequest: Identifiable, Equatable {
    let id: String
    let at: Double?
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var request: PlayRequest?
    @State private var reloadToken = 0
    @State private var courseID: String?
    @ObservedObject private var downloads = DownloadCenter.shared
    @State private var showCourse = false
    @State private var showOffline = false
    @State private var pendingOfflineID: String?

    var body: some View {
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
        // 關掉播放畫面時最後一筆進度還在送，等一下再重新整理網頁，首頁才看得到新進度
        .fullScreenCover(item: $request, onDismiss: {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if request == nil { reloadToken += 1 }
            }
        }) { req in
            PlayerScreen(videoID: req.id, startAt: req.at)
        }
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
