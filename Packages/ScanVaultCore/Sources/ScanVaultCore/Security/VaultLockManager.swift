import Foundation
import LocalAuthentication
import Observation

/// Biometric / passcode capability reported by LocalAuthentication.
public enum VaultBiometryKind: String, Equatable, Sendable {
    case faceID
    case touchID
    case opticID
    case passcodeOnly
    case unavailable

    public var displayName: String {
        switch self {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        case .passcodeOnly: return "Device Passcode"
        case .unavailable: return "Unavailable"
        }
    }

    public var systemImageName: String {
        switch self {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        case .passcodeOnly: return "lock.fill"
        case .unavailable: return "lock.slash"
        }
    }
}

/// Cross-platform scene lifecycle phase mirroring SwiftUI's `ScenePhase`.
public enum VaultScenePhase: Equatable, Sendable {
    case active
    case inactive
    case background
}

/// Errors produced by vault biometric/passcode authentication.
public enum VaultAuthenticationError: Error, LocalizedError, Equatable, Sendable {
    case unavailable
    case cancelled
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "Biometric or passcode authentication is not available on this device."
        case .cancelled:
            return "Authentication was cancelled."
        case .failed(let message):
            return message
        }
    }
}

/// Abstraction over `LAContext` enabling deterministic unit testing of `VaultLockManager`.
public protocol VaultAuthenticating: Sendable {
    func biometryKind() -> VaultBiometryKind
    func canAuthenticate() -> Bool
    func authenticate(reason: String) async throws -> Bool
}

/// Production `LocalAuthentication` evaluator supporting Face ID, Touch ID, Optic ID, and device passcode fallback.
public struct LocalAuthenticationVaultAuthenticator: VaultAuthenticating {
    public init() {}

    public func biometryKind() -> VaultBiometryKind {
        let context = LAContext()
        var error: NSError?
        let canBiometrics = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        if canBiometrics {
            switch context.biometryType {
            case .faceID: return .faceID
            case .touchID: return .touchID
            case .opticID: return .opticID
            case .none: break
            @unknown default: break
            }
        }
        var ownerError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &ownerError) {
            return .passcodeOnly
        }
        return .unavailable
    }

    public func canAuthenticate() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    public func authenticate(reason: String) async throws -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            throw VaultAuthenticationError.unavailable
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let laError as LAError {
            switch laError.code {
            case .userCancel, .appCancel, .systemCancel:
                throw VaultAuthenticationError.cancelled
            case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet:
                throw VaultAuthenticationError.unavailable
            default:
                throw VaultAuthenticationError.failed(laError.localizedDescription)
            }
        } catch {
            throw VaultAuthenticationError.failed(error.localizedDescription)
        }
    }
}

/// Manages Face ID / Passcode vault locking and automatic `.inactive` / `.background` app-switcher privacy blur.
@MainActor
@Observable
public final class VaultLockManager {
    private let authenticator: any VaultAuthenticating
    private let userDefaults: UserDefaults
    private let lockEnabledKey: String
    private let blurEnabledKey: String

    /// Whether the user has enabled Face ID / Passcode vault lock.
    public private(set) var isLockEnabled: Bool
    /// Whether the vault is currently locked behind the authentication screen.
    public private(set) var isLocked: Bool
    /// True whenever the scene is `.inactive` or `.background`.
    public private(set) var isPrivacyCoverVisible: Bool = false
    /// Whether to blur vault contents in the iOS app switcher even when biometric lock is off.
    public private(set) var blurInAppSwitcher: Bool
    /// True while an `LAContext` prompt is in flight.
    public private(set) var isAuthenticating: Bool = false
    /// Detected device authentication capability.
    public private(set) var biometryKind: VaultBiometryKind
    /// Cached device authentication capability (updated on init and `refreshBiometryAvailability()`).
    public private(set) var isAuthenticationAvailable: Bool
    /// Monotonic counter incremented on every lock event (background / `lockNow()` / enabling lock)
    /// to invalidate any stale in-flight authentication attempts and prevent overlay re-prompt loops.
    public private(set) var lockGeneration: UInt64 = 0
    /// Human-readable error message from the most recent failed authentication attempt.
    public var lastError: String?

    /// True when the app-switcher blur cover should obscure sensitive document content.
    public var shouldShowPrivacyOverlay: Bool {
        isPrivacyCoverVisible && (isLockEnabled || blurInAppSwitcher)
    }

