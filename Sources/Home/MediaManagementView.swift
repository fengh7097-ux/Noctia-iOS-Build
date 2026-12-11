import SwiftUI

@MainActor
struct MediaManagementView: View {
    @ObservedObject var catalog: CatalogStore

    @State private var draftName = ""
    @State private var renamedLibrary: UUID?
    @State private var editsName = false
    @State private var confirmsDeletion = false
    @State private var deletedLibrary: CatalogLibrary?

    private var trimmedName: String {
        draftName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let local = catalog.libraries.filter { $0.serverID == nil }
        let remote = catalog.libraries.filter { $0.serverID != nil }
        List {
            Section("本地媒体库") {
                ForEach(local) { library in
                    HStack {
                        libraryTitle(library)
                        Spacer()
                        Menu {
                            Button("重命名", systemImage: "pencil") {
                                editName(of: library)
                            }
                            if local.count > 1 {
                                Button("删除媒体库", systemImage: "trash", role: .destructive) {
                                    deletedLibrary = library
                                    confirmsDeletion = true
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("管理\(library.name)")
                    }
                }
            }

            if !remote.isEmpty {
                Section("媒体服务器") {
                    ForEach(remote) { library in
                        libraryTitle(library)
                    }
                }
            }
        }
        .navigationTitle("媒体管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("新建媒体库", systemImage: "plus") { editName(of: nil) }
                    .labelStyle(.iconOnly)
            }
        }
        .alert(renamedLibrary == nil ? "新建媒体库" : "重命名媒体库", isPresented: $editsName) {
            TextField("媒体库名称", text: $draftName)
            Button("取消", role: .cancel) {}
            Button("保存", action: saveName)
                .disabled(trimmedName.isEmpty)
        }
        .alert("删除媒体库？", isPresented: $confirmsDeletion, presenting: deletedLibrary) { library in
            Button("取消", role: .cancel) {}
            Button("删除媒体库", role: .destructive) { catalog.removeLibrary(library.id) }
        } message: { library in
            Text("将从首页移除「\(library.name)」及其中的媒体条目。")
        }
    }

    private func libraryTitle(_ library: CatalogLibrary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(library.name)
                .font(.body.weight(.medium))
            Text(library.serverID == nil ? "\(library.items.count) 项" : "Emby")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
    }

    private func editName(of library: CatalogLibrary?) {
        renamedLibrary = library?.id
        draftName = library?.name ?? ""
        editsName = true
    }

    private func saveName() {
        if let renamedLibrary {
            catalog.renameLibrary(renamedLibrary, to: trimmedName)
        } else {
            catalog.createLibrary(named: trimmedName)
        }
    }
}
