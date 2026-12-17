import SwiftUI

@main
struct WakeWindowApp: App {
    @State private var model = WakeModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        Task { await model.appBecameActive() }
                    }
                }
        }
    }
}
