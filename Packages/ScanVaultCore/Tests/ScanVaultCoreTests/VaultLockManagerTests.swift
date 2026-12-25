import Foundation
import Testing
@testable import ScanVaultCore

private final class MockVaultAuthenticator: VaultAuthenticating, @unchecked Sendable {
    var stubBiometryKind: VaultBiometryKind
    var stubCanAuthenticate: Bool
    var stubAuthenticateResult: Result<Bool, Error>
    private(set) var authenticateCallCount: Int = 0
    private(set) var lastReason: String?

    init(
        biometryKind: VaultBiometryKind = .faceID,
        canAuthenticate: Bool = true,
        authenticateResult: Result<Bool, Error> = .success(true)
    ) {
        self.stubBiometryKind = biometryKind
        self.stubCanAuthenticate = canAuthenticate
        self.stubAuthenticateResult = authenticateResult
    }

    func biometryKind() -> VaultBiometryKind { stubBiometryKind }
    func canAuthenticate() -> Bool { stubCanAuthenticate }

    func authenticate(reason: String) async throws -> Bool {
        authenticateCallCount += 1
        lastReason = reason
        return try stubAuthenticateResult.get()
    }
}

@Suite("VaultLockManager Biometric & ScenePhase State Machine")
@MainActor
struct VaultLockManagerTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "ScanVaultLockTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (defaults, suite)
    }

    @Test("Default state starts unlocked with app-switcher blur enabled, and persists lock preference across launches")
    func initialAndPersistedColdLaunchState() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let auth = MockVaultAuthenticator(biometryKind: .faceID, canAuthenticate: true)
        let manager = VaultLockManager(authenticator: auth, userDefaults: defaults, keyPrefix: suite)

        #expect(!manager.isLockEnabled)
        #expect(!manager.isLocked)
        #expect(manager.blurInAppSwitcher)
        #expect(!manager.shouldShowPrivacyOverlay)
        #expect(manager.biometryKind == .faceID)

        // Enable vault lock and verify persistence.
        let enabled = await manager.setLockEnabled(true, requireAuthentication: true)
        #expect(enabled)
        #expect(manager.isLockEnabled)
        #expect(auth.authenticateCallCount == 1)

        // Simulate cold relaunch: manager should start locked immediately.
        let relaunched = VaultLockManager(authenticator: auth, userDefaults: defaults, keyPrefix: suite)
        #expect(relaunched.isLockEnabled)
        #expect(relaunched.isLocked)
    }

    @Test("ScenePhase transitions show privacy cover on .inactive/.background and lock vault on .background")
    func scenePhaseTransitionsAndUnlockLifecycle() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let auth = MockVaultAuthenticator(biometryKind: .faceID, canAuthenticate: true)
        let manager = VaultLockManager(authenticator: auth, userDefaults: defaults, keyPrefix: suite)
        _ = await manager.setLockEnabled(true, requireAuthentication: false)
        #expect(!manager.isLocked)

        // .inactive activates privacy cover without prematurely locking.
        manager.handleScenePhaseChange(.inactive)
        #expect(manager.isPrivacyCoverVisible)
        #expect(manager.shouldShowPrivacyOverlay)
        #expect(!manager.isLocked)

        // Returning straight to .active clears privacy cover.
        manager.handleScenePhaseChange(.active)
        #expect(!manager.isPrivacyCoverVisible)
        #expect(!manager.shouldShowPrivacyOverlay)
        #expect(!manager.isLocked)

        // .background keeps privacy cover visible and engages vault lock.
        manager.handleScenePhaseChange(.background)
        #expect(manager.isPrivacyCoverVisible)
        #expect(manager.shouldShowPrivacyOverlay)
        #expect(manager.isLocked)

        // Returning to .active clears app-switcher blur, but vault stays locked until authenticated.
        manager.handleScenePhaseChange(.active)
        #expect(!manager.isPrivacyCoverVisible)
        #expect(manager.isLocked)

        // Failed / cancelled biometric attempt keeps vault locked and exposes an error message.
        auth.stubAuthenticateResult = .failure(VaultAuthenticationError.cancelled)
        let cancelledResult = await manager.unlock()
        #expect(!cancelledResult)
        #expect(manager.isLocked)
        #expect(manager.lastError == VaultAuthenticationError.cancelled.localizedDescription)

        // Successful Face ID authentication unlocks the vault and clears errors.
        auth.stubAuthenticateResult = .success(true)
        let unlockedResult = await manager.unlock()
        #expect(unlockedResult)
        #expect(!manager.isLocked)
        #expect(manager.lastError == nil)
        #expect(!manager.isAuthenticating)
    }

    @Test("lockNow, disabling with authentication guard, unavailable biometry, and blur toggle behave safely")
    func lockNowDisableAndUnavailableFlows() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        // Unavailable device authentication blocks enabling lock.
        let unavailableAuth = MockVaultAuthenticator(biometryKind: .unavailable, canAuthenticate: false)
        let unavailableManager = VaultLockManager(authenticator: unavailableAuth, userDefaults: defaults, keyPrefix: suite)
        let enableFailed = await unavailableManager.setLockEnabled(true, requireAuthentication: true)
        #expect(!enableFailed)
        #expect(!unavailableManager.isLockEnabled)
        #expect(unavailableManager.lastError != nil)

        // Disabling privacy blur while lock is off suppresses app-switcher overlay.
        unavailableManager.setBlurInAppSwitcher(false)
        unavailableManager.handleScenePhaseChange(.inactive)
        #expect(unavailableManager.isPrivacyCoverVisible)
        #expect(!unavailableManager.shouldShowPrivacyOverlay)
        unavailableManager.handleScenePhaseChange(.active)

        // Available Touch ID / Passcode flow.
        let auth = MockVaultAuthenticator(biometryKind: .touchID, canAuthenticate: true)
        let manager = VaultLockManager(authenticator: auth, userDefaults: defaults, keyPrefix: suite)
        _ = await manager.setLockEnabled(true, requireAuthentication: false)
        manager.lockNow()
        #expect(manager.isLocked)

        // Attempting to disable lock while auth fails must keep lock enabled.
        auth.stubAuthenticateResult = .failure(VaultAuthenticationError.failed("Face not recognized"))
        let disableBlocked = await manager.setLockEnabled(false, requireAuthentication: true)
        #expect(!disableBlocked)
        #expect(manager.isLockEnabled)
        #expect(manager.isLocked)

        // Disabling lock with valid authentication disables and unlocks cleanly.
        auth.stubAuthenticateResult = .success(true)
        let disabled = await manager.setLockEnabled(false, requireAuthentication: true)
        #expect(disabled)
        #expect(!manager.isLockEnabled)
        #expect(!manager.isLocked)
    }

    @Test("Rejects stale in-flight unlock when backgrounded or re-locked mid-authentication, and blocks concurrent auth calls")
    func staleAuthenticationRaceAndConcurrentGuard() async {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        final class SuspendedVaultAuthenticator: VaultAuthenticating, @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Bool, Error>?
            private(set) var callCount: Int = 0

            func biometryKind() -> VaultBiometryKind { .faceID }
            func canAuthenticate() -> Bool { true }

            func authenticate(reason: String) async throws -> Bool {
                try await withCheckedThrowingContinuation { cont in
                    lock.lock()
                    callCount += 1
                    continuation = cont
                    lock.unlock()
                }
            }

            func resume(with result: Result<Bool, Error>) {
                lock.lock()
                let cont = continuation
                continuation = nil
                lock.unlock()
                cont?.resume(with: result)
            }
        }

        let auth = SuspendedVaultAuthenticator()
        let manager = VaultLockManager(authenticator: auth, userDefaults: defaults, keyPrefix: suite)
        _ = await manager.setLockEnabled(true, requireAuthentication: false)
        manager.lockNow()
        #expect(manager.isLocked)

        // Start unlock() which suspends in authenticate().
        let unlockTask = Task { @MainActor in
            await manager.unlock()
        }
        await Task.yield()
        #expect(manager.isAuthenticating)

        // Negative: concurrent unlock() and setLockEnabled(false) must be rejected while auth is in flight.
        let concurrentUnlock = await manager.unlock()
        let concurrentDisable = await manager.setLockEnabled(false, requireAuthentication: true)
        #expect(!concurrentUnlock)
        #expect(!concurrentDisable)
        #expect(auth.callCount == 1)

        // Negative: app transitions to .background while authentication is in flight; stale success MUST NOT unlock.
        manager.handleScenePhaseChange(.background)
        auth.resume(with: .success(true))
        let staleResult = await unlockTask.value
        #expect(!staleResult)
        #expect(manager.isLocked)

        // Positive: a fresh unlock after returning active (even across transient .inactive Face ID sheet) unlocks cleanly.
        manager.handleScenePhaseChange(.active)
        let freshTask = Task { @MainActor in
            await manager.unlock()
        }
        await Task.yield()
        manager.handleScenePhaseChange(.inactive) // iOS system biometric sheet
        auth.resume(with: .success(true))
        let freshResult = await freshTask.value
        #expect(freshResult)
        #expect(!manager.isLocked)
        manager.handleScenePhaseChange(.active)
        #expect(!manager.shouldShowPrivacyOverlay)
    }
}
