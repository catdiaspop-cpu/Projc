import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var cloud: CloudController
    @State private var showSettings = false
    @State private var showChats = false
    @State private var showCloud = false

    var body: some View {
        ZStack {
            // фон: глубокая база + два размытых пятна света
            Theme.bg.ignoresSafeArea()
            LightField()

            ChatScreen(
                onSettings: { showSettings = true },
                onChats: { showChats = true },
                onCloud: { showCloud = true }
            )
            .environmentObject(store)

            if showChats {
                DrawerOverlay(isOpen: $showChats)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(2)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: showChats)
        .sheet(isPresented: $showCloud) {
            BridgeScreen()
                .environmentObject(store)
                .environmentObject(cloud)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.bgSoft)
        }
        .sheet(isPresented: $showSettings) {
            SettingsScreen()
                .environmentObject(store)
                .environmentObject(cloud)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.bgSoft)
        }
    }
}

// ── Световые пятна на фоне ──────────────────────────────────
struct LightField: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                Circle()
                    .fill(Theme.accent.opacity(0.16))
                    .frame(width: geo.size.width * 1.1)
                    .blur(radius: 120)
                    .offset(x: -geo.size.width * 0.35, y: -geo.size.height * 0.42)

                Circle()
                    .fill(Theme.accent2.opacity(0.13))
                    .frame(width: geo.size.width * 0.95)
                    .blur(radius: 130)
                    .offset(x: geo.size.width * 0.42, y: -geo.size.height * 0.12)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
