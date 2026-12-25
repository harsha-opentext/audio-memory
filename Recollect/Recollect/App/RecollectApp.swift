import SwiftUI

@main
struct RecollectApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var container = AppContainer.shared

    init() {
        BackgroundSyncScheduler.register {
            await MainActor.run {
                Task { await AppContainer.shared.syncClient.syncNow() }
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(container)
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .active:
                        Task {
                            await container.syncClient.checkReachability()
                            if !container.lockManager.isUnlocked {
                                await container.lockManager.authenticate()
                            }
                        }
                    case .background:
                        BackgroundSyncScheduler.scheduleNext()
                        if !container.captureEngine.isRecording {
                            container.lockManager.lockIfEnabled()
                        }
                    default:
                        break
                    }
                }
        }
    }
}
