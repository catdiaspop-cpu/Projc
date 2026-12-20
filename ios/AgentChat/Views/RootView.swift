import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Каркас: один главный экран — чат. Проект, Пульт и Настройки —
//  шиты из шапки. Никакого нижнего дока: на скриншоте он третьим
//  баром лёг под композер и режим — получилось три полосы подряд.
// ─────────────────────────────────────────────────────────────

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showSettings = false
    @State private var showChats = false
    @State private var showProject = false
    @State private var showHub = false

    var body: some View {
        ZStack {
            AppBackground()

            ChatScreen(
                onSettings: { showSettings = true },
                onChats: { showChats = true },
                onProject: { showProject = true },
                onHub: { showHub = true }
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
        .sheet(isPresented: $showHub) {
            HubScreen(
                onOpenProject: {
                    showHub = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showProject = true }
                },
                onOpenSettings: {
                    showHub = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showSettings = true }
                }
            )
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
