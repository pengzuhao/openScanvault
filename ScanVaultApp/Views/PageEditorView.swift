import ScanVaultCore
import SwiftUI
import UIKit

/// Interactive page editor with live CoreImage filter preview, crop trim sliders,
/// 90-degree rotation, and single-page offline Vision OCR.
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
    @State private var ocrText: String
    @State private var previewImage: UIImage?
    @State private var showCropControls = false
    @State private var copiedOCR = false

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
        _ocrText = State(initialValue: page.ocrText)
    }

    private var currentCropRect: CropRect {
        let width = max(0.1, 1.0 - leftTrim - rightTrim)
        let height = max(0.1, 1.0 - topTrim - bottomTrim)
        return CropRect(x: leftTrim, y: topTrim, width: width, height: height)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Preview canvas
                ZStack {
                    Color(.systemGroupedBackground)
                    if let previewImage {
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

                // Filter & transform controls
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

                    // Action row: Rotate, Crop toggle, OCR
                    HStack(spacing: 16) {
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
                            Label("OCR", systemImage: "text.viewfinder")
                        }
                        .buttonStyle(.bordered)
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
                                UIPasteboard.general.string = ocrText
                                copiedOCR = true
                            } label: {
                                Label(copiedOCR ? "Copied" : "Copy", systemImage: copiedOCR ? "checkmark" : "doc.on.doc")
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical, 12)
                .background(Color(.systemBackground))
            }
            .navigationTitle("Page \(pageNumber)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task {
                            if let updated = await viewModel.updatePage(
                                documentID: documentID,
                                pageID: initialPage.id,
                                filter: selectedFilter,
                                cropRect: currentCropRect,
                                rotationQuarterTurns: rotationTurns
                            ) {
                                onDocumentUpdated(updated)
                            }
                            dismiss()
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
            .task(id: renderKey) {
                previewImage = await viewModel.renderPreview(
                    documentID: documentID,
                    page: initialPage,
                    overrideFilter: selectedFilter,
                    overrideCrop: currentCropRect,
                    overrideRotation: rotationTurns,
                    maxDimension: 1400
                )
            }
        }
    }

    private var renderKey: String {
        "\(selectedFilter.rawValue)-\(rotationTurns)-\(Int(leftTrim * 100))-\(Int(rightTrim * 100))-\(Int(topTrim * 100))-\(Int(bottomTrim * 100))"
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

    private func runPageOCR() async {
        // Persist current filter/crop/rotation before running OCR so Vision sees the enhanced page.
        if let updated = await viewModel.updatePage(
            documentID: documentID,
            pageID: initialPage.id,
            filter: selectedFilter,
            cropRect: currentCropRect,
            rotationQuarterTurns: rotationTurns
        ),
        let page = updated.pages.first(where: { $0.id == initialPage.id }),
        let ocrDoc = await viewModel.runOCR(documentID: documentID, page: page),
        let ocrPage = ocrDoc.pages.first(where: { $0.id == initialPage.id }) {
            ocrText = ocrPage.ocrText
            onDocumentUpdated(ocrDoc)
        }
    }
}
