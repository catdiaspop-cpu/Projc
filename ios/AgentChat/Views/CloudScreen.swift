import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Экран «Codex в облаке»: вход по коду, репозиторий, запуск.
//  Всё, что раньше требовало терминала, здесь — три нажатия.
// ─────────────────────────────────────────────────────────────

struct CloudScreen: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var cloud: CloudController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var repoField = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if cloud.isSignedIn {
                        signedInCard
                        bridgeCard
                    } else {
                        signInCard
                    }

                    if case .failed(let message) = cloud.phase {
                        failureCard(message)
                    }

                    explainCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bgSoft.ignoresSafeArea())
            .navigationTitle("Codex в облаке")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                        .foregroundStyle(Theme.textDim)
                }
            }
            .onAppear { repoField = cloud.repoFullName }
        }
    }

    // ── Вход ────────────────────────────────────────────────
    private var signInCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accentGradient))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Вход в GitHub")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("код, а не пароль — пароль приложению не нужен")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMute)
                }
                Spacer()
            }

            switch cloud.phase {
            case .requestingCode:
                HStack(spacing: 8) {
                    ProgressView().tint(Theme.textDim).scaleEffect(0.8)
                    Text("Прошу код у GitHub…")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textDim)
                }

            case .waitingForUser(let code, let secondsLeft):
                VStack(alignment: .leading, spacing: 12) {
                    Text(code)
                        .font(.system(size: 30, weight: .bold, design: .monospaced))
                        .tracking(3)
                        .foregroundStyle(Theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.bgSoft)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1)
                                )
                        )
                        .textSelection(.enabled)

                    Button {
                        Haptics.tap()
                        openURL(URL(string: "https://github.com/login/device")!)
                    } label: {
                        Label("Открыть github.com/login/device", systemImage: "safari")
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.textMute).scaleEffect(0.7)
                        Text("Жду подтверждения · осталось \(timeLeft(secondsLeft))")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textMute)
                        Spacer()
                        Button("Отменить") { cloud.cancelSignIn() }
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textMute)
                    }
                }

            default:
                if GitHub.isConfigured {
                    Button {
                        Haptics.tap()
                        cloud.signIn()
                    } label: {
                        Label("Войти в GitHub", systemImage: "person.badge.key")
                    }
                    .buttonStyle(PrimaryButtonStyle())

                    Text("Откроется страница GitHub: введи показанный код и подтверди — приложение войдёт само.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMute)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Нужен client_id OAuth App")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.amber)
                        Text("Вход по коду работает только со своим OAuth App: GitHub Settings → Developer settings → OAuth Apps → New, включить Enable Device Flow. Затем добавить GITHUB_CLIENT_ID в переменные репозитория и пересобрать приложение.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMute)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            openURL(URL(string: "https://github.com/settings/developers")!)
                        } label: {
                            Label("Открыть настройки GitHub", systemImage: "arrow.up.right.square")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.amber.opacity(0.08))
                    )
                }
            }
        }
        .padding(16)
        .glassPanel()
    }

    // ── Вошли ───────────────────────────────────────────────
    private var signedInCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                StatusDot(on: true)
                Text(cloud.login.isEmpty ? "GitHub подключён" : cloud.login)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Button("Выйти") {
                    cloud.signOut()
                    store.settings.baseURL = "https://agentrouter.org/v1"
                }
                .font(.system(size: 12))
                .foregroundStyle(Theme.textMute)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Репозиторий с мостом")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textDim)
                TextField("owner/repo", text: $repoField)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .field()
                    .onChange(of: repoField) { _, value in
                        cloud.repoFullName = value.trimmingCharacters(in: .whitespaces)
                    }
                Text("В нём должен лежать server/, а devcontainer — в .devcontainer/agy/")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMute)
            }
        }
        .padding(16)
        .glassPanel()
    }

    // ── Codespace ───────────────────────────────────────────
    private var bridgeCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.accent)
                Text("Окружение с codex")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                if let cs = cloud.codespace {
                    Text(cs.stateTitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(cs.isRunning ? Theme.mint : Theme.textMute)
                }
            }

            if case .starting(let label) = cloud.phase {
                HStack(spacing: 8) {
                    ProgressView().tint(Theme.textDim).scaleEffect(0.8)
                    Text("Поднимаю: \(label)…")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textDim)
                }
            }

            if let address = cloud.bridgeAddress {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .font(.system(size: 10))
                    Text(address.replacingOccurrences(of: "https://", with: ""))
                        .font(.system(size: 11.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(Theme.textMute)
            }

            HStack(spacing: 8) {
                Button {
                    Task {
                        Haptics.tap()
                        if let address = await cloud.bootBridge() {
                            store.settings.baseURL = address + "/v1"
                            store.errorText = nil
                        }
                    }
                } label: {
                    Label(cloud.codespace == nil ? "Поднять окружение" : "Запустить",
                          systemImage: "bolt.fill")
                }
                .buttonStyle(PrimaryButtonStyle(enabled: !cloud.busy))
                .disabled(cloud.busy)

                if cloud.codespace != nil {
                    Button {
                        Task { await cloud.stopBridge() }
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.text)
                            .frame(width: 46, height: 46)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Theme.panel)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(Theme.stroke, lineWidth: 1)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(cloud.busy)
                }
            }

            Text("После запуска адрес сам подставится в настройки как Base URL. Пароль моста — твой ключ agentrouter, он уходит в Keychain телефона.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .glassPanel()
    }

    private func failureCard(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.amber)
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.amber.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.amber.opacity(0.25), lineWidth: 1)
                )
        )
    }

    private var explainCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Зачем это")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textDim)
            Text("agentrouter пускает только поддерживаемые клиенты. codex — один из них, но ему нужна машина. Codespace даёт её на время разговора: телефон только шлёт запросы, окружение засыпает, когда ты закрываешь приложение.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)
            Text("Бесплатный план: 120 core-hours в месяц. Кнопка «стоп» экономит квоту.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMute)
        }
        .padding(.horizontal, 4)
    }

    private func timeLeft(_ seconds: Int) -> String {
        let m = max(0, seconds) / 60, s = max(0, seconds) % 60
        return String(format: "%d:%02d", m, s)
    }
}

// ── Панель-стекло (общий стиль карточек) ────────────────────
extension View {
    func glassPanel(radius: CGFloat = Theme.R.card) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Theme.panel.opacity(0.6))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                )
        )
    }
}
