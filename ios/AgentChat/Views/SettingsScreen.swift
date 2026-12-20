import SwiftUI
import UIKit

// ─────────────────────────────────────────────────────────────
//  Настройки: подключение к шлюзу, поведение, внешний вид, данные.
//  Ничего про облака и мосты — их больше нет.
// ─────────────────────────────────────────────────────────────

struct SettingsScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var model = ""
    @State private var systemPrompt = ""
    @State private var revealKey = false
    @State private var showModels = false
    @State private var probe: ProbeResult?
    @State private var probing = false
    @State private var confirmWipe = false
    @State private var note: String?
    @State private var showTools = false
    @State private var modelQuery = ""
    @State private var showProviders = false
    @State private var ghToken = ""
    @State private var ghRepo = ""
    @State private var ghNote: String?
    @State private var ghChecking = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .center, spacing: 12) {
                        ZStack {
                            Circle().fill(Theme.accent.opacity(0.16)).frame(width: 44, height: 44)
                            Image(systemName: Icons.settings)
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(Theme.accent)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Настройки")
                                .font(.system(size: 24, weight: .regular))
                                .foregroundStyle(Theme.text)
                            Text(store.settings.host.isEmpty ? "шлюз не выбран" : store.settings.host)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Theme.textMute)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            store.flushSettings(); dismiss()
                        } label: {
                            Text("Готово")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .frame(height: 36)
                                .background(Capsule().fill(Theme.accent))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 6)

                    Button {
                        Haptics.tap()
                        showTools = true
                    } label: {
                        HStack(spacing: 11) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Theme.accent2.opacity(0.16))
                                    .frame(width: 36, height: 36)
                                Image(systemName: "person.2.fill")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Theme.accent2)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Возможности")
                                    .font(.system(size: 14.5, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                Text("инструменты, суб-агенты, глубина работы")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.textMute)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.textMute)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                                .fill(Theme.panel)
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                                        .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(PressableStyle(scale: 0.99))

                    connectionSection
                    githubSection
                    generationSection
                    behaviorSection
                    appearanceSection
                    dataSection
                    Text("Ключ хранится в Keychain устройства. Запросы идут напрямую на адрес из настроек.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMute)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppBackground().ignoresSafeArea())
            .navigationBarHidden(true)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 10) {
                    Button {
                        store.flushSettings(); dismiss()
                    } label: {
                        Text("Отмена")
                    }
                    .buttonStyle(GhostButtonStyle())
                    .frame(width: 120)

                    Button {
                        save()
                    } label: {
                        Label("Сохранить", systemImage: Icons.ok)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .background(.ultraThinMaterial)
            }
            .sheet(isPresented: $showTools) {
                ToolsScreen().environmentObject(store)
            }
            .onDisappear { store.flushSettings() }
            .onAppear {
                ghToken = store.githubToken
                ghRepo = store.settings.githubRepo
                baseURL = store.settings.baseURL
                apiKey = store.settings.apiKey
                model = store.settings.model
                Task { await store.refreshReasoningLevels() }
                systemPrompt = store.settings.systemPrompt
            }
            .confirmationDialog("Стереть все чаты?", isPresented: $confirmWipe, titleVisibility: .visible) {
                Button("Стереть всё", role: .destructive) {
                    store.deleteAllChats()
                    Haptics.success()
                    note = "Чаты и файлы проектов удалены."
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("История и файлы агентских проектов удалятся с устройства.")
            }
        }
    }

    // ── Подключение ──────────────────────────────────────────
    private var connectionSection: some View {
        section("Подключение") {
            // провайдеры: переключение без переписывания полей
            field("Провайдер") {
                VStack(spacing: 8) {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { showProviders.toggle() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "server.rack")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.accent)
                            Text(store.activeProvider?.name ?? "не выбран")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Theme.textMute)
                                .rotationEffect(.degrees(showProviders ? 180 : 0))
                        }
                        .padding(.horizontal, 13)
                        .frame(height: 48)
                        .background(fieldBackground)
                    }
                    .buttonStyle(.plain)

                    if showProviders {
                        VStack(spacing: 4) {
                            ForEach(store.settings.providers) { provider in
                                providerRow(provider)
                            }
                            Button {
                                Haptics.tap()
                                store.addProvider()
                                syncFieldsFromStore()
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 11, weight: .semibold))
                                    Text("Добавить провайдера")
                                        .font(.system(size: 13, weight: .medium))
                                }
                                .foregroundStyle(Theme.accent)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(4)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Theme.bgSoft)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(Theme.stroke, lineWidth: 1)
                                )
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }

            field("Base URL", hint: "обычно заканчивается на /v1") {
                TextField("https://agentrouter.org/v1", text: $baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .field()
            }

            field("API-ключ", hint: "хранится в Keychain") {
                HStack(spacing: 8) {
                    Group {
                        if revealKey {
                            TextField("sk-…", text: $apiKey)
                        } else {
                            SecureField("sk-…", text: $apiKey)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .field()

                    Button {
                        revealKey.toggle()
                    } label: {
                        Image(systemName: revealKey ? "eye.slash" : "eye")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.textMute)
                            .frame(width: 44, height: 48)
                    }
                    .buttonStyle(.plain)
                }
            }

            field("Модель") {
                VStack(spacing: 8) {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { showModels.toggle() }
                    } label: {
                        HStack {
                            Text(model.isEmpty ? "не выбрана" : model)
                                .font(.system(size: 15, design: .monospaced))
                                .foregroundStyle(model.isEmpty ? Theme.textMute : Theme.text)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Theme.textMute)
                                .rotationEffect(.degrees(showModels ? 180 : 0))
                        }
                        .padding(.horizontal, 13)
                        .frame(height: 48)
                        .background(fieldBackground)
                    }
                    .buttonStyle(.plain)

                    if showModels {
                        // поиск: список моделей бывает огромным, не вываливаем его целиком
                        HStack(spacing: 7) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textMute)
                            TextField("поиск модели…", text: $modelQuery)
                                .font(.system(size: 13.5))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !modelQuery.isEmpty {
                                Button {
                                    modelQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.textMute)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Theme.bgSoft)
                        )

                        VStack(spacing: 1) {
                            ForEach(filteredModels.prefix(40), id: \.self) { id in
                                Button {
                                    model = id
                                    var nextModel = store.settings
                                    nextModel.model = id
                                    nextModel.reasoningEffort = ""
                                    store.settings = nextModel
                                    Task { await store.refreshReasoningLevels() }
                                    withAnimation(.easeOut(duration: 0.18)) { showModels = false }
                                } label: {
                                    HStack {
                                        Text(id)
                                            .font(.system(size: 13.5, design: .monospaced))
                                            .foregroundStyle(id == model ? Theme.accent : Theme.textDim)
                                        Spacer()
                                        if id == model {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(Theme.accent)
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(id == model ? Theme.panelHigh : .clear)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(4)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Theme.bgSoft)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .strokeBorder(Theme.stroke, lineWidth: 1)
                                )
                        )
                    }

                    Button {
                        Task {
                            await store.refreshModels(
                                base: baseURL.trimmingCharacters(in: .whitespaces).trimmedTrailingSlashes,
                                key: apiKey.trimmingCharacters(in: .whitespaces)
                            )
                            note = store.models.count > 0 ? "Список моделей обновлён." : nil
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if store.modelsRefreshing {
                                ProgressView().tint(Theme.textDim).scaleEffect(0.7)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text(store.modelsRefreshing ? "Спрашиваю шлюз…" : "Обновить список с /v1/models")
                                .font(.system(size: 11.5))
                        }
                        .foregroundStyle(Theme.textMute)
                    }
                    .buttonStyle(.plain)
                    .disabled(store.modelsRefreshing || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            Button {
                Task { await runProbe() }
            } label: {
                HStack(spacing: 8) {
                    if probing {
                        ProgressView().tint(Theme.text).scaleEffect(0.8)
                    } else {
                        Image(systemName: "bolt.horizontal")
                            .font(.system(size: 13))
                    }
                    Text(probing ? "Проверяю…" : "Проверить подключение")
                }
            }
            .buttonStyle(GhostButtonStyle())
            .disabled(probing)

            if let probe {
                ProbeCard(result: probe)
            }

            if let note {
                Text(note)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.mint)
            }
        }
    }

    // ── Поведение ────────────────────────────────────────────
    private var behaviorSection: some View {
        section("Поведение") {
            field("Системный промпт", hint: "необязательно") {
                TextField("Ты — полезный ассистент…", text: $systemPrompt, axis: .vertical)
                    .lineLimit(2...5)
                    .font(.system(size: 14))
                    .padding(11)
                    .background(fieldBackground)
            }
            toggle("Отправлять по Enter", detail: "выключено — Enter переносит строку", binding: binding(\.sendOnEnter))
            toggle("Показывать шаги агента", detail: "что именно сделал агент в проекте", binding: binding(\.expandSteps))
        }
    }

    // ── Параметры ответа ─────────────────────────────────────
    private var githubSection: some View {
        section("GitHub") {
            field("Personal Access Token", hint: "права repo + workflow; хранится в Keychain") {
                SecureField("ghp_… или github_pat_…", text: $ghToken)
                    .field()
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            field("Репозиторий по умолчанию", hint: "агент сможет работать и с другими — этот подставится сам") {
                TextField("owner/name", text: $ghRepo)
                    .field()
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Button {
                Haptics.tap()
                store.saveGitHub(token: ghToken, repo: ghRepo)
                ghChecking = true
                Task {
                    ghNote = await store.github.me()
                    ghChecking = false
                }
            } label: {
                Label(ghChecking ? "Проверяю…" : "Сохранить и проверить", systemImage: "checkmark.circle")
            }
            .buttonStyle(GhostButtonStyle())
            .disabled(ghChecking)

            if let ghNote {
                Text(ghNote)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(ghNote.hasPrefix("ОШИБКА") ? Theme.rose : Theme.mint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Агент получит инструменты gh_*: файлы репозитория (правка = коммит), Actions (запуск, перезапуск, разбор падений), issues и PR.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var generationSection: some View {
        section("Ответ модели") {
            field("Температура", hint: temperatureHint) {
                VStack(spacing: 4) {
                    Slider(value: binding(\.temperature), in: 0...1.5, step: 0.05)
                        .tint(Theme.accent)
                    HStack {
                        Text("точно")
                        Spacer()
                        Text(String(format: "%.2f", store.settings.temperature))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Text("свободно")
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textMute)
                }
            }

            field("Уровень рассуждения", hint: store.reasoningSource.isEmpty ? "подтягивается от провайдера по модели" : store.reasoningSource) {
                VStack(alignment: .leading, spacing: 8) {
                    if store.reasoningLoading {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small)
                            Text("спрашиваю провайдера…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textMute)
                        }
                    } else if store.reasoningLevels.isEmpty {
                        Text("Провайдер не сообщает уровни для этой модели — поле reasoning_effort не отправляется.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMute)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 6) {
                            reasoningChip("авто", value: "")
                            ForEach(store.reasoningLevels, id: \.self) { level in
                                reasoningChip(level, value: level)
                            }
                        }
                    }
                    Button {
                        Haptics.tap()
                        Task { await store.refreshReasoningLevels() }
                    } label: {
                        Label("Обновить от провайдера", systemImage: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            field("Инструменты быстрого чата", hint: "в обычном чате модель сможет вызывать выбранное; без выбора — просто текст") {
                VStack(spacing: 4) {
                    ForEach(AppStore.quickToolCatalog, id: \.key) { entry in
                        quickToolRow(entry)
                    }
                }
            }

            field("Max output", hint: "предел ответа в токенах") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                    ForEach([4_096, 8_192, 16_384, 32_768, 65_536, 128_000], id: \.self) { value in
                        let active = store.settings.maxTokens == value
                        Button {
                            Haptics.tap()
                            var next = store.settings
                            next.maxTokens = value
                            store.settings = next
                        } label: {
                            Text(shortTokens(value))
                                .font(.system(size: 12.5, weight: active ? .semibold : .regular, design: .monospaced))
                                .foregroundStyle(active ? .white : Theme.textDim)
                                .frame(width: 62)
                                .frame(height: 34)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(active ? Theme.accent : Theme.bgSoft)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    }
                }
                Text(maxTokensHint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textMute)
            }
        }
    }

    private var filteredModels: [String] {
        let query = modelQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return store.models }
        return store.models.filter { $0.lowercased().contains(query) }
    }

    private func providerRow(_ provider: Provider) -> some View {
        let active = store.settings.activeProviderID == provider.id
        return Button {
            Haptics.tap()
            withAnimation(.easeOut(duration: 0.16)) {
                store.selectProvider(provider.id)
                syncFieldsFromStore()
                showProviders = false
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(active ? Theme.accent : Theme.textMute)
                VStack(alignment: .leading, spacing: 1) {
                    Text(provider.name)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.text)
                    Text(provider.baseURL)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Theme.textMute)
                        .lineLimit(1)
                }
                Spacer()
                if !active {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textMute.opacity(0.55))
                        .frame(width: 26, height: 26)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(active ? Theme.panelHigh : .clear)
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if store.settings.providers.count > 1 && !active {
                Button(role: .destructive) {
                    withAnimation(.easeOut(duration: 0.18)) { store.deleteProvider(provider.id) }
                    syncFieldsFromStore()
                } label: {
                    Label("Удалить провайдера", systemImage: "trash")
                }
            }
        }
    }

    /// Поля формы после переключения провайдера.
    private func syncFieldsFromStore() {
        baseURL = store.settings.baseURL
        apiKey = store.settings.apiKey
        model = store.settings.model
        showModels = false
        modelQuery = ""
    }

    private func reasoningChip(_ title: String, value: String) -> some View {
        let active = store.settings.reasoningEffort == value
        return Button {
            Haptics.tap()
            var next = store.settings
            next.reasoningEffort = value
            store.settings = next
            store.flushSettings()
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(active ? Color(hex: 0x131603) : Theme.textDim)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(active ? Theme.accent : Theme.bgSoft))
        }
        .buttonStyle(.plain)
    }

    private func quickToolRow(_ entry: (key: String, title: String, icon: String, tools: [String])) -> some View {
        let active = store.settings.quickTools.contains(entry.key)
        return Button {
            Haptics.tap()
            var next = store.settings
            if active { next.quickTools.removeAll { $0 == entry.key } }
            else { next.quickTools.append(entry.key) }
            store.settings = next
            store.flushSettings()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: entry.icon)
                    .font(.system(size: 12))
                    .foregroundStyle(active ? Theme.accent : Theme.textMute)
                    .frame(width: 18)
                Text(entry.title)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text)
                Spacer()
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(active ? Theme.accent : Theme.textMute)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var temperatureHint: String {
        let t = store.settings.temperature
        if t < 0.4 { return "сухо и по делу" }
        if t < 0.9 { return "обычный баланс" }
        return "свободно и творчески"
    }

    private func shortTokens(_ value: Int) -> String {
        if value >= 1000 { return "\(value / 1000)k" }
        return "\(value)"
    }

    /// Подсказка под ползунком: сколько это примерно знаков.
    private var maxTokensHint: String {
        let tokens = store.settings.maxTokens
        return tokens >= 1000 ? "≈ \(tokens / 1000)k токенов ответа" : "\(tokens) токенов"
    }

    // ── Внешний вид ──────────────────────────────────────────
    private var appearanceSection: some View {
        section("Внешний вид") {
            toggle("Компактные сообщения", detail: "меньше отступов", binding: binding(\.compactMode))
            toggle("Время у сообщений", detail: "показывать час отправки", binding: binding(\.showTimestamps))

            field("Размер текста", hint: "\(Int(store.settings.fontSize)) pt") {
                Slider(value: binding(\.fontSize), in: 14...20, step: 1)
                    .tint(Theme.accent)
            }
        }
    }

    // ── Данные ───────────────────────────────────────────────
    private var dataSection: some View {
        section("Данные") {
            Button {
                store.demoMode.toggle()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Демо-режим")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text("ответы без сети — чтобы посмотреть интерфейс")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMute)
                    }
                    Spacer()
                    Text(store.demoMode ? "вкл" : "выкл")
                        .font(.system(size: 12))
                        .foregroundStyle(store.demoMode ? Theme.mint : Theme.textMute)
                }
            }
            .buttonStyle(.plain)

            Button {
                confirmWipe = true
            } label: {
                Label("Стереть все чаты и файлы проектов", systemImage: "trash")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.rose)
            }
            .buttonStyle(.plain)

            Button {
                apiKey = ""
                note = "Ключ будет стёрт при сохранении."
            } label: {
                Label("Удалить ключ", systemImage: "key.slash")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.rose)
            }
            .buttonStyle(.plain)
        }
    }

    // ── Мелочи ───────────────────────────────────────────────
    private func binding<T: Equatable>(_ key: WritableKeyPath<Settings, T>) -> Binding<T> {
        Binding(
            get: { store.settings[keyPath: key] },
            set: { value in
                var next = store.settings
                guard next[keyPath: key] != value else { return }
                next[keyPath: key] = value
                store.settings = next
            }
        )
    }

    private func toggle(_ title: String, detail: String, binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMute)
            }
        }
        .tint(Theme.accent)
    }

    private func field<C: View>(_ title: String, hint: String? = nil,
                                @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textDim)
                if let hint {
                    Text(hint)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textMute)
                        .lineLimit(1)
                }
            }
            content()
        }
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
            .fill(Theme.bgSoft)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                    .strokeBorder(Theme.stroke, lineWidth: 1)
            )
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.textMute)
                .padding(.leading, 4)
            VStack(spacing: 13) { content() }
                .padding(13)
                .background(
                    RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                        .fill(Theme.panel)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                                .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                        )
                )
        }
    }

    // ── Сохранение ───────────────────────────────────────────
    private func save() {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespaces).trimmedTrailingSlashes
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespaces)
        let pickedModel = model.trimmingCharacters(in: .whitespaces)

        guard Settings.isValidURL(trimmedBase) else {
            probe = ProbeResult(ok: false, title: "Адрес неверный",
                                detail: "Нужен полный адрес вида https://agentrouter.org/v1")
            return
        }

        var next = store.settings
        next.baseURL = trimmedBase
        next.apiKey = trimmedKey
        next.model = pickedModel.isEmpty ? (store.models.first ?? KnownModels.fallback[0]) : pickedModel
        next.systemPrompt = systemPrompt
        store.settings = next
        store.saveGitHub(token: ghToken, repo: ghRepo)
        store.syncActiveProviderFields()
        store.flushSettings()
        Haptics.success()
        // ответ на 128k модель может не осилить — шлюз тогда ответит отказом.
        // предупреждаем заранее, а не после ошибки.
        if next.maxTokens > 32_768 && KnownModels.isWeakAtTools(next.model) {
            note = "Модель \(next.model) может не поддержать такой большой ответ."
        }
        dismiss()
    }

    // ── Проверка ─────────────────────────────────────────────
    private func runProbe() async {
        probing = true
        defer { probing = false }

        let base = baseURL.trimmingCharacters(in: .whitespaces).trimmedTrailingSlashes
        let key = apiKey.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else {
            probe = ProbeResult(ok: false, title: "Нет ключа", detail: "Вставь ключ в поле выше.")
            return
        }
        guard let url = URL(string: base + "/models") else {
            probe = ProbeResult(ok: false, title: "Адрес некорректен", detail: "Base URL должен начинаться с https://")
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 25

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) {
                let ids = (try? JSONDecoder().decode(ModelsResponse.self, from: data))?.data.map(\.id) ?? []
                probe = ProbeResult(
                    ok: !ids.isEmpty,
                    title: ids.isEmpty ? "Связь есть, но моделей нет · \(code)" : "Связь есть · \(code)",
                    detail: ids.isEmpty ? "Ключ принят, но список моделей пуст — проверь группу доступа." :
                        "Доступно: " + ids.prefix(12).joined(separator: ", ")
                )
            } else if code == 401 {
                probe = ProbeResult(ok: false, title: "401 — ключ не принят",
                                    detail: "Проверь, что ключ активен и скопирован целиком.")
            } else {
                probe = ProbeResult(ok: false, title: "HTTP \(code)", detail: "Сервер ответил отказом.")
            }
        } catch {
            probe = ProbeResult(ok: false, title: "Нет соединения", detail: AppStore.explain(error))
        }
    }
}

struct ProbeResult {
    let ok: Bool
    let title: String
    let detail: String
}

struct ProbeCard: View {
    let result: ProbeResult

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(result.ok ? Theme.mint : Theme.amber)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.text)
                Text(result.detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMute)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.bgSoft)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                )
        )
    }
}
