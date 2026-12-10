import SwiftUI

@main
struct AgentChatApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var cloud = CloudController()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(cloud)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}
