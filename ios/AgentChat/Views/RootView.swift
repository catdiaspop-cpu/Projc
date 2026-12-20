import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Каркас приложения: три таба внизу — Чат, Проект, Пульт.
//  Раньше проект и настройки были шторками поверх чата: теперь
//  это полноценные разделы, а шторкой осталась только история.
// ─────────────────────────────────────────────────────────────

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @State private var showSettings = false
    @State private var showChats = false
    @State private var tab: Tab = .chat

    enum Tab { case chat, project, hub }

    var body: some View {
        ZStack {
            AppBackground()

            VStack(spacing: 0) {
                Group {
                    switch tab {
                    case .chat:
                        ChatScreen(
                            onSettings: { showSettings = true },
                            onChats: { showChats = true },
                            onProject: { tab = .project }
                        )
                    case .project:
                        ProjectScreen()
                    case .hub:
                        HubScreen(
                            onOpenProject: { tab = .project },
                            onOpenSettings: { showSettings = true }
                        )
                    }
                }
                .environmentObject(store)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                TabDock(tab: $tab)
            }

            if showChats {
                DrawerOverlay(isOpen: $showChats, onSettings: { showSettings = true })
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(2)
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: showChats)
        .onChange(of: showChats) { _, open in
            // выбрали чат в истории — возвращаемся на таб чата
            if !open { tab = .chat }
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

// ── Нижний док навигации ────────────────────────────────────
struct TabDock: View {
    @Binding var tab: RootView.Tab

    var body: some View {
        HStack(spacing: 4) {
            item(.chat, icon: "bubble.left.and.bubble.right.fill", title: "Чат")
            item(.project, icon: "folder.fill", title: "Проект")
            item(.hub, icon: "bolt.fill", title: "Пульт")
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Theme.panel.opacity(0.96))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
        )
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func item(_ value: RootView.Tab, icon: String, title: String) -> some View {
        let active = tab == value
        return Button {
            Haptics.tap()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { tab = value }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                if active {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            .foregroundStyle(active ? Color(hex: 0x131603) : Theme.textMute)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(Capsule().fill(active ? Theme.accent : .clear))
        }
        .buttonStyle(.plain)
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
