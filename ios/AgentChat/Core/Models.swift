import Foundation

// ─────────────────────────────────────────────────────────────
//  Модели данных. Никаких сетевых слоёв и «мостов»: приложение
//  ходит в OpenAI-совместимый шлюз напрямую, а всё агентское
//  живёт локально — в файловой системе чата.
// ─────────────────────────────────────────────────────────────

// ── Сообщение ────────────────────────────────────────────────
struct ChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable { case user, assistant, system }

    var id = UUID()
    var role: Role
    var text: String
    var model: String?
    var createdAt = Date()
    var isError = false
    /// ответ сгенерирован на устройстве, а не шлюзом
    var isDemo = false
    /// вложения пользователя (пусто у ответов ассистента)
    var attachments: [Attachment] = []
    /// шаги агента: какие инструменты он вызвал и что вышло
    var steps: [AgentStep] = []
    /// рассуждения модели (reasoning / think), если шлюз их отдаёт
    var thinking: String = ""
    /// что сказала модель, пока не дошла до действий (промежуточный текст)
    var progress: String = ""
    /// сколько секунд думала модель — показываем в плашке «think»
    var thinkSeconds: Int = 0

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

// ── Чат ──────────────────────────────────────────────────────
struct Chat: Identifiable, Codable, Equatable {
    enum Mode: String, Codable {
        case chat   // просто разговор
        case agent  // работа с файлами проекта
    }

    var id = UUID()
    var title: String = ""
    var messages: [ChatMessage] = []
    var createdAt = Date()
    var mode: Mode = .chat
    /// имя папки проекта внутри хранилища приложения (только для агентских)
    var workspaceID: String?
    var lastActivity = Date()

    var displayTitle: String {
        title.isEmpty ? (mode == .agent ? "Новый агент" : "Новый чат") : title
    }

    var isAgent: Bool { mode == .agent }
}

// ── Настройки ────────────────────────────────────────────────
struct Settings: Codable, Equatable {
    var baseURL: String = "https://agentrouter.org/v1"
    var apiKey: String = ""
    var model: String = "gpt-5.6-sol"
    var systemPrompt: String = ""

    // интерфейс
    var compactMode: Bool = false
    var fontSize: Double = 16
    var sendOnEnter: Bool = false
    var showTimestamps: Bool = false
    /// показывать шаги агента раскрытыми
    var expandSteps: Bool = true
    /// аккуратно переносить длинные блоки кода
    var wrapCode: Bool = true

    // провайдеры
    /// сохранённые подключения: можно переключаться, не переписывая поля
    var providers: [Provider] = Provider.defaults
    /// id выбранного провайдера
    var activeProviderID: String = Provider.defaults[0].id

    // параметры запроса
    /// отдельная модель для суб-агентов (пусто — та же, что основная)
    var subagentModel: String = ""
    /// сколько кругов «думал → сделал» разрешаем агенту
    var maxRounds: Int = 12
    /// 0 — сухо и по делу, 1 — свободно
    var temperature: Double = 0.7
    /// предел ответа в токенах: до 128k, если модель столько держит
    var maxTokens: Int = 8192
    /// GitHub: репозиторий по умолчанию вида owner/name (токен — в Keychain)
    var githubRepo: String = ""
    /// Уровень рассуждения модели: пусто = «авто» (как решит провайдер).
    /// Доступные значения подтягиваются от провайдера, а не вбиваются вручную.
    var reasoningEffort: String = ""
    /// Инструменты быстрого чата: ключи каталога QuickToolCatalog.
    var quickTools: [String] = []

    var isConfigured: Bool {
        !apiKey.trimmingCharacters(in: .whitespaces).isEmpty && hasValidURL
    }

    var hasValidURL: Bool { Settings.isValidURL(baseURL) }

    static func isValidURL(_ raw: String) -> Bool {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host?.isEmpty == false
        else { return false }
        return true
    }

    var host: String {
        URL(string: baseURL)?.host ?? baseURL
    }

    init() {}

