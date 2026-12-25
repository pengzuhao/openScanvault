import ScanVaultCore
import SwiftUI

/// Full-screen Face ID / Touch ID / Passcode lock overlay protecting the offline document vault.
struct VaultLockOverlayView: View {
    @Bindable var lockManager: VaultLockManager
    let isSceneActive: Bool

    @State private var lastAutoPromptedGeneration: UInt64?

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()

            VStack(spacing: 20) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.accentColor)
                    .symbolRenderingMode(.hierarchical)

                VStack(spacing: 6) {
                    Text("ScanVault Locked")
                        .font(.title2.weight(.bold))
                    Text("Authenticate with \(lockManager.biometryKind.displayName) to view your offline documents.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                if let error = lockManager.lastError, !error.isEmpty {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                Button {
                    Task {
                        _ = await lockManager.unlock()
                    }
                } label: {
                    HStack(spacing: 8) {
                        if lockManager.isAuthenticating {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: lockManager.biometryKind.systemImageName)
                        }
                        Text(lockManager.isAuthenticating ? "Authenticating…" : "Unlock with \(lockManager.biometryKind.displayName)")
                            .fontWeight(.semibold)
                    }
                    .frame(minWidth: 220)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(lockManager.isAuthenticating)
            }
            .padding(32)
        }
        .onAppear {
            triggerAutoPromptIfNeeded()
        }
        .onChange(of: isSceneActive) { _, active in
            if active {
                triggerAutoPromptIfNeeded()
            }
        }
        .onChange(of: lockManager.lockGeneration) { _, _ in
            if isSceneActive {
                triggerAutoPromptIfNeeded()
            }
        }
    }

    private func triggerAutoPromptIfNeeded() {
        let currentGeneration = lockManager.lockGeneration
        guard isSceneActive,
              lockManager.isLocked,
              !lockManager.isAuthenticating,
              lastAutoPromptedGeneration != currentGeneration else {
            return
        }
        lastAutoPromptedGeneration = currentGeneration
        Task {
            _ = await lockManager.unlock()
        }
    }
}

/// App-switcher privacy shield shown automatically during `.inactive` and `.background` scene phases.
struct VaultPrivacyBlurOverlayView: View {
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                Image(systemName: "doc.viewfinder.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.accentColor)
                Text("ScanVault")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Security & privacy settings sheet controlling Face ID / Passcode vault lock and app-switcher blur.
struct VaultSettingsView: View {
    @Bindable var lockManager: VaultLockManager
    @Environment(\.dismiss) private var dismiss

    @State private var isUpdatingToggle = false

    private var lockToggleBinding: Binding<Bool> {
        Binding(
            get: { lockManager.isLockEnabled },
            set: { newValue in
                guard !isUpdatingToggle else { return }
                isUpdatingToggle = true
                Task {
                    _ = await lockManager.setLockEnabled(newValue, requireAuthentication: true)
                    isUpdatingToggle = false
                }
            }
        )
    }

    private var blurToggleBinding: Binding<Bool> {
        Binding(
            get: { lockManager.blurInAppSwitcher },
            set: { newValue in
                lockManager.setBlurInAppSwitcher(newValue)
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: lockToggleBinding) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(lockManager.biometryKind.displayName) Vault Lock")
                                Text("Require authentication when returning to ScanVault")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: lockManager.biometryKind.systemImageName)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .disabled(isUpdatingToggle || !lockManager.isAuthenticationAvailable)

                    Toggle(isOn: blurToggleBinding) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Blur in App Switcher")
                                Text("Hide scanned pages when switching apps")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "eye.slash")
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    if lockManager.isLockEnabled {
                        Button {
                            lockManager.lockNow()
                            dismiss()
                        } label: {
                            Label("Lock Vault Now", systemImage: "lock.fill")
                        }
                    }
                } header: {
                    Text("Vault Security")
                } footer: {
                    if !lockManager.isAuthenticationAvailable {
                        Text("Configure Face ID, Touch ID, or a device passcode in iOS Settings to enable Vault Lock.")
                    } else if let error = lockManager.lastError, !error.isEmpty {
                        Text(error)
                            .foregroundStyle(.red)
                    } else {
                        Text("Authentication uses on-device LocalAuthentication and automatically falls back to your device passcode.")
                    }
                }

                Section("Offline Capabilities") {
                    LabeledContent("Storage", value: "100% On-Device")
                    LabeledContent("Searchable PDF", value: "Invisible OCR Layer")
                    LabeledContent("Edge Straightening", value: "4-Corner Perspective")
                    LabeledContent("Watermarks", value: "None")
                }
            }
            .navigationTitle("Security & Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                lockManager.refreshBiometryAvailability()
            }
        }
    }
}
