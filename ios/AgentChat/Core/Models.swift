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

    // параметры запроса
    /// отдельная модель для суб-агентов (пусто — та же, что основная)
    var subagentModel: String = ""
    /// сколько кругов «думал → сделал» разрешаем агенту
    var maxRounds: Int = 12
    /// 0 — сухо и по делу, 1 — свободно
    var temperature: Double = 0.7
    /// предел ответа в токенах: до 128k, если модель столько держит
    var maxTokens: Int = 8192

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
        temperature = (try? c.decode(Double.self, forKey: .temperature)) ?? defaults.temperature
        maxTokens = (try? c.decode(Int.self, forKey: .maxTokens)) ?? defaults.maxTokens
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
    /// Python-код. Внутри доступны `args` (dict) и `print` → stdout.
    var code: String
}

// ── Запись консоли ───────────────────────────────────────────
struct ConsoleEntry: Identifiable, Equatable {
    var id = UUID()
    var date = Date()
    var code: String
    var output: String
    var ok: Bool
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
