import PhotosUI
import ScanVaultCore
import SwiftUI
import UIKit

/// Multi-page document detail view supporting page reordering, filter/crop editing,
/// folder & tag organization, offline Vision OCR, and watermark-free PDF sharing.
struct DocumentDetailView: View {
    @State var document: ScannedDocument
    @Bindable var viewModel: VaultViewModel

    @State private var editingPage: ScannedPage?
    @State private var showingOCRSheet = false
    @State private var showingCamera = false
    @State private var showingMetadataSheet = false
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var exportedPDFURL: URL?
    @State private var selectedPageSize: PDFPageSize = .a4
    @State private var editMode: EditMode = .inactive
    @State private var thumbnails: [UUID: UIImage] = [:]
    @State private var pendingDeletePageID: UUID?

    var body: some View {
        ZStack {
            List {
            // Document summary & metadata section
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label(
                            viewModel.folderName(for: document.folderID) ?? "Unfiled",
                            systemImage: "folder"
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(document.pageCount) \(document.pageCount == 1 ? "page" : "pages")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if !document.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(document.tags, id: \.self) { tag in
                                    Text("#\(tag)")
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            showingOCRSheet = true
                        } label: {
                            Label("OCR Text", systemImage: "text.viewfinder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(viewModel.isBusy)

                        Menu {
                            Button("Export A4 PDF") { exportAndShare(pageSize: .a4) }
                            Button("Export US Letter PDF") { exportAndShare(pageSize: .usLetter) }
                            Button("Export Fit-to-Page PDF") { exportAndShare(pageSize: .fitToImage) }
                        } label: {
                            Label("Export PDF", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(document.pages.isEmpty || viewModel.isBusy)
                    }
                    .padding(.top, 4)
                }
                .padding(.vertical, 4)
            }

            // Pages section with drag-to-reorder support
            Section {
                if document.pages.isEmpty {
                    Text("No pages yet. Scan or import images to populate this document.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                        Button {
                            editingPage = page
                        } label: {
                            HStack(spacing: 12) {
                                pageThumbnailView(for: page)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Page \(index + 1)")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(page.filter.displayName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if !page.ocrText.isEmpty {
                                        Text(page.ocrText)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                                Image(systemName: "slider.horizontal.3")
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .task(id: "\(page.id)-\(page.filter.rawValue)-\(page.rotationQuarterTurns)-\(page.cropRect.x)-\(page.cropRect.y)-\(page.cropRect.width)-\(page.cropRect.height)-\(String(describing: page.perspectiveQuad))") {
                            if let img = await viewModel.renderPreview(
                                documentID: document.id,
                                page: page,
                                maxDimension: 320
                            ) {
                                thumbnails[page.id] = img
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDeletePageID = page.id
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                    .onMove(perform: movePages)
                }
            } header: {
                HStack {
                    Text("Pages")
                    Spacer()
                    if document.pages.count > 1 {
                        Button(editMode.isEditing ? "Done Reordering" : "Reorder") {
                            withAnimation {
                                editMode = editMode.isEditing ? .inactive : .active
                            }
                        }
                        .font(.caption)
                    }
                }
            }
        }
        .environment(\.editMode, $editMode)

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
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let latest = await viewModel.document(id: document.id) {
                document = latest
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    if DocumentCameraView.isSupported {
                        Button {
                            showingCamera = true
                        } label: {
                            Label("Scan More Pages", systemImage: "doc.viewfinder")
                        }
                    }
                    Button {
                        showingMetadataSheet = true
                    } label: {
                        Label("Edit Title, Folder & Tags", systemImage: "tag")
                    }
                    Button {
                        Task {
                            if let updated = await viewModel.runOCRForAllPages(documentID: document.id) {
                                document = updated
                                viewModel.showStatus("OCR updated")
                            }
                        }
                    } label: {
                        Label("Run OCR on All Pages", systemImage: "text.viewfinder")
                    }
                    .disabled(document.pages.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .disabled(viewModel.isBusy)

                PhotosPicker(
                    selection: $photoPickerItems,
                    maxSelectionCount: 20,
                    matching: .images
                ) {
                    Image(systemName: "photo.badge.plus")
                }
                .disabled(viewModel.isBusy)
            }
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
                if let updated = await viewModel.appendPages(to: document.id, images: images) {
                    document = updated
                    viewModel.showStatus("Added \(images.count) page(s)")
                }
                viewModel.endLoading()
            }
        }
        .confirmationDialog(
            "Delete Page?",
            isPresented: Binding(
                get: { pendingDeletePageID != nil },
                set: { if !$0 { pendingDeletePageID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Page", role: .destructive) {
                if let pageID = pendingDeletePageID {
                    pendingDeletePageID = nil
                    Task {
                        if let updated = await viewModel.deletePage(documentID: document.id, pageID: pageID) {
                            document = updated
                            thumbnails.removeValue(forKey: pageID)
                            viewModel.showStatus("Page deleted")
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                pendingDeletePageID = nil
            }
        } message: {
            Text("This permanently removes this page from the document.")
        }
        .sheet(item: $editingPage) { page in
            let pageNum = (document.pages.firstIndex(where: { $0.id == page.id }) ?? 0) + 1
            PageEditorView(
                documentID: document.id,
                page: page,
                pageNumber: pageNum,
                viewModel: viewModel
            ) { updated in
                document = updated
                thumbnails.removeValue(forKey: page.id)
            }
        }
        .sheet(isPresented: $showingOCRSheet) {
            OCRTextSheetView(document: document, isBusy: viewModel.isBusy) {
                Task {
                    if let updated = await viewModel.runOCRForAllPages(documentID: document.id) {
                        document = updated
                    }
                }
            }
        }
        .sheet(isPresented: $showingMetadataSheet) {
            DocumentMetadataSheet(document: document, viewModel: viewModel) { updated in
                document = updated
            }
        }
        .sheet(
            isPresented: Binding(
                get: { exportedPDFURL != nil },
                set: { isPresented in
                    if !isPresented, let url = exportedPDFURL {
                        exportedPDFURL = nil
                        viewModel.cleanupExportedPDF(at: url)
                    }
                }
            )
        ) {
            if let url = exportedPDFURL {
                ShareSheetView(items: [url]) {
                    exportedPDFURL = nil
                    viewModel.cleanupExportedPDF(at: url)
                }
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            DocumentCameraView(
                onComplete: { images in
                    showingCamera = false
                    Task {
                        if let updated = await viewModel.appendPages(to: document.id, images: images) {
                            document = updated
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
    }

    @ViewBuilder
    private func pageThumbnailView(for page: ScannedPage) -> some View {
        Group {
            if let img = thumbnails[page.id] {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color(.secondarySystemFill)
                    Image(systemName: "doc.richtext")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 56, height: 74)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 0.5)
        )
    }

    private func movePages(from source: IndexSet, to destination: Int) {
        let previousPages = document.pages
        var reordered = document.pages
        reordered.move(fromOffsets: source, toOffset: destination)
        document.pages = reordered
        let ids = reordered.map(\.id)
        Task {
            if let updated = await viewModel.reorderPages(documentID: document.id, orderedPageIDs: ids) {
                document = updated
            } else {
                document.pages = previousPages
            }
        }
    }

    private func exportAndShare(pageSize: PDFPageSize) {
        guard !viewModel.isBusy else { return }
        selectedPageSize = pageSize
        Task {
            if let url = await viewModel.exportPDF(documentID: document.id, pageSize: pageSize) {
                exportedPDFURL = url
            }
        }
    }
}

/// Modal form to edit document title, folder assignment, comma-separated tags, and notes.
private struct DocumentMetadataSheet: View {
    let document: ScannedDocument
    @Bindable var viewModel: VaultViewModel
    let onSaved: (ScannedDocument) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var tagsInput: String
    @State private var notes: String
    @State private var selectedFolderID: UUID?

    init(
        document: ScannedDocument,
        viewModel: VaultViewModel,
        onSaved: @escaping (ScannedDocument) -> Void
    ) {
        self.document = document
        self.viewModel = viewModel
        self.onSaved = onSaved
        _title = State(initialValue: document.title)
        _tagsInput = State(initialValue: document.tags.joined(separator: ", "))
        _notes = State(initialValue: document.notes)
        _selectedFolderID = State(initialValue: document.folderID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") {
                    TextField("Document title", text: $title)
                }

                Section("Folder") {
                    Picker("Folder", selection: $selectedFolderID) {
                        Text("Unfiled").tag(UUID?.none)
                        ForEach(viewModel.folders) { folder in
                            Text(folder.name).tag(Optional(folder.id))
                        }
                    }
                }

                Section("Tags (comma separated)") {
                    TextField("tax, invoice, 2026", text: $tagsInput)
                }

                Section("Notes") {
                    TextEditor(text: $notes)
                        .frame(minHeight: 80)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Document Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task {
                            let parsedTags = tagsInput
                                .split(separator: ",")
                                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                            var latest = document
                            if let updated = await viewModel.updateDocumentMetadata(
                                id: document.id,
                                title: title,
                                tags: parsedTags,
                                notes: notes
                            ) {
                                latest = updated
                            } else {
                                return
                            }
                            if selectedFolderID != latest.folderID,
                               let moved = await viewModel.moveDocument(id: document.id, toFolder: selectedFolderID) {
                                latest = moved
                            }
                            onSaved(latest)
                            viewModel.showStatus("Saved changes")
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
