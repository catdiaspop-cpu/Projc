import Foundation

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

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

// ── Чат ──────────────────────────────────────────────────────
struct Chat: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String = ""
    var messages: [ChatMessage] = []
    var createdAt = Date()

    var displayTitle: String {
        title.isEmpty ? "Новый чат" : title
    }
}

// ── Настройки подключения ────────────────────────────────────
struct Settings: Codable, Equatable {
    var baseURL: String = "https://agentrouter.org/v1"
    /// Ключ шлюза. Через мост он не нужен: мост держит его у себя,
    /// а приложение ходит по GitHub-токену.
    var apiKey: String = ""
    var model: String = "gpt-6.2-astra"
    var systemPrompt: String = ""
    /// настройки интерфейса — чтобы приложение можно было подогнать под себя
    var compactMode: Bool = false
    var fontSize: Double = 16
    var sendOnEnter: Bool = false
    var showTimestamps: Bool = false

    /// Мост: адрес есть, ключ не нужен — авторизация по GitHub-токену.
    var isBridge: Bool {
        Settings.isValidURL(baseURL) && (URL(string: baseURL)?.host ?? "").hasSuffix("app.github.dev")
    }

    /// Для запросов нужен рабочий адрес и (для моста — GitHub-токен вместо ключа).
    var isConfigured: Bool {
        isBridge || !apiKey.trimmingCharacters(in: .whitespaces).isEmpty && hasValidURL
    }

    var hasValidURL: Bool { Settings.isValidURL(baseURL) }

    /// Адрес ведёт на мост, а не прямо в шлюз.
    var isBridgeAddress: Bool {
        let host = URL(string: baseURL)?.host ?? ""
        return host.hasSuffix("app.github.dev") || host.hasSuffix("trycloudflare.com")
    }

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
}

// ── Модели ──────────────────────────────────────────────────
//  Список по умолчанию — то, что реально доступно в группе `default`.
//  Полный список подтягивается с /v1/models кнопкой в настройках.
enum KnownModels {
    static let fallback = ["gpt-6.2-astra", "gpt-6.2-sol"]

    static func isGemini(_ m: String) -> Bool {
        m.lowercased().contains("gemini")
    }
}
