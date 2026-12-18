import AVKit
import Combine
import ShelfCore
import SwiftUI

struct PlayerScreen: View {
    @StateObject private var model: PlayerModel
    @ObservedObject private var downloads = DownloadCenter.shared
    @Environment(\.dismiss) private var dismiss
    // iPhone 打橫時高度是 compact：只留影片、填滿整個螢幕
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    // 用播放器自己的全螢幕鈕時，播放器會自己轉橫：這時版面不跟著變，免得兩邊同時搬動播放器
    private var landscape: Bool { verticalSizeClass == .compact && !model.nativeFullScreen }
    @State private var confirmCancelDownload = false
    @State private var confirmDownload = false
    @State private var confirmDeleteDownload = false
    @State private var notesStore: NotesStore?
    @State private var tab: PlayerTab = .parts
    @State private var editorMode: NoteEditorMode?
    @State private var toastNote: Note?
    @State private var toastTask: Task<Void, Never>?

    // all：iPhone 一個畫面全包。Vision Pro 拆兩個視窗：video 只放影片、controls 放標題書籤備註段落，共用同一個 model
    enum Role { case all, video, controls }
    private let role: Role

    init(videoID: String, startAt: Double?) {
        _model = StateObject(wrappedValue: PlayerModel(videoID: videoID, startAt: startAt))
        role = .all
    }

    init(model: PlayerModel, role: Role) {
        _model = StateObject(wrappedValue: model)
        self.role = role
    }

