# Security Policy

## Supported Versions

Security fixes are applied to the latest release on the `main` branch:

| Version | Supported |
| --- | --- |
| `1.0.x` / `main` | Yes |

---

## Privacy & Threat Model

ScanVault is engineered as a **100% offline, on-device iOS document vault**. Its primary security goal is minimizing data exposure by eliminating remote infrastructure altogether:

### What ScanVault Guarantees
- **Zero Network Footprint**: ScanVault contains no cloud sync, no remote OCR APIs, no analytics/telemetry SDKs, and no advertising frameworks. Captured documents never leave your device unless you explicitly export them through the iOS Share Sheet (`UIActivityViewController`).
- **Atomic Sandboxed Storage**: Documents and raw page JPEGs live strictly inside the app's private iOS sandbox (`Documents/ScanVaultData/vault.json` and `pages/<document-uuid>/<page-uuid>.jpg`). Writes use `.atomic` file replacement, and `VaultStore.safePageFileName(_:fallbackPageID:)` strips path components to guard against path-traversal filenames in manifest files.
- **On-Device Biometric Lock & Privacy Blur**: `VaultLockManager` uses Apple's `LocalAuthentication` (`LAContext` with `.deviceOwnerAuthentication`) to gate access behind Face ID, Touch ID, Optic ID, or the device passcode. When enabled, ScanVault starts locked on cold launch, automatically re-locks when entering `.background`, and obscures page content with a blur overlay in the iOS app switcher during `.inactive` and `.background` transitions.
- **Minimal Permissions**: Only Camera (`NSCameraUsageDescription`), Photo Library (`NSPhotoLibraryUsageDescription`), and Face ID (`NSFaceIDUsageDescription`) are requested, and each is used solely for its direct offline function.

### Known Boundaries & Caveats
Users and auditors should be aware of the following architectural boundaries:

1. **OS-Level Encryption (No Separate App-Level Cipher)**: Raw page JPEGs and `vault.json` rely on iOS device encryption and sandbox isolation rather than an additional app-managed password cipher. If a device is unlocked and backed up via unencrypted Finder/iTunes backups or compromised via jailbreak, sandbox files may be accessible outside the app. Enable encrypted backups and a strong device passcode.
2. **Lock Preference Storage**: The boolean settings `vaultLockEnabled` and `blurInAppSwitcher` are stored in `UserDefaults.standard` as an interactive UI privacy gate—not as a cryptographic key store.
3. **Temporary PDF Exports**: Exporting a PDF writes the generated file to `FileManager.default.temporaryDirectory` so `UIActivityViewController` can share it. Once shared to another app, AirDrop, or Files, the exported PDF is governed by the destination's privacy and retention policies.
4. **Fallback Temporary Directory**: If the primary `Documents/ScanVaultData` directory cannot be opened or decoded on launch, `VaultViewModel.makeDefault()` falls back to a session-scoped temporary directory and displays a notice to the user.

---

## Reporting a Vulnerability

If you discover a security vulnerability—such as a lock-screen bypass, path traversal in manifest loading, memory/file-handling issue in image/PDF parsing, or unintended data leakage—**please do not open a public GitHub issue**.

Instead:

1. Use **GitHub Security Advisories** (**Security** tab → **Report a vulnerability**) on this repository to report the issue privately.
2. Include as much of the following as possible:
   - Affected component or file (e.g. `VaultLockManager`, `VaultStore`, `PDFGenerator`, `ScanVaultApp`)
   - iOS / macOS and Xcode versions
   - Clear reproduction steps or a minimal proof of concept (without sensitive real personal documents)
   - Potential impact and any suggested remediation

### Response Expectations

- **Acknowledgement**: Within 3–5 business days.
- **Triage & Fix**: Confirmed vulnerabilities are prioritized for a patch and regression unit test in `ScanVaultCoreTests` before coordinated public disclosure.
