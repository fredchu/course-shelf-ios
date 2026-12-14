import SwiftUI

struct ServerSetupView: View {
    let onDone: (URL) -> Void
    @State private var address = Shelf.isConfigured ? Shelf.base.absoluteString : ""
    @State private var pending: URL?
    @State private var message: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("課架")
                    .font(Theme.display(34, relativeTo: .largeTitle))
                Text("輸入你自己架的課架網址，例如 `https://shelf.example.ts.net`。課架伺服器要先架好，見 GitHub 上的 course-shelf。")
                    .font(.body)
                    .foregroundStyle(Theme.inkSoft)
                TextField("https://…", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(connect)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Theme.paper, in: RoundedRectangle(cornerRadius: Theme.radius))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius).strokeBorder(Theme.line, lineWidth: 1))
                Button(action: connect) {
                    Group {
                        if pending != nil {
                            ProgressView().tint(.white)
                        } else {
                            Text("連線")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                if let message {
                    Text(message).foregroundStyle(Theme.warn)
                }
            }
            .disabled(pending != nil)
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: 420)
            .padding(24)
        }
        .defaultScrollAnchor(.center)
        .background(Theme.ground)
        .tint(Theme.tint)
        .task(id: pending) {
            guard let url = pending else { return }
            defer { pending = nil }
            do {
                try await Shelf.check(url)
                guard !Task.isCancelled else { return }
                Shelf.save(url)
                onDone(url)
            } catch {
                guard !Task.isCancelled else { return }
                message = String(localized: "連不上這個網址，或它不是課架伺服器：\(error.localizedDescription)")
            }
        }
    }

    private func connect() {
        pending = Shelf.normalize(address)
        message = pending == nil ? String(localized: "網址格式不對") : nil
    }
}
