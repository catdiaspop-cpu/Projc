import SwiftUI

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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    section("Подключение") {
                        fieldRow("Base URL", hint: "для agentrouter — с /v1 на конце") {
                            TextField("https://agentrouter.org/v1", text: $baseURL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .field()
                        }

                        fieldRow("API-ключ", hint: "создаётся в консоли agentrouter") {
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
                        }

                        fieldRow("Модель") {
                            VStack(spacing: 8) {
                                Button {
                                    withAnimation(.easeOut(duration: 0.2)) { showModels.toggle() }
                                } label: {
                                    HStack {
                                        Text(model.isEmpty ? "не выбрана" : model)
                                            .font(.system(size: 16, design: .monospaced))
                                            .foregroundStyle(model.isEmpty ? Theme.textMute : Theme.text)
                                        Spacer()
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(Theme.textMute)
                                            .rotationEffect(.degrees(showModels ? 180 : 0))
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 50)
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

                                if showModels {
                                    VStack(spacing: 2) {
                                        ForEach(store.models, id: \.self) { id in
                                            Button {
                                                model = id
                                                withAnimation(.easeOut(duration: 0.2)) { showModels = false }
                                            } label: {
                                                HStack {
                                                    Text(id)
                                                        .font(.system(size: 14, design: .monospaced))
                                                        .foregroundStyle(id == model ? Theme.accent : Theme.textDim)
                                                    Spacer()
                                                    if id == model {
                                                        Image(systemName: "checkmark")
                                                            .font(.system(size: 11, weight: .bold))
                                                            .foregroundStyle(Theme.accent)
                                                    }
                                                }
                                                .padding(.horizontal, 13)
                                                .padding(.vertical, 11)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .fill(id == model ? Theme.panelHigh : .clear)
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(Theme.bgSoft)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .strokeBorder(Theme.stroke, lineWidth: 1)
                                            )
                                    )
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                                }

                                Button {
                                    Task {
                                        // берём значения прямо из полей — иначе кнопка
                                        // бесполезна, пока не нажали «Сохранить»
                                        await store.refreshModels(
                                            base: baseURL.trimmingCharacters(in: .whitespaces).trimmedTrailingSlashes,
                                            key: apiKey.trimmingCharacters(in: .whitespaces)
                                        )
                                    }
                                } label: {
                                    HStack(spacing: 7) {
                                        if store.modelsRefreshing {
                                            ProgressView().tint(Theme.textDim).scaleEffect(0.7)
                                        } else {
                                            Image(systemName: "arrow.triangle.2.circlepath")
                                                .font(.system(size: 11, weight: .semibold))
                                        }
                                        Text(store.modelsRefreshing ? "Спрашиваю шлюз…" : "Обновить список с /v1/models")
                                            .font(.system(size: 12))
                                    }
                                    .foregroundStyle(Theme.textMute)
                                }
                                .buttonStyle(.plain)
                                .disabled(store.modelsRefreshing || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                            }
                        }
                    }

                    section("Поведение") {
                        fieldRow("Системный промпт", hint: "необязательно") {
                            TextField("Ты — полезный ассистент…", text: $systemPrompt, axis: .vertical)
                                .lineLimit(2...5)
                                .font(.system(size: 15))
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                                        .fill(Color(hex: 0x0A0E15))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                                                .strokeBorder(Theme.stroke, lineWidth: 1)
                                        )
                                )
                        }

                        Toggle(isOn: $store.demoMode) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Демо-режим")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                Text("ответы генерируются на устройстве, без сети")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textMute)
                            }
                        }
                        .tint(Theme.accent)
                    }

                    section("Проверка") {
                        Button {
                            Task { await runProbe() }
                        } label: {
                            HStack(spacing: 8) {
                                if probing {
                                    ProgressView().tint(Theme.text).scaleEffect(0.8)
                                } else {
                                    Image(systemName: "bolt.horizontal")
                                        .font(.system(size: 14))
                                }
                                Text(probing ? "Проверяю…" : "Проверить подключение")
                            }
                        }
                        .buttonStyle(GhostButtonStyle())
                        .disabled(probing)

                        if let probe {
                            ProbeCard(result: probe)
                        }
                    }

                    Text("Ключ хранится в Keychain устройства и не покидает телефон. Запросы идут напрямую на адрес из настроек.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textMute)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bgSoft.ignoresSafeArea())
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                        .foregroundStyle(Theme.textDim)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }
                        .fontWeight(.semibold)
                        .tint(Theme.accent)
                }
            }
        }
        .onAppear {
            baseURL = store.settings.baseURL
            apiKey = store.settings.apiKey
            model = store.settings.model
            systemPrompt = store.settings.systemPrompt
        }
    }

    // ── Карточка раздела ────────────────────────────────────
    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(Theme.textMute)
                .padding(.leading, 4)
            VStack(spacing: 14) { content() }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                        .fill(Theme.panel.opacity(0.55))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                                .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                        )
                )
        }
    }

    private func fieldRow<C: View>(_ title: String, hint: String? = nil,
                                   @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textDim)
                if let hint {
                    Text(hint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMute)
                        .lineLimit(1)
                }
            }
            content()
        }
    }

    // ── Сохранение ──────────────────────────────────────────
    private func save() {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespaces).trimmedTrailingSlashes
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespaces)
        let pickedModel = model.trimmingCharacters(in: .whitespaces)

        guard Settings.isValidURL(trimmedBase) else {
            probe = ProbeResult(ok: false, title: "Адрес неверный",
                                detail: "Нужен полный адрес вида https://agentrouter.org/v1 — со схемой и доменом.")
            return
        }
        // пустая модель означает «первая доступная», а не 503 на шлюзе
        let finalModel = pickedModel.isEmpty
            ? (store.models.first ?? KnownModels.fallback[0])
            : pickedModel

        store.settings = Settings(
            baseURL: trimmedBase,
            apiKey: trimmedKey,
            model: finalModel,
            systemPrompt: systemPrompt
        )
        Haptics.success()
        dismiss()
    }

    // ── Проверка связи ──────────────────────────────────────
    private func runProbe() async {
        probing = true
        defer { probing = false }

        let base = baseURL.trimmingCharacters(in: .whitespaces).trimmedTrailingSlashes
        guard !apiKey.trimmingCharacters(in: .whitespaces).isEmpty else {
            probe = ProbeResult(ok: false, title: "Нет ключа", detail: "Вставь API-ключ agentrouter в поле выше.")
            return
        }
        guard let url = URL(string: base + "/models") else {
            probe = ProbeResult(ok: false, title: "Адрес некорректен", detail: "Base URL должен начинаться с https://")
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + apiKey.trimmingCharacters(in: .whitespaces),
                         forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 25

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200..<300).contains(code) {
                let ids = (try? JSONDecoder().decode(ModelsResponse.self, from: data))?.data.map(\.id) ?? []
                probe = ProbeResult(
                    ok: true,
                    title: "Связь есть · HTTP \(code)",
                    detail: ids.isEmpty ? "Список моделей пуст" : "Доступно: " + ids.joined(separator: ", ")
                )
            } else if code == 401 {
                probe = ProbeResult(
                    ok: false,
                    title: "401 — клиент не принят",
                    detail: "agentrouter пускает только клиентов из белого списка (codex, claude-code, antigravity, opencode). Обычные запросы отсекаются — нужен мост на сервере."
                )
            } else {
                probe = ProbeResult(ok: false, title: "HTTP \(code)", detail: "Сервер ответил отказом.")
            }
        } catch {
            probe = ProbeResult(
                ok: false,
                title: "Нет соединения",
                detail: AppStore.explain(error)
            )
        }
    }
}

// ── Результат проверки ──────────────────────────────────────
struct ProbeResult {
    let ok: Bool
    let title: String
    let detail: String
}

struct ProbeCard: View {
    let result: ProbeResult

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(result.ok ? Theme.mint : Theme.amber)
                Text(result.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            Text(result.detail)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.bgSoft)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(result.ok ? Theme.mint.opacity(0.3) : Theme.amber.opacity(0.3),
                                      lineWidth: 1)
                )
        )
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
    }
}

struct ModelsResponse: Decodable {
    struct Item: Decodable { let id: String }
    let data: [Item]
}
