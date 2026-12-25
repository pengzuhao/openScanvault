# ScanVault

**100% offline, open-source native iOS 17+ document scanner, multi-language OCR engine, and watermark-free searchable PDF vault.**

English | [简体中文](README.zh-CN.md)

[![iOS 17+](https://img.shields.io/badge/iOS-17%2B-007AFF?style=flat-square&logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://www.swift.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-2EA44F?style=flat-square)](LICENSE)

---

## Why ScanVault?

Most mobile document scanners lock essential tools—clean multi-page PDFs, watermark removal, or OCR text extraction—behind recurring subscriptions while uploading sensitive contracts, IDs, and receipts to third-party servers.

**ScanVault** keeps every byte on your device using native Apple frameworks (`VisionKit`, `Vision`, `CoreImage`, `CoreText`, `PDFKit`, `LocalAuthentication`, and `SwiftUI`):

- **Zero Subscriptions, Zero Cloud, Zero Watermarks** — No accounts, no telemetry, no remote APIs, and no promotional footers on exported PDFs.
- **Native Scanning & 4-Corner Perspective Straightening** — Captures multi-page scans via `VNDocumentCameraViewController` (with a `PhotosPicker` fallback) and supports automatic `VNDetectRectanglesRequest` edge detection plus interactive 4-corner manual adjustment.
- **Non-Destructive CoreImage Enhancement** — Preserves original JPEGs on disk while applying perspective correction, normalized cropping, 90° rotation, and 4 document presets (`Original`, `Crisp B&W`, `Grayscale`, `Contrast Boost`) dynamically.
- **Offline Multi-Language OCR & Searchable PDFs** — Extracts Simplified Chinese (`zh-Hans`), Traditional Chinese (`zh-Hant`), and English (`en-US`) offline via Apple `Vision` and embeds an invisible, selectable text layer (`3 Tr`) directly into exported PDFs using `CoreText`.
- **Biometric Vault Lock & App-Switcher Privacy** — Protects your library with Face ID / Touch ID / Optic ID / device passcode (`VaultLockManager`) and automatically blurs scanned pages in the iOS app switcher.
- **Modular Swift 6 Core** — All domain logic, imaging, OCR, PDF synthesis, and search live in `Packages/ScanVaultCore` (iOS 17+ / macOS 14+), independently testable via `swift test`.

---

## System Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/scanvault-architecture.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/scanvault-architecture.light.png">
  <img alt="ScanVault System Architecture" src="docs/architecture/scanvault-architecture.light.png" width="100%">
</picture>

> Explore interactively: [Interactive HTML](docs/architecture/scanvault-architecture.html) · [Light SVG](docs/architecture/scanvault-architecture.light.svg) · [Dark SVG](docs/architecture/scanvault-architecture.dark.svg)

**At a Glance**

- **Clean Two-Layer Separation**: `ScanVaultApp` handles SwiftUI screens, `@MainActor @Observable` state (`VaultViewModel`), camera/photo capture, and iOS sharing, while `Packages/ScanVaultCore` implements all cross-platform processing engines with zero UIKit coupling.
- **Actor-Isolated Atomic Persistence**: `VaultStore` stores `vault.json` and raw page images (`pages/<document-uuid>/<page-uuid>.jpg`) via `.atomic` writes, keeping perspective quads, crops, rotations, filters, and OCR text blocks non-destructive.
- **On-Device Security Perimeter**: `VaultLockManager` monitors SwiftUI `ScenePhase` transitions to trigger `.inactive`/`.background` blur overlays and require `LocalAuthentication` before exposing document views.

---

## Core Workflow

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/architecture/scanvault-workflow.dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/architecture/scanvault-workflow.light.png">
  <img alt="ScanVault Core Workflow" src="docs/architecture/scanvault-workflow.light.png" width="100%">
</picture>

> Explore interactively: [Interactive HTML](docs/architecture/scanvault-workflow.html) · [Light SVG](docs/architecture/scanvault-workflow.light.svg) · [Dark SVG](docs/architecture/scanvault-workflow.dark.svg)

1. **Capture & Atomic Save**: Scan multi-page documents through `DocumentCameraView` (`VNDocumentCameraViewController`) or import up to 20 images via `PhotosPicker`. `VaultStore` persists original JPEGs atomically without altering source pixels.
2. **Perspective Warp & CoreImage Enhancement**: `PerspectiveDetector` (`VNDetectRectanglesRequest`) detects document corners; `PerspectiveQuad` validates convexity before `DocumentEnhancer` applies `CIPerspectiveCorrection`, normalized `CropRect`, 90° clockwise turns, and your chosen filter preset.
3. **Offline Vision OCR**: `OCRService` runs `VNRecognizeTextRequest` off the main thread (`Task.detached`) using `.accurate` recognition and language correction across `zh-Hans`, `zh-Hant`, and `en-US`, producing plain text and normalized `OCRTextBlock` bounding boxes.
4. **Vault Indexing & Ranked Full-Text Search**: `VaultStore` saves extracted OCR text and blocks alongside folders, tags, and notes. `SearchIndex` folds case, diacritics, and width to return multi-token ranked hits with context snippets.
5. **Watermark-Free Searchable PDF Export**: `PDFGenerator` streams each enhanced page inside an `autoreleasepool`, draws an invisible CoreText OCR layer aligned to the page image, verifies the output with `PDFKit`, and hands the file to `ShareSheetView` (`UIActivityViewController`).

---

## Key Capabilities

### CoreImage Document Presets (`DocumentEnhancer`)

| Preset | Enum Case | Processing Pipeline | Best For |
| --- | --- | --- | --- |
| **Original** | `.original` | Perspective warp, crop, and rotation only | Photo IDs, stamps, archival originals |
| **Crisp B&W** | `.crispBW` | Desaturation, high contrast, `+0.35 EV` exposure, S-curve `CIToneCurve`, `CIUnsharpMask` | Printed text, contracts, black-ink forms |
| **Grayscale** | `.grayscale` | Desaturated luminance (`contrast 1.18`, `brightness 0.03`) + `CIUnsharpMask` | Monochrome forms, subtle shading |
| **Contrast Boost** | `.contrastBoost` | `CIHighlightShadowAdjust` shadow lift, color-preserving contrast boost + `CIUnsharpMask` | Color receipts, whiteboards, invoices (default on new scans) |

### Export, OCR, Search & Security Matrix

| Capability | Implementation | Details |
| --- | --- | --- |
| **PDF Page Sizes** | `PDFGenerator` (`PDFPageSize`) | `.a4` (595.28 × 841.89 pt), `.usLetter` (612 × 792 pt), `.fitToImage`; automatic portrait/landscape media box orientation |
| **Searchable PDF Layer** | `CoreText` + `CGContext` | Invisible text drawing mode (`3 Tr`) sorted in natural reading order for Spotlight, Files, and Preview selection/search |
| **Offline OCR Languages** | `OCRService` (`VNRecognizeTextRequest`) | Defaults to `["zh-Hans", "zh-Hant", "en-US"]`, intersected automatically with device-supported languages |
| **Ranked Search Weights** | `SearchIndex` | Exact title (`10.0`) > exact tag (`8.0`) > title substring (`6.0`) > tag substring (`4.5`) > OCR text (`3.5`) > folder (`3.0`) > notes (`2.5`) |
| **Vault Security** | `VaultLockManager` | Face ID / Touch ID / Optic ID with device passcode fallback; cold-launch lock, `.background` auto-lock, and app-switcher privacy blur |

---

## Quick Start

### Prerequisites

- **macOS** with **Xcode 16+** (Swift 6.0 toolchain and iOS 17+ SDK)
- **iOS 17.0+** iPhone or iPad (or iOS Simulator for `PhotosPicker` import, editing, OCR, and PDF export testing)

### Build & Test Commands

```bash
# Run ScanVaultCore Swift 6 unit tests (Storage, Perspective, CoreImage, OCR, Search, PDF, VaultLock)
make test

# Build the ScanVault iOS Simulator target without code signing (warnings treated as errors)
make build-sim

# Remove local build artifacts (.build and Packages/ScanVaultCore/.build)
make clean
```

### Run on a Physical Device

1. Open `ScanVault.xcodeproj` in Xcode.
2. Select the **ScanVault** target and choose your Apple Developer Team under **Signing & Capabilities**.
3. Pick your connected iPhone or iPad and press **Run** (`⌘R`).

### iOS Permissions (`ScanVaultApp/Info.plist`)

| Permission Key | Purpose | Offline Behavior |
| --- | --- | --- |
| `NSCameraUsageDescription` | Live paper edge detection and multi-page scanning via `VNDocumentCameraViewController` | Optional on Simulator (falls back to Photo Library import) |
| `NSPhotoLibraryUsageDescription` | Importing existing photos via `PhotosPicker` for enhancement, OCR, and PDF export | Only reads user-selected images |
| `NSFaceIDUsageDescription` | Optional biometric vault lock via `LocalAuthentication` | Automatically falls back to device passcode; never leaves the device |

---

## Project Structure

```text
openScanvault/
├── Makefile                              # test, build-sim, and clean targets
├── ScanVault.xcodeproj/                  # Native iOS 17+ Xcode project
├── Packages/
│   └── ScanVaultCore/                    # Cross-platform Swift 6 library (iOS 17+ / macOS 14+)
│       ├── Package.swift
│       ├── Sources/ScanVaultCore/
│       │   ├── Imaging/                  # DocumentEnhancer, PerspectiveDetector, ImageCodec
│       │   ├── Models/                   # ScannedDocument, ScannedPage, PerspectiveQuad, CropRect, OCRTextBlock, VaultFolder
│       │   ├── OCR/                      # OCRService (Apple Vision)
│       │   ├── PDF/                      # PDFGenerator (CoreGraphics + CoreText + PDFKit)
│       │   ├── Search/                   # SearchIndex (multi-token ranked search + snippets)
│       │   ├── Security/                 # VaultLockManager (LocalAuthentication + scene blur)
│       │   └── Storage/                  # VaultStore actor (atomic vault.json + pages/*.jpg)
│       └── Tests/ScanVaultCoreTests/     # Unit test suite runnable via swift test
├── ScanVaultApp/                         # Native iOS 17+ SwiftUI application
│   ├── Info.plist                        # Camera, Photo Library, and Face ID usage descriptions
│   ├── ScanVaultApp.swift                # App entry point, scene-phase lock & privacy blur
│   ├── ViewModels/VaultViewModel.swift   # @MainActor @Observable orchestration layer
│   ├── Views/                            # VaultHomeView, DocumentCameraView, DocumentDetailView, PageEditorView, PerspectiveQuadOverlayView, OCRTextSheetView, FolderListView, ShareSheetView, VaultLockOverlayView
│   └── Utilities/UIImage+ScanVault.swift
├── docs/
│   ├── SPEC.md                           # Detailed technical specification
│   └── architecture/                     # Archify interactive HTML, light/dark PNG & SVG diagrams
├── .github/                              # Issue forms & Pull Request template
├── CONTRIBUTING.md
├── SECURITY.md
└── LICENSE
```

---

## Documentation, Contributing & Security

- **[Technical Specification](docs/SPEC.md)** — Module boundaries, on-disk manifest layout, CoreImage filter math, PDF layout rules, and search normalization details.
- **[Contributing Guide](CONTRIBUTING.md)** — Swift 6 concurrency conventions, local test/build workflow, and pull request checklist.
- **[Security Policy](SECURITY.md)** — Offline threat model, storage and biometric lock boundaries, and vulnerability reporting process.
- **[License](LICENSE)** — Released under the MIT License.
