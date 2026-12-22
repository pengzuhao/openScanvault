import ScanVaultCore
import SwiftUI

/// Folder picker & manager sheet (All Scans, Unfiled, and user-created folders).
struct FolderListView: View {
    @Bindable var viewModel: VaultViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var showingNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var renamingFolder: VaultFolder?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Smart Views") {
                    folderRow(
                        title: "All Scans",
                        systemImage: "doc.on.doc",
                        isSelected: viewModel.selectedFolderFilter == .all
                    ) {
                        select(.all)
                    }
                    folderRow(
                        title: "Unfiled",
                        systemImage: "tray",
                        isSelected: viewModel.selectedFolderFilter == .unfiled
                    ) {
                        select(.unfiled)
                    }
                }

                Section("Folders") {
                    if viewModel.folders.isEmpty {
                        Text("No folders yet. Tap + to organize receipts, IDs, or contracts.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.folders) { folder in
                            folderRow(
                                title: folder.name,
                                systemImage: folder.iconName,
                                isSelected: viewModel.selectedFolderFilter == .folder(folder.id)
                            ) {
                                select(.folder(folder.id))
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task { await viewModel.deleteFolder(id: folder.id) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                Button {
                                    renamingFolder = folder
                                    renameText = folder.name
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }
                                .tint(.orange)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Folders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newFolderName = ""
                        showingNewFolderAlert = true
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                    }
                }
            }
            .alert("New Folder", isPresented: $showingNewFolderAlert) {
                TextField("Folder name", text: $newFolderName)
                Button("Create") {
                    let name = newFolderName
                    Task { await viewModel.createFolder(name: name) }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename Folder", isPresented: Binding(
                get: { renamingFolder != nil },
                set: { if !$0 { renamingFolder = nil } }
            )) {
                TextField("Folder name", text: $renameText)
                Button("Save") {
                    if let folder = renamingFolder {
                        let updated = renameText
                        Task { await viewModel.renameFolder(id: folder.id, newName: updated) }
                    }
                    renamingFolder = nil
                }
                Button("Cancel", role: .cancel) { renamingFolder = nil }
            }
        }
    }

    private func select(_ filter: FolderFilter) {
        viewModel.selectedFolderFilter = filter
        Task {
            await viewModel.refresh()
            dismiss()
        }
    }

    @ViewBuilder
    private func folderRow(
        title: String,
        systemImage: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: systemImage)
                    .foregroundStyle(.primary)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                        .fontWeight(.semibold)
                }
            }
        }
    }
}
