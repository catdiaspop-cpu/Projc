import Foundation
import SwiftUI

// ─────────────────────────────────────────────────────────────
//  Один поток состояния: настройки, чаты, стриминг, агент.
//
//  Порядок в send() важен: сначала сообщение пользователя и пузырь
//  ответа появляются на экране, потом уже идёт сеть. Раньше между
//  нажатием и первым словом была пауза — экран ждал, пока закончатся
//  все приготовления. Теперь интерфейс обновляется в тот же кадр.
// ─────────────────────────────────────────────────────────────

@MainActor
final class AppStore: ObservableObject {

    // ── Публичное состояние ──────────────────────────────────
    @Published var settings: Settings { didSet { persistSettings() } }
    @Published var chats: [Chat] = []
    @Published var activeChatID: UUID?
    /// Чаты, в которых прямо сейчас идёт генерация. Генерация больше
    /// не одна на приложение: можно отправить запрос, уйти в другой
    /// чат и отправить там свой — задачи живут по id чата.
    @Published var generatingChatIDs: Set<UUID> = []
    private var generationTasks: [UUID: Task<Void, Never>] = [:]

    /// Идёт ли генерация в ОТКРЫТОМ чате (для UI).
    var isStreaming: Bool {
        guard let id = activeChatID else { return false }
        return generatingChatIDs.contains(id)
    }

    func isGenerating(_ chatID: UUID) -> Bool { generatingChatIDs.contains(chatID) }
    @Published var errorText: String?
    @Published var demoMode = false
    @Published var models: [String] = KnownModels.fallback
    @Published var modelsRefreshing = false
    @Published var streamingSeconds = 0
    /// Что агент делает прямо сейчас — показываем в шапке чата.
    @Published var agentActivity: String?
    /// Приблизительный расход токенов за сессию: запросы и ответы.
    @Published var tokensIn = 0
    @Published var tokensOut = 0
    /// Инструменты, которые агент (или пользователь) сделал сам.
    @Published var customTools: [CustomTool] = []
    /// История python-консоли: что запускали и что вышло.
    @Published var console: [ConsoleEntry] = []
    /// Движок Python внутри WKWebView (Pyodide).
    let python = PythonBridge.shared

    /// GitHub PAT (Keychain) и готовый клиент под него.
    @Published var githubToken: String = ""
    var github: GitHubService {
        GitHubService(token: githubToken, defaultRepo: settings.githubRepo)
    }
    func saveGitHub(token: String, repo: String) {
        githubToken = token.trimmingCharacters(in: .whitespaces)
        Keychain.set(githubToken, for: Keys.githubAccount)
        var next = settings
        next.githubRepo = repo.trimmingCharacters(in: .whitespaces)
        settings = next
        flushSettings()
    }
    /// Последние символы сырого ответа шлюза — для честной ошибки.
    private var lastRawSnippet: String?
    /// Сколько секунд занял последний ответ — для плашки «think».
    var lastThinkSeconds = 0

    // ── Служебное ────────────────────────────────────────────
    private(set) var lastFailedPrompt: String?
    private var persistTask: Task<Void, Never>?
    private var lastPersisted: Settings?

    private enum Keys {
        static let chats = "agentchat.chats.v2"
        static let active = "agentchat.active.v2"
        static let cfg = "agentchat.settings.v2"
        static let keychainAccount = "agentrouter-key"
        static let githubAccount = "github-token"
        static let tools = "agentchat.tools.v1"
        static let modelsCache = "agentchat.models.cache.v1"
    }

    init() {
        var loaded = Settings()
        if let data = UserDefaults.standard.data(forKey: Keys.cfg),
           let decoded = try? JSONDecoder().decode(Settings.self, from: data) {
            loaded = decoded
        }
        loaded.apiKey = Keychain.get(Keys.keychainAccount)
        self.settings = loaded
        self.githubToken = Keychain.get(Keys.githubAccount)
        self.lastPersisted = loaded

        if let data = UserDefaults.standard.data(forKey: Keys.chats),
           let decoded = try? JSONDecoder().decode([Chat].self, from: data) {
            chats = decoded
        }
        if let raw = UserDefaults.standard.string(forKey: Keys.active),
           let id = UUID(uuidString: raw) {
            activeChatID = id
        }
        if chats.isEmpty { _ = newChat(mode: .chat) }
        if activeChatID == nil { activeChatID = chats.first?.id }

        if let data = UserDefaults.standard.data(forKey: Keys.tools),
           let decoded = try? JSONDecoder().decode([CustomTool].self, from: data) {
            customTools = decoded
        }
        if let provider = loaded.providers.first(where: { $0.id == loaded.activeProviderID }),
           !provider.models.isEmpty {
            models = provider.models
        }
        if loaded.isConfigured {
            Task { await refreshModels() }
        }
    }

    // ── Текущий чат ──────────────────────────────────────────
    var activeChat: Chat? {
        guard let id = activeChatID else { return nil }
        return chats.first { $0.id == id }
    }

    var messages: [ChatMessage] { activeChat?.messages ?? [] }
    var activeIndex: Int? {
        guard let id = activeChatID else { return nil }
        return chats.firstIndex { $0.id == id }
    }
    var isAgentChat: Bool { activeChat?.isAgent ?? false }

    // ── Чаты ─────────────────────────────────────────────────
    @discardableResult
    func newChat(mode: Chat.Mode) -> UUID {
        var chat = Chat()
        chat.mode = mode
        if mode == .agent {
            let name = "proj-\(Int(Date().timeIntervalSince1970))-\(Int.random(in: 100...999))"
            chat.workspaceID = name
            WorkspaceService.ensure(name)
        }
        chats.insert(chat, at: 0)
        activeChatID = chat.id
        persistChats()
        return chat.id
    }

    func select(_ id: UUID) { activeChatID = id; persistChats() }

    func delete(_ id: UUID) {
        generationTasks[id]?.cancel()
        generationTasks[id] = nil
        generatingChatIDs.remove(id)
        if let chat = chats.first(where: { $0.id == id }) {
            for m in chat.messages { m.attachments.forEach(AttachmentStore.delete) }
            if let workspace = chat.workspaceID { WorkspaceService.deleteWorkspace(workspace) }
        }
        chats.removeAll { $0.id == id }
        if activeChatID == id { activeChatID = chats.first?.id }
        if chats.isEmpty { _ = newChat(mode: .chat) }
        persistChats()
    }

    func renameActive(title: String) {
        guard let i = activeIndex else { return }
        chats[i].title = title
        persistChats()
    }

    func deleteAllChats() {
        for chat in chats {
            for message in chat.messages { message.attachments.forEach(AttachmentStore.delete) }
            if let workspace = chat.workspaceID { WorkspaceService.deleteWorkspace(workspace) }
        }
        chats.removeAll()
        _ = newChat(mode: .chat)
        persistChats()
    }

    func clearActive() {
        guard let i = activeIndex else { return }
        for m in chats[i].messages { m.attachments.forEach(AttachmentStore.delete) }
        if let workspace = chats[i].workspaceID {
            WorkspaceService.deleteWorkspace(workspace)
            WorkspaceService.ensure(workspace)
        }
        chats[i].messages.removeAll()
        chats[i].title = ""
        persistChats()
    }

    /// Переключить режим у текущего чата. Агентскому сразу создаём папку.
    func setMode(_ mode: Chat.Mode) {
        guard let i = activeIndex, chats[i].mode != mode else { return }
        chats[i].mode = mode
        if mode == .agent, chats[i].workspaceID == nil {
            let name = "proj-\(Int(Date().timeIntervalSince1970))"
            chats[i].workspaceID = name
            WorkspaceService.ensure(name)
        }
        persistChats()
    }

    // ── Отправка ─────────────────────────────────────────────
    func send(_ text: String, attachments: [Attachment] = [], isRetry: Bool = false) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // блокировка только внутри этого чата: в другом можно отправлять
        guard !trimmed.isEmpty || !attachments.isEmpty, !isStreaming else { return }
        guard settings.isConfigured || demoMode else {
            errorText = "Сначала впиши ключ в настройках"
            Haptics.error()
            return
        }
        guard let index = activeIndex else { return }

        // 1. сразу показываем на экране — без ожиданий
        if !isRetry {
            chats[index].messages.append(
                ChatMessage(role: .user, text: trimmed, attachments: attachments)
            )
        }
        if chats[index].title.isEmpty {
            let base = trimmed.isEmpty ? (attachments.first?.name ?? "Вложение") : trimmed
            chats[index].title = String(base.prefix(40)).replacingOccurrences(of: "\n", with: " ")
        }
        let reply = ChatMessage(role: .assistant, text: "", model: settings.model)
        chats[index].messages.append(reply)
        chats[index].lastActivity = Date()
        let chatID = chats[index].id
        let position = (chatID, reply.id)
        persistChats()

        // 2. и только потом сеть. Задача привязана к чату, а не к экрану:
        // можно уйти в другой чат — эта генерация дойдёт в фоне.
        Haptics.send()
        generatingChatIDs.insert(chatID)
        streamingSeconds = 0
        errorText = nil
        lastFailedPrompt = nil
        agentActivity = nil