    var body: some View {
        VStack(spacing: 0) {
            if !landscape && role != .video {
                HStack {
                    Button {
                        #if os(visionOS)
                        EventLog.log("tapClose")
                        PlayerHub.shared.close(reason: "tapClose")
                        #else
                        dismiss()
                        #endif
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("關閉")
                    .accessibilityIdentifier("player.close")
                    VStack(alignment: .leading, spacing: 2) {
                        // 兩行：標題常以日期開頭，一行在 Vision Pro 控制欄只剩日期
                        Text(model.detail?.title ?? String(localized: "載入中…")).font(Theme.display(20, relativeTo: .title3)).foregroundStyle(Theme.ink).lineLimit(2)
                            .accessibilityIdentifier("player.title")
                        if model.favoriteRejected {
                            // 伺服器拒絕收藏、星星已退回：在課名的位置說一聲，幾秒後換回課名
                            Text("收藏沒有成功").font(.footnote).foregroundStyle(Theme.warn).lineLimit(1)
                                .task {
                                    try? await Task.sleep(for: .seconds(4))
                                    model.favoriteRejected = false
                                }
                        } else {
                            Text(model.detail?.course_title ?? "").font(.footnote).foregroundStyle(Theme.inkSoft).lineLimit(1)
                        }
                    }
                    Spacer()
                    courseButton
                    favoriteButton
                    downloadButton
                        #if os(visionOS)
                        .accessibilityIdentifier("player.download")
                        #endif
                }
                .padding(.horizontal).padding(.vertical, 8)
            }

            // 打橫、轉回直的都是同一個播放器，不會重新載入
            if role != .controls {
            PlayerView(model: model)
                .aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: landscape || role == .video ? .infinity : nil)
                .background(landscape || role == .video ? Color.black : Theme.screen)
            #if os(visionOS)
                .overlay {
                    if let error = model.error {
                        Text(error).foregroundStyle(.white).padding()
                            .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
                            .allowsHitTesting(false)
                    }
                }
                // 系統播放器不畫 contentOverlayView，字幕軌不可用時才另畫字幕。
                .overlay(alignment: .bottom) {
                    if !model.nativeSubtitles, let text = model.subtitle {
                        Text(text)
                            .font(.title3)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                            .padding(.horizontal, 24)
                            .padding(.bottom, 64)
                            .allowsHitTesting(false)
                    }
                }
            #endif
            }

            if !landscape && role != .video {
                HStack(spacing: 12) {
                    #if os(visionOS)
                    Button("2×") { model.toggleSpeed2x() }
                        .tint(model.speed == 2 ? Theme.green : Theme.manilaInk.opacity(0.2))
                        .accessibilityIdentifier("player.speed2x")
                        .accessibilityAddTraits(model.speed == 2 ? .isSelected : [])
                    #endif
                    Button {
                        addBookmark()
                    } label: {
                        Label("書籤", systemImage: "bookmark")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("player.bookmark")
                    .disabled(notesStore == nil)

                    Button {
                        model.player.pause()
                        editorMode = .create(at: model.currentTime)
                    } label: {
                        Label("備註", systemImage: "square.and.pencil")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(GhostButtonStyle(color: Theme.manilaInk))
                    .accessibilityIdentifier("player.note")
                    .disabled(notesStore == nil)
                }
                .padding(12)
                .background(Theme.manila, in: RoundedRectangle(cornerRadius: Theme.radius))
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

                if let error = model.error {
                    Text(error).foregroundStyle(Theme.warn).padding()
                }

                if let store = notesStore {
                    PlayerLowerTabs(
                        store: store,
                        parts: model.detail?.parts ?? [],
                        currentPart: model.partIndex,
                        tab: $tab,
                        onSeekPart: { model.seek(to: Double($0.start)) },
                        onSeekNote: { at in
                            model.seek(to: at)
                            model.player.play()
                        },
                        onEditNote: { note in
                            editorMode = .edit(note)
                        }
                    )
                } else {
                    Picker("", selection: $tab) {
                        Text("段落").tag(PlayerTab.parts)
                        Text("備註（0）").tag(PlayerTab.notes)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("player.tabs")
                    .labelsHidden()
                    .padding(.horizontal)
                    .padding(.bottom, 8)

                    if tab == .parts {
                        PartsList(parts: model.detail?.parts ?? [], current: model.partIndex) { model.seek(to: Double($0.start)) }
                    } else {
                        ContentUnavailableView {
                            Label("還沒有備註", systemImage: "bookmark")
                        } description: {
                            Text("還沒有備註，按書籤記下這裡")
                        }
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if !landscape, let note = toastNote {
                HStack(spacing: 12) {
                    (Text("已加書籤 ") + Text(formatNoteClock(note.at)).font(Theme.numeric(15)))
                        .font(.subheadline)
                        .foregroundStyle(Theme.ground)
                    Spacer(minLength: 8)
                    Button { undoBookmark(note) } label: {
                        Text("復原").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("player.bookmark.undo")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.manilaLit)
                }
                .padding(.horizontal, 16)
                .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.radius))
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(landscape || role == .video ? Color.black : Theme.ground)
        .tint(Theme.tint)
        .ignoresSafeArea(edges: landscape ? .all : [])
        .statusBarHidden(landscape)
        .persistentSystemOverlays(landscape ? .hidden : .automatic)
        .task { if role == .all { await model.start() } }
        .onChange(of: verticalSizeClass) { _, size in DebugLog.log("尺寸 compact=\(size == .compact) 版面打橫=\(landscape)") }
        .task(id: model.detail?.id) {
            guard role != .video, let detail = model.detail else { return }
            if notesStore?.video.id != detail.id {
                let store = NotesStore(video: detail)
                notesStore = store
                await store.load()
            }
        }
        // 播放器自己的全螢幕會把這頁蓋住、SwiftUI 也會通知「消失」：那不是關閉，不能停掉影片（12-14 實機紀錄）
        .onDisappear {
            DebugLog.log("播放頁消失 全螢幕中=\(model.nativeFullScreen)")
            toastTask?.cancel()
            toastTask = nil
            // 拆成兩個視窗時，影片何時停由 PlayerHub 決定
            guard role == .all, !model.nativeFullScreen else { return }
            model.stop()
        }
        .sheet(item: $editorMode) { mode in
            switch mode {
            case .create(let at):
                NoteEditorSheet(title: String(localized: "新增備註"), timestamp: max(0, ((at - 3) * 10).rounded() / 10), initialText: "") { text in
                    notesStore?.addNote(current: at, text: text)
                }
            case .edit(let note):
                NoteEditorSheet(title: String(localized: "編輯備註"), timestamp: note.at, initialText: note.text) { text in
                    notesStore?.edit(note, text: text)
                }
            }
        }
        .alert("要下載這支嗎？", isPresented: $confirmDownload) {
            Button("下載") { if let detail = model.detail { downloads.start(detail) } }
            Button("取消", role: .cancel) {}
        } message: {
            let size = model.detail?.download_bytes.map { String(localized: "會用掉 \(formatBytes($0))") } ?? String(localized: "容量不明")
            Text(size + (freeSpace().map { String(localized: "，手機還剩 \(formatBytes($0))") } ?? ""))
        }
        .alert("要取消下載嗎？", isPresented: $confirmCancelDownload) {
            Button("取消下載", role: .destructive) { downloads.cancel(model.videoID) }
            Button("繼續下載", role: .cancel) {}
        }
        .alert("要刪除已下載的影片嗎？", isPresented: $confirmDeleteDownload) {
            Button("刪除", role: .destructive) { downloads.remove(model.videoID) }
            Button("取消", role: .cancel) {}
        }
    }

    private func addBookmark() {
        guard let store = notesStore else { return }
        let note = store.addBookmark(current: model.currentTime)
        toastTask?.cancel()
        withAnimation { toastNote = note }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation { toastNote = nil }
        }
    }

    private func undoBookmark(_ note: Note) {
        toastTask?.cancel()
        toastTask = nil
        notesStore?.delete(note)
        withAnimation { toastNote = nil }
    }

    // 背後的網頁換到這門課的清單；iPhone 同時關掉播放畫面，Vision Pro 清單就在旁邊、影片繼續播
    private var courseButton: some View {
        Button {
            guard let course = model.detail?.course, !course.isEmpty else { return }
            NotificationCenter.default.post(name: ShelfWebView.openCourse, object: course)
            #if !os(visionOS)
            dismiss()
            #endif
        } label: {
            Image(systemName: "list.bullet")
                .font(.title3)
                #if os(visionOS)
                .foregroundStyle(Color(red: 0x3D / 255, green: 0x2F / 255, blue: 0x0C / 255))
                #else
                .foregroundStyle(Theme.ink)
                #endif
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(model.detail == nil)
        .accessibilityIdentifier("player.course")
        .accessibilityLabel("這門課的清單")
    }

    private var favoriteButton: some View {
        #if os(visionOS)
        let color = Color(red: 0x3D / 255, green: 0x2F / 255, blue: 0x0C / 255)
        #else
        let color = model.favorite ? Theme.tint : Theme.ink
        #endif
        return Button(action: model.toggleFavorite) {
            Image(systemName: model.favorite ? "star.fill" : "star")
                .font(.title3)
                .foregroundStyle(color)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(model.detail == nil)
        .accessibilityIdentifier("player.favorite")
        .accessibilityLabel(model.favorite ? String(localized: "已收藏") : String(localized: "收藏"))
        .accessibilityAddTraits(model.favorite ? .isSelected : [])
        #if !os(visionOS)
        .sensoryFeedback(.selection, trigger: model.favoriteTaps)
        #endif
    }

    @ViewBuilder
    private var downloadButton: some View {
        #if os(visionOS)
        // Vision Pro 按鈕底色固定是主色黃，圖示要用固定的深棕（manilaInk 淺色版），不能跟著深色模式變淺
        let accent = Color(red: 0x3D / 255, green: 0x2F / 255, blue: 0x0C / 255)
        let track = accent.opacity(0.3)
        let retry = accent
        let idle = accent
        #else
        let idle = Theme.ink
        let accent = Theme.tint
        let track = Theme.line
        let retry = Theme.warn
        #endif
        switch downloads.state(model.videoID) {
        case .none:
            Button {
                #if os(visionOS)
                EventLog.log("tapDownload", "download")
                #endif
                confirmDownload = true
            } label: {
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .foregroundStyle(idle)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(model.detail == nil)
            .accessibilityLabel("下載")

        case .queued, .downloading:
            let progress = downloads.state(model.videoID).progress
            Button {
                #if os(visionOS)
                EventLog.log("tapDownload", "cancel")
                #endif
                confirmCancelDownload = true
            } label: {
                ZStack {
                    Circle()
                        .stroke(track, lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: min(max(progress, 0), 1))
                        .stroke(accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "stop.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(accent)
                }
                .frame(width: 24, height: 24)
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("下載中")
            .accessibilityValue("\(Int(min(max(progress, 0), 1) * 100))%")

        case .done:
            Button {
                #if os(visionOS)
                EventLog.log("tapDownload", "delete")
                #endif
                confirmDeleteDownload = true
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(accent)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("已下載")

        case .failed:
            Button {
                #if os(visionOS)
                EventLog.log("tapDownload", "retry")
                #endif
                if let detail = model.detail { downloads.start(detail) }
            } label: {
                Image(systemName: "arrow.clockwise.circle")
                    .font(.title3)
                    .foregroundStyle(retry)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .disabled(model.detail == nil)
            .accessibilityLabel("重新下載")
        }
    }
}

private enum PlayerTab: Hashable {
    case parts
    case notes
}

private enum NoteEditorMode: Identifiable {
    case create(at: Double)
    case edit(Note)

    var id: String {
        switch self {
        case .create(let at): return "create-\(at)"
        case .edit(let note): return "edit-\(note.id)"
        }
    }
}

private struct PlayerLowerTabs: View {
    @ObservedObject var store: NotesStore
    let parts: [Part]
    let currentPart: Int?
    @Binding var tab: PlayerTab
    let onSeekPart: (Part) -> Void
    let onSeekNote: (Double) -> Void
    let onEditNote: (Note) -> Void

    var body: some View {
        Picker("", selection: $tab) {
            Text("段落").tag(PlayerTab.parts)
            Text("備註（\(store.notes.count)）").tag(PlayerTab.notes)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("player.tabs")
        .labelsHidden()
        .padding(.horizontal)
        .padding(.bottom, 8)

        if tab == .parts {
            PartsList(parts: parts, current: currentPart, onTap: onSeekPart)
        } else {
            NotesList(store: store, onSeek: onSeekNote, onEdit: onEditNote)
        }
    }
}

// 打橫／全螢幕時右側的段落清單
struct PartsPanel: View {
    @ObservedObject var model: PlayerModel
    let onTap: (Part) -> Void

    var body: some View {
        PartsList(parts: model.detail?.parts ?? [], current: model.partIndex, panel: true, onTap: onTap)
            .background(.ultraThinMaterial)
            .onAppear { DebugLog.log("段落清單 顯示 \(model.detail?.parts.count ?? 0) 段") }
    }
}

struct PartsList: View {
    let parts: [Part]
    let current: Int?
    var panel = false
    let onTap: (Part) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            List(Array(parts.enumerated()), id: \.offset) { index, part in
                Button { onTap(part) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(clock(part.start)).font(Theme.numeric(15)).foregroundStyle(Theme.inkSoft)
                            .frame(minWidth: 52, alignment: .trailing)
                        Text("\(index + 1). \(part.title)")
                            .font(.body.weight(index == current ? .bold : .regular))
                            .foregroundStyle(index == current ? Theme.violet : Theme.ink)
                    }
                }
                .accessibilityIdentifier("part.row.\(index)")
                .accessibilityAddTraits(index == current ? .isSelected : [])
                .listRowBackground(index == current ? Theme.manilaDeep : (panel ? Color.clear : Theme.paper))
                .listRowSeparatorTint(Theme.line)
                .id(index)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(panel ? Color.clear : Theme.ground)
            .onChange(of: current) { _, now in
                if let now { withAnimation { proxy.scrollTo(now, anchor: .center) } }
            }
            .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
        }
    }

    private func clock(_ s: Int) -> String {
        s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

// 系統播放器。背景續播靠 AVPlayer 的 audiovisualBackgroundPlaybackPolicy（見 PlayerModel）
struct PlayerView: UIViewControllerRepresentable {
    @ObservedObject var model: PlayerModel

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let pvc = AVPlayerViewController()
        pvc.player = model.player
        pvc.updatesNowPlayingInfoCenter = false
        pvc.allowsPictureInPicturePlayback = true
        pvc.canStartPictureInPictureAutomaticallyFromInline = true
        pvc.speeds = [0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3].map { AVPlaybackSpeed(rate: $0, localizedName: "\($0)×") }
        pvc.delegate = context.coordinator

        let label = UILabel()
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .title3)
        label.adjustsFontForContentSizeCategory = true
        label.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        label.translatesAutoresizingMaskIntoConstraints = false
        #if os(visionOS)
        // Vision Pro 的系統播放器時有時無地畫這層（12-14 實機：字幕變兩個、看不見的段落標示被點到）：
        // 字幕走影片的字幕軌、2× 由控制欄切換、段落看下方清單，這層一概不用
        let host: UIView? = nil
        #else
        let host = pvc.contentOverlayView
        #endif
        if let overlay = host {
            overlay.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                label.leadingAnchor.constraint(greaterThanOrEqualTo: overlay.leadingAnchor, constant: 12),
                label.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -16),
            ])
        }
        let badge = UILabel()
        badge.text = " 2× ▶▶ "
        badge.textColor = UIColor(Theme.manilaInk).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        badge.font = UIFont(name: "CourierPrime-Bold", size: 17) ?? .preferredFont(forTextStyle: .headline)
        badge.backgroundColor = UIColor(Theme.manilaLit)
        badge.layer.cornerRadius = 4
        badge.clipsToBounds = true
        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        if let overlay = host {
            overlay.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                badge.topAnchor.constraint(equalTo: overlay.topAnchor, constant: 16),
            ])
        }
        // 目前段落：系統播放器的進度條沒辦法畫段落，改在左上角顯示，點畫面或換段時出現 3 秒
        let partLabel = UILabel()
        partLabel.textColor = .white
        partLabel.font = .preferredFont(forTextStyle: .subheadline)
        partLabel.backgroundColor = UIColor(Theme.screen).withAlphaComponent(0.85)
        partLabel.layer.cornerRadius = 4
        partLabel.clipsToBounds = true
        partLabel.alpha = 0
        partLabel.translatesAutoresizingMaskIntoConstraints = false
        if let overlay = host {
            overlay.addSubview(partLabel)
            NSLayoutConstraint.activate([
                partLabel.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: 12),
                partLabel.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -12),
                partLabel.topAnchor.constraint(equalTo: overlay.topAnchor, constant: 12),
            ])
        }
        pvc.view.accessibilityIdentifier = "player.video"
        context.coordinator.gestures().forEach(pvc.view.addGestureRecognizer)
        context.coordinator.partLabel = partLabel
        context.coordinator.badge = badge
        context.coordinator.model = model
        context.coordinator.attach(pvc, label: label, player: model.player)
        // 字幕與 2× 標示直接跟著 model 更新：播放器自己的全螢幕把這頁蓋住時，SwiftUI 不再重畫這頁，
        // 靠 updateUIViewController 更新會停在進全螢幕前那一句（12-14 實機）
        context.coordinator.watch(model)
        return pvc
    }

    func updateUIViewController(_ pvc: AVPlayerViewController, context: Context) {
        // 這門課記住的速度只在開頭套一次，之後交給使用者在選單裡換
        if model.detail != nil, !context.coordinator.speedApplied {
            context.coordinator.speedApplied = true
            if let saved = pvc.speeds.first(where: { $0.rate == model.player.defaultRate }) { pvc.selectSpeed(saved) }
        }
    }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate, UIGestureRecognizerDelegate {
        weak var pvc: AVPlayerViewController?
        weak var badge: UILabel?
        weak var model: PlayerModel?
        weak var label: UILabel?
        weak var player: AVPlayer?
        var speedApplied = false
        private var fullScreenGestures: [UIGestureRecognizer] = []
        private var bag = Set<AnyCancellable>()

        @MainActor func watch(_ model: PlayerModel) {
            #if os(visionOS)
            if ProcessInfo.processInfo.environment["UITEST_HOOKS"] == "1" {
                NotificationCenter.default.publisher(for: PlayerHub.uiTestSystemClose)
                    .sink { [weak self] _ in self?.finishFullScreenEnd(cancelled: false) }
                    .store(in: &bag)
            }
            #endif
            model.$subtitle.receive(on: DispatchQueue.main).sink { [weak self] text in
                self?.label?.text = text.map { " \($0) " }
                self?.label?.isHidden = text == nil
            }.store(in: &bag)
            model.$boosting.receive(on: DispatchQueue.main).sink { [weak self] on in
                self?.badge?.isHidden = !on
            }.store(in: &bag)
            model.$partIndex.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] index in
                if index != nil { self?.showPart() }
            }.store(in: &bag)
        }

        weak var partLabel: UILabel?
        private var partHide: DispatchWorkItem?

        @MainActor func showPart() {
            guard let label = partLabel, let model, let index = model.partIndex,
                  let parts = model.detail?.parts, parts.indices.contains(index) else { return }
            let count = NSMutableAttributedString(string: " \(index + 1)/\(parts.count) ", attributes: [
                .font: UIFont(name: "CourierPrime-Bold", size: 17) ?? UIFont.preferredFont(forTextStyle: .headline)
            ])
            count.append(NSAttributedString(string: "\(parts[index].title) ", attributes: [
                .font: UIFont.preferredFont(forTextStyle: .subheadline)
            ]))
            label.attributedText = count
            UIView.animate(withDuration: 0.2) { label.alpha = 1 }
            partHide?.cancel()
            let hide = DispatchWorkItem { UIView.animate(withDuration: 0.4) { label.alpha = 0 } }
            partHide = hide
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: hide)
        }

        @MainActor @objc func tapped(_ gesture: UITapGestureRecognizer) {
            if panel != nil { closePanel(); return }
            // 點到左上角的段落名稱：在右邊打開段落清單
            if let label = partLabel, label.alpha > 0.5, label.bounds.insetBy(dx: -12, dy: -12).contains(gesture.location(in: label)),
               let host = gesture.view {
                openPanel(in: host)
                return
            }
            showPart()
        }

        // 右側段落清單：一般、打橫、播放器自己的全螢幕都用同一個，加在當下收手勢的那個畫面上
        private var panel: UIViewController?

        @MainActor func openPanel(in host: UIView) {
            guard let model else { return }
            let vc = UIHostingController(rootView: PartsPanel(model: model) { [weak self] part in
                model.seek(to: Double(part.start))
                self?.closePanel()
            })
            vc.view.backgroundColor = .clear
            vc.overrideUserInterfaceStyle = .dark
            vc.view.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(vc.view)
            NSLayoutConstraint.activate([
                vc.view.topAnchor.constraint(equalTo: host.topAnchor),
                vc.view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
                vc.view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                vc.view.widthAnchor.constraint(equalTo: host.widthAnchor, multiplier: 0.42),
            ])
            panel = vc
            DebugLog.log("段落清單 打開")
        }

        @MainActor func closePanel() {
            panel?.view.removeFromSuperview()
            panel = nil
        }

        // 播放畫面與全螢幕畫面各裝一組：按住 2 倍速、點一下顯示段落
        func gestures() -> [UIGestureRecognizer] {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            #if os(visionOS)
            return []
            #else
            return [makeHold(), tap]
            #endif
        }

        // 按住畫面 0.4 秒變 2 倍速。跟播放器自己的點擊手勢同時辨識，不搶掉點一下叫出工具列
        func makeHold() -> UILongPressGestureRecognizer {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
            hold.minimumPressDuration = 0.4
            hold.cancelsTouchesInView = false
            hold.delegate = self
            return hold
        }

        func playerViewController(_ pvc: AVPlayerViewController,
                                  willBeginFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            DebugLog.log("全螢幕 開始")
            #if os(visionOS)
            EventLog.log("fullScreenBegin")
            #endif
            model?.nativeFullScreen = true
            coordinator.animate(alongsideTransition: nil) { context in
                DebugLog.log("全螢幕 開始完成 cancelled=\(context.isCancelled)")
                if context.isCancelled { self.model?.nativeFullScreen = false; return }
                // 全螢幕是另一個畫面，原本裝在播放器畫面上的按住偵測不會跟過去，要另外裝一個（12-14 實機）
                if let view = context.view(forKey: .to) ?? context.containerView as UIView? {
                    let added = self.gestures()
                    added.forEach(view.addGestureRecognizer)
                    self.fullScreenGestures = added
                }
            }
        }

        func playerViewController(_ pvc: AVPlayerViewController,
                                  willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            #if os(visionOS)
            EventLog.log("fullScreenEnd")
            #endif
            DebugLog.log("全螢幕 結束")
            Task { @MainActor in self.closePanel() }
            for g in fullScreenGestures { g.view?.removeGestureRecognizer(g) }
            fullScreenGestures = []
            coordinator.animate(alongsideTransition: nil) { context in
                #if os(visionOS)
                EventLog.log("fullScreenEndDone", "cancelled=\(context.isCancelled)")
                self.finishFullScreenEnd(cancelled: context.isCancelled)
                #endif
                DebugLog.log("全螢幕 結束完成 cancelled=\(context.isCancelled)")
                if !context.isCancelled { self.model?.nativeFullScreen = false }
            }
        }

        #if os(visionOS)
        @MainActor func finishFullScreenEnd(cancelled: Bool) {
            guard !cancelled, let model = self.model, PlayerHub.shared.session?.model === model else { return }
            PlayerHub.shared.close(reason: "fullScreenX")
        }
        #endif

        func attach(_ pvc: AVPlayerViewController, label: UILabel, player: AVPlayer) {
            self.pvc = pvc
            self.label = label
            self.player = player
        }

        @MainActor @objc func held(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began || gesture.state == .ended { DebugLog.log("按住 \(gesture.state == .began ? "開始" : "放開") 全螢幕中=\(model?.nativeFullScreen ?? false)") }
            switch gesture.state {
            case .began: model?.boost(true)
            case .ended, .cancelled, .failed: model?.boost(false)
            default: break
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            let panelView = panel?.view
            while let current = view {
                if current is UIControl || current === panelView { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    }
}
