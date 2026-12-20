import SwiftUI

// ─────────────────────────────────────────────────────────────
//  «Пульт» — третий таб приложения: состояние систем одним
//  взглядом и быстрые входы. Чат — работа, Проект — файлы,
//  Пульт — машина целиком: движок, GitHub, инструменты, токены.
// ─────────────────────────────────────────────────────────────

struct HubScreen: View {
    @EnvironmentObject private var store: AppStore
    let onOpenProject: () -> Void
    let onOpenSettings: () -> Void

    @State private var showConsole = false
    @State private var showTools = false
    @State private var ghStatus: String?
    @State private var ghBusy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                statusGrid
                actionsGrid
                githubCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(AppBackground().ignoresSafeArea())
        .sheet(isPresented: $showConsole) { ConsoleScreen().environmentObject(store) }
        .sheet(isPresented: $showTools) { ToolsScreen().environmentObject(store) }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Theme.accentGradient)
                    .frame(width: 46, height: 46)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(Color(hex: 0x131603))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Пульт")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("системы, инструменты и подключения")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textMute)
            }
            Spacer()
        }
        .padding(.top, 6)
    }

    private var statusGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            statusCard(icon: "cpu", title: "Модель",
                       value: store.settings.model.isEmpty ? "не выбрана" : store.settings.model,
                       tint: Theme.accent)
            statusCard(icon: "terminal.fill", title: "Python",
                       value: store.python.ready ? "движок готов" : (store.python.loading ? "загружается \(store.python.loadSeconds) c" : "не установлен"),
                       tint: Theme.amber)
            statusCard(icon: "arrow.triangle.branch", title: "GitHub",
                       value: store.github.configured ? (store.settings.githubRepo.isEmpty ? "токен задан" : store.settings.githubRepo) : "не подключён",
                       tint: Theme.accent2)
            statusCard(icon: "chart.bar.fill", title: "Токены сессии",
                       value: "↑\(store.tokensIn) ↓\(store.tokensOut)",
                       tint: Theme.rose)
        }
    }

    private func statusCard(icon: String, title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textMute)
                .textCase(.uppercase)
            Text(value)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.text)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.panel)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.strokeSoft, lineWidth: 1))
        )
    }

    private var actionsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            actionCard(icon: "terminal", title: "Консоль", detail: "sh · py · js") { showConsole = true }
            actionCard(icon: "puzzlepiece.extension.fill", title: "Возможности", detail: "инструменты и суб-агенты") { showTools = true }
            actionCard(icon: "folder.fill", title: "Проект", detail: "файлы и превью") { onOpenProject() }
            actionCard(icon: "slider.horizontal.3", title: "Настройки", detail: "модель, ключи, GitHub") { onOpenSettings() }
        }
    }

    private func actionCard(icon: String, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.accent)
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMute)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.panelHigh)
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.strokeSoft, lineWidth: 1))
            )
        }
        .buttonStyle(PressableStyle())
    }

    private var githubCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.accent2)
                Text("GitHub")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                Circle()
                    .fill(store.github.configured ? Theme.mint : Theme.textMute)
                    .frame(width: 7, height: 7)
            }
            Text("Агент умеет: репозитории, файлы (правка = коммит), ветки, коммиты, Actions — запуск, перезапуск, разбор падений, issues и PR. Токен: Настройки → GitHub.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)

            if store.python.loading {
                ProgressView(value: store.python.loadProgress).tint(Theme.accent)
                Text("\(store.python.loadStage) · \(store.python.loadSeconds) c")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textMute)
            }

            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    Task { await store.python.ensureEngine() }
                } label: {
                    Label(store.python.ready ? "Python готов" : "Установить Python", systemImage: "arrow.down.circle")
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(store.python.loading || store.python.ready)

                Button {
                    Haptics.tap()
                    ghBusy = true
                    Task {
                        ghStatus = await store.github.me()
                        if store.settings.githubRepo.isEmpty == false {
                            ghStatus = (ghStatus ?? "") + "\n" + (await store.github.runs(nil))
                        }
                        ghBusy = false
                    }
                } label: {
                    Label(ghBusy ? "Проверяю…" : "Проверить GitHub", systemImage: "checkmark.circle")
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(ghBusy || !store.github.configured)
            }

            if let ghStatus {
                Text(ghStatus)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = store.python.lastError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.rose)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.panel)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.strokeSoft, lineWidth: 1))
        )
    }
}
