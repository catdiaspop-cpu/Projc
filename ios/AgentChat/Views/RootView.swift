import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showSettings = false
    @State private var showChats = false
    @State private var showProject = false

    var body: some View {
        ZStack {
            AppBackground()

            ChatScreen(
                onSettings: { showSettings = true },
                onChats: { showChats = true },
                onProject: { showProject = true }
            )
            .environmentObject(store)

            if showChats {
                DrawerOverlay(isOpen: $showChats, onSettings: { showSettings = true })
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(2)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: showChats)
        .sheet(isPresented: $showProject) {
            ProjectScreen()
                .environmentObject(store)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.bgSoft)
        }
        .sheet(isPresented: $showSettings) {
            SettingsScreen()
                .environmentObject(store)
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
                    .frame(width: geo.size.width * 1.1, height: geo.size.width * 1.1)
                    .blur(radius: 120)
                    .offset(x: -geo.size.width * 0.35, y: -geo.size.height * 0.42)

                Circle()
                    .fill(Theme.accent2.opacity(0.12))
                    .frame(width: geo.size.width * 0.9, height: geo.size.width * 0.9)
                    .blur(radius: 140)
                    .offset(x: geo.size.width * 0.4, y: geo.size.height * 0.3)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