        generationTasks[chatID] = Task { [weak self] in
            guard let self else { return }
            defer {
                self.generatingChatIDs.remove(chatID)
                self.generationTasks[chatID] = nil
            }
            let ticker = Task { @MainActor in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { break }
                    self.streamingSeconds += 1
                }
            }
            defer { ticker.cancel() }
            do {
                try await self.run(replyAt: position, prompt: trimmed)
            } catch is CancellationError {
                self.appendSuffix("\n\n_остановлено_", at: position)
            } catch {
                let message = Self.explain(error)
                self.patch(at: position) { msg in
                    msg.text = message
                    msg.isError = true
                }
                if self.activeChatID == chatID {
                    self.errorText = Self.shortReason(error)
                    self.lastFailedPrompt = trimmed
                }
                Haptics.error()
            }
            if self.lastFailedPrompt == nil && !Task.isCancelled { Haptics.success() }
            if self.activeChatID == chatID { self.agentActivity = nil }
            self.persistChats()
        }
    }

    /// Каталог инструментов быстрого чата: ключ → имена для шлюза.
    static let quickToolCatalog: [(key: String, title: String, icon: String, tools: [String])] = [
        ("web_search", "Веб-поиск", "globe", ["web_search"]),
        ("web_fetch", "Чтение страниц", "doc.text.magnifyingglass", ["web_fetch"]),
        ("python", "Python", "terminal.fill", ["python"]),
        ("js", "JavaScript", "chevron.left.forwardslash.chevron.right", ["js"]),
        ("shell", "Оболочка и файлы", "terminal", ["shell", "list", "read", "write", "replace", "append", "create", "delete", "move", "search", "stats"]),
        ("github", "GitHub", "arrow.triangle.branch",
         ["gh_me", "gh_repos", "gh_repo", "gh_list", "gh_read", "gh_write", "gh_delete", "gh_branches",
          "gh_commits", "gh_workflows", "gh_runs", "gh_run", "gh_rerun", "gh_rerun_failed", "gh_failures",
          "gh_issues", "gh_issue", "gh_prs"]),
        ("delegate", "Суб-агенты", "person.2.fill", ["delegate"]),
    ]

    /// Имена инструментов, разрешённых быстрому чату (nil — режим агента, всё можно).
    var quickAllowedTools: Set<String>? {
        guard !settings.quickTools.isEmpty else { return nil }
        var out = Set<String>()
        for entry in Self.quickToolCatalog where settings.quickTools.contains(entry.key) {
            out.formUnion(entry.tools)
        }
        return out
    }

    private func run(replyAt position: (UUID, UUID), prompt: String) async throws {
        let chat = chats.first { $0.id == position.0 }
        if chat?.isAgent == true {
            try await runAgent(replyAt: position, prompt: prompt)
        } else if let allowed = quickAllowedTools {
            // быстрый чат с выбранными инструментами: тот же цикл,
            // но только разрешённые инструменты и свой воркспейс
            if let ci = chats.firstIndex(where: { $0.id == position.0 }), chats[ci].workspaceID == nil {
                let name = "quick-\(Int(Date().timeIntervalSince1970))-\(Int.random(in: 100...999))"
                chats[ci].workspaceID = name
                WorkspaceService.ensure(name)
                persistChats()
            }
            try await runAgent(replyAt: position, prompt: prompt, allowedTools: allowed)
        } else {
            try await streamReply(replyAt: position)
        }
    }

    func stop() {
        guard let id = activeChatID else { return }
        generationTasks[id]?.cancel()
        agentActivity = nil
        Haptics.tap()
    }

    func regenerate() {
        guard !isStreaming, let i = activeIndex else { return }
        let msgs = chats[i].messages
        guard let lastUser = msgs.last(where: { $0.role == .user }) else { return }
        if let cut = chats[i].messages.lastIndex(where: { $0.role == .user }) {
            chats[i].messages.removeSubrange((cut + 1)..<chats[i].messages.count)
        }
        persistChats()
        send(lastUser.text, isRetry: true)
    }

    func retryLast() {
        guard let prompt = lastFailedPrompt, !isStreaming else { return }
        discardLastAssistant()
        lastFailedPrompt = nil
        errorText = nil
        send(prompt, isRetry: true)
    }

    private func discardLastAssistant() {
        guard let i = activeIndex, let last = chats[i].messages.last, last.role == .assistant else { return }
        chats[i].messages.removeLast()
    }

    // ── Провайдеры ───────────────────────────────────────────
    /// Всё берём из активного провайдера; поля baseURL/apiKey/model
    /// в Settings остаются для совместимости и синхронизируются.
    var activeProvider: Provider? {
        settings.providers.first { $0.id == settings.activeProviderID } ?? settings.providers.first
    }

    func selectProvider(_ id: String) {
        guard let provider = settings.providers.first(where: { $0.id == id }) else { return }
        var next = settings
        next.activeProviderID = id
        next.baseURL = provider.baseURL
        next.apiKey = provider.apiKey
        next.model = provider.model
        settings = next
        models = provider.models.isEmpty ? KnownModels.fallback : provider.models
    }

    func updateProvider(_ provider: Provider) {
        var next = settings
        if let i = next.providers.firstIndex(where: { $0.id == provider.id }) {
            next.providers[i] = provider
        } else {
            next.providers.append(provider)
        }
        if next.activeProviderID == provider.id {
            next.baseURL = provider.baseURL
            next.apiKey = provider.apiKey
            next.model = provider.model
        }
        settings = next
    }

    func addProvider() {
        var next = settings
        let id = UUID().uuidString
        next.providers.append(Provider(id: id, name: "Новый провайдер", baseURL: "https://", model: ""))
        next.activeProviderID = id
        settings = next
        persistProviderModels()
    }

    func deleteProvider(_ id: String) {
        var next = settings
        guard next.providers.count > 1 else { return }
        next.providers.removeAll { $0.id == id }
        if next.activeProviderID == id, let first = next.providers.first {
            next.activeProviderID = first.id
            next.baseURL = first.baseURL
            next.apiKey = first.apiKey
            next.model = first.model
        }
        settings = next
        persistProviderModels()
    }

    /// Запомнить список моделей провайдера, чтобы не спрашивать каждый раз.
    private func persistProviderModels() {
        if let data = try? JSONEncoder().encode(settings.providers) {
            UserDefaults.standard.set(data, forKey: Keys.modelsCache)
        }
    }

    // ── Уровни рассуждения: спрашиваем у провайдера ─────────
    /// Что провайдер сообщил про рассуждение выбранной модели.
    @Published var reasoningLevels: [String] = []
    /// Откуда взяли уровни (для подписи в настройках).
    @Published var reasoningSource: String = ""
    @Published var reasoningLoading = false
    /// Кэш уровней: переживает перезапуск (UserDefaults), ключ — адрес+модель.
    private var reasoningCache: [String: [String]] {
        get { (try? JSONDecoder().decode([String: [String]].self,
              from: UserDefaults.standard.data(forKey: "agentchat.reasoning.cache.v1") ?? Data())) ?? [:] }
        set { if let data = try? JSONEncoder().encode(newValue) {
            UserDefaults.standard.set(data, forKey: "agentchat.reasoning.cache.v1") } }
    }

    /// Провайдер не всегда пишет про reasoning в метаданных, но сам факт
    /// reasoning_content в ответе — это тоже сообщение от провайдера.
    /// Учимся по факту и запоминаем: уровни появляются без ручных настроек.
    func noteReasoningObserved(model: String) {
        let key = settings.baseURL + "|" + model
        if reasoningCache[key] == nil {
            var cache = reasoningCache
            cache[key] = ["low", "medium", "high"]
            reasoningCache = cache
        }
        if settings.model == model, reasoningLevels.isEmpty {
            reasoningLevels = ["low", "medium", "high"]
            reasoningSource = "провайдер вернул reasoning в ответе этой модели"
        }
    }

    /// Подтянуть доступные уровни рассуждения именно этой модели:
    /// GET /models/{id}, а если шлюз так не умеет — запись в /models.
    /// Уровни не выдумываем: что провайдер отдал, то и показываем.
    func refreshReasoningLevels() async {
        let model = settings.model.trimmingCharacters(in: .whitespaces)
        guard !model.isEmpty, settings.isConfigured else {
            reasoningLevels = []; reasoningSource = ""; return
        }
        let cacheKey = settings.baseURL + "|" + model
        if let cached = reasoningCache[cacheKey] {
            reasoningLevels = cached
            reasoningSource = "от провайдера (кэш)"
            return
        }
        reasoningLoading = true
        defer { reasoningLoading = false }

        let base = settings.baseURL.trimmedTrailingSlashes
        // 1) карточка модели
        if let json = await fetchJSON(base + "/models/" + model),
           let levels = Self.extractReasoningLevels(json, model: model) {
            reasoningCache[cacheKey] = levels
            reasoningLevels = levels
            reasoningSource = "от провайдера · /models/\(model)"
            return
        }
        // 2) запись в общем списке моделей
        if let json = await fetchJSON(base + "/models"),
           let levels = Self.extractReasoningLevels(json, model: model) {
            reasoningCache[cacheKey] = levels
            reasoningLevels = levels
            reasoningSource = "от провайдера · список моделей"
            return
        }
        if let learned = reasoningCache[cacheKey] {
            reasoningLevels = learned
            reasoningSource = "выучено по ответам провайдера"
            return
        }
        reasoningLevels = []
        reasoningSource = "провайдер пока не сообщал: ни в метаданных, ни reasoning в ответах"
        // выбранный уровень недоступен — возвращаемся в «авто»
        if !settings.reasoningEffort.isEmpty {
            var next = settings; next.reasoningEffort = ""; settings = next
        }
    }

    private func fetchJSON(_ urlString: String) async -> Any? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer " + settings.apiKey.trimmingCharacters(in: .whitespaces),
                         forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// Достаём уровни из любого ответа провайдера: явный список
    /// (reasoning_efforts / efforts / levels) или флаг supported_parameters.
    static func extractReasoningLevels(_ json: Any, model: String) -> [String]? {
        // находим словарь самой модели, если это список
        var root: Any = json
        if let dict = json as? [String: Any], let data = dict["data"] as? [[String: Any]] {
            if let entry = data.first(where: { ($0["id"] as? String) == model }) {
                root = entry
            } else {
                return nil
            }
        }
        var explicit: [String]?
        var supportsReasoning = false
        func walk(_ value: Any, depth: Int) {
            guard depth < 6 else { return }
            if let dict = value as? [String: Any] {
                for (key, v) in dict {
                    let k = key.lowercased()
                    if ["reasoning_efforts", "reasoning_levels", "efforts", "effort_levels"].contains(k),
                       let list = v as? [String], !list.isEmpty {
                        explicit = list.map { $0.lowercased() }
                    }
                    if k == "supported_parameters" || k == "features" || k == "capabilities",
                       let list = v as? [String],
                       list.contains(where: { let l = $0.lowercased(); return l.contains("reasoning") || l.contains("thinking") }) {
                        supportsReasoning = true
                    }
                    if let dict = v as? [String: Any], k == "capabilities" || k == "features" {
                        for (subKey, subValue) in dict {
                            let sk = subKey.lowercased()
                            if (sk.contains("reasoning") || sk.contains("thinking")),
                               (subValue as? Bool) == true || subValue is [String: Any] || subValue is String {
                                supportsReasoning = true
                            }
                        }
                    }
                    if k.contains("reasoning") || k.contains("thinking") || k.contains("supports_reasoning") {
                        if v is [String: Any] || (v as? Bool) == true || v is String {
                            supportsReasoning = true
                        }
                    }
                    walk(v, depth: depth + 1)
                }
            } else if let list = value as? [Any] {
                for item in list { walk(item, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        if let explicit { return explicit }
        // провайдер подтвердил поддержку, но список не отдал —
        // стандартная тройка протокола OpenAI
        if supportsReasoning { return ["low", "medium", "high"] }
        return nil
    }

    /// Текущий reasoning_effort для запроса (nil — не отправляем поле).
    var activeReasoningEffort: String? {
        let value = settings.reasoningEffort.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    // ── Список моделей ───────────────────────────────────────
    func refreshModels(base: String? = nil, key: String? = nil, force: Bool = false) async {
        guard !modelsRefreshing else { return }
        let cached = activeProvider?.models ?? []
        let cachedAt = activeProvider?.modelsAt
        // список уже есть и он свежий — не тратим запрос
        if !force, base == nil, key == nil, !cached.isEmpty,
           let cachedAt, Date().timeIntervalSince(cachedAt) < 6 * 3600 {
            models = cached
            return
        }
        modelsRefreshing = true
        defer { modelsRefreshing = false }

        let useBase = (base ?? settings.baseURL).trimmedTrailingSlashes
        let useKey = (key ?? settings.apiKey).trimmingCharacters(in: .whitespaces)
        guard !useKey.isEmpty, let url = URL(string: useBase + "/models") else {
            errorText = "Нужны адрес и ключ"
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer " + useKey, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                errorText = "Модели: HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"
                return
            }
            let ids = (try? JSONDecoder().decode(ModelsResponse.self, from: data))?.data.map(\.id) ?? []
            if !ids.isEmpty {
                let sorted = ids.sorted()
                models = sorted
                var provider = activeProvider ?? Provider(name: settings.host, baseURL: settings.baseURL)
                provider.models = sorted
                provider.modelsAt = Date()
                updateProvider(provider)
                persistProviderModels()
            }
        } catch {
            errorText = Self.shortReason(error)
        }
    }

    // ── Обычный чат ──────────────────────────────────────────
    private func streamReply(replyAt position: (UUID, UUID)) async throws {
        if demoMode || !settings.isConfigured {
            self.patch(at: position) { $0.isDemo = true }
            let sample = Demo.text()
            var shown = ""
            for chunk in sample.chunked(into: 3) {
                try Task.checkCancellation()
                try await Task.sleep(nanoseconds: 26_000_000)
                shown += chunk
                self.patch(at: position) { $0.text = shown }
            }
            return
        }

        var payload = OpenAIRequest(
            model: settings.model,
            messages: requestMessages(systemExtra: nil, chatID: position.0),
            stream: true,
            temperature: settings.temperature
        )
        payload.reasoning_effort = activeReasoningEffort
        let request = try buildRequest(payload)
        tokensIn += Self.approxTokens(payload.messages.map { message in
            if case .plain(let t) = message.content { return t }
            return ""
        }.joined(separator: " "))

        let started = Date()
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.status(http.statusCode, await FailureBody.message(bytes))
        }

        // Шлюз иногда игнорирует stream:true и отдаёт один JSON целиком —
        // ловим это и печатаем сразу, вместо пустого пузыря.
        var buffer = ""
        var collected = ""
        var sawSSE = false
        var sawThink = false
        for try await line in bytes.lines {
            try Task.checkCancellation()
            buffer += line + "\n"
            if line.hasPrefix("data:") { sawSSE = true }
            guard line.hasPrefix("data:") else { continue }
            let chunkText = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if chunkText.isEmpty || chunkText == "[DONE]" { continue }
            let parsed = Self.digReply(Self.jsonValue(chunkText) as Any)
            if !parsed.think.isEmpty {
                sawThink = true
                let think = parsed.think
                self.patch(at: position) { msg in
                    msg.thinking += think
                    msg.thinkSeconds = max(1, Int(Date().timeIntervalSince(started).rounded()))
                }
            }
            if !parsed.text.isEmpty, parsed.text != parsed.think {
                collected += parsed.text
                self.patch(at: position) { $0.text = collected }
            }
        }

        if !sawSSE {
            let whole = Self.readReply(Data(buffer.utf8)).text
            if !whole.isEmpty {
                collected = whole
                self.patch(at: position) { $0.text = whole }
            }
        }

        if sawThink { noteReasoningObserved(model: settings.model) }
        lastThinkSeconds = max(1, Int(Date().timeIntervalSince(started).rounded()))
        self.patch(at: position) { $0.thinkSeconds = lastThinkSeconds }

        tokensOut += Self.approxTokens(collected)
        if collected.isEmpty {
            self.patch(at: position) { msg in
                msg.text = "Модель вернула пустой ответ. Пришло: " + Self.snippet(buffer)
                msg.isError = true
            }
        }
    }

    // ── Агент ────────────────────────────────────────────────
    /// Цикл агента: запрос с описанием инструментов → модель возвращает
    /// вызовы → выполняем → отдаём результаты → следующий круг.
    ///
    /// Формат вызова один — JSON (`tool_calls` шлюза или JSON-объект в ответе).
    /// Текст больше не угадываем: раньше из фразы «сейчас запишу файл»
    /// рождались ложные действия, а настоящий вызов терялся.
    private func runAgent(replyAt position: (UUID, UUID), prompt: String,
                          toolsEnabled initialTools: Bool = true,
                          allowedTools: Set<String>? = nil) async throws {
        guard let chat = chats.first(where: { $0.id == position.0 }),
              let workspace = chat.workspaceID else { throw APIError.badResponse }
        let projectTitle = chat.displayTitle
        WorkspaceService.ensure(workspace)
        loadManifestTools(workspace: workspace)
        let runner = AgentRunner(workspaceID: workspace)

        var systemExtra = AgentProtocol.systemPrompt(
            project: projectTitle,
            outline: WorkspaceService.outline(workspace),
            canRun: false
        )
        /// Диалог с моделью внутри одного запроса пользователя:
        /// ассистент с tool_calls → результаты → снова ассистент.
        var turns: [WireMessage] = []
        var finalText = ""
        var madeChanges = false
        var lastError: String?
        var executed = 0
        var toolsEnabled = initialTools
        var thinkSeconds = 0

        let maxRounds = max(4, min(40, settings.maxRounds))

        for round in 0..<maxRounds {
            try Task.checkCancellation()
            agentActivity = round == 0 ? "думает" : "продолжает"
            let roundStart = Date()

            var reply: AgentReply
            do {
                do {
                    // стрим: слова и шаги появляются сразу, а не после
                    // полного круга. Результаты инструментов видны в ленте
                    // в тот же момент, когда выполнены.
                    let thinkBase = self.replyMessage(at: position)?.thinking ?? ""
                    reply = try await complete(systemExtra: systemExtra, extraTurns: turns,
                                               toolsEnabled: toolsEnabled,
                                               chatID: position.0,
                                               toolFilter: allowedTools,
                                               onLive: { liveText, liveThink in
                        self.patch(at: position) { msg in
                            if !liveText.isEmpty { msg.progress = liveText }
                            if !liveThink.isEmpty { msg.thinking = thinkBase + liveThink }
                        }
                    })
                } catch let error as APIError {
                    // Шлюз не принимает описание инструментов (бывает у
                    // самодельных прокси) — повторяем без него, JSON в тексте
                    // ответа тоже поддержан.
                    guard case .status(let code, let detail) = error, code == 400 || code == 422,
                          Self.looksLikeToolsRejection(detail) else { throw error }
                    toolsEnabled = false
                    reply = try await complete(systemExtra: systemExtra, extraTurns: [],
                                               toolsEnabled: false, chatID: position.0,
                                               toolFilter: allowedTools)
                }
            } catch let error as APIError {
                if case .badResponse = error {
                    if executed > 0 || !finalText.isEmpty { break }
                    // Показываем, что реально пришло, — без этого снова
                    // пришлось бы гадать, почему «ответ не тот».
                    lastError = "Шлюз вернул ответ, в котором нет ни текста, ни вызова инструмента.\n\nПришло: " + (lastRawSnippet ?? "пусто")
                    break
                }
                throw error
            }
            lastRawSnippet = reply.raw.isEmpty ? nil : Self.snippet(reply.raw)

            // «think»: сколько модель думала в этом круге и что рассказала
            let spent = max(1, Int(Date().timeIntervalSince(roundStart).rounded()))
            thinkSeconds += spent
            self.patch(at: position) { msg in
                msg.thinkSeconds = thinkSeconds
                if !reply.think.isEmpty {
                    msg.thinking += (msg.thinking.isEmpty ? "" : "\n") + reply.think
                }
            }

            let parsed = AgentProtocol.parse(reply.text, workspace: workspace)
            // нативные вызовы шлюза приоритетнее: текст в таком ответе
            // обычно пустой или это просто комментарий к действию
            var calls = reply.nativeCalls
            if calls.isEmpty { calls = parsed.calls }
            let prose = parsed.prose

            if !prose.isEmpty {
                if calls.isEmpty {
                    // финал: модель просто рассказала, что сделала
                    finalText = prose
                    self.patch(at: position) { $0.text = prose }
                } else {
                    // рабочий текст («сначала посмотрю файлы…») — в прогресс,
                    // чтобы итог не затирался на каждом круге
                    self.patch(at: position) { $0.progress = prose }
                }
            }

            guard !calls.isEmpty else { break }

            // выполняем ВСЕ вызовы из ответа
            turns.append(.assistantCalls(id: reply.id, calls: calls, text: prose))

            var results: [WireMessage] = []
            for call in calls {
                // быстрый чат: инструмент не выбран — честно отказываем модели
                if let allowed = allowedTools, !allowed.contains(call.tool) {
                    let step = AgentStep(kind: .error, target: call.tool,
                                         result: "выключен в быстром чате")
                    self.patch(at: position) { $0.steps.append(step) }
                    results.append(.toolResult(id: call.id, content: "ОШИБКА: инструмент \(call.tool) не включён для быстрого чата. Доступны: \(allowed.sorted().joined(separator: ", "))."))
                    continue
                }
                try Task.checkCancellation()

                // ── суб-агент ── отдельный запрос своей моделью
                if call.tool == "delegate" || call.tool == "субагент" || call.tool == "subagent" {
                    let task = call.args["task"] ?? call.args["prompt"] ?? ""
                    agentActivity = "суб-агент: " + String(task.prefix(30))
                    let brief = try await runSubagent(task: task, path: call.args["path"], workspace: workspace, toolFilter: allowedTools)
                    executed += 1
                    let step = AgentStep(
                        kind: .delegate,
                        target: String(task.prefix(48)),
                        result: brief.hasPrefix("ОШИБКА") ? brief : "готово"
                    )
                    self.patch(at: position) { $0.steps.append(step) }
                    results.append(.toolResult(id: call.id, content: brief))
                    continue
                }

                // ── python-консоль ── выполняем в WKWebView через Pyodide
                if call.tool == "python" || call.tool == "py" {
                    let code = call.args["code"] ?? call.args["source"] ?? ""
                    guard !code.isEmpty else {
                        let step = AgentStep(kind: .error, target: "python", result: "не указан code")
                        self.patch(at: position) { $0.steps.append(step) }
                        results.append(.toolResult(id: call.id, content: "ОШИБКА: не указан code"))
                        continue
                    }
                    agentActivity = "python: " + String(String(code.split(separator: "\n").first ?? "").prefix(40))
                    let output = await python.run(code)
                    executed += 1
                    let firstLine = output.split(separator: "\n").first.map(String.init) ?? "готово"
                    let head = String(code.split(separator: "\n").first ?? "python")
                    let step = AgentStep(
                        kind: .python,
                        target: String(head.prefix(48)),
                        result: output.hasPrefix("ОШИБКА") ? "ошибка" : String(firstLine.prefix(48))
                    )
                    self.patch(at: position) { $0.steps.append(step) }
                    appendConsole(code: code, output: output, ok: !output.hasPrefix("ОШИБКА"))
                    results.append(.toolResult(id: call.id, content: Self.clip(output, 4_000)))
                    continue
                }

                // ── создание своего инструмента ──
                if call.tool == "define_tool" {
                    let name = (call.args["name"] ?? "").lowercased().trimmingCharacters(in: .whitespaces)
                    let code = call.args["code"] ?? ""
                    guard !name.isEmpty else {
                        let step = AgentStep(kind: .error, target: "define_tool", result: "не указано имя")
                        self.patch(at: position) { $0.steps.append(step) }
                        results.append(.toolResult(id: call.id, content: "ОШИБКА: не указано имя"))
                        continue
                    }
                    let runtimeWanted = (call.args["runtime"] ?? "python").lowercased()
                    guard (!code.isEmpty || (runtimeWanted == "http" && !(call.args["url"] ?? "").isEmpty)),
                          !AgentProtocol.isKnownTool(name) else {
                        let step = AgentStep(kind: .error, target: name,
                                             result: AgentProtocol.isKnownTool(name) ? "имя занято" : "нет кода")
                        self.patch(at: position) { $0.steps.append(step) }
                        results.append(.toolResult(id: call.id, content: "ОШИБКА: имя занято или нет кода"))
                        continue
                    }
                    let params = (call.args["params"] ?? "")
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    let tool = CustomTool(
                        name: name,
                        description: call.args["description"] ?? "пользовательский инструмент",
                        params: params,
                        code: code,
                        runtime: (call.args["runtime"] ?? "python").lowercased(),
                        url: call.args["url"] ?? "",
                        method: (call.args["method"] ?? "GET").uppercased()
                    )
                    upsertCustomTool(tool)
                    executed += 1
                    let step = AgentStep(kind: .custom, target: name, result: "инструмент создан")
                    self.patch(at: position) { $0.steps.append(step) }
                    results.append(.toolResult(id: call.id, content: "ГОТОВО: инструмент \(name) доступен по имени"))
                    continue
                }

                // ── вызов пользовательского инструмента ──
                if let custom = (customTools + manifestTools).first(where: { $0.name == call.tool }) {
                    agentActivity = "инструмент: " + custom.name
                    let output = await runCustomTool(custom, args: call.args, workspace: workspace)
                    executed += 1
                    let firstLine = output.split(separator: "\n").first.map(String.init) ?? "готово"
                    let step = AgentStep(
                        kind: .custom,
                        target: custom.name,
                        result: output.hasPrefix("ОШИБКА") ? firstLine : String(firstLine.prefix(48))
                    )
                    self.patch(at: position) { $0.steps.append(step) }
                    results.append(.toolResult(id: call.id, content: Self.clip(output, 4_000)))
                    continue
                }

                // ── GitHub: репозитории, файлы, Actions ──
                if call.tool.hasPrefix("gh_") || call.tool == "github" {
                    agentActivity = "github: " + call.tool
                    let output = await runGitHub(call)
                    executed += 1
                    let step = AgentStep(kind: .github, target: call.tool,
                                         result: output.hasPrefix("ОШИБКА") ? "ошибка" : String(output.split(separator: "\n").first.map(String.init)?.prefix(48) ?? "готово"))
                    self.patch(at: position) { $0.steps.append(step) }
                    results.append(.toolResult(id: call.id, content: Self.clip(output, 6_000)))
                    continue
                }

                // ── веб-поиск DuckDuckGo: мгновенно, без ключа ──
                if call.tool == "web_search" || call.tool == "web" || call.tool == "поиск_в_сети" {
                    let query = call.args["query"] ?? call.args["q"] ?? ""
                    agentActivity = "ищу в сети: " + String(query.prefix(30))
                    let output = query.isEmpty ? "ОШИБКА: не указан query" : await WebTools.search(query)
                    executed += 1
                    let step = AgentStep(kind: .web, target: String(query.prefix(48)),
                                         result: output.hasPrefix("ОШИБКА") ? "ошибка" : "нашёл")
                    self.patch(at: position) { $0.steps.append(step) }
                    results.append(.toolResult(id: call.id, content: Self.clip(output, 4_000)))
                    continue
                }

                // ── чтение веб-страницы ──
                if call.tool == "web_fetch" || call.tool == "fetch" {
                    let url = call.args["url"] ?? ""
                    agentActivity = "читаю страницу…"
                    let output = url.isEmpty ? "ОШИБКА: не указан url" : await WebTools.fetch(url)
                    executed += 1
                    let step = AgentStep(kind: .fetch, target: String(url.prefix(48)),
                                         result: output.hasPrefix("ОШИБКА") ? "ошибка" : "\(output.count) символов")
                    self.patch(at: position) { $0.steps.append(step) }
                    results.append(.toolResult(id: call.id, content: Self.clip(output, 5_000)))
                    continue
                }

                // ── мини-ОС ──
                if call.tool == "shell" || call.tool == "sh" {
                    let command = call.args["command"] ?? call.args["cmd"] ?? ""
                    agentActivity = "оболочка: " + String(command.prefix(30))
                    let output = command.isEmpty ? "ОШИБКА: не указана command" : await runShell(command, workspace: workspace)
                    executed += 1
                    let firstLine = output.split(separator: "\n").first.map(String.init) ?? "готово"
                    let step = AgentStep(kind: .shell, target: String(command.prefix(48)),
                                         result: String(firstLine.prefix(48)))
                    self.patch(at: position) { $0.steps.append(step) }
                    results.append(.toolResult(id: call.id, content: Self.clip(output, 4_000)))
                    continue
                }

                // ── JavaScript: мгновенно, без движка Python ──
                if call.tool == "js" || call.tool == "javascript" {
                    let code = call.args["code"] ?? ""
                    agentActivity = "js: " + String(String(code.split(separator: "\n").first ?? "").prefix(30))
                    let output = code.isEmpty ? "ОШИБКА: не указан code" : await python.runJS(code)
                    executed += 1
                    let firstLine = output.split(separator: "\n").first.map(String.init) ?? "готово"
                    let step = AgentStep(kind: .js, target: String(String(code.split(separator: "\n").first ?? "js").prefix(48)),
                                         result: output.hasPrefix("ОШИБКА") ? "ошибка" : String(firstLine.prefix(48)))
                    self.patch(at: position) { $0.steps.append(step) }
                    appendConsole(code: code, output: output, ok: !output.hasPrefix("ОШИБКА"))
                    results.append(.toolResult(id: call.id, content: Self.clip(output, 4_000)))
                    continue
                }

                let step = runner.perform(call)
                executed += 1
                if step.kind != .error { madeChanges = true }
                self.patch(at: position) { $0.steps.append(step) }
                agentActivity = "\(step.title) \(step.target)"

                let budget = call.tool == "read" || call.tool == "открыть" ? Self.feedbackLimit : 600
                results.append(.toolResult(id: call.id, content: runner.feedback(call, limit: budget)))
            }
            turns.append(contentsOf: results)

            // обновляем картину проекта для следующего круга
            systemExtra = AgentProtocol.systemPrompt(
                project: projectTitle,
                outline: WorkspaceService.outline(workspace),
                canRun: false
            )
        }

        // итог: пусто не оставляем никогда
        let steps = self.replyMessage(at: position)?.steps.count ?? 0
        if finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let progress = self.replyMessage(at: position)?.progress,
           !progress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            finalText = progress
            self.patch(at: position) { $0.text = progress }
        }
        if finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.patch(at: position) { msg in
                if steps > 0 {
                    msg.text = madeChanges
                        ? "Готово: в проекте \(steps) действий. Открой папку в шапке, чтобы посмотреть файлы."
                        : "Посмотрел проект: \(steps) действий без изменений."
                } else {
                    msg.text = lastError ?? "Модель не вернула ни текста, ни действий. Попробуй переформулировать запрос."
                    msg.isError = lastError != nil
                }
            }
        }
    }

    // ── Суб-агент ────────────────────────────────────────────
    /// Отдельный исполнитель со своей моделью и своим коротким кругом:
    /// читает нужные файлы, решает подзадачу и возвращает выжимку.
    /// Основной агент не тратит контекст на весь файл целиком.
    private func runSubagent(task: String, path: String?, workspace: String,
                             toolFilter: Set<String>? = nil) async throws -> String {
        let model = settings.subagentModel.isEmpty ? settings.model : settings.subagentModel

        var system = """
        Ты — суб-агент внутри проекта «\(activeChat?.displayTitle ?? "проект")».
        Твоя задача — узкая: \(task)

        Работай инструментами, не рассуждай вслух. Верни короткую выжимку:
        что нашёл, что предлагаешь, готовый код — если просили код.
        Не пиши вступлений и не пересказывай задание.
        """
        if let path, !path.isEmpty { system += "\nФайл или папка в фокусе: \(path)" }

        var turns: [WireMessage] = []
        var answer = ""

        for _ in 0..<4 {
            try Task.checkCancellation()
            let reply = try await complete(
                systemExtra: system + "\n\nФайлы проекта:\n" + WorkspaceService.outline(workspace),
                extraTurns: turns,
                toolsEnabled: true,
                model: model,
                chatID: activeChatID,
                toolFilter: toolFilter
            )

            let parsed = AgentProtocol.parse(reply.text, workspace: workspace)
            var calls = reply.nativeCalls
            if calls.isEmpty { calls = parsed.calls }

            if !parsed.prose.isEmpty { answer = parsed.prose }
            guard !calls.isEmpty else { break }

            turns.append(.assistantCalls(id: reply.id, calls: calls, text: parsed.prose))
            let runner = AgentRunner(workspaceID: workspace)
            for call in calls {
                turns.append(.toolResult(id: call.id, content: runner.feedback(call, limit: 3_000)))
            }
        }

        if answer.isEmpty { return "суб-агент не вернул текста" }
        // длинную выжимку режем: она уходит в контекст основного агента
        return answer.count > 2_500 ? String(answer.prefix(2_500)) + "\n… (сокращено)" : answer
    }

    // ── Свои инструменты и консоль ───────────────────────────
    /// Инструменты из манифеста проекта `.agentchat/tools.json` —
    /// протокол AgentChat Tools v2: обычный JSON-файл в проекте.
    @Published var manifestTools: [CustomTool] = []

    /// Прочитать манифест инструментов текущего проекта.
    func loadManifestTools(workspace: String) {
        guard let raw = WorkspaceService.read(workspace, path: ".agentchat/tools.json")
                ?? WorkspaceService.read(workspace, path: "tools.json"),
              let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            manifestTools = []
            return
        }
        let items: [[String: Any]]
        if let dict = root as? [String: Any] {
            items = (dict["tools"] as? [[String: Any]]) ?? [dict]
        } else {
            items = (root as? [[String: Any]]) ?? []
        }
        manifestTools = items.compactMap { item in
            guard let name = (item["name"] as? String)?.lowercased(), !name.isEmpty else { return nil }
            let params: [String]
            if let list = item["params"] as? [String] { params = list }
            else if let dict = item["params"] as? [String: Any] { params = Array(dict.keys) }
            else { params = [] }
            return CustomTool(
                name: name,
                description: (item["description"] as? String) ?? (item["desc"] as? String) ?? "инструмент из манифеста",
                params: params,
                code: (item["code"] as? String) ?? (item["body"] as? String) ?? "",
                runtime: ((item["runtime"] as? String) ?? "python").lowercased(),
                url: (item["url"] as? String) ?? "",
                method: ((item["method"] as? String) ?? "GET").uppercased()
            )
        }
    }

    /// Все инструменты для запроса: встроенные + созданные агентом.
    var allToolSpecs: [ToolSpec] {
        var specs = AgentProtocol.toolSpecs
        for tool in customTools + manifestTools {
            specs.append(
                ToolSpec(
                    name: tool.name,
                    description: tool.description.isEmpty ? "пользовательский инструмент" : tool.description,
                    parameters: tool.params.map { .init(name: $0, description: nil, required: false) }
                )
            )
        }
        return specs
    }

    func upsertCustomTool(_ tool: CustomTool) {
        if let index = customTools.firstIndex(where: { $0.name == tool.name }) {
            customTools[index] = tool
        } else {
            customTools.append(tool)
        }
        persistTools()
    }

    func deleteCustomTool(_ tool: CustomTool) {
        customTools.removeAll { $0.id == tool.id }
        persistTools()
    }

    private func persistTools() {
        if let data = try? JSONEncoder().encode(customTools) {
            UserDefaults.standard.set(data, forKey: Keys.tools)
        }
    }

    private func appendConsole(code: String, output: String, ok: Bool) {
        console.append(ConsoleEntry(code: code, output: output, ok: ok))
        if console.count > 60 { console.removeFirst(console.count - 60) }
    }

    /// Вызов пользовательского инструмента: его Python-код получает `args`
    /// (dict) и позицию проекта в `project_dir`.
    /// Протокол AgentChat Tools v2: один инструмент — четыре исполнителя.
    /// python: args-dict + print · js: args-объект + console.log ·
    /// shell: команды мини-ОС с {{подстановкой}} · http: запрос на url.
    private func runCustomTool(_ tool: CustomTool, args: [String: String],
                               workspace: String? = nil) async -> String {
        let jsArgs = (try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let workspace = workspace ?? activeChat?.workspaceID ?? ""
        switch tool.runtime.lowercased() {
        case "js", "javascript":
            return await python.runJS("const args = \(jsArgs);\n" + tool.code)
        case "shell", "sh":
            var command = tool.code
            for (key, value) in args {
                command = command.replacingOccurrences(of: "{{\(key)}}", with: value)
            }
            return await runShell(command, workspace: workspace)
        case "http":
            guard !tool.url.isEmpty else { return "ОШИБКА http-инструмента: не указан url" }
            return await WebTools.request(url: tool.url, method: tool.method, body: tool.code, args: args)
        default:
            let dir = WorkspaceService.absolutePath(workspace)
            let wrapped = """
            project_dir = \(Self.pythonString(dir))
            args = \(jsArgs)
            \(tool.code)
            """
            return await python.run(wrapped)
        }
    }

    /// Строка в виде Python-литерала (без экранирования Swift-кавычек).
    static func pythonString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    /// История команд оболочки (не путать с историей python-кода).
    @Published var shellHistory: [String] = []
    /// Вкладка консоли: оболочка / python / js.
    @Published var consoleLang: ConsoleLang = .shell

    enum ConsoleLang: String, CaseIterable {
        case shell = "sh"
        case python = "py"
        case js = "js"
    }

    /// Ручной запуск из консоли. `sh` — команды мини-ОС, `py` — Python,
    /// `js` — JavaScript в том же WebView, что и Python.
    @discardableResult
    func runConsole(_ code: String, lang: ConsoleLang? = nil) async -> String {
        let chosen = lang ?? consoleLang
        let workspace = activeChat?.workspaceID ?? ""

        switch chosen {
        case .shell:
            let output = await runShell(code, workspace: workspace)
            return output
        case .python:
            let output = await python.run(code)
            appendConsole(code: code, output: output, ok: !output.hasPrefix("ОШИБКА"))
            return output
        case .js:
            let output = await python.runJS(code)
            appendConsole(code: code, output: output, ok: !output.hasPrefix("ОШИБКА"))
            return output
        }
    }

    /// Команда оболочки: сначала мини-ОС, а `python …` / `node …` — во внешние
    /// исполнители. Всё логируется в консоль как один шаг.
    func runShell(_ line: String, workspace: String) async -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        // цепочка `a; b && c`: выполняем по частям, чтобы python/node
        // внутри тоже работали, а не уезжали в Pyodide как текст
        let chain = MiniOS.splitChain(trimmed)
        if chain.count > 1 {
            var outs: [String] = []
            for part in chain {
                let output = await runShell(part, workspace: workspace)
                if !output.isEmpty { outs.append(output) }
            }
            return outs.joined(separator: "\n")
        }
        shellHistory.append(trimmed)
        if shellHistory.count > 100 { shellHistory.removeFirst(shellHistory.count - 100) }

        let words = MiniOS.tokenize(trimmed)
        let command = words.first?.lowercased() ?? ""

        if command == "python" || command == "py" || command == "python3" {
            var code = String(trimmed.dropFirst(words[0].count)).trimmingCharacters(in: .whitespaces)
            // `python script.py` — исполняем файл проекта, а не буквальную строку
            let candidate = code.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !candidate.contains(" "), !candidate.contains("\n"),
               let path = MiniOS.resolve(workspace, candidate),
               let fileText = WorkspaceService.read(workspace, path: path), !fileText.isEmpty {
                code = fileText
            }
            let output = await python.run(code.isEmpty ? "print('привет')" : code)
            appendConsole(code: trimmed, output: output, ok: !output.hasPrefix("ОШИБКА"))
            return output
        }
        if command == "node" || command == "js" {
            var code = String(trimmed.dropFirst(words[0].count)).trimmingCharacters(in: .whitespaces)
            let candidate = code.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !candidate.contains(" "), !candidate.contains("\n"),
               let path = MiniOS.resolve(workspace, candidate),
               let fileText = WorkspaceService.read(workspace, path: path), !fileText.isEmpty {
                code = fileText
            }
            let output = await python.runJS(code.isEmpty ? "console.log('привет')" : code)
            appendConsole(code: trimmed, output: output, ok: !output.hasPrefix("ОШИБКА"))
            return output
        }
        if command == "sh" || command == "bash" {
            // `sh` без аргументов — повторить последнюю команду, с числом — из истории
            let arg = words.dropFirst().first
            guard let arg, let index = Int(arg), index > 0, index <= shellHistory.count - 1 else {
                return "sh: укажи номер из history"
            }
            let target = shellHistory[index - 1]
            return await runShell(target, workspace: workspace)
        }

        // для команд, меняющих файлы, обновляем проект в UI
        let result = MiniOS.run(trimmed, workspace: workspace, history: shellHistory)
        if result.output == "__clear__" {
            console = []
            return ""
        }
        appendConsole(code: trimmed, output: result.output, ok: result.ok)
        if ["touch", "mkdir", "rm", "mv", "cp", "echo"].contains(command) {
            objectWillChange.send()
        }
        return result.output
    }

    static func clip(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit)) + "\n… (сокращено)" : text
    }

    /// Исполнитель GitHub-инструментов: один вход для всех gh_*.
    func runGitHub(_ call: AgentProtocol.Call) async -> String {
        let gh = github
        guard gh.configured else {
            return "ОШИБКА: GitHub не подключён. Введи Personal Access Token в Настройках → GitHub (права repo + workflow)."
        }
        let repo = call.args["repo"]
        switch call.tool {
        case "gh_me": return await gh.me()
        case "gh_repos": return await gh.repos()
        case "gh_repo": return await gh.repoInfo(repo)
        case "gh_list": return await gh.list(repo, path: call.args["path"] ?? "", ref: call.args["ref"])
        case "gh_read": return await gh.read(repo, path: call.args["path"] ?? "", ref: call.args["ref"])
        case "gh_write":
            guard let path = call.args["path"] else { return "ОШИБКА: не указан path" }
            return await gh.write(repo, path: path, content: call.args["content"] ?? "",
                                  message: call.args["message"] ?? "", branch: call.args["branch"])
        case "gh_delete":
            guard let path = call.args["path"] else { return "ОШИБКА: не указан path" }
            return await gh.delete(repo, path: path, message: call.args["message"] ?? "", branch: call.args["branch"])
        case "gh_branches": return await gh.branches(repo)
        case "gh_commits": return await gh.commits(repo, branch: call.args["branch"])
        case "gh_workflows": return await gh.workflows(repo)
        case "gh_runs": return await gh.runs(repo)
        case "gh_run":
            return await gh.dispatch(repo, workflow: call.args["workflow"] ?? call.args["workflow_id"] ?? "",
                                     ref: call.args["ref"] ?? call.args["branch"] ?? "")
        case "gh_rerun":
            return await gh.rerun(repo, runID: call.args["run_id"] ?? call.args["id"] ?? "", failedOnly: false)
        case "gh_rerun_failed":
            return await gh.rerun(repo, runID: call.args["run_id"] ?? call.args["id"] ?? "", failedOnly: true)
        case "gh_failures":
            return await gh.failures(repo, runID: call.args["run_id"] ?? call.args["id"] ?? "")
        case "gh_issues": return await gh.issues(repo)
        case "gh_issue":
            return await gh.createIssue(repo, title: call.args["title"] ?? "", body: call.args["body"] ?? "")
        case "gh_prs": return await gh.pullRequests(repo)
        default:
            return "ОШИБКА: неизвестный GitHub-инструмент \(call.tool). Доступны gh_me, gh_repos, gh_repo, gh_list, gh_read, gh_write, gh_delete, gh_branches, gh_commits, gh_workflows, gh_runs, gh_run, gh_rerun, gh_rerun_failed, gh_failures, gh_issues, gh_issue, gh_prs."
        }
    }

    /// Шлюз ругается на поле tools / functions, а не на сам запрос.
    static func looksLikeToolsRejection(_ detail: String?) -> Bool {
        guard let text = detail?.lowercased() else { return false }
        return text.contains("tool") || text.contains("function") || text.contains("unsupported")
    }

    /// Сколько символов результата одного чтения отдаём модели.
    /// Раньше в один запрос уезжал весь файл целиком, и шлюз отвечал 400.
    private static let feedbackLimit = 4_000

    /// Один запрос без стриминга: агенту нужен целый ответ, чтобы разобрать
    /// вызовы. Стриминг тут только мешает — по кускам JSON не собрать.
    private func complete(systemExtra: String, extraTurns: [WireMessage],
                          toolsEnabled: Bool = true,
                          model: String? = nil,
                          chatID: UUID? = nil,
                          toolFilter: Set<String>? = nil,
                          onLive: ((String, String) -> Void)? = nil) async throws -> AgentReply {
        if demoMode || !settings.isConfigured {
            let text = Demo.agentReply(hasProject: !(activeChat?.workspaceID.map {
                WorkspaceService.fileCount($0) == 0
            } ?? true))
            return AgentReply(text: text, raw: text, id: nil)
        }

        var turns = requestMessages(systemExtra: systemExtra, includeAssistantPlaceholder: false, chatID: chatID)
        turns.append(contentsOf: extraTurns)

        tokensIn += Self.approxTokens(turns.map { message in
            if case .plain(let t) = message.content { return t }
            return "[вложение]"
        }.joined(separator: " "))

        var payload = OpenAIRequest(
            model: model ?? settings.model,
            messages: turns,
            stream: false,
            temperature: settings.temperature,
            max_tokens: settings.maxTokens
        )
        payload.reasoning_effort = activeReasoningEffort
        if toolsEnabled {
            payload.tools = toolFilter.map { filter in allToolSpecs.filter { filter.contains($0.function.name) } } ?? allToolSpecs
        }
        let request = try buildRequest(payload)
        if let onLive {
            // потоковый путь: текст печатается по мере генерации
            var streamed = OpenAIRequest(model: payload.model, messages: payload.messages,
                                         stream: true, temperature: payload.temperature,
                                         max_tokens: payload.max_tokens)
            streamed.tools = payload.tools
            streamed.reasoning_effort = payload.reasoning_effort
            let streamRequest = try buildRequest(streamed)
            do {
                let reply = try await sendCompletionStreaming(streamRequest, onLive: onLive)
                if !reply.think.isEmpty { noteReasoningObserved(model: payload.model) }
                return reply
            } catch let error as APIError {
                // шлюз не умеет стрим — честно падаем на обычный запрос
                if case .status = error {
                    let reply = try await sendCompletion(request)
                    if !reply.think.isEmpty { noteReasoningObserved(model: payload.model) }
                    return reply
                }
                throw error
            }
        }
        let reply = try await sendCompletion(request)
        if !reply.think.isEmpty { noteReasoningObserved(model: payload.model) }
        return reply
    }

    /// Потоковый ответ агента: собираем текст, think и фрагменты
    /// tool_calls из SSE-дельт. Вызовы инструментов склеиваются из
    /// кусочков аргументов и разбираются один раз в конце круга —
    /// пользователю при этом всё видно сразу (onLive).
    private func sendCompletionStreaming(_ request: URLRequest,
                                         onLive: @escaping (String, String) -> Void) async throws -> AgentReply {
        var request = request
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.status(http.statusCode, await FailureBody.message(bytes))
        }
        var text = ""
        var think = ""
        var raw = ""
        var sawSSE = false
        var replyID: String?
        // фрагменты вызовов по индексу: id, имя, кусочки аргументов
        var frags: [Int: (id: String, name: String, args: String)] = [:]

        for try await line in bytes.lines {
            try Task.checkCancellation()
            raw += line + "\n"
            guard line.hasPrefix("data:") else { continue }
            sawSSE = true
            let chunk = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if chunk.isEmpty || chunk == "[DONE]" { continue }
            guard let value = Self.jsonValue(chunk) as? [String: Any],
                  let choices = value["choices"] as? [[String: Any]] else { continue }
            if let rid = value["id"] as? String { replyID = rid }
            for choice in choices {
                let delta = (choice["delta"] as? [String: Any]) ?? (choice["message"] as? [String: Any]) ?? [:]
                if let piece = delta["content"] as? String { text += piece }
                if let piece = delta["reasoning_content"] as? String { think += piece }
                if let piece = delta["reasoning"] as? String { think += piece }
                if let calls = delta["tool_calls"] as? [[String: Any]] {
                    for item in calls {
                        let index = (item["index"] as? NSNumber)?.intValue ?? frags.count
                        var frag = frags[index] ?? (id: UUID().uuidString, name: "", args: "")
                        if let cid = item["id"] as? String { frag.id = cid }
                        if let fn = item["function"] as? [String: Any] {
                            if let name = fn["name"] as? String { frag.name += name }
                            if let args = fn["arguments"] as? String { frag.args += args }
                        }
                        frags[index] = frag
                    }
                }
            }
            onLive(text, think)
        }

        if !sawSSE {
            let whole = Self.readReply(Data(raw.utf8))
            tokensOut += Self.approxTokens(whole.text + whole.think)
            return whole
        }
        var calls: [AgentProtocol.Call] = []
        for index in frags.keys.sorted() {
            guard let frag = frags[index], !frag.name.isEmpty else { continue }
            let item: [String: Any] = ["id": frag.id, "name": frag.name,
                                       "arguments": frag.args.isEmpty ? "{}" : frag.args]
            if var call = AgentProtocol.jsonCall(from: item) {
                call.id = frag.id
                calls.append(call)
            }
        }
        tokensOut += Self.approxTokens(text + think)
        return AgentReply(text: text, raw: raw, id: replyID, nativeCalls: calls, think: think)
    }

    private func sendCompletion(_ request: URLRequest) async throws -> AgentReply {
        var request = request
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.status(http.statusCode, String(data: data, encoding: .utf8))
        }
        let reply = Self.readReply(data)
        // расход ответа считаем на всех путях — раньше агент «не тратил» токены
        tokensOut += Self.approxTokens(reply.text + reply.think)
        return reply
    }

    /// Любой ответ шлюза → текст + нативные вызовы.
    /// Нативные `tool_calls` важнее текста: если они есть, текст может быть
    /// пустым, и это нормально.
    static func readReply(_ data: Data) -> AgentReply {
        let raw = String(decoding: data, as: UTF8.self)
        var text = ""
        var calls: [AgentProtocol.Call] = []
        var id: String?
        var think = ""

        if let value = jsonValue(raw) {
            let found = digReply(value)
            text = found.text
            calls = found.calls
            id = found.id
            think = found.think
        }

        // SSE: несколько `data:` строк, каждая может нести tool_calls
        if calls.isEmpty && (text.isEmpty || think.isEmpty) && (raw.contains("data:") || raw.contains("event:")) {
            var collected = ""
            for line in raw.split(separator: "\n") {
                var s = line.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("data:") { s = String(s.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
                else if s.hasPrefix("event:") || s.hasPrefix(":") { continue }
                if s.isEmpty || s == "[DONE]" { continue }
                guard let value = jsonValue(s) else { continue }
                let piece = digReply(value)
                collected += piece.text
                calls += piece.calls
                think += piece.think
                if let cid = piece.id { id = cid }
            }
            text = collected
        }

        // совсем не JSON — считаем голым текстом
        if text.isEmpty && calls.isEmpty && !raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            text = raw
        }

        // если шлюз отдал только рассуждения — это и есть ответ
        if text.isEmpty && !think.isEmpty { text = think; think = "" }

        return AgentReply(text: text, raw: raw, id: id, nativeCalls: calls, think: think)
    }

    /// Достаём из дерева ответа текст, id и нативные вызовы.
    static func digReply(_ value: Any) -> (text: String, calls: [AgentProtocol.Call], id: String?, think: String) {
        var text = ""
        var calls: [AgentProtocol.Call] = []
        var id: String?
        var think = ""

        if let dict = value as? [String: Any] {
            if let callID = dict["id"] as? String, callID.hasPrefix("chatcmpl") == false, id == nil {
                id = callID
            }
            if let native = dict["tool_calls"] as? [[String: Any]] {
                for item in native {
                    if let call = AgentProtocol.jsonCall(from: item) { calls.append(call) }
                }
            }
            if let fn = dict["function_call"] as? [String: Any] {
                var merged = fn
                merged["tool"] = fn["name"]
                if let call = AgentProtocol.jsonCall(from: merged) { calls.append(call) }
            }
            // текст: content бывает строкой, массивом частей или null
            for key in ["content", "text", "output_text"] {
                if let piece = dict[key] as? String, !piece.isEmpty { text += piece }
                else if let parts = dict[key] as? [Any] {
                    for part in parts {
                        if let s = part as? String { text += s }
                        else if let d = part as? [String: Any], let s = d["text"] as? String { text += s }
                    }
                }
            }
            // рассуждения: reasoning_content, reasoning, thinking, analysis
            for key in ["reasoning_content", "reasoning", "thinking", "analysis"] {
                if let piece = dict[key] as? String, !piece.isEmpty { think += piece }
            }
            if text.isEmpty, !think.isEmpty { text = think }
            if calls.isEmpty && text.isEmpty {
                for key in ["choices", "message", "delta", "data", "output", "result", "response", "candidates"] {
                    guard let child = dict[key] else { continue }
                    let inner = digReply(child)
                    text += inner.text
                    calls += inner.calls
                    think += inner.think
                    if id == nil, let cid = inner.id { id = cid }
                }
            }
        } else if let array = value as? [Any] {
            for child in array {
                let inner = digReply(child)
                text += inner.text
                calls += inner.calls
                think += inner.think
                if id == nil, let cid = inner.id { id = cid }
            }
        } else if let string = value as? String {
            text = string
        }
        return (text, calls, id, think)
    }

    /// JSON из строки: объект, массив или одиночное значение.
    static func jsonValue(_ raw: String) -> Any? {
        guard let data = raw.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// Короткий кусок сырого ответа — только чтобы понять, что пришло.
    static func snippet(_ raw: String, limit: Int = 260) -> String {
        let flat = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.count > limit ? String(flat.prefix(limit)) + "…" : flat
    }

    // ── Транспорт ────────────────────────────────────────────
    private func requestMessages(systemExtra: String?,
                                 includeAssistantPlaceholder: Bool = true,
                                 chatID: UUID? = nil) -> [WireMessage] {
        var out: [WireMessage] = []
        var system = settings.systemPrompt.trimmingCharacters(in: .whitespaces)
        if let extra = systemExtra, !extra.isEmpty {
            system = system.isEmpty ? extra : system + "\n\n" + extra
        }
        if !system.isEmpty {
            out.append(.text(role: "system", content: system))
        }
        // Оптимизация контекста: API stateless, историю приходится слать
        // каждый раз, но не всю и не целиком. Последние 40 сообщений,
        // каждое не длиннее 8000 символов — старые гигантские ответы
        // не должны съедать каждый запрос заново.
        let source = chatID.flatMap { id in chats.first { $0.id == id }?.messages } ?? messages
        let visible = includeAssistantPlaceholder ? source : source.dropLast()
        for m in visible.suffix(40) where !m.isError && (!m.isEmpty || !m.attachments.isEmpty) {
            let text = m.text.count > 8_000 ? String(m.text.prefix(8_000)) + "\n… (обрезано для контекста)" : m.text
            if m.attachments.isEmpty {
                out.append(.text(role: m.role.rawValue, content: text))
            } else {
                out.append(.rich(role: m.role.rawValue, text: text, attachments: m.attachments))
            }
        }
        return out
    }

    /// Грубая, но устойчивая оценка: ~4 символа на токен для латиницы,
    /// для кириллицы ближе к 2.5. Точный расход шлюз не всегда отдаёт.
    static func approxTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let cyrillic = text.unicodeScalars.filter { $0.value >= 0x0400 && $0.value <= 0x04FF }.count
        let other = text.count - cyrillic
        return Int(Double(other) / 4.0 + Double(cyrillic) / 2.5)
    }

    private func buildRequest(_ payload: OpenAIRequest) throws -> URLRequest {
        guard let url = URL(string: settings.baseURL.trimmedTrailingSlashes + "/chat/completions") else {
            throw APIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + settings.apiKey.trimmingCharacters(in: .whitespaces),
                         forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 180
        request.httpBody = try JSONEncoder().encode(payload)
        return request
    }

    // ── Правка сообщений ─────────────────────────────────────
    /// Патч сообщения по ID чата и сообщения: индексы «плывут» при
    /// создании/удалении чатов, а фоновая генерация обязана писать
    /// ровно в свой чат, даже если пользователь давно в другом.
    private func patch(at position: (UUID, UUID), _ change: (inout ChatMessage) -> Void) {
        guard let chatIndex = chats.firstIndex(where: { $0.id == position.0 }),
              let msgIndex = chats[chatIndex].messages.firstIndex(where: { $0.id == position.1 }) else { return }
        change(&chats[chatIndex].messages[msgIndex])
    }

    private func replyMessage(at position: (UUID, UUID)) -> ChatMessage? {
        guard let chat = chats.first(where: { $0.id == position.0 }) else { return nil }
        return chat.messages.first { $0.id == position.1 }
    }

    private func appendSuffix(_ suffix: String, at position: (UUID, UUID)) {
        patch(at: position) { $0.text += suffix }
    }

    // ── Ошибки по-человечески ────────────────────────────────
    static func shortReason(_ error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .status(let code, _): return "шлюз ответил HTTP \(code)"
            case .badURL: return "некорректный адрес API"
            case .badResponse: return "неожиданный ответ шлюза"
            }
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet: return "нет интернета"
            case .timedOut: return "шлюз не ответил вовремя"
            default: return "сеть: \(url.localizedDescription)"
            }
        }
        return error.localizedDescription
    }

    static func explain(_ error: Error) -> String {
        if let api = error as? APIError {
            switch api {
            case .badURL:
                return "Адрес API выглядит некорректно.\n\nПроверь Base URL — например `https://agentrouter.org/v1`."
            case .status(let code, let detail):
                if let human = Self.humanGatewayError(code: code, raw: detail) { return human }
                let tail = (detail?.isEmpty == false) ? "\n\nОтвет шлюза: \(detail!)" : ""
                switch code {
                case 401: return "401 — ключ не подошёл или закончился.\n\nПроверь ключ в настройках: он должен быть активен и с доступом к выбранной модели." + tail
                case 403: return "403 — доступ запрещён. Возможно ограничение по региону или группе аккаунта." + tail
                case 404: return "404 — путь не найден. Проверь, что в Base URL есть `/v1`." + tail
                case 429: return "429 — слишком много запросов или кончилась квота." + tail
                case 402: return "402 — на аккаунте закончился баланс." + tail
                case 503: return "503 — для этой модели нет доступных каналов. Проверь название в настройках." + tail
                default: return "Шлюз ответил HTTP \(code)." + tail
                }
            case .badResponse:
                return "Шлюз вернул ответ, из которого не удалось достать ни текст, ни вызов инструмента. Обычно помогает «Другая модель»: часть моделей на этом шлюзе отвечает не по формату."
            }
        }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet: return "Нет подключения к интернету."
            case .timedOut: return "Шлюз не ответил вовремя."
            case .cannotFindHost, .cannotConnectToHost: return "Не удалось соединиться с адресом из настроек."
            case .secureConnectionFailed: return "Ошибка защищённого соединения (TLS)."
            default: return "Сеть: \(url.localizedDescription)"
            }
        }
        return error.localizedDescription
    }

    /// Шлюз присылает структурированный отказ: {"status":400,"title":…,"detail":…}.
    /// Раньше показывали сырой JSON — теперь переводим в понятную фразу.
    static func humanGatewayError(code: Int, raw: String?) -> String? {
        guard let raw, !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let detail = (json["detail"] as? String) ?? (json["message"] as? String) ?? ""
        let title = (json["title"] as? String) ?? ""

        if detail.localizedCaseInsensitiveContains("DEGRADED")
            || detail.localizedCaseInsensitiveContains("cannot be invoked") {
            return """
            Модель временно недоступна на стороне шлюза.

            Это не ошибка приложения: у функции, которая обслуживает эту модель, статус DEGRADED — она не работает прямо сейчас. Обычно проходит за несколько минут.

            Что можно сделать:
            · нажать «Ответить заново» через пару минут;
            · сменить модель в шапке — доступность у моделей разная.

            Ответ шлюза: \(detail)
            """
        }

        if code == 400, !detail.isEmpty {
            return "Шлюз отклонил запрос: \(title.isEmpty ? "400" : title).\n\n\(detail)"
        }
        return nil
    }

    /// Похоже ли, что дело в модели, а не в ключе и сети.
    static func looksLikeModelIssue(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.contains("degraded") || t.contains("cannot be invoked")
            || t.contains("503") || t.contains("недоступна на стороне")
    }

    /// Следующая модель из списка — на случай, когда текущая не обслуживается.
    func switchToNextModel() {
        let all = models.isEmpty ? KnownModels.fallback : models
        guard let index = all.firstIndex(of: settings.model), all.count > 1 else { return }
        var updated = settings
        updated.model = all[(index + 1) % all.count]
        settings = updated
        Haptics.tap()
    }

    // ── Сохранение ───────────────────────────────────────────
    private func persistSettings() { schedulePersist() }

    private func schedulePersist() {
        guard settings != lastPersisted else { return }
        persistTask?.cancel()
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self.writeSettings()
        }
    }

    private func writeSettings() {
        guard settings != lastPersisted else { return }
        lastPersisted = settings
        Keychain.set(settings.apiKey, for: Keys.keychainAccount)
        var safe = settings
        safe.apiKey = ""
        if let data = try? JSONEncoder().encode(safe) {
            UserDefaults.standard.set(data, forKey: Keys.cfg)
        }
    }

    /// Перед сохранением переносим поля в активного провайдера.
    func syncActiveProviderFields() {
        guard var provider = activeProvider else { return }
        provider.baseURL = settings.baseURL
        provider.apiKey = settings.apiKey
        provider.model = settings.model
        var next = settings
        if let i = next.providers.firstIndex(where: { $0.id == provider.id }) {
            next.providers[i] = provider
        }
        settings = next
        persistProviderModels()
    }

    func flushSettings() {
        persistTask?.cancel()
        writeSettings()
    }

    private func persistChats() {
        if let data = try? JSONEncoder().encode(chats) {
            UserDefaults.standard.set(data, forKey: Keys.chats)
        }
        UserDefaults.standard.set(activeChatID?.uuidString ?? "", forKey: Keys.active)
    }
}

