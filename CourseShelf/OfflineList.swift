import SwiftUI
import ShelfCore

struct OfflineListView: View {
    let onPlay: (String) -> Void
    @ObservedObject private var downloads = DownloadCenter.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showSettings = false

    private var summary: some View {
        let total = downloads.savedGroups.reduce(Int64(0)) { $0 + $1.bytes }
        let free = freeSpace().map { Text("，手機還剩 ") + Text(formatBytes($0)).font(Theme.numeric(13)) } ?? Text("")
        return Text("已下載 ") + Text("\(downloads.saved.count)").font(Theme.numeric(13))
            + Text(" 支，共 ") + Text(formatBytes(total)).font(Theme.numeric(13)) + free
    }

    @ViewBuilder private func savedRow(_ video: SavedVideo) -> some View {
        let remove = { downloads.remove(video.id) }
        let play = Button { onPlay(video.id) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(video.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                    Text(formatBytes(video.bytes)).font(Theme.numeric(13)).foregroundStyle(Theme.inkSoft)
                }
                Spacer()
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Theme.tint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        HStack {
            if uiTestHooks {
                play.accessibilityAction(named: "刪除", remove)
                // XCUITest 無法直接呼叫具名輔助使用動作，提供同一動作的按鈕。
                Button("刪除", action: remove).buttonStyle(.borderless)
            } else {
                play
            }
        }
        .listRowBackground(Theme.paper)
        .listRowSeparatorTint(Theme.line)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button("刪除", role: .destructive, action: remove)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if downloads.active.isEmpty && downloads.saved.isEmpty {
                    ContentUnavailableView {
                        Label("已下載", systemImage: "arrow.down.circle")
                    } description: {
                        Text("還沒有下載的影片。在播放畫面按下載，或在課程頁按右下角的下載鈕")
                    }
                } else {
                    List {
                        if !downloads.active.isEmpty {
                            Section {
                                ForEach(downloads.active, id: \.self) { id in
                                    VStack(alignment: .leading) {
                                        Text(downloads.title(id) ?? id).font(.body).foregroundStyle(Theme.ink)
                                        if downloads.state(id) == .queued {
                                            Text("等候中").foregroundStyle(Theme.inkSoft)
                                        } else {
                                            ProgressView(value: downloads.state(id).progress).tint(Theme.tint)
                                        }
                                    }
                                    .listRowBackground(Theme.paper)
                                    .listRowSeparatorTint(Theme.line)
                                    .swipeActions {
                                        Button("取消", role: .destructive) { downloads.cancel(id) }
                                    }
                                }
                            } header: {
                                HStack {
                                    Text("下載中（") + Text("\(downloads.active.count)").font(Theme.numeric(13)) + Text("）")
                                    Spacer()
                                    Button(role: .destructive) { downloads.cancelAll() } label: {
                                        Text("全部取消").foregroundStyle(Theme.warn).frame(minHeight: 44)
                                    }
                                }
                            }
                        }
                        if !downloads.saved.isEmpty {
                            summary
                            let videos = Dictionary(downloads.saved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                            ForEach(Array(downloads.savedGroups.enumerated()), id: \.element.id) { index, group in
                                Section {
                                    ForEach(group.ids, id: \.self) { id in
                                        if let video = videos[id] { savedRow(video) }
                                    }
                                } header: {
                                    HStack {
                                        Text(group.title)
                                        Spacer()
                                        Text("\(group.count) 支 · \(formatBytes(group.bytes))")
                                    }
                                    .textCase(nil)
                                    .accessibilityElement(children: .combine)
                                    .accessibilityIdentifier("offline.group.\(index)")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Theme.ground)
            .navigationTitle("已下載")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showSettings) { SettingsView() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("設定", systemImage: "gearshape") { showSettings = true }
                        .labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("關閉") { dismiss() }
                }
            }
        }
        .tint(Theme.tint)
    }
}
