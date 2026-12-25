import PhotosUI
import ScanVaultCore
import SwiftUI

/// Primary document vault view featuring offline full-text OCR search, folder & tag filtering,
/// native Apple document camera scanning, and PhotosPicker import fallback.
struct VaultHomeView: View {
    @Bindable var viewModel: VaultViewModel
    @Bindable var lockManager: VaultLockManager

    @State private var showingFoldersSheet = false
    @State private var showingSettingsSheet = false
    @State private var showingCamera = false
    @State private var showingUnsupportedCameraAlert = false
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var navigationPath = NavigationPath()
    @State private var pendingDeleteDocument: ScannedDocument?

    private var hasActiveFilters: Bool {
        !viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewModel.selectedTag != nil
            || viewModel.selectedFolderFilter != .all
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack {
                vaultContent

                if viewModel.isBusy {
                    Color.black.opacity(0.18)
                        .ignoresSafeArea()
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
            .overlay(alignment: .bottom) {
                if let status = viewModel.statusMessage {
                    Label(status, systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        .padding(.bottom, 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: viewModel.statusMessage)
            .navigationTitle(viewModel.currentFolderTitle)
            .searchable(
                text: $viewModel.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search titles, tags, or OCR text"
            )
            .onChange(of: viewModel.searchQuery) { _, _ in
                Task { await viewModel.refreshSearch() }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        showingFoldersSheet = true
                    } label: {
                        Label("Folders", systemImage: "folder")
                    }
                    .disabled(viewModel.isBusy)

                    Button {
                        showingSettingsSheet = true
                    } label: {
                        Label(
                            "Security & Settings",
                            systemImage: lockManager.isLockEnabled ? "lock.shield.fill" : "lock.shield"
                        )
                    }
                    .disabled(viewModel.isBusy)
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    PhotosPicker(
                        selection: $photoPickerItems,
                        maxSelectionCount: 20,
                        matching: .images
                    ) {
                        Label("Import Photos", systemImage: "photo.on.rectangle.angled")
                    }
                    .disabled(viewModel.isBusy)

                    Button {
                        if DocumentCameraView.isSupported {
                            showingCamera = true
                        } else {
                            showingUnsupportedCameraAlert = true
                        }
                    } label: {
                        Label("Scan Document", systemImage: "doc.viewfinder")
                    }
                    .disabled(viewModel.isBusy)
                }
            }
            .navigationDestination(for: ScannedDocument.self) { doc in
                DocumentDetailView(document: doc, viewModel: viewModel)
            }
            .sheet(isPresented: $showingFoldersSheet) {
                FolderListView(viewModel: viewModel)
            }
            .sheet(isPresented: $showingSettingsSheet) {
                VaultSettingsView(lockManager: lockManager)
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
                    viewModel.beginLoading(message: "Loading \(newItems.count) photo(s)…")
                    var images: [Data] = []
                    for item in newItems {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            images.append(data)
                        }
                    }
                    photoPickerItems = []
                    if images.isEmpty {
                        viewModel.endLoading()
                        viewModel.errorMessage = "Could not read the selected photo(s). Please try another image."
                        return
                    }
                    if let doc = await viewModel.createDocument(images: images) {
                        viewModel.showStatus("Saved \(doc.pageCount) page(s)")
                        navigationPath.append(doc)
                    }
                    viewModel.endLoading()
                }
            }
            .confirmationDialog(
                "Delete Document?",
                isPresented: Binding(
                    get: { pendingDeleteDocument != nil },
                    set: { if !$0 { pendingDeleteDocument = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete Permanently", role: .destructive) {
                    if let doc = pendingDeleteDocument {
                        pendingDeleteDocument = nil
                        Task {
                            await viewModel.deleteDocument(id: doc.id)
                            viewModel.showStatus("Deleted \"\(doc.title)\"")
                        }
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingDeleteDocument = nil
                }
            } message: {
                Text("This permanently deletes \"\(pendingDeleteDocument?.title ?? "this scan")\" and all of its pages from your device.")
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
                        hasActiveFilters ? "No Matching Scans" : "Your Offline Vault is Empty",
                        systemImage: hasActiveFilters ? "magnifyingglass" : "doc.viewfinder"
                    )
                } description: {
                    Text(
                        hasActiveFilters
                            ? "No documents match the current search, folder, or tag filter."
                            : "Scan paper documents or import photos. Everything stays 100% offline with zero watermarks."
                    )
                } actions: {
                    if hasActiveFilters {
                        Button("Clear Filters") {
                            viewModel.searchQuery = ""
                            viewModel.selectedTag = nil
                            viewModel.selectedFolderFilter = .all
                            Task { await viewModel.refresh() }
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        HStack(spacing: 12) {
                            if DocumentCameraView.isSupported {
                                Button("Scan Document") { showingCamera = true }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(viewModel.isBusy)
                            }
                            PhotosPicker(
                                selection: $photoPickerItems,
                                maxSelectionCount: 20,
                                matching: .images
                            ) {
                                Text("Import Photos")
                            }
                            .buttonStyle(.bordered)
                            .disabled(viewModel.isBusy)
                        }
                    }
                }
            } else {
                List {
                    ForEach(viewModel.searchHits) { hit in
                        NavigationLink(value: hit.document) {
                            documentRow(hit: hit)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDeleteDocument = hit.document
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