// ── Транспорт ────────────────────────────────────────────────
struct WireMessage: Encodable {
    let role: String
    let content: Content

    enum Content: Encodable {
        case plain(String)
        case parts([Part])

        func encode(to encoder: Encoder) throws {
            var box = encoder.singleValueContainer()
            switch self {
            case .plain(let text): try box.encode(text)
            case .parts(let parts): try box.encode(parts)
            }
        }
    }

    enum Part: Encodable {
        case text(String)
        case image(dataURL: String)
        case file(name: String, text: String)

        private enum CodingKeys: String, CodingKey { case type, text, image_url, name }

        func encode(to encoder: Encoder) throws {
            var box = encoder.container(keyedBy: CodingKeys.self)
            switch self {
            case .text(let text):
                try box.encode("text", forKey: .type)
                try box.encode(text, forKey: .text)
            case .image(let dataURL):
                try box.encode("image_url", forKey: .type)
                try box.encode(["url": dataURL], forKey: .image_url)
            case .file(let name, let text):
                try box.encode("file", forKey: .type)
                try box.encode(name, forKey: .name)
                try box.encode(text, forKey: .text)
            }
        }
    }

    /// Служебные поля для tool-calling. В обычных сообщениях null и не мешают.
    var tool_calls: [ToolCallPayload]? = nil
    var tool_call_id: String? = nil