    public init(
        authenticator: any VaultAuthenticating = LocalAuthenticationVaultAuthenticator(),
        userDefaults: UserDefaults = .standard,
        keyPrefix: String = "dev.mymacs.scanvault"
    ) {
        self.authenticator = authenticator
        self.userDefaults = userDefaults
        self.lockEnabledKey = "\(keyPrefix).vaultLockEnabled"
        self.blurEnabledKey = "\(keyPrefix).blurInAppSwitcher"

        let savedLockEnabled = userDefaults.bool(forKey: self.lockEnabledKey)
        let savedBlurEnabled: Bool
        if userDefaults.object(forKey: self.blurEnabledKey) != nil {
            savedBlurEnabled = userDefaults.bool(forKey: self.blurEnabledKey)
        } else {
            savedBlurEnabled = true
        }

        self.isLockEnabled = savedLockEnabled
        self.blurInAppSwitcher = savedBlurEnabled
        // Cold launch starts locked whenever vault lock is enabled.
        self.isLocked = savedLockEnabled
        self.biometryKind = authenticator.biometryKind()
        self.isAuthenticationAvailable = authenticator.canAuthenticate()
    }

    /// Re-queries device biometry / passcode availability.
    public func refreshBiometryAvailability() {
        biometryKind = authenticator.biometryKind()
        isAuthenticationAvailable = authenticator.canAuthenticate()
    }

    /// Enables or disables Face ID / Passcode vault lock and persists the preference.
    /// When `requireAuthentication` is `true`, prompts the user before applying the change.
    @discardableResult
    public func setLockEnabled(_ enabled: Bool, requireAuthentication: Bool = false) async -> Bool {
        guard !isAuthenticating else { return false }
        lastError = nil
        refreshBiometryAvailability()

        if enabled && !isAuthenticationAvailable {
            lastError = VaultAuthenticationError.unavailable.localizedDescription
            return false
        }

        let generationBeforeAuth = lockGeneration
        if requireAuthentication {
            let reason = enabled
                ? "Authenticate to enable ScanVault biometric lock."
                : "Authenticate to disable ScanVault biometric lock."
            let authenticated = await performAuthentication(reason: reason)
            guard authenticated else { return false }
            // Abort disabling lock if the app was backgrounded or explicitly locked mid-authentication.
            if !enabled && lockGeneration != generationBeforeAuth {
                return false
            }
        }

        isLockEnabled = enabled
        userDefaults.set(enabled, forKey: lockEnabledKey)
        if !enabled {
            isLocked = false
        } else {
            lockGeneration &+= 1
        }
        return true
    }

    /// Updates whether sensitive content is blurred in the iOS app switcher.
    public func setBlurInAppSwitcher(_ enabled: Bool) {
        blurInAppSwitcher = enabled
        userDefaults.set(enabled, forKey: blurEnabledKey)
    }

    /// Immediately locks the vault if vault lock is enabled.
    public func lockNow() {
        guard isLockEnabled else { return }
        lockGeneration &+= 1
        isLocked = true
        lastError = nil
    }

    /// Updates lock and privacy-blur state in response to SwiftUI `ScenePhase` transitions.
    public func handleScenePhaseChange(_ phase: VaultScenePhase) {
        switch phase {
        case .active:
            isPrivacyCoverVisible = false
        case .inactive:
            isPrivacyCoverVisible = true
        case .background:
            isPrivacyCoverVisible = true
            if isLockEnabled {
                lockGeneration &+= 1
                isLocked = true
                lastError = nil
            }
        }
    }

    /// Evaluates Face ID / Touch ID / Passcode and unlocks the vault on success.
    @discardableResult
    public func unlock(reason: String = "Unlock ScanVault to access your offline documents.") async -> Bool {
        guard isLockEnabled else {
            isLocked = false
            lastError = nil
            return true
        }
        guard !isAuthenticating else { return false }

        refreshBiometryAvailability()
        let generationBeforeAuth = lockGeneration
        let succeeded = await performAuthentication(reason: reason)
        if succeeded {
            // Only unlock if the vault was not re-locked (e.g. backgrounded or lockNow) while auth was in flight.
            guard isLockEnabled, lockGeneration == generationBeforeAuth else {
                return false
            }
            isLocked = false
            lastError = nil
            return true
        }
        return false
    }

    private func performAuthentication(reason: String) async -> Bool {
        isAuthenticating = true
        lastError = nil
        defer { isAuthenticating = false }

        do {
            let ok = try await authenticator.authenticate(reason: reason)
            if !ok {
                lastError = "Authentication did not succeed. Please try again."
            }
            return ok
        } catch let authError as VaultAuthenticationError {
            lastError = authError.localizedDescription
            return false
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }
}
