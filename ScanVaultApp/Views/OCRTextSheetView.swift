import ScanVaultCore
import SwiftUI
import UIKit

/// Displays offline-extracted OCR text across all pages with one-tap clipboard copy.
struct OCRTextSheetView: View {
    let document: ScannedDocument
    let onReRunOCR: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var copiedNotice = false
    @State private var filterText = ""

    private var combinedText: String {
        document.combinedOCRText
    }

    var body: some View {
        NavigationStack {
            Group {
                if combinedText.isEmpty {
                    ContentUnavailableView {
                        Label("No OCR Text Yet", systemImage: "text.viewfinder")
                    } description: {
                        Text("Run offline Apple Vision OCR (zh-Hans, zh-Hant, en-US) to extract selectable text from your scanned pages.")
                    } actions: {
                        Button("Extract Text Now", action: onReRunOCR)
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    List {
                        Section {
                            Button {
                                UIPasteboard.general.string = combinedText
                                copiedNotice = true
                            } label: {
                                Label(
                                    copiedNotice ? "Copied All Text to Clipboard" : "Copy All Extracted Text",
                                    systemImage: copiedNotice ? "checkmark.circle.fill" : "doc.on.doc"
                                )
                            }
                            .tint(copiedNotice ? .green : .accentColor)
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
                                        Button {
                                            UIPasteboard.general.string = pageText
                                            copiedNotice = true
                                        } label: {
                                            Label("Copy Page \(index + 1)", systemImage: "doc.on.doc")
                                                .font(.caption)
                                        }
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
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
