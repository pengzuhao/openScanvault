import ScanVaultCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Interactive page editor with live CoreImage filter preview, 4-corner perspective correction
/// with Vision auto-rectangle detection, crop trim sliders, 90-degree rotation, and offline OCR.
struct PageEditorView: View {
    let documentID: UUID
    let initialPage: ScannedPage
    let pageNumber: Int
    @Bindable var viewModel: VaultViewModel
    let onDocumentUpdated: (ScannedDocument) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var selectedFilter: DocumentFilter
    @State private var rotationTurns: Int
    @State private var leftTrim: Double
    @State private var rightTrim: Double
    @State private var topTrim: Double
    @State private var bottomTrim: Double
    @State private var appliedPerspectiveQuad: PerspectiveQuad?
    @State private var draftPerspectiveQuad: PerspectiveQuad
    @State private var isEditingPerspective = false
    @State private var isDetectingQuad = false
    @State private var perspectiveSourceImage: UIImage?
    @State private var perspectiveHint: String?
    @State private var ocrText: String
    @State private var previewImage: UIImage?
    @State private var showCropControls = false
    @State private var copiedOCR = false
    @State private var isRunningOCR = false
    @State private var localError: String?

    init(
        documentID: UUID,
        page: ScannedPage,
        pageNumber: Int,
        viewModel: VaultViewModel,
        onDocumentUpdated: @escaping (ScannedDocument) -> Void
    ) {
        self.documentID = documentID
        self.initialPage = page
        self.pageNumber = pageNumber
        self.viewModel = viewModel
        self.onDocumentUpdated = onDocumentUpdated

        _selectedFilter = State(initialValue: page.filter)
        _rotationTurns = State(initialValue: page.rotationQuarterTurns)
        _leftTrim = State(initialValue: page.cropRect.x)
        _topTrim = State(initialValue: page.cropRect.y)
        _rightTrim = State(initialValue: max(0, 1.0 - (page.cropRect.x + page.cropRect.width)))
        _bottomTrim = State(initialValue: max(0, 1.0 - (page.cropRect.y + page.cropRect.height)))
        _appliedPerspectiveQuad = State(initialValue: page.perspectiveQuad)
        _draftPerspectiveQuad = State(initialValue: page.perspectiveQuad ?? .defaultInset)
        _ocrText = State(initialValue: page.ocrText)
    }

    private var currentCropRect: CropRect {
        let width = max(0.1, 1.0 - leftTrim - rightTrim)
        let height = max(0.1, 1.0 - topTrim - bottomTrim)
        return CropRect(x: leftTrim, y: topTrim, width: width, height: height)
    }

