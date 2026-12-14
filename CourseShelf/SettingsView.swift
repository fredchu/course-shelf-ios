import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("debug.log") private var debugLog = false

    var body: some View {
        NavigationStack {
            Form {
                Section("伺服器") {
                    Text(Shelf.base.absoluteString)
                        .font(Theme.numeric(15))
                        .textSelection(.enabled)
                    NavigationLink("更換伺服器") {
                        ServerSetupView { _ in dismiss() }
                    }
                }
                .listRowBackground(Theme.paper)
                .listRowSeparatorTint(Theme.line)
                Section {
                    Toggle("傳送播放除錯紀錄到伺服器", isOn: $debugLog)
                } header: {
                    Text("除錯")
                } footer: {
                    Text("只在回報播放問題時打開。紀錄會送到你的課架伺服器的 /api/bglog。")
                        .foregroundStyle(Theme.inkSoft)
                }
                .listRowBackground(Theme.paper)
                .listRowSeparatorTint(Theme.line)
                Section("關於") {
                    LabeledContent("版本") {
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                            .font(Theme.numeric(15))
                    }
                }
                .listRowBackground(Theme.paper)
                .listRowSeparatorTint(Theme.line)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tint(Theme.tint)
    }
}
