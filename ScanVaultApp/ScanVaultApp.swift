import ScanVaultCore
import SwiftUI

@main
struct ScanVaultApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel = VaultViewModel.makeDefault()
    @State private var lockManager = VaultLockManager()

    var body: some Scene {
        WindowGroup {
            ZStack {
                VaultHomeView(viewModel: viewModel, lockManager: lockManager)
                    .blur(radius: (lockManager.isLocked || lockManager.shouldShowPrivacyOverlay) ? 20 : 0)
                    .allowsHitTesting(!lockManager.isLocked && !lockManager.shouldShowPrivacyOverlay)

                if lockManager.shouldShowPrivacyOverlay && !lockManager.isLocked {
                    VaultPrivacyBlurOverlayView()
                        .transition(.opacity)
                }

                if lockManager.isLocked {
                    VaultLockOverlayView(
                        lockManager: lockManager,
                        isSceneActive: scenePhase == .active
                    )
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: lockManager.isLocked)
            .animation(.easeInOut(duration: 0.15), value: lockManager.shouldShowPrivacyOverlay)
            .onChange(of: scenePhase) { _, newPhase in
                lockManager.handleScenePhaseChange(mapScenePhase(newPhase))
            }
        }
    }

    private func mapScenePhase(_ phase: ScenePhase) -> VaultScenePhase {
        switch phase {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        @unknown default: return .inactive
        }
    }
}