    private var hasActivePerspective: Bool {
        guard let quad = appliedPerspectiveQuad else { return false }
        return !quad.isFull
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Preview / Perspective Canvas
                ZStack {
                    Color(.systemGroupedBackground)

                    if isEditingPerspective {
                        if let sourceImage = perspectiveSourceImage {
                            ZStack {
                                Image(uiImage: sourceImage)
                                    .resizable()
                                    .scaledToFit()
                                PerspectiveQuadOverlayView(
                                    imageSize: sourceImage.size,
                                    quad: $draftPerspectiveQuad
                                )
                            }
                            .padding()
                        } else {
                            ProgressView("Loading full page for perspective…")
                        }
                    } else if let previewImage {
                        Image(uiImage: previewImage)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                            .padding()
                    } else {
                        ProgressView("Rendering filter…")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider()

                if isEditingPerspective {
                    perspectiveControlsPanel
                } else {
                    standardControlsPanel
                }
            }
            .navigationTitle(isEditingPerspective ? "Perspective" : "Page \(pageNumber)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if isEditingPerspective {
                        Button("Cancel") {
                            withAnimation {
                                isEditingPerspective = false
                                perspectiveHint = nil
                            }
                        }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if isEditingPerspective {
                        Button("Apply") {
                            applyDraftPerspective()
                        }
                        .fontWeight(.semibold)
                        .disabled(!draftPerspectiveQuad.isValid || isDetectingQuad)
                    } else {
                        Button("Save") {
                            Task {
                                if let updated = await viewModel.updatePage(
                                    documentID: documentID,
                                    pageID: initialPage.id,
                                    filter: selectedFilter,
                                    cropRect: currentCropRect,
                                    perspectiveQuad: .some(appliedPerspectiveQuad),
                                    rotationQuarterTurns: rotationTurns
                                ) {
                                    onDocumentUpdated(updated)
                                    viewModel.showStatus("Page saved")
                                    dismiss()
                                } else {
                                    localError = viewModel.errorMessage ?? "Could not save page changes."
                                }
                            }
                        }
                        .fontWeight(.semibold)
                        .disabled(isRunningOCR || viewModel.isBusy)
                    }
                }
            }
            .alert("Error", isPresented: Binding(
                get: { localError != nil },
                set: { if !$0 { localError = nil } }
            )) {
                Button("OK", role: .cancel) { localError = nil }
            } message: {
                Text(localError ?? "")
            }
            .task(id: renderKey) {
                previewImage = await viewModel.renderPreview(
                    documentID: documentID,
                    page: initialPage,
                    overrideFilter: selectedFilter,
                    overrideCrop: currentCropRect,
                    overridePerspectiveQuad: .some(appliedPerspectiveQuad),
                    overrideRotation: rotationTurns,
                    maxDimension: 1400
                )
            }
            .task(id: isEditingPerspective) {
                guard isEditingPerspective, perspectiveSourceImage == nil else { return }
                perspectiveSourceImage = await viewModel.renderPreview(
                    documentID: documentID,
                    page: initialPage,
                    overrideFilter: .original,
                    overrideCrop: .full,
                    overridePerspectiveQuad: .some(nil),
                    overrideRotation: 0,
                    maxDimension: 1400
                )
            }
        }
    }

    private var standardControlsPanel: some View {
        VStack(spacing: 12) {
            // Filter strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(DocumentFilter.allCases) { filter in
                        Button {
                            selectedFilter = filter
                        } label: {
                            Text(filter.displayName)
                                .font(.subheadline.weight(selectedFilter == filter ? .semibold : .regular))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule().fill(
                                        selectedFilter == filter
                                            ? Color.accentColor
                                            : Color(.secondarySystemFill)
                                    )
                                )
                                .foregroundStyle(selectedFilter == filter ? .white : .primary)
                        }
                    }
                }
                .padding(.horizontal)
            }

            // Action row: Perspective, Rotate, Crop toggle, OCR
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button {
                        enterPerspectiveMode()
                    } label: {
                        Label(
                            hasActivePerspective ? "Perspective ✓" : "Perspective",
                            systemImage: "perspective"
                        )
                    }
                    .buttonStyle(.bordered)
                    .tint(hasActivePerspective ? .accentColor : .primary)

                    Button {
                        rotationTurns = (rotationTurns + 1) % 4
                    } label: {
                        Label("Rotate 90°", systemImage: "rotate.right")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        withAnimation { showCropControls.toggle() }
                    } label: {
                        Label("Crop", systemImage: "crop")
                    }
                    .buttonStyle(.bordered)
                    .tint(showCropControls ? .accentColor : .primary)

                    Button {
                        Task { await runPageOCR() }
                    } label: {
                        if isRunningOCR {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("OCR", systemImage: "text.viewfinder")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isRunningOCR || viewModel.isBusy)
                }
                .padding(.horizontal)
            }

            if showCropControls {
                VStack(spacing: 6) {
                    cropSlider(title: "Top", value: $topTrim, maxValue: max(0.01, 0.85 - bottomTrim))
                    cropSlider(title: "Bottom", value: $bottomTrim, maxValue: max(0.01, 0.85 - topTrim))
                    cropSlider(title: "Left", value: $leftTrim, maxValue: max(0.01, 0.85 - rightTrim))
                    cropSlider(title: "Right", value: $rightTrim, maxValue: max(0.01, 0.85 - leftTrim))
                    Button("Reset Crop") {
                        leftTrim = 0
                        rightTrim = 0
                        topTrim = 0
                        bottomTrim = 0
                    }
                    .font(.caption)
                }
                .padding(.horizontal)
            }

            if !ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack {
                    Text(ocrText)
                        .font(.caption)
                        .lineLimit(2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        UIPasteboard.general.setItems(
                            [[UTType.plainText.identifier: ocrText]],
                            options: [
                                .localOnly: true,
                                .expirationDate: Date().addingTimeInterval(120)
                            ]
                        )
                        copiedOCR = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copiedOCR = false
                        }
                    } label: {
                        Label(copiedOCR ? "Copied" : "Copy", systemImage: copiedOCR ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(copiedOCR ? .green : .accentColor)
                }
                .padding(.horizontal)
            }
        }
        .padding(.vertical, 12)
        .background(Color(.systemBackground))
    }

    private var perspectiveControlsPanel: some View {
        VStack(spacing: 10) {
            if let hint = perspectiveHint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await autoDetectQuad() }
                } label: {
                    if isDetectingQuad {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Auto-Detect Quad", systemImage: "viewfinder")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isDetectingQuad)

                Button {
                    resetPerspective()
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.bordered)
                .disabled(isDetectingQuad)

                Button {
                    applyDraftPerspective()
                } label: {
                    Label("Straighten", systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!draftPerspectiveQuad.isValid || isDetectingQuad)
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 14)
        .background(Color(.systemBackground))
    }

    private var renderKey: String {
        let quadKey: String
        if let q = appliedPerspectiveQuad {
            quadKey = "\(Int(q.topLeft.x * 1000))_\(Int(q.topLeft.y * 1000))_\(Int(q.topRight.x * 1000))_\(Int(q.topRight.y * 1000))_\(Int(q.bottomRight.x * 1000))_\(Int(q.bottomRight.y * 1000))_\(Int(q.bottomLeft.x * 1000))_\(Int(q.bottomLeft.y * 1000))"
        } else {
            quadKey = "none"
        }
        return "\(selectedFilter.rawValue)-\(rotationTurns)-\(Int(leftTrim * 100))-\(Int(rightTrim * 100))-\(Int(topTrim * 100))-\(Int(bottomTrim * 100))-\(quadKey)"
    }

    @ViewBuilder
    private func cropSlider(title: String, value: Binding<Double>, maxValue: Double) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .frame(width: 52, alignment: .leading)
            Slider(value: value, in: 0...maxValue)
            Text("\(Int(value.wrappedValue * 100))%")
                .font(.caption.monospacedDigit())
                .frame(width: 36, alignment: .trailing)
        }
    }

    private func enterPerspectiveMode() {
        showCropControls = false
        perspectiveHint = nil
        draftPerspectiveQuad = appliedPerspectiveQuad ?? .defaultInset
        withAnimation {
            isEditingPerspective = true
        }
    }

    private func autoDetectQuad() async {
        guard !isDetectingQuad else { return }
        isDetectingQuad = true
        perspectiveHint = nil
        defer { isDetectingQuad = false }

        if let detected = await viewModel.detectPerspectiveQuad(documentID: documentID, pageID: initialPage.id) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                draftPerspectiveQuad = detected
            }
            perspectiveHint = "Detected page boundaries. Fine-tune corners or tap Straighten."
        } else {
            perspectiveHint = "No high-contrast rectangle detected. Drag the 4 corners manually."
        }
    }

    private func applyDraftPerspective() {
        let normalized = draftPerspectiveQuad.normalized()
        guard normalized.isValid else {
            localError = "The 4 corners must form a non-overlapping convex quadrilateral."
            return
        }
        appliedPerspectiveQuad = normalized.isFull ? nil : normalized
        withAnimation {
            isEditingPerspective = false
            perspectiveHint = nil
        }
    }

    private func resetPerspective() {
        withAnimation {
            draftPerspectiveQuad = .full
            perspectiveHint = "Reset draft to full un-warped page. Tap Straighten to apply."
        }
    }

    private func runPageOCR() async {
        guard !isRunningOCR else { return }
        isRunningOCR = true
        copiedOCR = false
        defer { isRunningOCR = false }

        // Persist current perspective/filter/crop/rotation before running OCR so Vision sees the enhanced page.
        if let updated = await viewModel.updatePage(
            documentID: documentID,
            pageID: initialPage.id,
            filter: selectedFilter,
            cropRect: currentCropRect,
            perspectiveQuad: .some(appliedPerspectiveQuad),
            rotationQuarterTurns: rotationTurns
        ),
        let page = updated.pages.first(where: { $0.id == initialPage.id }),
        let ocrDoc = await viewModel.runOCR(documentID: documentID, page: page),
        let ocrPage = ocrDoc.pages.first(where: { $0.id == initialPage.id }) {
            ocrText = ocrPage.ocrText
            onDocumentUpdated(ocrDoc)
            if ocrPage.ocrText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                localError = "No readable text was detected on this page."
            }
        } else {
            localError = viewModel.errorMessage ?? "OCR failed for this page."
        }
    }
}
