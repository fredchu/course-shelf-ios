import ShelfCore
import SwiftUI

func formatNoteClock(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.isFinite ? seconds : 0))
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
        : String(format: "%d:%02d", s / 60, s % 60)
}

struct NotesList: View {
    @ObservedObject var store: NotesStore
    let onSeek: (Double) -> Void
    let onEdit: (Note) -> Void

    var body: some View {
        if store.notes.isEmpty {
            ContentUnavailableView {
                Label("還沒有備註", systemImage: "bookmark")
            } description: {
                Text("還沒有備註，按書籤記下這裡")
            }
        } else {
            List {
                ForEach(store.notes) { note in
                    NoteRow(
                        note: note,
                        isShotting: store.shotting.contains(note.id),
                        shotURL: store.shotURL(note),
                        onSeek: { onSeek(note.at) },
                        onRequestShot: { Task { await store.requestShot(note) } }
                    )
                    .listRowBackground(Theme.paper)
                    .listRowSeparatorTint(Theme.line)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("刪除", role: .destructive) {
                            store.delete(note)
                        }
                        Button("編輯") {
                            onEdit(note)
                        }
                        .tint(Theme.green)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
        }
    }
}

private struct NoteRow: View {
    let note: Note
    let isShotting: Bool
    let shotURL: URL
    let onSeek: () -> Void
    let onRequestShot: () -> Void

    private var trimmedText: String {
        note.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Button(action: onSeek) {
                    Text(formatNoteClock(note.at))
                        .font(Theme.numeric(15, bold: true))
                        .foregroundStyle(Theme.tint)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)

                if !note.part_title.isEmpty {
                    Text(note.part_title)
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if note.shot != "ok" {
                    if isShotting {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("截圖中")
                    } else {
                        Button(action: onRequestShot) {
                            Label(
                                note.shot == "failed" ? String(localized: "重新截圖") : String(localized: "截圖"),
                                systemImage: note.shot == "failed" ? "arrow.clockwise" : "camera"
                            )
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.inkSoft)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            // # ponytail: GhostButtonStyle 最低 44pt，支援小尺寸後改用共用樣式。
                            .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.inkSoft, lineWidth: 1.5))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button(action: onSeek) {
                VStack(alignment: .leading, spacing: 6) {
                    if trimmedText.isEmpty {
                        Text("書籤")
                            .font(.body)
                            .foregroundStyle(Theme.inkSoft)
                    } else {
                        Text(note.text)
                            .font(.body)
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if note.shot == "ok" {
                        AsyncImage(url: shotURL) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .aspectRatio(16 / 9, contentMode: .fill)
                                    .frame(width: 160, height: 90)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            case .failure:
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Theme.line)
                                    .frame(width: 160, height: 90)
                                    .overlay {
                                        Image(systemName: "photo")
                                            .foregroundStyle(Theme.inkSoft)
                                    }
                            case .empty:
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Theme.line)
                                    .frame(width: 160, height: 90)
                                    .overlay {
                                        ProgressView()
                                    }
                            @unknown default:
                                EmptyView()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }
}

struct NoteEditorSheet: View {
    let title: String
    let timestamp: Double
    @State private var text: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    init(title: String, timestamp: Double, initialText: String, onSave: @escaping (String) -> Void) {
        self.title = title
        self.timestamp = timestamp
        _text = State(initialValue: initialText)
        self.onSave = onSave
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                DateStamp(text: formatNoteClock(timestamp))
                    .padding(.horizontal)
                    .padding(.vertical, 12)

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .scrollContentBackground(.hidden)
                        .focused($focused)
                        .padding(.horizontal, 12)
                    if text.isEmpty {
                        Text("輸入備註內容…")
                            .foregroundStyle(Theme.inkSoft)
                            .padding(.horizontal, 17)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
            }
            .background(Theme.paper)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        onSave(trimmed)
                        dismiss()
                    }
                    .disabled(trimmed.isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .tint(Theme.tint)
        .presentationDetents([.medium, .large])
    }
}
