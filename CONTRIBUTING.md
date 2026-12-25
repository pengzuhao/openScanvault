# Contributing to ScanVault

Thank you for considering contributing to **ScanVault**! We welcome bug reports, documentation improvements, test coverage additions, and feature pull requests that uphold ScanVault's offline-first, privacy-first, watermark-free design.

## Prerequisites

- **macOS** with full **Xcode 16+** installed (Swift 6.0 toolchain and iOS 17+ SDK)
- **iOS 17.0+** Simulator (or a physical iPhone/iPad for camera scanning and Face ID verification)

## Local Development Workflow

1. Fork the repository and create a topic branch from `main`:
   ```bash
   git checkout -b feat/short-description
   ```
2. Run the cross-platform `ScanVaultCore` Swift 6 test suite (warnings are treated as errors):
   ```bash
   make test
   ```
3. Verify the full iOS Simulator application compiles cleanly without warnings:
   ```bash
   make build-sim
   ```
4. Clean derived build artifacts when needed:
   ```bash
   make clean
   ```

> **Tip**: Because `Packages/ScanVaultCore` uses only cross-platform Apple frameworks (`Foundation`, `CoreGraphics`, `CoreImage`, `CoreText`, `ImageIO`, `PDFKit`, `Vision`, `LocalAuthentication`, `Observation`), `make test` runs natively on macOS in seconds without booting an iOS Simulator.

## Engineering & Architecture Guidelines

### 1. Local-First & Zero-Network Contract
- **No network calls, telemetry, crash reporters, or cloud SDKs.** Every feature—scanning, perspective correction, enhancement, OCR, indexing, locking, and PDF export—must work 100% offline.
- **No watermarks or promotional branding** in exported PDFs or images.
- Prefer native Apple frameworks over external packages to keep the dependency graph minimal and auditable.

### 2. Module Boundaries
- Place domain models, storage, imaging, OCR, PDF generation, search, and lock state logic in **`Packages/ScanVaultCore`**.
- Keep **`ScanVaultApp`** focused on SwiftUI views, `@MainActor @Observable` orchestration (`VaultViewModel`), and UIKit bridges (`VNDocumentCameraViewController`, `UIActivityViewController`).
- Keep original captured page JPEGs **non-destructive**: store filter, crop, rotation, perspective quad, and OCR updates as metadata in `vault.json` rather than overwriting original page files on disk.

### 3. Swift 6 Strict Concurrency
- Both `make test` (`-Xswiftc -warnings-as-errors`) and `make build-sim` (`SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`) compile under **Swift 6 language mode** with zero warnings allowed.
- Ensure public models and error types conform to `Sendable`.
- Keep disk persistence serialized inside the `VaultStore` `actor`.
- Offload heavy `CoreImage`, `Vision`, and `PDFGenerator` work off the main thread (`Task.detached`) and keep UI state isolated to `@MainActor`.
- Stream multi-page PDF rendering inside `autoreleasepool` blocks to prevent memory spikes on physical iOS devices.

### 4. Testing Expectations
- Add or update unit tests in `Packages/ScanVaultCore/Tests/ScanVaultCoreTests/` for every bug fix or core feature change.
- For UI-only changes in `ScanVaultApp`, verify behavior on iOS Simulator (using `PhotosPicker` import) and note whether physical-device testing (camera / Face ID) was performed.

## Commit Message Style

We follow [Conventional Commits](https://www.conventionalcommits.org/):

- `feat(core): add searchable invisible OCR layer to PDF export`
- `fix(imaging): reject non-convex perspective quadrilaterals`
- `test(security): cover scene-phase lock transitions in VaultLockManager`
- `docs: update README architecture diagram and quick start`

## Pull Request Checklist

Before opening a pull request, confirm:

- [ ] `make test` passes with zero warnings or failures.
- [ ] `make build-sim` succeeds with zero warnings.
- [ ] Changes introduce zero network requests, third-party trackers, or watermarks.
- [ ] No personal machine paths, provisioning profiles, signing secrets, or private sample scans are included in the diff.
- [ ] Documentation (`README.md`, `README.zh-CN.md`, or `docs/SPEC.md`) is updated if user-facing behavior or module APIs changed.
