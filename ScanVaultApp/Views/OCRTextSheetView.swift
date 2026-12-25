import ScanVaultCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Displays offline-extracted OCR text across all pages with one-tap clipboard copy.
struct OCRTextSheetView: View {
    let document: ScannedDocument
    var isBusy: Bool = false
    let onReRunOCR: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var copiedTarget: String? = nil
    @State private var filterText = ""

    private var combinedText: String {
        document.combinedOCRText
    }

    var body: some View {
        NavigationStack {
            Group {
                if isBusy {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                        Text("Running offline Vision OCR…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if combinedText.isEmpty {
                    ContentUnavailableView {
                        Label("No OCR Text Yet", systemImage: "text.viewfinder")
                    } description: {
                        Text("Run offline Apple Vision OCR (zh-Hans, zh-Hant, en-US) to extract selectable text from your scanned pages.")
                    } actions: {
                        Button("Extract Text Now", action: onReRunOCR)
                            .buttonStyle(.borderedProminent)
                            .disabled(document.pages.isEmpty || isBusy)
                    }
                } else {
                    List {
                        Section {
                            Button {
                                copyToClipboard(combinedText, target: "all")
                            } label: {
                                Label(
                                    copiedTarget == "all" ? "Copied All Text to Clipboard" : "Copy All Extracted Text",
                                    systemImage: copiedTarget == "all" ? "checkmark.circle.fill" : "doc.on.doc"
                                )
                            }
                            .tint(copiedTarget == "all" ? .green : .accentColor)
                        }

                        ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                            let pageText = page.ocrText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if filterText.isEmpty || pageText.localizedCaseInsensitiveContains(filterText) {
                                Section("Page \(index + 1)") {
                                    if pageText.isEmpty {
                                        Text("No text recognized on this page.")
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text(pageText)
                                            .textSelection(.enabled)
                                            .font(.body)
                                        let pageKey = "page-\(page.id.uuidString)"
                                        Button {
                                            copyToClipboard(pageText, target: pageKey)
                                        } label: {
                                            Label(
                                                copiedTarget == pageKey ? "Copied Page \(index + 1)" : "Copy Page \(index + 1)",
                                                systemImage: copiedTarget == pageKey ? "checkmark.circle.fill" : "doc.on.doc"
                                            )
                                            .font(.caption)
                                        }
                                        .tint(copiedTarget == pageKey ? .green : .accentColor)
                                    }
                                }
                            }
                        }
                    }
                    .searchable(text: $filterText, prompt: "Filter extracted text")
                }
            }
            .navigationTitle("OCR Text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Re-run OCR", action: onReRunOCR)
                        .disabled(document.pages.isEmpty || isBusy)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func copyToClipboard(_ text: String, target: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(120)
            ]
        )
        copiedTarget = target
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copiedTarget == target {
                copiedTarget = nil
            }
        }
    }
}
