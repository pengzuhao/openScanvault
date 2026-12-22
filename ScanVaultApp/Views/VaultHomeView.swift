import PhotosUI
import ScanVaultCore
import SwiftUI

/// Primary document vault view featuring offline full-text OCR search, folder & tag filtering,
/// native Apple document camera scanning, and PhotosPicker import fallback.
struct VaultHomeView: View {
    @Bindable var viewModel: VaultViewModel

    @State private var showingFoldersSheet = false
    @State private var showingCamera = false
    @State private var showingUnsupportedCameraAlert = false
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var navigationPath = NavigationPath()

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack {
                vaultContent

                if viewModel.isBusy {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.large)
                        Text(viewModel.busyMessage.isEmpty ? "Working…" : viewModel.busyMessage)
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .navigationTitle(viewModel.currentFolderTitle)
            .searchable(
                text: $viewModel.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search titles, tags, or OCR text"
            )
            .onChange(of: viewModel.searchQuery) { _, _ in
                Task { await viewModel.refresh() }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingFoldersSheet = true
                    } label: {
                        Label("Folders", systemImage: "folder")
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    PhotosPicker(
                        selection: $photoPickerItems,
                        maxSelectionCount: 20,
                        matching: .images
                    ) {
                        Label("Import Photos", systemImage: "photo.on.rectangle.angled")
                    }

                    Button {
                        if DocumentCameraView.isSupported {
                            showingCamera = true
                        } else {
                            showingUnsupportedCameraAlert = true
                        }
                    } label: {
                        Label("Scan Document", systemImage: "doc.viewfinder")
                    }
                }
            }
            .navigationDestination(for: ScannedDocument.self) { doc in
                DocumentDetailView(document: doc, viewModel: viewModel)
            }
            .sheet(isPresented: $showingFoldersSheet) {
                FolderListView(viewModel: viewModel)
            }
            .fullScreenCover(isPresented: $showingCamera) {
                DocumentCameraView(
                    onComplete: { images in
                        showingCamera = false
                        Task {
                            if let doc = await viewModel.createDocument(images: images) {
                                navigationPath.append(doc)
                            }
                        }
                    },
                    onCancel: { showingCamera = false },
                    onError: { error in
                        showingCamera = false
                        viewModel.errorMessage = error.localizedDescription
                    }
                )
                .ignoresSafeArea()
            }
            .onChange(of: photoPickerItems) { _, newItems in
                guard !newItems.isEmpty else { return }
                Task {
                    var images: [Data] = []
                    for item in newItems {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            images.append(data)
                        }
                    }
                    photoPickerItems = []
                    if let doc = await viewModel.createDocument(images: images) {
                        navigationPath.append(doc)
                    }
                }
            }
            .alert("Camera Scanner Unavailable", isPresented: $showingUnsupportedCameraAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Native document edge-detection scanning requires a physical iPhone or iPad camera. Use Import Photos from the toolbar to test OCR, filters, and watermark-free PDF export on Simulator.")
            }
            .alert("Notice", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { viewModel.errorMessage = nil }
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
            .task {
                await viewModel.refresh()
            }
        }
    }

    @ViewBuilder
    private var vaultContent: some View {
        VStack(spacing: 0) {
            if !viewModel.allTags.isEmpty {
                tagFilterBar
                Divider()
            }

            if viewModel.searchHits.isEmpty {
                ContentUnavailableView {
                    Label(
                        viewModel.searchQuery.isEmpty ? "Your Offline Vault is Empty" : "No Matching Scans",
                        systemImage: viewModel.searchQuery.isEmpty ? "doc.viewfinder" : "magnifyingglass"
                    )
                } description: {
                    Text(
                        viewModel.searchQuery.isEmpty
                            ? "Scan paper documents or import photos. Everything stays 100% offline with zero watermarks."
                            : "Try another keyword, tag, or folder filter."
                    )
                } actions: {
                    if viewModel.searchQuery.isEmpty {
                        HStack(spacing: 12) {
                            if DocumentCameraView.isSupported {
                                Button("Scan Document") { showingCamera = true }
                                    .buttonStyle(.borderedProminent)
                            }
                            PhotosPicker(
                                selection: $photoPickerItems,
                                maxSelectionCount: 20,
                                matching: .images
                            ) {
                                Text("Import Photos")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            } else {
                List {
                    ForEach(viewModel.searchHits) { hit in
                        NavigationLink(value: hit.document) {
                            documentRow(hit: hit)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await viewModel.deleteDocument(id: hit.document.id) }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    private var tagFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                tagChip(label: "All Tags", isSelected: viewModel.selectedTag == nil) {
                    viewModel.selectedTag = nil
                    Task { await viewModel.refresh() }
                }
                ForEach(viewModel.allTags, id: \.self) { tag in
                    tagChip(label: "#\(tag)", isSelected: viewModel.selectedTag == tag) {
                        viewModel.selectedTag = (viewModel.selectedTag == tag) ? nil : tag
                        Task { await viewModel.refresh() }
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func tagChip(label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isSelected ? Color.accentColor : Color(.secondarySystemFill))
                )
                .foregroundStyle(isSelected ? .white : .primary)
        }
    }

    @ViewBuilder
    private func documentRow(hit: SearchHit) -> some View {
        let doc = hit.document
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(doc.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Text("\(doc.pageCount)p")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color(.secondarySystemFill)))
            }

            HStack(spacing: 8) {
                if let folder = viewModel.folderName(for: doc.folderID) {
                    Label(folder, systemImage: "folder")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(doc.updatedAt, style: .date)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !doc.combinedOCRText.isEmpty {
                    Label("OCR", systemImage: "text.viewfinder")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
            }

            if let snippet = hit.snippet, !snippet.isEmpty {
                Text(snippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}
