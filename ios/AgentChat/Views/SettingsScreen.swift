import SwiftUI
import UIKit

struct SettingsScreen: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var cloud: CloudController
    @Environment(\.dismiss) private var dismiss

    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var model = ""
    @State private var systemPrompt = ""
    @State private var revealKey = false
    @State private var showModels = false
    @State private var probe: ProbeResult?
    @State private var probing = false
    @State private var confirmRemoveToken = false
    @State private var confirmWipe = false
    @State private var rebuilding = false
    @State private var cloudNote: String?
    @State private var showCodespaces = false
    @State private var confirmDeleteAll = false

    /// Значение настройки, которое пишется в store только при изменении.
    /// Прямая привязка к store.settings в SwiftUI перерисовывала весь экран
    /// на каждое событие — это и ощущалось как лаги.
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

    /// Сравнение адресов без путаницы с /v1 на конце.
    private func sameAddress(_ left: String, _ right: String) -> Bool {
        func norm(_ raw: String) -> String {
            var text = raw.trimmingCharacters(in: .whitespaces).trimmedTrailingSlashes
            if text.hasSuffix("/v1") { text.removeLast(3) }
            return text.trimmedTrailingSlashes.lowercased()
        }
        return norm(left) == norm(right)
    }

    /// Что подставлять в Base URL: живой кодспейс важнее того, что введено руками.
    private var addressForCopy: String? {
        if let api = cloud.bridgeAPI { return api }
        let typed = baseURL.trimmingCharacters(in: .whitespaces).trimmedTrailingSlashes
        guard Settings.isValidURL(typed) else { return nil }
        return typed
    }

    /// Адрес одной строкой + «копировать» справа: без захода в поле ввода.
    private func bridgeAddressRow(_ address: String) -> some View {
        HStack(spacing: 8) {
            Text(address.replacingOccurrences(of: "https://", with: ""))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.textDim)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 6)
            Button {
                UIPasteboard.general.string = address
                Haptics.success()
                cloudNote = "Адрес скопирован: \(address)"
            } label: {
                Label("Копировать", systemImage: "doc.on.doc")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)

            if !sameAddress(store.settings.baseURL, address) {
                Button {
                    applyBridgeAddress(address.trimmedTrailingSlashes.replacingOccurrences(of: "/v1", with: ""))
                    cloudNote = "Base URL переключён на мост — запросы пойдут через него."
                } label: {
                    Text("Подставить")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.accent))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                .fill(Color(hex: 0x0A0E15))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                        .strokeBorder(Theme.stroke, lineWidth: 1)
                )
        )
    }

    /// Короткий адрес моста для строки статуса.
    private var bridgeHost: String {
        let host = URL(string: baseURL.trimmingCharacters(in: .whitespaces))?.host ?? baseURL
        return host.replacingOccurrences(of: ".app.github.dev", with: "@gh")
    }

    /// Мост принимает GitHub-токен, ключ шлюза ему не нужен.
    private var isBridgeAddress: Bool {
        let host = URL(string: baseURL.trimmingCharacters(in: .whitespaces))?.host ?? ""
        return host.hasSuffix("app.github.dev") || host.hasSuffix("trycloudflare.com")
    }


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

                        fieldRow("API-ключ", hint: "через мост не нужен — там вход по GitHub") {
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
                                .disabled(store.modelsRefreshing
                                          || (!isBridgeAddress && apiKey.trimmingCharacters(in: .whitespaces).isEmpty))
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

                        Toggle(isOn: binding(\.sendOnEnter)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Отправлять по Enter")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                Text("выключено — Enter переносит строку")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textMute)
                            }
                        }
                        .tint(Theme.accent)

                        Toggle(isOn: binding(\.compactMode)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Компактные сообщения")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                Text("меньше отступов, больше текста на экране")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textMute)
                            }
                        }
                        .tint(Theme.accent)

                        Toggle(isOn: binding(\.showTimestamps)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Время у сообщений")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                Text("показывать, когда пришёл ответ")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textMute)
                            }
                        }
                        .tint(Theme.accent)

                        fieldRow("Размер текста", hint: "\(Int(store.settings.fontSize)) pt") {
                            HStack(spacing: 10) {
                                Text("A").font(.system(size: 12)).foregroundStyle(Theme.textMute)
                                Slider(value: binding(\.fontSize), in: 14...20, step: 1)
                                    .tint(Theme.accent)
                                Text("A").font(.system(size: 19)).foregroundStyle(Theme.textMute)
                            }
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

                    section("Окружение и доступ") {
                        if cloud.isSignedIn {
                            cloudRow(
                                title: "GitHub",
                                value: cloud.login.isEmpty ? "подключён" : cloud.login,
                                icon: "checkmark.seal.fill",
                                tint: Theme.mint
                            )
                        } else {
                            cloudRow(
                                title: "GitHub",
                                value: "не подключён",
                                icon: "person.crop.circle.badge.questionmark",
                                tint: Theme.textMute
                            )
                        }

                        if let codespace = cloud.codespace {
                            cloudRow(
                                title: "Codespace",
                                value: "\(codespace.name.prefix(20))… · \(codespace.stateTitle)",
                                icon: "server.rack",
                                tint: codespace.isRunning ? Theme.mint : Theme.textMute
                            )
                        }

                        // Список всех окружений: видно, что накопилось.
                        // Удалять их иначе пришлось бы через сайт GitHub.
                        if cloud.isSignedIn, !cloud.all.isEmpty {
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) { showCodespaces.toggle() }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: showCodespaces ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 10, weight: .bold))
                                    Text(cloud.all.count > 1
                                         ? "Все окружения · \(cloud.all.count)"
                                         : "Окружения · \(cloud.all.count)")
                                        .font(.system(size: 12.5))
                                    Spacer()
                                    if showCodespaces {
                                        Text("свернуть").font(.system(size: 11)).foregroundStyle(Theme.textMute)
                                    }
                                }
                                .foregroundStyle(Theme.textDim)
                            }
                            .buttonStyle(.plain)

                            if showCodespaces {
                                VStack(spacing: 0) {
                                    ForEach(cloud.all) { item in
                                        codespaceRow(item)
                                        if item.id != cloud.all.last?.id {
                                            Divider().overlay(Theme.stroke)
                                        }
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                                        .fill(Color(hex: 0x0A0E15))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: Theme.R.field, style: .continuous)
                                                .strokeBorder(Theme.stroke, lineWidth: 1)
                                        )
                                )
                                .transition(.opacity.combined(with: .move(edge: .top)))

                                if let error = cloud.lastError {
                                    Text(error)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.rose)
                                        .fixedSize(horizontal: false, vertical: true)
                                }

                                Button {
                                    confirmDeleteAll = true
                                } label: {
                                    Label("Удалить все окружения этого репозитория",
                                          systemImage: "trash.slash")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.rose)
                                }
                                .buttonStyle(.plain)
                                .disabled(cloud.busy)
                            }
                        }

                        // Что реально ответил мост: видно и адрес, и код.
                        if let health = cloud.health {
                            cloudRow(
                                title: "Мост",
                                value: "\(health.shortTitle) · \(bridgeHost)",
                                icon: health.isOK ? "bolt.horizontal.fill" : "exclamationmark.triangle.fill",
                                tint: health.isOK ? Theme.mint : Theme.amber
                            )
                        }

                        // Адрес моста: кнопкой — в буфер, чтобы вставить куда угодно.
                        if let api = addressForCopy {
                            bridgeAddressRow(api)
                        }

                        Button {
                            Task {
                                rebuilding = true
                                cloudNote = nil
                                if let address = await cloud.connect(apiKey: store.settings.apiKey, model: store.settings.model, recreate: true) {
                                    applyBridgeAddress(address)
                                    await cloud.recheck()
                                    cloudNote = cloud.health?.isBridge == true
                                        ? "Окружение создано заново, мост отвечает. Base URL заменён на \(address)."
                                        : "Окружение создано, но мост пока не отвечает: \(cloud.health?.title ?? "нет ответа"). Подожди минуту и нажми «Проверить подключение»."
                                } else if let health = cloud.health {
                                    cloudNote = CloudController.explainHealth(health)
                                }
                                rebuilding = false
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if rebuilding {
                                    ProgressView().tint(Theme.text).scaleEffect(0.8)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 14))
                                }
                                Text(rebuilding ? "Пересоздаю окружение…" : "Пересоздать окружение с нуля")
                                    .font(.system(size: 15, weight: .medium))
                            }
                        }
                        .buttonStyle(GhostButtonStyle())
                        .disabled(rebuilding || !cloud.isSignedIn)

                        Text("Удаляет текущий codespace вместе с файлами внутри и создаёт новый из репозитория. Нужно, если внутри остался старый devcontainer или мост не поднимается.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMute)
                            .fixedSize(horizontal: false, vertical: true)

                        if let cloudNote {
                            HStack(alignment: .top, spacing: 7) {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.accent)
                                Text(cloudNote)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textDim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    section("Данные и доступ") {
                        Button {
                            confirmRemoveToken = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "key.slash")
                                    .font(.system(size: 14))
                                Text("Удалить токен GitHub")
                                    .font(.system(size: 15, weight: .medium))
                                Spacer()
                                if !cloud.isSignedIn {
                                    Text("не задан")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.textMute)
                                }
                            }
                            .foregroundStyle(cloud.isSignedIn ? Theme.rose : Theme.textMute)
                        }
                        .buttonStyle(GhostButtonStyle())
                        .disabled(!cloud.isSignedIn)

                        Text("Токен лежит в Keychain телефона. После удаления codespace останется твоим — зайти в него можно будет только после нового входа.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMute)
                            .fixedSize(horizontal: false, vertical: true)

                        Divider().overlay(Theme.strokeSoft)

                        Button {
                            confirmWipe = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "trash")
                                    .font(.system(size: 13))
                                Text("Стереть все чаты и файлы")
                                    .font(.system(size: 15, weight: .medium))
                            }
                            .foregroundStyle(Theme.rose)
                        }
                        .buttonStyle(GhostButtonStyle())

                        Text("Удаляет историю переписки и вложения с устройства. Ключи и окружение остаются.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textMute)
                            .fixedSize(horizontal: false, vertical: true)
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

                        Button {
                            Task { await cloud.runDiagnostics() }
                        } label: {
                            HStack(spacing: 8) {
                                if cloud.diagnosing {
                                    ProgressView().tint(Theme.text).scaleEffect(0.8)
                                } else {
                                    Image(systemName: "stethoscope")
                                        .font(.system(size: 14))
                                }
                                Text(cloud.diagnosing ? "Спрашиваю мост…" : "Диагностика моста")
                            }
                        }
                        .buttonStyle(GhostButtonStyle())
                        .disabled(cloud.diagnosing)

                        if let diagnostic = cloud.diagnostic {
                            Text(diagnostic)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Theme.textDim)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color(hex: 0x0A0E15))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(Theme.stroke, lineWidth: 1)
                                        )
                                )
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
            .confirmationDialog("Удалить токен GitHub?",
                                isPresented: $confirmRemoveToken, titleVisibility: .visible) {
                Button("Удалить токен", role: .destructive) {
                    cloud.signOut()
                    Haptics.success()
                    cloudNote = "Токен удалён из Keychain. Войти можно заново — по коду или по новому токену."
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Чтобы снова пользоваться codespace, нужно будет войти в GitHub заново.")
            }
            .confirmationDialog("Стереть все чаты?",
                                isPresented: $confirmWipe, titleVisibility: .visible) {
                Button("Стереть всё", role: .destructive) {
                    store.deleteAllChats()
                    Haptics.success()
                    cloudNote = "История и вложения удалены."
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Действие необратимо: переписка и вложенные файлы удалятся с устройства.")
            }
            .confirmationDialog("Удалить все окружения этого репозитория?",
                                isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button("Удалить все", role: .destructive) {
                    Task {
                        cloudNote = "Удаляю окружения…"
                        let count = await cloud.removeAllForRepo()
                        cloudNote = count > 0
                            ? "Удалено окружений: \(count). Теперь можно создать новое."
                            : "Удалять было нечего."
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Файлы внутри окружений пропадут. Чаты и вложения на телефоне останутся.")
            }
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") {
                        store.flushSettings()
                        dismiss()
                    }
                        .foregroundStyle(Theme.textDim)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }
                        .fontWeight(.semibold)
                        .tint(Theme.accent)
                }
            }
        }
        .onDisappear { store.flushSettings() }
        .onAppear {
            baseURL = store.settings.baseURL
            apiKey = store.settings.apiKey
            model = store.settings.model
            systemPrompt = store.settings.systemPrompt
        }
    }

    /// Одно окружение: имя, состояние, кнопка удаления.
    private func codespaceRow(_ item: Codespace) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(item.isRunning ? Theme.mint : Theme.textMute.opacity(0.6))
                .frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(item.id == cloud.codespace?.id ? Theme.text : Theme.textDim)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(item.repository ?? "—") · \(item.stateTitle)")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textMute)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                Task {
                    cloudNote = "Удаляю \(item.name)…"
                    let ok = await cloud.remove(name: item.name)
                    cloudNote = ok ? "Окружение \(item.name) удалено." : (cloud.lastError ?? "Не получилось удалить \(item.name).")
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.rose)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .disabled(cloud.busy)
        }
        .padding(.vertical, 6)
    }

    private func cloudRow(title: String, value: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.text)
            Spacer()
            Text(value)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textMute)
                .lineLimit(1)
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
    /// Мост вернул адрес — сразу подставляем его и в поле, и в живые настройки,
    /// чтобы чат начал ходить по новому адресу, не дожидаясь «Сохранить».
    private func applyBridgeAddress(_ address: String) {
        let full = address.trimmedTrailingSlashes + "/v1"
        baseURL = full
        if store.settings.baseURL != full {
            var next = store.settings
            next.baseURL = full
            store.settings = next
        }
    }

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

        var next = store.settings
        next.baseURL = trimmedBase
        // На мосте ключ не нужен: вход идёт по GitHub-токену. Пустое поле
        // не должно затирать сохранённый ключ — иначе чат уходил в демо.
        let bridge = (URL(string: trimmedBase)?.host ?? "").hasSuffix("app.github.dev")
        if !trimmedKey.isEmpty || !bridge {
            next.apiKey = trimmedKey
        }
        next.model = finalModel
        next.systemPrompt = systemPrompt
        store.settings = next
        Haptics.success()
        dismiss()
    }

    // ── Проверка связи ──────────────────────────────────────
    private func runProbe() async {
        probing = true
        defer { probing = false }

        let base = baseURL.trimmingCharacters(in: .whitespaces).trimmedTrailingSlashes
        // На мосте авторизуемся GitHub-токеном: ключ шлюза живёт внутри codespace.
        let bridgeToken = isBridgeAddress ? Keychain.get("github-token") : ""
        let token = apiKey.trimmingCharacters(in: .whitespaces).isEmpty ? bridgeToken
                                                                        : apiKey.trimmingCharacters(in: .whitespaces)
        guard !token.isEmpty else {
            probe = ProbeResult(
                ok: false,
                title: isBridgeAddress ? "Нужен вход через GitHub" : "Нет ключа",
                detail: isBridgeAddress
                    ? "Мост пускает по GitHub-токену. Войди через GitHub на экране «Окружение» — и повтори проверку."
                    : "Вставь API-ключ agentrouter в поле выше."
            )
            return
        }
        guard let url = URL(string: base + "/models") else {
            probe = ProbeResult(ok: false, title: "Адрес некорректен", detail: "Base URL должен начинаться с https://")
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 25

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let parsed = try? JSONDecoder().decode(ModelsResponse.self, from: data)
            if (200..<300).contains(code) {
                // 200 бывает и от заглушки GitHub: проверяем, что это наш мост.
                guard let parsed, !parsed.isForeignPage else {
                    probe = ProbeResult(
                        ok: false,
                        title: "\(code), но это не мост",
                        detail: "По адресу отвечает что-то другое — обычно заглушка GitHub на пустом порту. Значит, внутри codespace мост не запущен: нажми «Пересоздать окружение с нуля»."
                    )
                    return
                }
                let ids = parsed.data.map(\.id)
                if let warning = parsed.warning { cloudNote = warning }
                let where_ = parsed.source == "gateway" ? "список от agentrouter" : "список от моста"
                probe = ProbeResult(
                    ok: !ids.isEmpty,
                    title: ids.isEmpty ? "Мост жив, но моделей нет · \(code)" : "Связь есть · \(code) · \(where_)",
                    detail: ids.isEmpty
                        ? "Мост отвечает, но не знает ни одной модели. Обычно это значит, что он не получил ключ шлюза: нажми «Пересоздать окружение с нуля» и впиши ключ agentrouter в поле выше."
                        : "Доступно: " + ids.joined(separator: ", ")
                )
            } else if code == 401 {
                // Мост объясняет причину сам: берём его текст, а не выдумываем свой.
                let said = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error?.message
                probe = ProbeResult(
                    ok: false,
                    title: "401 — мост не пустил",
                    detail: said ?? "Токен не подошёл. Войди через GitHub под владельцем окружения и повтори."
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
    /// «gateway» или «bridge» — откуда пришёл список.
    let source: String?
    /// Текст предупреждения от моста, если шлюз не дал список.
    let warning: String?

    /// 200, но JSON не наш: так отвечает заглушка GitHub на пустом порту.
    var isForeignPage: Bool { source == nil && warning == nil && data.isEmpty }
}

/// Ответ моста на отказ: `{ error: { message, code } }`.
struct ErrorEnvelope: Decodable {
    struct Inner: Decodable {
        let message: String?
        let code: String?
    }
    let error: Inner?
}
