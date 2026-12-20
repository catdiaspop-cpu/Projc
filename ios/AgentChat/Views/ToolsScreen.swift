import SwiftUI

// ─────────────────────────────────────────────────────────────
//  «Возможности»: встроенные и свои инструменты, модель
//  суб-агентов, глубина работы и Python-консоль.
// ─────────────────────────────────────────────────────────────

struct ToolsScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var showModels = false
    @State private var showConsole = false

    private struct Builtin: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let detail: String
        let tint: Color
    }

    private let builtins: [Builtin] = [
        .init(icon: "folder.fill", title: "Файлы проекта",
              detail: "создать, прочитать, переписать, переименовать, удалить", tint: Theme.mint),
        .init(icon: "magnifyingglass", title: "Поиск по проекту",
              detail: "находит строку во всех файлах и показывает номер строки", tint: Theme.accent),
        .init(icon: "square.and.pencil", title: "Точечные правки",
              detail: "replace меняет только нужный фрагмент", tint: Theme.accent),
        .init(icon: "arrow.triangle.branch", title: "GitHub",
              detail: "репозитории, файлы=коммиты, Actions: запуск, перезапуск, разбор падений, issues, PR", tint: Theme.accent),
        .init(icon: "globe", title: "Веб-поиск DuckDuckGo",
              detail: "новости, факты, документация — мгновенно и без ключа", tint: Theme.mint),
        .init(icon: "doc.text.magnifyingglass", title: "Чтение страниц",
              detail: "web_fetch скачивает страницу и отдаёт чистый текст", tint: Theme.mint),
        .init(icon: "terminal", title: "Мини-ОС и JS",
              detail: "shell-команды по проекту и мгновенный JavaScript без движка", tint: Theme.amber),
        .init(icon: "terminal.fill", title: "Python-консоль",
              detail: "считает, парсит, проверяет данные; код возвращает stdout", tint: Theme.amber),
        .init(icon: "puzzlepiece.extension.fill", title: "Свои инструменты",
              detail: "агент создаёт инструмент на Python и вызывает его по имени", tint: Theme.accent2),
        .init(icon: "person.2.fill", title: "Суб-агенты",
              detail: "отдельный исполнитель читает файлы и возвращает выжимку", tint: Theme.accent2),
        .init(icon: "chart.pie", title: "Статистика",
              detail: "сколько файлов и сколько места занимает проект", tint: Theme.amber),
        .init(icon: "play.rectangle.fill", title: "Превью",
              detail: "index.html открывается сразу, со стилями и скриптами", tint: Theme.rose),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    builtinsCard
                    pythonCard
                    customToolsCard
                    subagentCard
                    depthCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(AppBackground().ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { store.flushSettings(); dismiss() }
                        .fontWeight(.semibold)
                        .tint(Theme.accent)
                }
            }
            .sheet(isPresented: $showConsole) {
                ConsoleScreen().environmentObject(store)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Возможности")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Theme.text)
            Text("Агент сам читает проект, правит файлы, запускает Python и учится новым инструментам. Всё на устройстве.")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    private var builtinsCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(builtins.enumerated()), id: \.element.id) { index, tool in
                HStack(alignment: .top, spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(tool.tint.opacity(0.14))
                            .frame(width: 32, height: 32)
                        Image(systemName: tool.icon)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(tool.tint)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.title)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Text(tool.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textMute)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.mint.opacity(0.8))
                        .padding(.top, 3)
                }
                .padding(.vertical, 10)

                if index < builtins.count - 1 {
                    Divider().overlay(Theme.strokeSoft).padding(.leading, 43)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(card)
    }

    // ── Python ──────────────────────────────────────────────
    private var pythonCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.amber)
                Text("Python-консоль")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                engineBadge
            }

            Text("Код выполняется на устройстве (Pyodide в WebView). Движок скачивается один раз, потом работает без сети.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    store.console = []
                    Task { await store.python.ensureEngine() }
                } label: {
                    Label("Установить движок", systemImage: "arrow.down.circle")
                }
                .buttonStyle(GhostButtonStyle())
                .disabled(store.python.loading)

                Button {
                    Haptics.tap()
                    showConsole = true
                } label: {
                    Label("Открыть консоль", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(PrimaryButtonStyle())
            }

            if store.python.loading {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: store.python.loadProgress)
                        .tint(Theme.accent)
                    HStack {
                        Text(store.python.loadStage.isEmpty ? "загружаю…" : store.python.loadStage)
                        Spacer()
                        Text("\(store.python.loadSeconds) c")
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.textMute)
                }
            }

            if let error = store.python.lastError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.rose)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(card)
    }

    private var engineBadge: some View {
        let ready = store.python.ready
        let loading = store.python.loading
        return HStack(spacing: 5) {
            Circle()
                .fill(ready ? Theme.mint : (loading ? Theme.amber : Theme.textMute))
                .frame(width: 6, height: 6)
            Text(ready ? "готов" : (loading ? "загружается…" : "не установлен"))
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textMute)
        }
    }

    // ── Свои инструменты ────────────────────────────────────
    private var customToolsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.accent2)
                Text("Свои инструменты")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text("\(store.customTools.count)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Theme.textMute)
            }

            Text("Протокол AgentChat Tools v2: define_tool с runtime python | js | shell | http, или файл .agentchat/tools.json в проекте — инструменты подхватятся сами.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)

            if store.customTools.isEmpty {
                Text("Пока пусто. Попроси агента: «сделай инструмент word_count, который считает слова» — и он появится здесь.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textMute)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(store.customTools) { tool in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tool.name)
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.text)
                            Text(tool.description)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.textMute)
                                .lineLimit(2)
                            Text(tool.runtime + (tool.params.isEmpty ? "" : " · args: " + tool.params.joined(separator: ", ")))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Theme.accent2.opacity(0.9))
                        }
                        Spacer()
                        Button {
                            Haptics.tap()
                            withAnimation(.easeOut(duration: 0.2)) { store.deleteCustomTool(tool) }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textMute)
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Theme.bgSoft)
                    )
                }
            }
        }
        .padding(14)
        .background(card)
    }

    // ── Модель суб-агентов ──────────────────────────────────
    private var subagentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "person.2.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.accent2)
                Text("Модель суб-агентов")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                if !store.settings.subagentModel.isEmpty {
                    Button("сбросить") {
                        var next = store.settings
                        next.subagentModel = ""
                        store.settings = next
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMute)
                }
            }

            Text("Суб-агент получает узкую задачу и свою модель — удобно взять быструю и дешёвую, пока основной агент думает большой.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                withAnimation(.easeOut(duration: 0.18)) { showModels.toggle() }
            } label: {
                HStack {
                    Text(store.settings.subagentModel.isEmpty
                         ? "как основная · \(store.settings.model)"
                         : store.settings.subagentModel)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Theme.textMute)
                        .rotationEffect(.degrees(showModels ? 180 : 0))
                }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.bgSoft)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)

            if showModels {
                VStack(spacing: 1) {
                    modelRow("как основная · \(store.settings.model)", value: "")
                    ForEach(store.models, id: \.self) { id in
                        modelRow(id, value: id)
                    }
                }
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.bgSoft)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .background(card)
    }

    private func modelRow(_ title: String, value: String) -> some View {
        let active = store.settings.subagentModel == value
        return Button {
            Haptics.tap()
            var next = store.settings
            next.subagentModel = value
            store.settings = next
            withAnimation(.easeOut(duration: 0.16)) { showModels = false }
        } label: {
            HStack {
                Text(title)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(active ? Theme.accent : Theme.textDim)
                    .lineLimit(1)
                Spacer()
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? Theme.panelHigh : .clear)
            )
        }
        .buttonStyle(.plain)
    }

    // ── Глубина работы ──────────────────────────────────────
    private var depthCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Глубина работы")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text("\(store.settings.maxRounds) шагов")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.textMute)
            }
            Slider(value: roundsBinding, in: 4...40, step: 2)
                .tint(Theme.accent)
            Text("Сколько кругов «подумал → сделал» агент может пройти за один запрос. Больше — длиннее задачи, но и дольше ожидание.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(card)
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
            .fill(Theme.panel)
            .overlay(
                RoundedRectangle(cornerRadius: Theme.R.card, style: .continuous)
                    .strokeBorder(Theme.strokeSoft, lineWidth: 1)
            )
    }

    private var roundsBinding: Binding<Double> {
        Binding(
            get: { Double(store.settings.maxRounds) },
            set: { value in
                var next = store.settings
                next.maxRounds = Int(value)
                store.settings = next
            }
        )
    }
}

