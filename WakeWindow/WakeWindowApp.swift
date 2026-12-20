import SwiftUI

@main
struct WakeWindowApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// The shared model: banner buttons and notification actions reach it even when iOS
    /// launched the app in the background.
    @State private var model = WakeModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active:
                        Task { await model.appBecameActive() }
                    case .background:
                        Task { await model.appEnteredBackground() }
                    default:
                        break
                    }
                }
        }
        .backgroundTask(.appRefresh(SleepBannerIDs.refreshTask)) {
            await WakeModel.shared.backgroundRefresh()
        }
    }
}
