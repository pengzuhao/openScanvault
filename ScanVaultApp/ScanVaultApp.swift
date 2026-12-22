import SwiftUI

@main
struct ScanVaultApp: App {
    @State private var viewModel = VaultViewModel.makeDefault()

    var body: some Scene {
        WindowGroup {
            VaultHomeView(viewModel: viewModel)
        }
    }
}
