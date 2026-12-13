import SwiftUI

@main
struct AgentChatApp: App {
    @StateObject private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onChange(of: scenePhase) { _, phase in
                    // не терять последние правки, если приложение свернули
                    if phase != .active { store.flushSettings() }
                }
        }
    }
}