    struct ToolCallPayload: Encodable {
        let id: String
        let type = "function"
        let function: Function

        struct Function: Encodable {
            let name: String
            let arguments: String
        }
    }

    enum CodingKeys: String, CodingKey {
        case role, content, tool_calls, tool_call_id
    }

    static func text(role: String, content: String) -> WireMessage {
        WireMessage(role: role, content: .plain(content))
    }

    /// Ответ ассистента с вызовами — то, что модель «сказала» в прошлом круге.
    static func assistantCalls(id: String?, calls: [AgentProtocol.Call], text: String) -> WireMessage {
        let payload = calls.map { call in
            ToolCallPayload(
                id: call.id,
                function: .init(name: call.tool, arguments: call.argumentsJSON)
            )
        }
        return WireMessage(
            role: "assistant",
            content: .plain(text),
            tool_calls: payload.isEmpty ? nil : payload,
            tool_call_id: nil
        )
    }

    /// Результат выполнения инструмента.
    static func toolResult(id: String, content: String) -> WireMessage {
        WireMessage(role: "tool", content: .plain(content), tool_calls: nil, tool_call_id: id)
    }

    static func rich(role: String, text: String, attachments: [Attachment]) -> WireMessage {
        var parts: [Part] = []
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { parts.append(.text(trimmed)) }

        for attachment in attachments {
            if attachment.isImage,
               let data = AttachmentStore.data(for: attachment) {
                let mime = attachment.mimeType.hasPrefix("image/") ? attachment.mimeType : "image/jpeg"
                parts.append(.image(dataURL: "data:\(mime);base64,\(data.base64EncodedString())"))
            } else if let content = AttachmentStore.text(for: attachment),
                      attachment.byteCount <= 400_000 {
                parts.append(.file(name: attachment.name, text: content))
            }
        }
        return WireMessage(role: role, content: .parts(parts.isEmpty ? [.text("")] : parts))
    }
}

