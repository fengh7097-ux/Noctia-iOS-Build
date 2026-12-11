import SwiftUI

@MainActor
struct EmbyConnectView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var servers: EmbySources
    @ObservedObject var catalog: CatalogStore

    @State private var name = ""
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?
    @State private var operation: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器") {
                    TextField("名称（可选）", text: $name)
                    TextField("服务器地址", text: $address, prompt: Text("https://media.example.com"))
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("账号") {
                    TextField("用户名", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $password)
                        .textContentType(.password)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                }
                Button(action: connect) {
                    if operation != nil {
                        HStack {
                            ProgressView()
                            Text("连接中…")
                        }
                    } else {
                        Text("连接")
                    }
                }
                .disabled(operation != nil || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle("连接 Emby")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onDisappear {
                operation?.cancel()
                password = ""
            }
        }
    }

    private func connect() {
        error = nil
        operation = Task {
            defer { operation = nil }
            do {
                let result = try await servers.connect(name: name, address: address, username: username, password: password)
                try Task.checkCancellation()
                catalog.registerServer(result.server.id, libraries: result.libraries)
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
