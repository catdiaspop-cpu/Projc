import Foundation

/// Демо-контент: показывает интерфейс живым, пока не подключён мост.
/// Это важно, потому что без ключа приложение должно выглядеть и вести себя
/// как готовый продукт, а не как пустая форма.
enum Demo {
    static func text() -> String {
        """
        Это демонстрация интерфейса — ответ приходит локально, сеть не используется.

        **Что уже работает**
        - стриминг по словам, как в настоящем чате
        - остановка генерации
        - история чатов и смена модели

        ```swift
        let bridge = Bridge(base: "https://…")
        try await bridge.chat("привет")
        ```

        > Чтобы получить настоящие ответы, укажи Base URL и ключ в настройках.

        | Шаг | Где |
        |---|---|
        | 1 | Поднять мост на сервере |
        | 2 | Вставить адрес в настройки |
        | 3 | Спросить что угодно |
        """
    }

    static let suggestions: [(String, String)] = [
        ("Как работает OAuth?", "Объясни простыми словами, как работает OAuth 2.0"),
        ("Спланируй проект", "Помоги спланировать проект: мобильный чат к своему API"),
        ("Разбери код", "Проверь мой код и укажи слабые места:\n\n"),
        ("Идея мультика", "Придумай идею короткого мультфильма и опиши три кадра раскадровки"),
    ]
}

extension Demo {
    /// Ответ агента в демо-режиме: настоящий JSON-вызов инструмента,
    /// чтобы демо шло ровно тем же путём, что и живой ответ шлюза.
    static func agentReply(hasProject: Bool) -> String {
        if hasProject {
            return #"""
            Сейчас поправлю заголовок на странице.

            {"tool":"replace","path":"index.html","find":"<h1>Привет</h1>","replace":"<h1>Привет, это AgentChat</h1>"}

            Готово: заголовок обновлён.
            """#
        }
        return #"""
        Сделаю стартовую страницу: один файл, без зависимостей, превью откроется сразу.

        {"tool":"write","path":"index.html","content":"<!doctype html>\n<html lang=\"ru\">\n<head>\n  <meta charset=\"utf-8\">\n  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n  <title>Мой проект</title>\n  <style>\n    body { margin:0; font:16px/1.5 -apple-system, system-ui, sans-serif;\n           background:#0b0f16; color:#e9eff7; display:grid; place-items:center;\n           min-height:100vh; }\n    h1 { font-size:32px; background:linear-gradient(90deg,#6e8bff,#a855f7);\n         -webkit-background-clip:text; color:transparent; }\n    p { color:#93a1b3; }\n  </style>\n</head>\n<body>\n  <main>\n    <h1>Привет, это AgentChat</h1>\n    <p>Файл написан агентом. Открой превью — страница уже работает.</p>\n  </main>\n</body>\n</html>"}

        Дальше могу добавить кнопку, форму или подключить React.
        """#
    }
}