struct OpenAIRequest: Encodable {
    let model: String
    let messages: [WireMessage]
    let stream: Bool
    let temperature: Double
    /// Нужен агенту: ответ с файлом целиком в 1024 токена не влезает,
    /// модель обрывается на полуслове. Шлюз поле понимает, лишним не будет.
    var max_tokens: Int? = nil
    /// Описание инструментов в формате OpenAI.
    var tools: [ToolSpec]? = nil
    var tool_choice: String? = nil
    /// Уровень рассуждения, если провайдер его поддерживает для модели.
    var reasoning_effort: String? = nil

    enum CodingKeys: String, CodingKey {
        case model, messages, stream, temperature, max_tokens, tools, tool_choice, reasoning_effort
    }
}

/// Ответ шлюза в разобранном виде: текст, сырой JSON и нативные вызовы.
struct AgentReply {
    var text: String
    var raw: String
    var id: String?
    var nativeCalls: [AgentProtocol.Call] = []
    /// рассуждения модели, если шлюз их вернул отдельным полем
    var think: String = ""
}

// ── Ответы шлюза ─────────────────────────────────────────────
enum APIError: Error {
    case badURL
    case badResponse
    case status(Int, String? = nil)
}

struct ModelsResponse: Decodable {
    struct Item: Decodable { let id: String }
    let data: [Item]
}

struct CompletionResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable { let content: String? }
        let message: Message
    }
    let choices: [Choice]
}

struct StreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable { let content: String? }
        let delta: Delta
    }
    let choices: [Choice]
}

enum FailureBody {
    /// Тело отказа читаем один раз и достаём `error.message`.
    static func message(_ bytes: URLSession.AsyncBytes) async -> String? {
        var buffer: [UInt8] = []
        var iter = bytes.makeAsyncIterator()
        while buffer.count < 4096, let byte = try? await iter.next() { buffer.append(byte) }
        guard !buffer.isEmpty else { return nil }
        let data = Data(buffer)
        struct Envelope: Decodable {
            struct Inner: Decodable { let message: String? }
            let error: Inner?
        }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.error?.message
    }
}

// ── Мелкие удобства ──────────────────────────────────────────
extension String {
    var trimmedTrailingSlashes: String {
        var s = self.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    func chunked(into size: Int) -> [String] {
        guard size > 0 else { return [self] }
        var result: [String] = []
        var index = startIndex
        while index < endIndex {
            let next = self.index(index, offsetBy: size, limitedBy: endIndex) ?? endIndex
            result.append(String(self[index..<next]))
            index = next
        }
        return result
    }
}