    /// Старые сохранения не содержат новых полей — читаем по одному,
    /// иначе после обновления настройки слетали бы целиком.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Settings()
        baseURL = (try? c.decode(String.self, forKey: .baseURL)) ?? defaults.baseURL
        apiKey = (try? c.decode(String.self, forKey: .apiKey)) ?? ""
        model = (try? c.decode(String.self, forKey: .model)) ?? defaults.model
        systemPrompt = (try? c.decode(String.self, forKey: .systemPrompt)) ?? ""
        compactMode = (try? c.decode(Bool.self, forKey: .compactMode)) ?? false
        fontSize = (try? c.decode(Double.self, forKey: .fontSize)) ?? 16
        sendOnEnter = (try? c.decode(Bool.self, forKey: .sendOnEnter)) ?? false
        showTimestamps = (try? c.decode(Bool.self, forKey: .showTimestamps)) ?? false
        expandSteps = (try? c.decode(Bool.self, forKey: .expandSteps)) ?? true
        wrapCode = (try? c.decode(Bool.self, forKey: .wrapCode)) ?? true
        subagentModel = (try? c.decode(String.self, forKey: .subagentModel)) ?? ""
        maxRounds = (try? c.decode(Int.self, forKey: .maxRounds)) ?? defaults.maxRounds
        providers = (try? c.decode([Provider].self, forKey: .providers)) ?? Provider.defaults
        activeProviderID = (try? c.decode(String.self, forKey: .activeProviderID)) ?? defaults.activeProviderID
        temperature = (try? c.decode(Double.self, forKey: .temperature)) ?? defaults.temperature
        maxTokens = (try? c.decode(Int.self, forKey: .maxTokens)) ?? defaults.maxTokens
        githubRepo = (try? c.decode(String.self, forKey: .githubRepo)) ?? ""
        reasoningEffort = (try? c.decode(String.self, forKey: .reasoningEffort)) ?? ""
        quickTools = (try? c.decode([String].self, forKey: .quickTools)) ?? []
    }
}

// ── Пользовательский инструмент ─────────────────────────────
/// Инструмент, который агент (или пользователь) описал сам.
/// Тело — Python-код; аргументы приходят в переменной `args`.
struct CustomTool: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var description: String
    /// имена аргументов
    var params: [String] = []
    /// Тело инструмента. Зависит от runtime:
    /// python — код с `args` (dict) и print; js — код с `args` и console.log;
    /// shell — команды мини-ОС с подстановкой {{аргумент}};
    /// http — тело запроса (может быть пустым), адрес в `url`.
    var code: String
    /// Исполнитель: python | js | shell | http
    var runtime: String = "python"
    /// Для runtime http: адрес с подстановками {{аргумент}}
    var url: String = ""
    /// Для runtime http: GET | POST | PUT | DELETE
    var method: String = "GET"

    enum CodingKeys: String, CodingKey {
        case id, name, description, params, code, runtime, url, method
    }

    init(id: UUID = UUID(), name: String, description: String, params: [String] = [],
         code: String, runtime: String = "python", url: String = "", method: String = "GET") {
        self.id = id; self.name = name; self.description = description
        self.params = params; self.code = code; self.runtime = runtime
        self.url = url; self.method = method
    }

    /// Старые сохранённые инструменты не знают новых полей — читаем мягко.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        params = (try? c.decode([String].self, forKey: .params)) ?? []
        code = (try? c.decode(String.self, forKey: .code)) ?? ""
        runtime = (try? c.decode(String.self, forKey: .runtime)) ?? "python"
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        method = (try? c.decode(String.self, forKey: .method)) ?? "GET"
    }
}

// ── Запись консоли ───────────────────────────────────────────
struct ConsoleEntry: Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var code: String
    var output: String
    var ok: Bool
}

// ── Провайдер (подключение к шлюзу) ──────────────────────────
/// Одно подключение: адрес, ключ, выбранная модель и кэш списка моделей,
/// чтобы не тянуть /v1/models каждый раз.
struct Provider: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var baseURL: String
    var apiKey: String = ""
    var model: String = ""
    /// кэш списка моделей провайдера (в памяти, персистится отдельно)
    var models: [String] = []
    var modelsAt: Date?

    static let defaults: [Provider] = [
        Provider(id: "agentrouter", name: "AgentRouter",
                 baseURL: "https://agentrouter.org/v1", model: "gpt-5.6-sol",
                 models: KnownModels.fallback),
        Provider(id: "openai", name: "OpenAI",
                 baseURL: "https://api.openai.com/v1", model: "gpt-4o",
                 models: ["gpt-4o", "gpt-4o-mini", "gpt-4.1", "o4-mini"]),
        Provider(id: "openrouter", name: "OpenRouter",
                 baseURL: "https://openrouter.ai/api/v1", model: "",
                 models: []),
        Provider(id: "local", name: "Свой сервер",
                 baseURL: "http://192.168.1.10:11434/v1", model: "",
                 models: []),
    ]
}

// ── Модели шлюза ─────────────────────────────────────────────
enum KnownModels {
    /// Список по умолчанию, пока не спросили /v1/models.
    static let fallback = [
        "gpt-5.6-sol", "gpt-6-astra", "claude-opus-5",
        "glm-5.3", "deepseek-v4-flash", "gemini-4-neon",
    ]

    /// Модели, которые хуже держат формат вызова инструментов:
    /// им агентский режим показываем с оговоркой.
    static func isWeakAtTools(_ m: String) -> Bool {
        let id = m.lowercased()
        return id.contains("flash") || id.contains("mini")
    }
}
