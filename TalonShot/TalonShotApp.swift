import SwiftUI

@main
struct TalonShotApp: App {
    @State private var store = TalonShotStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(store)
                .tint(TalonTheme.brand)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        store.refreshPendingBroadcastSession()
                        Task { await store.checkFreshScreenshotBurstOnResume() }
                    }
                }
        }
    }
}
