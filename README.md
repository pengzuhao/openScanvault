# ScanVault

**100% offline, open-source (MIT) native iOS 17+ document scanner, OCR engine, and watermark-free PDF vault.**

A privacy-first, zero-subscription alternative to CamScanner and Scanner Pro built exclusively with native Apple frameworks (`VisionKit`, `Vision`, `CoreImage`, `PDFKit`, `SwiftUI`). No accounts, no cloud uploads, no analytics, no watermarks.

[中文文档](README.zh-CN.md) · [Technical Specification](docs/SPEC.md)

## Features

- **Native Edge-Detection Scanning**: Wraps `VNDocumentCameraViewController` for real-time paper edge detection, automatic perspective correction, and multi-page capture, with a `PhotosPicker` import fallback for existing photos and Simulator testing.
- **CoreImage Document Enhancement Pipeline**:
  - **Original** — Unmodified capture.
  - **Crisp B&W** — High-contrast monochrome with S-curve tone mapping and unsharp masking for crisp black ink on clean white paper.
  - **Grayscale** — Clean desaturated luminance with mild contrast lift and sharpening.
  - **Contrast Boost** — Color-preserving shadow/highlight recovery and contrast punch for color forms, receipts, and whiteboards.
  - Non-destructive normalized crop (`CropRect`) and 90° clockwise rotation.
- **100% Offline Multi-Language OCR**: Powered by Apple `Vision` (`VNRecognizeTextRequest`) supporting Simplified Chinese (`zh-Hans`), Traditional Chinese (`zh-Hant`), and English (`en-US`). One-tap copy per page or across an entire document.
- **Watermark-Free Multi-Page PDF Export**: Generates clean multi-page PDFs (A4, US Letter, or Fit-to-Image) with automatic portrait/landscape orientation, metadata tags, zero watermarks, and native iOS Share Sheet export.
- **Folder Organization & Full-Text Search**: Organize scans into folders and tags, reorder pages freely, and search instantaneously across document titles, tags, notes, folder names, and extracted OCR text with context snippets.

## Architecture

- **`Packages/ScanVaultCore`** — Swift 6 library package (iOS 17+ / macOS 14+) containing all domain models, `VaultStore` (JSON + FileManager), `DocumentEnhancer` (CoreImage), `PDFGenerator` (CoreGraphics + PDFKit), `OCRService` (Vision), and `SearchIndex`. Independently testable via `swift test`.
- **`ScanVaultApp`** — Native iOS 17+ SwiftUI application (`ScanVault.xcodeproj`) linking `ScanVaultCore`, wrapping `VNDocumentCameraViewController`, `PhotosPicker`, and `UIActivityViewController`.

## Requirements

- macOS with full Xcode (iOS 17+ SDK; verified with Xcode 27.2 / iOS 27.2 SDK)
- iOS 17.0+ device (or iOS Simulator for photo-import workflow)

## Quick Start

```bash
# Run ScanVaultCore Swift 6 unit tests (Storage, Search, CoreImage, PDFKit, Vision OCR)
make test

# Build the iOS Simulator app target without code signing
make build-sim

# Remove build artifacts
make clean
```

To run on a physical iPhone or iPad, open `ScanVault.xcodeproj` in Xcode, select your Apple Developer Team under **Signing & Capabilities**, and press **Run**.

## License

MIT License. See [LICENSE](LICENSE).
