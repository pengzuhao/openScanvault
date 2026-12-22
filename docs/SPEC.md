# ScanVault Technical Specification

## 1. Overview

ScanVault is an offline-first, native iOS 17+ document scanning and PDF management application written in Swift 6. Every operation—capture, perspective correction, image enhancement, OCR, full-text indexing, storage, and PDF export—runs strictly on-device with zero network dependencies and zero embedded watermarks.

## 2. Module Boundaries

The repository is divided into two cleanly decoupled layers:

| Layer | Path | Platform | Responsibility |
| --- | --- | --- | --- |
| Core Library | `Packages/ScanVaultCore` | iOS 17+, macOS 14+ | Domain models, atomic JSON + FileManager persistence, CoreImage filter/crop/rotation pipeline, watermark-free multi-page PDF generator, offline Vision OCR service, and full-text search index. |
| iOS Application | `ScanVaultApp` (`ScanVault.xcodeproj`) | iOS 17+ | SwiftUI interface, `@MainActor @Observable` view model, `VNDocumentCameraViewController` camera wrapper, `PhotosPicker` import flow, live filter/crop editor, folder/tag UI, and `UIActivityViewController` Share Sheet. |

Because `ScanVaultCore` relies solely on cross-platform Apple frameworks (`Foundation`, `CoreGraphics`, `CoreImage`, `ImageIO`, `PDFKit`, `Vision`, `UniformTypeIdentifiers`), the full unit test suite executes natively via `swift test` without requiring an iOS Simulator boot.

## 3. Data Model & On-Disk Storage (`VaultStore`)

`VaultStore` is a Swift `actor` providing thread-safe, atomic persistence inside a configurable root directory (`Documents/ScanVaultData` in production, temporary directories in tests).

Directory layout:

```text
<vault-root>/
├── vault.json
└── pages/
    └── <document-uuid>/
        ├── <page-1-uuid>.jpg
        └── <page-2-uuid>.jpg
```

Key design invariants:

- **Non-destructive editing**: Original captured page JPEGs are written once on disk. Filter selection (`DocumentFilter`), normalized crop bounds (`CropRect` with top-left origin in `[0, 1]`), and clockwise rotation (`rotationQuarterTurns` in `0...3`) are stored as lightweight metadata in `vault.json` and applied dynamically during preview rendering, OCR, and PDF export.
- **Safe folder deletion**: Deleting a `VaultFolder` moves its documents to Unfiled (`folderID = nil`) rather than deleting user scans.
- **Atomic writes**: Both `vault.json` and page image blobs are written using `.atomic` file replacement to prevent corruption on unexpected termination.
- **Tag normalization**: Tags are trimmed and deduplicated case-insensitively while preserving original casing.

## 4. CoreImage Enhancement Pipeline (`DocumentEnhancer`)

`DocumentEnhancer` processes any `CGImage` or encoded image `Data` through three deterministic stages:

1. **Normalized Crop**: Converts top-left normalized `CropRect` into CoreImage bottom-left pixel coordinates, crops, and normalizes extent origin to `(0, 0)`.
2. **Clockwise Rotation**: Applies 90-degree increments via `CIImage.oriented(_:)` and re-normalizes extent origin.
3. **Enhancement Preset**:
   - `original`: Returns cropped/rotated image unmodified.
   - `grayscale`: `CIColorControls` (`saturation = 0.0`, `contrast = 1.18`, `brightness = 0.03`) followed by `CIUnsharpMask`.
   - `crispBW`: Desaturation with high contrast (`contrast = 1.85`, `brightness = 0.12`), `CIExposureAdjust` (`+0.35 EV`), an S-curve `CIToneCurve` to push off-white paper to pure white and dark ink to deep black, and `CIUnsharpMask`.
   - `contrastBoost`: `CIHighlightShadowAdjust` shadow lift, color-preserving `CIColorControls` (`saturation = 1.18`, `contrast = 1.32`), and `CIUnsharpMask`.

## 5. Watermark-Free PDF Generation (`PDFGenerator`)

`PDFGenerator` renders multi-page PDFs directly via `CGContext` + `CGDataConsumer` backed by `NSMutableData`, then verifies the resulting binary with `PDFKit.PDFDocument(data:)`.

- **Page sizes**: `.a4` (595.28 × 841.89 pt), `.usLetter` (612 × 792 pt), and `.fitToImage` (matches processed image pixel dimensions).
- **Auto-orientation**: For fixed paper sizes (`.a4`, `.usLetter`), landscape pages automatically receive landscape media boxes.
- **Clean output**: Sets standard PDF metadata (`Title`, `Creator = "ScanVault"`, optional `Subject` and `Keywords`) and draws only the white page background plus the high-quality interpolated scan image—no watermark text, logos, or promotional banners.

## 6. Offline OCR (`OCRService`) & Full-Text Search (`SearchIndex`)

- **`OCRService`** executes `VNRecognizeTextRequest` off the main thread via `Task.detached`. Default configuration uses `.accurate` recognition with language correction enabled and recognition languages `["zh-Hans", "zh-Hant", "en-US"]`, automatically intersecting with `supportedRecognitionLanguages()` on the host OS.
- **`SearchIndex`** folds queries and indexed text with `.caseInsensitive`, `.diacriticInsensitive`, and `.widthInsensitive` normalization. Multi-token queries require all whitespace-delimited tokens to match across title, tags, folder name, notes, or any page's OCR text. Hits are ranked by field weight (exact title > exact tag > title substring > tag substring > OCR text > folder > notes) and return matched page indices plus a trimmed context snippet around the first OCR match.

## 7. iOS 17+ Application Flows (`ScanVaultApp`)

- **Capture**: `DocumentCameraView` bridges `VisionKit.VNDocumentCameraViewController` with automatic edge detection and perspective correction. When unavailable (such as on Simulator), the app alerts the user and offers `PhotosPicker` multi-image import.
- **Review & Edit**: `DocumentDetailView` supports multi-page drag reordering (`onMove`), swipe-to-delete, metadata editing (title, folder, tags, notes), batch OCR, and page-size PDF export via `ShareSheetView` (`UIActivityViewController`).
- **Page Editor**: `PageEditorView` renders live CoreImage previews asynchronously when switching filters, rotating 90°, or adjusting crop edges, and supports on-demand single-page OCR with clipboard copy.

## 8. Build & Verification

- `make test` runs `swift test` inside `Packages/ScanVaultCore` (using auto-detected full Xcode `DEVELOPER_DIR`), covering:
  - Folder CRUD, folder filtering, document moves, page lifecycle, reordering, and disk reload persistence.
  - Multi-language (English + Simplified Chinese) OCR full-text search, tag/folder filters, and snippets.
  - CoreImage filter output verification (chromatic saturation collapse on grayscale/crisp B&W, luminance contrast separation, crop and rotation dimensions).
  - Multi-page watermark-free PDF generation, `PDFKit` page count & media box validation, metadata checks, and atomic file export.
  - Offline Apple Vision language support (`zh-Hans`, `zh-Hant`, `en-US`) and synthetic document text extraction.
- `make build-sim` builds `ScanVault.xcodeproj` (`ScanVault` scheme) against `-sdk iphonesimulator` with `CODE_SIGNING_ALLOWED=NO`.
