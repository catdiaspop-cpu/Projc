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
    var apiKey: String = ""
    var model: String = "gpt-6.2-astra"
    var systemPrompt: String = ""

    /// Ключ хранится в Keychain, но демо-режим можно включить и без него.
    var isConfigured: Bool {
        !apiKey.trimmingCharacters(in: .whitespaces).isEmpty && URL(string: baseURL) != nil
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
