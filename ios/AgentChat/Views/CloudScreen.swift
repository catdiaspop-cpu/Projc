import SwiftUI
import UIKit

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
    @State private var tokenField = ""
    @State private var revealToken = false
    @State private var showAdvanced = false
    @State private var showSetup = false
    /// Подтверждение копирования адреса моста.
    @State private var copiedAddress = false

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
            .onAppear {
                repoField = cloud.repoFullName
            }
        }
    }

    // ── Вход ────────────────────────────────────────────────
    //  Один путь для человека: большая кнопка → браузер внутри
    //  приложения → подтверждение. client_id и токен — под капотом,
    //  в отдельном «дополнительно», чтобы не мешать.
    private var signInCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accentGradient))
                VStack(alignment: .leading, spacing: 1) {
                    Text("GitHub")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("кодекс запустится в Codespace рядом с твоим репозиторием")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMute)
                }
                Spacer()
            }

            switch cloud.phase {
            case .waitingForUser(_, let secondsLeft):
                // ждём подтверждения в браузере
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 9) {
                        ProgressView().tint(Theme.textDim).scaleEffect(0.8)
                        Text("Жду подтверждения в браузере…")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Text(timeLeft(secondsLeft))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.textMute)
                    }

                    Text("Код уже в буфере обмена — вставь его на странице GitHub и нажми Continue / Authorize.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textMute)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            Haptics.tap()
                            openURL(URL(string: "https://github.com/login/device")!)
                        } label: {
                            Label("Открыть страницу", systemImage: "safari")
                        }
                        .buttonStyle(GhostButtonStyle())

                        Button("Отменить") { cloud.cancelSignIn() }
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textMute)
                    }
                }

            case .requestingCode:
                HStack(spacing: 8) {
                    ProgressView().tint(Theme.textDim).scaleEffect(0.8)
                    Text("Связываюсь с GitHub…")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textDim)
                }

            default:
                // Кнопка никогда не бывает мёртвой: если client_id нет —
                // она ведёт к его получению, а не молча ничего не делает.
                if cloud.canUseDeviceFlow {
                    Button {
                        Haptics.tap()
                        cloud.signIn()
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 15, weight: .semibold))
                            Text("Войти через GitHub")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                } else {
                    Button {
                        Haptics.tap()
                        withAnimation(.easeOut(duration: 0.2)) { showSetup = true }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 15, weight: .semibold))
                            Text("Настроить вход через GitHub")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }

                Text(cloud.canUseDeviceFlow
                     ? "Откроется страница GitHub — подтверди вход, остальное приложение сделает само."
                     : "Один шаг: GitHub должен узнать приложение, от имени которого мы просим вход. Это 30 секунд.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textMute)
                    .fixedSize(horizontal: false, vertical: true)

                if showSetup && !cloud.canUseDeviceFlow {
                    setupCard
                }

                Divider().overlay(Theme.strokeSoft)

                Button {
                    withAnimation(.easeOut(duration: 0.2)) { showAdvanced.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Text("Войти по токену")
                            .font(.system(size: 12))
                        Image(systemName: showAdvanced ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(Theme.textMute)
                }
                .buttonStyle(.plain)

                if showAdvanced {
                    tokenSection
                }
            }
        }
        .padding(16)
        .glassPanel()
    }

    // ── Получение client_id: три шага, каждый кликабелен ────
    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Как получить client_id")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text)

            VStack(alignment: .leading, spacing: 10) {
                stepRow(1, "Открой GitHub → Developer settings → OAuth Apps") {
                    openURL(URL(string: "https://github.com/settings/applications/new")!)
                }
                stepRow(2, "Включи «Enable Device Flow», сохрани — и скопируй Client ID") {
                    openURL(URL(string: "https://github.com/settings/developers")!)
                }

                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .top, spacing: 8) {
                        Text("3")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Theme.accent))
                        Text("Вставь сюда и нажми «Сохранить»")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textDim)
                    }

                    TextField("Ov23li…", text: $cloud.clientIDField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .field()

                    HStack(spacing: 10) {
                        Button {
                            cloud.saveClientID(cloud.clientIDField)
                            Haptics.success()
                            withAnimation { showSetup = false }
                        } label: {
                            Text("Сохранить")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(cloud.clientIDField.trimmingCharacters(in: .whitespaces).isEmpty)

                        Button {
                            if let clip = UIPasteboard.general.string,
                               clip.count > 10, !clip.contains(" ") {
                                cloud.clientIDField = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                                cloud.saveClientID(cloud.clientIDField)
                                Haptics.success()
                                withAnimation { showSetup = false }
                            }
                        } label: {
                            Text("Вставить из буфера")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.textMute)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Text("Это не токен и не секрет: client_id лишь говорит GitHub, какое приложение просит вход. Хранить его можно открыто.")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.accent.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.22), lineWidth: 1)
                )
        )
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func stepRow(_ number: Int, _ text: String, action: @escaping () -> Void) -> some View {
        Button(action: { Haptics.tap(); action() }) {
            HStack(alignment: .top, spacing: 8) {
                Text("\(number)")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Theme.accent))
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textDim)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.textMute)
            }
        }
        .buttonStyle(.plain)
    }

    // ── Вход по токену ──────────────────────────────────────
    private var tokenSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Group {
                    if revealToken {
                        TextField("ghp_… или github_pat_…", text: $tokenField)
                    } else {
                        SecureField("ghp_… или github_pat_…", text: $tokenField)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .field()

                Button { revealToken.toggle() } label: {
                    Image(systemName: revealToken ? "eye.slash" : "eye")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.textMute)
                        .frame(width: 44, height: 50)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                                .fill(Color(hex: 0x0A0E15))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                                        .strokeBorder(Theme.stroke, lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                Button {
                    Task {
                        Haptics.tap()
                        _ = await cloud.signInWithToken(tokenField)
                    }
                } label: {
                    Text(cloud.busy ? "Проверяю…" : "Войти")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .disabled(cloud.busy || tokenField.isEmpty)

                Button {
                    openURL(GitHub.newTokenURL)
                } label: {
                    Text("Открыть создание токена")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textMute)
                }
                .buttonStyle(.plain)
            }

            Text("Ссылка уже отмечает нужные scopes (codespace, repo) — жми Generate token и вернись сюда. Без GitHub-приложения: подходит для быстрой проверки.")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Мост вернул адрес — сразу делаем его рабочим адресом чата.
    /// Иначе адрес оставался старым: приложение уже готово, а ходит не туда.
    private func apply(_ address: String) {
        var next = store.settings
        next.baseURL = address.trimmedTrailingSlashes + "/v1"
        store.settings = next
        Haptics.success()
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

            if case .starting(let label) = cloud.phase, cloud.busy {
                HStack(spacing: 8) {
                    ProgressView().tint(Theme.textDim).scaleEffect(0.8)
                    Text("Поднимаю: \(label)…")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textDim)
                }
            }

            if let health = cloud.health {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: health.isOK ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(health.isOK ? Theme.mint : Theme.amber)
                    Text(health.title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(health.isOK ? Theme.textDim : Theme.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button {
                        Task { await cloud.recheck() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.textMute)
                    }
                    .buttonStyle(.plain)
                    .disabled(cloud.busy)
                }
            }

            if case .aliveNotBridge = cloud.health {
                Text("Порт 8080 отвечает, но это не наш мост — обычно потому, что окружение создано до последних правок. «Пересоздать окружение» лечит это за пару минут.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if cloud.isSignedIn, !cloud.all.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Окружения аккаунта")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textMute)
                    ForEach(cloud.all) { item in
                        HStack(spacing: 7) {
                            Circle()
                                .fill(item.isRunning ? Theme.mint : Theme.textMute.opacity(0.5))
                                .frame(width: 5, height: 5)
                            Text(item.name)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Theme.textDim)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(item.stateTitle)
                                .font(.system(size: 9.5))
                                .foregroundStyle(Theme.textMute)
                            Button {
                                Task { _ = await cloud.remove(name: item.name) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Theme.rose)
                                    .frame(width: 26, height: 26)
                            }
                            .buttonStyle(.plain)
                            .disabled(cloud.busy)
                        }
                    }
                    if let error = cloud.lastError {
                        Text(error)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.rose)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.panel.opacity(0.5))
                )
            }

            if let address = cloud.bridgeAPI {
                HStack(spacing: 8) {
                    Image(systemName: "link")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textMute)
                    Text(address.replacingOccurrences(of: "https://", with: ""))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.textMute)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Button {
                        UIPasteboard.general.string = address
                        Haptics.success()
                        copiedAddress = true
                        Task {
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            copiedAddress = false
                        }
                    } label: {
                        Label(copiedAddress ? "Скопировано" : "Копировать",
                              systemImage: copiedAddress ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(copiedAddress ? Theme.mint : Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.panel.opacity(0.6))
                )
            }

            HStack(spacing: 8) {
                Button {
                    Task {
                        Haptics.tap()
                        if let address = await cloud.connect(apiKey: store.settings.apiKey, model: store.settings.model) {
                            apply(address)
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
                        Task {
                            Haptics.tap()
                            if let address = await cloud.connect(apiKey: store.settings.apiKey, model: store.settings.model, recreate: true) {
                                apply(address)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(cloud.needsRebuild ? Theme.amber : Theme.text)
                            .frame(width: 46, height: 46)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Theme.panel)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(cloud.needsRebuild ? Theme.amber.opacity(0.5) : Theme.stroke,
                                                          lineWidth: 1)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(cloud.busy)
                }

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

            if cloud.needsRebuild {
                Button {
                    Task {
                        Haptics.tap()
                        if let address = await cloud.connect(apiKey: store.settings.apiKey, model: store.settings.model, recreate: true) {
                            apply(address)
                        }
                    }
                } label: {
                    Label("Пересобрать окружение", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Theme.amber.opacity(0.9))
                        )
                }
                .buttonStyle(.plain)
                .disabled(cloud.busy)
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
