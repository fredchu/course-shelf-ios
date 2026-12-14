import SwiftUI

struct CourseDownloadSheet: View {
    let courseID: String
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var downloads = DownloadCenter.shared
    @State private var detail: CourseDetail?
    @State private var errorMessage: String?
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            Group {
                if let detail {
                    List {
                        ForEach(detail.chapters.indices, id: \.self) { index in
                            let chapter = detail.chapters[index]
                            Section {
                                ForEach(chapter.videos) { video in
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(video.title).font(.body).foregroundStyle(Theme.ink)
                                            let info = [video.duration_hint, video.download_bytes.map(formatBytes)].compactMap { $0 }
                                            if !info.isEmpty {
                                                Text(info.joined(separator: " · ")).font(Theme.numeric(13)).foregroundStyle(Theme.inkSoft)
                                            }
                                        }
                                        Spacer()
                                        let state = downloads.state(video.id)
                                        switch state {
                                        case .done:
                                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.tint)
                                        case .queued, .downloading:
                                            // 下載中：百分比＋點一下取消這集
                                            Button { downloads.cancel(video.id) } label: {
                                                HStack(spacing: 6) {
                                                    if state == .queued {
                                                        Text("等候中")
                                                    } else {
                                                        Text(state.progress, format: .percent.precision(.fractionLength(0)))
                                                            .font(Theme.numeric(15))
                                                    }
                                                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.warn)
                                                }
                                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                                                .foregroundStyle(Theme.inkSoft)
                                            }
                                            .buttonStyle(.borderless)
                                            .accessibilityLabel("取消下載這集")
                                        case .failed:
                                            // 失敗的點一下重下
                                            Button { downloads.startBatch([video.id]) } label: {
                                                Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(Theme.warn)
                                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                                            }
                                            .buttonStyle(.borderless)
                                            .accessibilityLabel("重新下載")
                                        case .none:
                                            // 單集下載：容量已寫在標題下面，不再跳確認
                                            Button { downloads.startBatch([video.id]) } label: {
                                                Image(systemName: "arrow.down.circle").font(.title3).foregroundStyle(Theme.tint)
                                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                                            }
                                            .buttonStyle(.borderless)
                                            .accessibilityLabel("下載這集")
                                        }
                                    }
                                }
                                .listRowBackground(Theme.paper)
                                .listRowSeparatorTint(Theme.line)
                            } header: {
                                // 章名一行；下面一行是還沒下載的集數與容量，右邊放取消、下載這章
                                VStack(alignment: .leading, spacing: 0) {
                                    let title = chapter.title ?? ""
                                    Text(title.isEmpty ? String(localized: "影片") : title).font(.headline).foregroundStyle(Theme.ink)
                                    HStack(spacing: 12) {
                                        let pending = chapter.videos.filter { downloads.canStart($0.id) }
                                        if !pending.isEmpty {
                                            Text("\(pending.count) 支 · \(formatBytes(pending.compactMap(\.download_bytes).reduce(0, +)))")
                                                .font(Theme.numeric(13)).foregroundStyle(Theme.inkSoft)
                                        }
                                        Spacer()
                                        cancelButton(chapter.videos, wholeCourse: false).tint(Theme.warn)
                                        downloadButton(chapter.videos, wholeCourse: false).tint(Theme.tint)
                                    }
                                    .font(.subheadline.weight(.semibold))
                                }
                                .textCase(nil)
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                    // 整門課的下載／取消放在清單上方一張借書卡裡，捲動時一直看得到
                    .safeAreaInset(edge: .top, spacing: 0) {
                        let videos = detail.chapters.flatMap(\.videos)
                        VStack(spacing: 10) {
                            downloadButton(videos, wholeCourse: true)
                                .buttonStyle(PrimaryButtonStyle())
                            cancelButton(videos, wholeCourse: true)
                                .buttonStyle(GhostButtonStyle(color: Theme.warn))
                        }
                        .padding(12)
                        .background(Theme.manila, in: RoundedRectangle(cornerRadius: Theme.radius))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Theme.ground)
                    }
                } else if let errorMessage {
                    VStack {
                        Text(errorMessage).foregroundStyle(Theme.warn)
                        Button("重試") { attempt += 1 }.buttonStyle(GhostButtonStyle())
                    }
                } else {
                    ProgressView()
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let free = freeSpace() {
                    (Text("手機還剩 ") + Text(formatBytes(free)).font(Theme.numeric(13))).font(.footnote).foregroundStyle(Theme.inkSoft).padding(8)
                        .frame(maxWidth: .infinity).background(Theme.ground)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.ground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(detail?.course.title ?? "")
                        .font(Theme.display(17, relativeTo: .headline))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("關閉") { dismiss() }
                }
            }
            .task(id: attempt) {
                errorMessage = nil
                do {
                    let course = try await ShelfAPI.course(courseID)
                    downloads.rememberTitles(course.chapters.flatMap(\.videos))
                    detail = course
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
        .tint(Theme.tint)
    }

    // 這章／這門課有下載中或等候中的才出現
    @ViewBuilder
    private func cancelButton(_ videos: [CourseVideo], wholeCourse: Bool) -> some View {
        let ids = videos.map(\.id).filter { downloads.state($0).isActive }
        if !ids.isEmpty {
            Button(role: .destructive) {
                for id in ids { downloads.cancel(id) }
            } label: {
                let courseLabel = Text("取消這門課的下載（") + Text("\(ids.count)").font(Theme.numeric(17, bold: true)) + Text(" 支）")
                (wholeCourse ? courseLabel : Text("取消（\(ids.count)）"))
                    .frame(minWidth: 44, maxWidth: wholeCourse ? .infinity : nil, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
    }

    private func downloadButton(_ videos: [CourseVideo], wholeCourse: Bool) -> some View {
        let pending = videos.filter { downloads.canStart($0.id) }
        let ids = pending.map(\.id)
        let size = formatBytes(pending.compactMap(\.download_bytes).reduce(0, +))
        let numeric = Theme.numeric(17, bold: true)
        let courseLabel = ids.isEmpty ? Text("整門課都已下載")
            : Text("下載整門課（") + Text("\(ids.count)").font(numeric) + Text(" 支，約 ") + Text(size).font(numeric) + Text("）")
        let chapterLabel = ids.isEmpty ? String(localized: "這章都已下載") : String(localized: "下載這章")
        return Button {
            downloads.startBatch(ids)
        } label: {
            (wholeCourse ? courseLabel : Text(chapterLabel))
                .frame(minWidth: 44, maxWidth: wholeCourse ? .infinity : nil, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(ids.isEmpty)
    }
}
