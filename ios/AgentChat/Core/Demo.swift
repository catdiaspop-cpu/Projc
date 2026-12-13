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
    /// Ответ агента в демо-режиме: показывает шаги и вносит настоящий файл,
    /// чтобы превью и папка проекта вели себя как в жизни.
    static func agentReply(hasProject: Bool) -> String {
        if hasProject {
            return """
            Прочитал проект и добавил заголовок на страницу.

            ```tool
            replace path="index.html"
            <h1>Привет</h1>
            ---
            <h1>Привет, это AgentChat</h1>
            ```
            """
        }
        return """
        Сделал стартовую страницу: минимальный валидный HTML без зависимостей,
        чтобы превью открылось сразу.

        ```tool
        write path="index.html"
        <!doctype html>
        <html lang="ru">
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <title>Мой проект</title>
          <style>
            body { margin:0; font:16px/1.5 -apple-system, system-ui, sans-serif;
                   background:#0b0f16; color:#e9eff7; display:grid; place-items:center;
                   min-height:100vh; }
            h1 { font-size:32px; background:linear-gradient(90deg,#6e8bff,#a855f7);
                 -webkit-background-clip:text; color:transparent; }
            p { color:#93a1b3; }
          </style>
        </head>
        <body>
          <main>
            <h1>Привет, это AgentChat</h1>
            <p>Файл написан агентом. Открой превью — страница уже работает.</p>
          </main>
        </body>
        </html>
        ```

        Дальше могу добавить кнопку, форму или подключить React.
        """
    }
}