// ── Python-консоль ──────────────────────────────────────────
/// Ручной запуск кода и история: видно, что именно делал агент.
struct ConsoleScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var code = "ls"
    @State private var running = false

    private var placeholder: String {
        switch store.consoleLang {
        case .shell: return "ls\ncat index.html\npython print(2+2)\nnode console.log(1+1)"
        case .python: return "print('Привет из Python!')"
        case .js: return "console.log('Привет из JS!')"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(AppStore.ConsoleLang.allCases, id: \.self) { lang in
                        let active = store.consoleLang == lang
                        Button {
                            Haptics.tap()
                            withAnimation(.easeOut(duration: 0.16)) {
                                store.consoleLang = lang
                                code = placeholder
                            }
                        } label: {
                            Text(lang.rawValue)
                                .font(.system(size: 12.5, weight: active ? .semibold : .regular, design: .monospaced))
                                .foregroundStyle(active ? .white : Theme.textDim)
                                .padding(.horizontal, 14)
                                .frame(height: 30)
                                .background(
                                    Capsule().fill(active ? Theme.accent : Theme.panel)
                                )
                                .overlay(Capsule().strokeBorder(Theme.strokeSoft, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Text(store.consoleLang == .shell ? "команды ОС" : (store.consoleLang == .python ? "Pyodide" : "JavaScriptCore"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.textMute)
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(store.console.reversed()) { entry in
                            entryView(entry)
                        }
                        if store.console.isEmpty {
                            Text(store.consoleLang == .shell ? "Пусто. Введи команду: ls, cat, grep, python …" : "Пусто. Напиши код ниже или попроси агента посчитать что-нибудь.")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.textMute)
                                .padding(.top, 30)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(14)
                }

                VStack(spacing: 8) {
                    TextEditor(text: $code)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.text)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .frame(height: 120)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Theme.panel)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                                )
                        )
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)

                    Button {
                        Task { await run() }
                    } label: {
                        HStack(spacing: 7) {
                            if running {
                                ProgressView().tint(.white).scaleEffect(0.8)
                            } else {
                                Image(systemName: "play.fill").font(.system(size: 12))
                            }
                            Text(running ? "Выполняю…" : "Выполнить")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(enabled: !running))
                    .disabled(running)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }
            .background(AppBackground().ignoresSafeArea())
            .navigationTitle(store.consoleLang == .shell ? "Терминал" : (store.consoleLang == .python ? "Python" : "JavaScript"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }.foregroundStyle(Theme.textDim)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Очистить") { store.console = [] }.foregroundStyle(Theme.textDim)
                }
            }
        }
    }

    private func entryView(_ entry: ConsoleEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.code.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.textDim)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: entry.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(entry.ok ? Theme.mint : Theme.amber)
                    .padding(.top, 2)
                Text(entry.output)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(entry.ok ? Theme.text : Theme.rose)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.panel)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.strokeSoft, lineWidth: 1)
                )
        )
    }

    private func run() async {
        running = true
        defer { running = false }
        _ = await store.runConsole(code)
    }
}
