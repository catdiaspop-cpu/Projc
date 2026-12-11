import SwiftUI
import UIKit

// ─────────────────────────────────────────────────────────────
//  Экран «Мост»: одно место вместо трёх.
//  Раньше состояние жило в двух экранах (облако и настройки), и было
//  непонятно, где что нажимать. Теперь сверху — один статус, под ним
//  всё, что нужно: найти, поднять, подключить, удалить.
// ─────────────────────────────────────────────────────────────

struct BridgeScreen: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var cloud: CloudController
    @Environment(\.dismiss) private var dismiss

    @State private var showCodespaces = false
    @State private var showDiagnostics = false
    @State private var confirmRebuild = false
    @State private var confirmDeleteAll = false
    @State private var copied = false
    @State private var apiKey = ""
    @State private var task: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    statusCard
                    actionsCard
                    if let address = store.settings.baseURL.nilIfEmpty, store.settings.isBridgeAddress {
                        addressCard(address)
                    }
                    accountCard
                    if showDiagnostics, let text = cloud.diagnostic {
                        diagnosticsCard(text)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bgSoft.ignoresSafeArea())
            .navigationTitle("Мост")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { store.flushSettings(); dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .task { apiKey = store.settings.apiKey }
            .confirmationDialog("Пересоздать окружение с нуля?",
                                isPresented: $confirmRebuild, titleVisibility: .visible) {
                Button("Пересоздать", role: .destructive) { rebuild() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Текущий codespace удалится вместе с файлами внутри и создастся новый. Чаты на телефоне останутся.")
            }
            .confirmationDialog("Удалить все окружения этого репозитория?",
                                isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Удалить все", role: .destructive) {
                    Task {
                        task = "Удаляю окружения…"
                        let count = await cloud.removeAllForRepo()
                        task = cloud.lastError ?? "Удалено: \(count). Можно создавать новое."
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Файлы внутри окружений пропадут. История чатов на телефоне не тронется.")
            }
        }
    }

    // ── Статус: единственное место, где сказано «готово» или нет ──
    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(statusColor.opacity(0.35), lineWidth: 6))
                Text(statusTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                if cloud.busy {
                    ProgressView().tint(Theme.textDim).scaleEffect(0.8)
                }
            }

            Text(statusDetail)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)

            if let note = cloud.endpointNote ?? task {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(cloud.health?.isBridge == true ? Theme.mint : Theme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(card)
    }

    private var statusColor: Color {
        if cloud.health?.isBridge == true { return Theme.mint }
        if cloud.busy { return Theme.amber }
        return Theme.rose
    }

    private var statusTitle: String {
        if cloud.health?.isBridge == true { return "Мост работает" }
        if cloud.busy { return "Идёт работа…" }
        if cloud.isSignedIn { return "Мост не отвечает" }
        return "Нужен вход в GitHub"
    }

    private var statusDetail: String {
        if let health = cloud.health, health.isBridge {
            return "Запросы идут через окружение \(cloud.codespace?.name ?? "codespace"). Модель: \(store.settings.model)."
        }
        if let note = cloud.endpointNote { return note }
        if !cloud.isSignedIn { return "Войди через GitHub — это один шаг, дальше всё делается кнопками." }
        return "Нажми «Найти мост»: приложение само проверит опубликованный адрес окружения и адрес Codespaces."
    }

    // ── Действия ──────────────────────────────────────────────
    private var actionsCard: some View {
        VStack(spacing: 10) {
            Button {
                Haptics.tap()
                Task {
                    task = "Ищу мост…"
                    if let address = await cloud.discover() {
                        applyBridge(address)
                        task = "Мост найден и подключён."
                    } else {
                        task = cloud.endpointNote ?? "Мост не найден."
                    }
                }
            } label: {
                Label("Найти мост", systemImage: "antenna.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(enabled: !cloud.busy && cloud.isSignedIn))
            .disabled(cloud.busy || !cloud.isSignedIn)

            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    confirmRebuild = true
                } label: {
                    Label("Пересоздать", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(cloud.busy || !cloud.isSignedIn)

                Button {
                    Haptics.tap()
                    Task {
                        showDiagnostics = true
                        await cloud.runDiagnostics()
                    }
                } label: {
                    Label("Диагностика", systemImage: "stethoscope")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(cloud.diagnosing)
            }
        }
    }

    private func rebuild() {
        Task {
            task = "Пересоздаю окружение: это пара минут…"
            if let address = await cloud.discover(stayQuiet: true) {
                applyBridge(address)
                task = "Мост отвечает."
                return
            }
            if let address = await cloud.connect(apiKey: store.settings.apiKey,
                                                 model: store.settings.model,
                                                 recreate: true) {
                applyBridge(address)
                await cloud.recheck()
                task = cloud.health?.isBridge == true
                    ? "Окружение создано, мост отвечает."
                    : "Окружение создано, мост ещё поднимается — нажми «Найти мост» через минуту."
            } else {
                task = cloud.health.map { CloudController.explainHealth($0) } ?? "Не получилось создать окружение."
            }
        }
    }

    // ── Адрес ─────────────────────────────────────────────────
    private func addressCard(_ address: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Адрес моста")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.textMute)
            HStack(spacing: 8) {
                Text(address.replacingOccurrences(of: "https://", with: ""))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textDim)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                Button {
                    UIPasteboard.general.string = address
                    Haptics.success()
                    copied = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(copied ? Theme.mint : Theme.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(card)
    }

    // ── Аккаунт и окружения ───────────────────────────────────
    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: cloud.isSignedIn ? "checkmark.seal.fill" : "person.crop.circle.badge.questionmark")
                    .font(.system(size: 12))
                    .foregroundStyle(cloud.isSignedIn ? Theme.mint : Theme.textMute)
                Text(cloud.isSignedIn ? (cloud.login.isEmpty ? "GitHub подключён" : cloud.login) : "GitHub не подключён")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                if cloud.isSignedIn {
                    Button("Выйти") {
                        cloud.signOut()
                        Haptics.tap()
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textMute)
                    .buttonStyle(.plain)
                }
            }

            if cloud.isSignedIn {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { showCodespaces.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showCodespaces ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                        Text("Окружения · \(cloud.all.count)")
                            .font(.system(size: 12))
                        Spacer()
                        Text(cloud.repositoryHint)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textMute)
                    }
                    .foregroundStyle(Theme.textDim)
                }
                .buttonStyle(.plain)

                if showCodespaces {
                    VStack(spacing: 8) {
                        ForEach(cloud.all) { item in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(item.isRunning ? Theme.mint : Theme.textMute.opacity(0.5))
                                    .frame(width: 6, height: 6)
                                Text(item.name)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.textDim)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text(item.stateTitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(Theme.textMute)
                                Button {
                                    Task {
                                        task = "Удаляю \(item.name)…"
                                        let ok = await cloud.remove(name: item.name)
                                        task = ok ? "Окружение удалено." : (cloud.lastError ?? "Не удалилось.")
                                    }
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.rose)
                                        .frame(width: 28, height: 28)
                                }
                                .buttonStyle(.plain)
                                .disabled(cloud.busy)
                            }
                        }
                        if let error = cloud.lastError {
                            Text(error)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.rose)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button {
                            confirmDeleteAll = true
                        } label: {
                            Text("Удалить все окружения")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.rose)
                        }
                        .buttonStyle(.plain)
                        .disabled(cloud.busy)
                    }
                    .padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(card)
    }

    private func diagnosticsCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Диагностика")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(Theme.textMute)
                Spacer()
                Button {
                    Task { await cloud.runDiagnostics() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textMute)
                }
                .buttonStyle(.plain)
            }
            Text(text)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Theme.textDim)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(card)
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
            .fill(Theme.panel.opacity(0.55))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                    .strokeBorder(Theme.strokeSoft, lineWidth: 1)
            )
    }

    private func applyBridge(_ address: String) {
        var next = store.settings
        next.baseURL = address.trimmedTrailingSlashes + (address.hasSuffix("/v1") ? "" : "/v1")
        store.settings = next
        Haptics.success()
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
