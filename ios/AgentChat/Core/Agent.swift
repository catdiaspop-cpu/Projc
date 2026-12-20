import Foundation

// ─────────────────────────────────────────────────────────────
//  Агент: модель просит инструменты, приложение их выполняет
//  в файловой системе чата и возвращает результат обратно.
//
//  Формат намеренно простой и текстовый: не все шлюзы одинаково
//  поддерживают нативный tool-calling, а блок ```tool …``` понимают
//  все. Это делает режим агента работоспособным на любой модели.
// ─────────────────────────────────────────────────────────────

// ── Шаг ──────────────────────────────────────────────────────
struct AgentStep: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case read, write, edit, list, create, delete, move, run, note, error
        /// поиск по файлам проекта
        case search
        /// суб-агент: отдельный исполнитель со своей моделью
        case delegate
        /// размер и состав проекта
        case stats
        /// запуск Python-кода
        case python
        /// пользовательский инструмент
        case custom
        /// поиск в интернете (DuckDuckGo)
        case web
        /// чтение веб-страницы
        case fetch
        /// команда мини-ОС
        case shell
        /// JavaScript
        case js
        /// GitHub: репозитории, файлы, Actions
        case github
    }

    var id = UUID()
    var kind: Kind
    /// что именно делали: путь, команда или пояснение
    var target: String
    /// короткий итог: «12 строк», «создан», «не найдено»
    var result: String
    var createdAt = Date()

    var icon: String {
        switch kind {
        case .read: return "doc.text"
        case .write: return "square.and.pencil"
        case .edit: return "wand.and.stars"
        case .list: return "list.bullet.rectangle"
        case .create: return "folder.badge.plus"
        case .delete: return "trash"
        case .move: return "arrow.right.doc.on.clipboard"
        case .run: return "terminal"
        case .note: return "text.alignleft"
        case .search: return "magnifyingglass"
        case .delegate: return "person.2.fill"
        case .stats: return "chart.pie"
        case .python: return "terminal.fill"
        case .custom: return "puzzlepiece.extension.fill"
        case .web: return "globe"
        case .fetch: return "doc.text.magnifyingglass"
        case .shell: return "terminal"
        case .js: return "chevron.left.forwardslash.chevron.right"
        case .github: return "arrow.triangle.branch"
        case .error: return "exclamationmark.triangle"
        }
    }

    var title: String {
        switch kind {
        case .read: return "прочитал"
        case .write: return "записал"
        case .edit: return "изменил"
        case .list: return "посмотрел"
        case .create: return "создал"
        case .delete: return "удалил"
        case .move: return "переместил"
        case .run: return "проверил"
        case .note: return "план"
        case .search: return "нашёл"
        case .delegate: return "суб-агент"
        case .stats: return "проект"
        case .python: return "python"
        case .custom: return "инструмент"
        case .web: return "веб-поиск"
        case .fetch: return "страница"
        case .shell: return "оболочка"
        case .js: return "js"
        case .github: return "github"
        case .error: return "ошибка"
        }
    }
}

// ── Разбор ответа модели на «мысли» и «вызовы» ───────────────
enum AgentProtocol {

    struct Call {
        let tool: String
        let args: [String: String]
        let raw: String
        /// id нативного вызова: по нему шлюз сопоставляет результат
        var id: String = UUID().uuidString
        /// аргументы в JSON — в таком виде их ждёт поле tool_calls
        var argumentsJSON: String {
            (try? JSONSerialization.data(withJSONObject: args, options: [.sortedKeys]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        }
    }

    struct Parsed {
        /// текст, который показываем пользователю как ответ агента
        let prose: String
        /// что просит сделать модель
        let calls: [Call]
    }

    /// Разбор ответа агента: только JSON-вызовы инструментов.
    ///
    /// Угадывать по тексту («наверное, он хотел записать index.html»)
    /// мы перестали: это давало ложные действия и обрезанные ответы.
    /// Понимаем два вида JSON, оба встречаются у шлюзов:
    ///   {"tool":"write","path":"index.html","content":"…"}
    ///   {"name":"write","arguments":{"path":"index.html","content":"…"}}
    /// Плюс массив таких объектов и нативные OpenAI `tool_calls`.
    /// Всё остальное — обычный текст ответа.
    static func parse(_ text: String, workspace: String? = nil) -> Parsed {
        guard let calls = jsonCalls(in: text) else {
            return Parsed(prose: text.trimmingCharacters(in: .whitespacesAndNewlines), calls: [])
        }
        return Parsed(prose: stripJSON(calls.rawJSON, from: text), calls: calls.calls)
    }

    static let knownTools: Set<String> = [
        "read", "открыть", "write", "записать", "replace", "заменить",
        "create", "создать", "mkdir", "delete", "удалить", "move", "переместить",
        "list", "список", "ls", "run", "проверить", "note", "план",
        "search", "поиск", "grep", "stats", "статистика", "delegate", "субагент", "subagent",
        "python", "py", "define_tool",
        "web_search", "web", "поиск_в_сети", "web_fetch", "fetch", "shell", "sh", "js", "javascript",
        "append", "дописать",
        "gh_me", "gh_repos", "gh_repo", "gh_list", "gh_read", "gh_write", "gh_delete",
        "gh_branches", "gh_commits", "gh_workflows", "gh_runs", "gh_run", "gh_rerun",
        "gh_rerun_failed", "gh_failures", "gh_issues", "gh_issue", "gh_prs", "github",
    ]

    static func isKnownTool(_ tool: String) -> Bool { knownTools.contains(tool.lowercased()) }

    // ── JSON-вызовы ───────────────────────────────────────────
    /// Достаём вызовы из любого JSON-фрагмента ответа. Возвращаем и сам
    /// фрагмент, чтобы вырезать его из текста, который видит пользователь.
    static func jsonCalls(in text: String) -> (calls: [Call], rawJSON: String)? {
        guard let fragment = jsonFragment(in: text),
              let root = parseJSON(fragment) else { return nil }

        var items: [[String: Any]] = []
        if let array = root as? [Any] {
            items = array.compactMap { $0 as? [String: Any] }
        } else if let dict = root as? [String: Any] {
            if let calls = dict["tool_calls"] as? [[String: Any]] { items = calls }
            else if let calls = dict["calls"] as? [[String: Any]] { items = calls }
            else { items = [dict] }
        }

        var calls: [Call] = []
        for item in items {
            if let call = call(from: item) { calls.append(call) }
        }
        guard !calls.isEmpty else { return nil }
        return (calls, fragment)
    }

    /// Один объект → вызов. Понимает и плоский вид, и вложенный `arguments`.
    static func jsonCall(from item: [String: Any]) -> Call? { call(from: item) }

    private static func call(from item: [String: Any]) -> Call? {
        var dict = item
        if let fn = item["function"] as? [String: Any] {
            dict = fn
        }
        if let rawArgs = dict["arguments"] as? String,
           let parsed = parseJSON(rawArgs) as? [String: Any] {
            dict.merge(parsed) { _, new in new }
        } else if let args = dict["arguments"] as? [String: Any] {
            dict.merge(args) { _, new in new }
        }

        let rawName = (dict["tool"] as? String) ?? (dict["name"] as? String)
            ?? (item["tool"] as? String) ?? (item["name"] as? String) ?? ""
        let tool = rawName.lowercased().trimmingCharacters(in: .whitespaces)
        guard !tool.isEmpty, tool.count < 48 else { return nil }
        // известные инструменты пропускаем сразу, остальные могут оказаться
        // пользовательскими — их проверит AppStore по списку CustomTool
        if !isKnownTool(tool) && !looksLikeToolName(tool) { return nil }

        var args: [String: String] = [:]
        for (key, value) in dict {
            if ["tool", "name", "arguments", "function", "type", "id"].contains(key) { continue }
            if let string = value as? String { args[key] = string }
            else if let number = value as? NSNumber { args[key] = number.stringValue }
        }
        let identifier = (item["id"] as? String) ?? (dict["id"] as? String) ?? UUID().uuidString
        return Call(tool: tool, args: args, raw: rawName, id: identifier)
    }

    /// Имя инструмента, заданное не нами: только латиница, цифры, _ и -
    private static func looksLikeToolName(_ name: String) -> Bool {
        let ok = name.unicodeScalars.allSatisfy { c in
            (c.value >= 97 && c.value <= 122) || (c.value >= 48 && c.value <= 57) || c == "_" || c == "-"
        }
        return ok && name.count >= 2
    }

    /// Первый полноценный JSON-объект или массив в тексте.
    static func jsonFragment(in text: String) -> String? {
        guard let start = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = start
        while index < text.endIndex {
            let char = text[index]
            if escaped { escaped = false }
            else if char == "\\" && inString { escaped = true }
            else if char == "\"" { inString.toggle() }
            else if !inString {
                if char == "{" || char == "[" { depth += 1 }
                if char == "}" || char == "]" {
                    depth -= 1
                    if depth == 0 { return String(text[start...index]) }
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    static func parseJSON(_ raw: String) -> Any? {
        guard let data = raw.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    private static func stripJSON(_ fragment: String, from text: String) -> String {
        guard let range = text.range(of: fragment) else {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var out = text
        out.removeSubrange(range)
        out = out.replacingOccurrences(of: "```json", with: "")
        out = out.replacingOccurrences(of: "```", with: "")
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // ── Инструменты для шлюза ───────────────────────────────
    /// Описание инструментов в формате OpenAI. Отдаём их в запросе — модель
    /// вызывает их как положено, а не пишет прозу про «сейчас запишу файл».
    static let toolSpecs: [ToolSpec] = [
        ToolSpec(name: "list", description: "Показать файлы в папке проекта",
                 parameters: [.init(name: "path", description: "папка, \".\" для корня", required: false)]),
        ToolSpec(name: "read", description: "Прочитать файл",
                 parameters: [.init(name: "path", description: nil, required: true)]),
        ToolSpec(name: "write", description: "Создать или перезаписать файл целиком",
                 parameters: [.init(name: "path", description: nil, required: true),
                              .init(name: "content", description: "содержимое файла целиком", required: true)]),
        ToolSpec(name: "replace", description: "Заменить фрагмент в файле",
                 parameters: [.init(name: "path", description: nil, required: true),
                              .init(name: "find", description: "старый текст, встречается ровно один раз", required: true),
                              .init(name: "replace", description: "новый текст", required: true)]),
        ToolSpec(name: "create", description: "Создать папку",
                 parameters: [.init(name: "path", description: nil, required: true)]),
        ToolSpec(name: "delete", description: "Удалить файл или папку",
                 parameters: [.init(name: "path", description: nil, required: true)]),
        ToolSpec(name: "move", description: "Переместить или переименовать",
                 parameters: [.init(name: "from", description: nil, required: true),
                              .init(name: "to", description: nil, required: true)]),
        ToolSpec(name: "search", description: "Найти текст по всем файлам проекта",
                 parameters: [.init(name: "query", description: "что искать", required: true)]),
        ToolSpec(name: "stats", description: "Сколько файлов и сколько места занимает проект",
                 parameters: []),
        ToolSpec(name: "delegate", description: "Поручить подзадачу суб-агенту: он прочитает файлы и вернёт короткий разбор или готовый код",
                 parameters: [.init(name: "task", description: "что именно должен сделать суб-агент", required: true),
                              .init(name: "path", description: "файл или папка, если важна конкретная часть", required: false)]),
        ToolSpec(name: "python", description: "Выполнить Python-код и получить stdout/stderr. Подходит для расчётов, парсинга и работы с файлами",
                 parameters: [.init(name: "code", description: "Python-код; print() уходит в результат", required: true)]),
        ToolSpec(name: "web_search", description: "Поиск в интернете (DuckDuckGo, без ключа): новости, факты, документация. Результат — заголовки, ссылки и сниппеты",
                 parameters: [.init(name: "query", description: "поисковый запрос", required: true)]),
        ToolSpec(name: "web_fetch", description: "Прочитать веб-страницу и вернуть её текст",
                 parameters: [.init(name: "url", description: "адрес страницы", required: true)]),
        ToolSpec(name: "shell", description: "Команда локальной мини-ОС по файлам проекта: ls, cd, cat, grep, find, tree, wc, echo > файл, python <файл>, node <файл>",
                 parameters: [.init(name: "command", description: "команда, например: ls или grep TODO", required: true)]),
        ToolSpec(name: "js", description: "Выполнить JavaScript (WebKit) и получить console.log. Быстрее Python, без загрузки движка",
                 parameters: [.init(name: "code", description: "JS-код; console.log уходит в результат", required: true)]),
        ToolSpec(name: "append", description: "Дописать текст в конец файла, не перезаписывая его",
                 parameters: [.init(name: "path", description: nil, required: true),
                              .init(name: "content", description: "что дописать", required: true)]),
        ToolSpec(name: "gh_me", description: "GitHub: под каким аккаунтом вошли",
                 parameters: []),
        ToolSpec(name: "gh_repos", description: "GitHub: мои репозитории",
                 parameters: []),
        ToolSpec(name: "gh_repo", description: "GitHub: информация о репозитории",
                 parameters: [.init(name: "repo", description: "owner/name, пусто — репозиторий из настроек", required: false)]),
        ToolSpec(name: "gh_list", description: "GitHub: файлы папки в репозитории",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "path", description: "папка, пусто — корень", required: false),
                              .init(name: "ref", description: "ветка или sha", required: false)]),
        ToolSpec(name: "gh_read", description: "GitHub: прочитать файл из репозитория",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "path", description: nil, required: true),
                              .init(name: "ref", description: "ветка или sha", required: false)]),
        ToolSpec(name: "gh_write", description: "GitHub: создать/обновить файл (это сразу коммит)",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "path", description: nil, required: true),
                              .init(name: "content", description: "содержимое файла целиком", required: true),
                              .init(name: "message", description: "сообщение коммита", required: false),
                              .init(name: "branch", description: "ветка", required: false)]),
        ToolSpec(name: "gh_delete", description: "GitHub: удалить файл (коммит)",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "path", description: nil, required: true),
                              .init(name: "message", description: "сообщение коммита", required: false),
                              .init(name: "branch", description: "ветка", required: false)]),
        ToolSpec(name: "gh_branches", description: "GitHub: ветки репозитория",
                 parameters: [.init(name: "repo", description: "owner/name", required: false)]),
        ToolSpec(name: "gh_commits", description: "GitHub: последние коммиты",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "branch", description: "ветка", required: false)]),
        ToolSpec(name: "gh_workflows", description: "GitHub: список Actions workflow (id нужен для gh_run)",
                 parameters: [.init(name: "repo", description: "owner/name", required: false)]),
        ToolSpec(name: "gh_runs", description: "GitHub: последние запуски Actions со статусами",
                 parameters: [.init(name: "repo", description: "owner/name", required: false)]),
        ToolSpec(name: "gh_run", description: "GitHub: запустить workflow (workflow_dispatch). workflow — id или имя файла из gh_workflows",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "workflow", description: "id или файл, например ios.yml", required: true),
                              .init(name: "ref", description: "ветка, по умолчанию main", required: false)]),
        ToolSpec(name: "gh_rerun", description: "GitHub: перезапустить прогон Actions целиком",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "run_id", description: "id прогона из gh_runs", required: true)]),
        ToolSpec(name: "gh_rerun_failed", description: "GitHub: перезапустить только упавшие jobs прогона",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "run_id", description: "id прогона из gh_runs", required: true)]),
        ToolSpec(name: "gh_failures", description: "GitHub: разобрать падение прогона: jobs, упавшие шаги, аннотации. Смотри это ПЕРЕД правками",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "run_id", description: "id прогона из gh_runs", required: true)]),
        ToolSpec(name: "gh_issues", description: "GitHub: открытые issues",
                 parameters: [.init(name: "repo", description: "owner/name", required: false)]),
        ToolSpec(name: "gh_issue", description: "GitHub: создать issue",
                 parameters: [.init(name: "repo", description: "owner/name", required: false),
                              .init(name: "title", description: nil, required: true),
                              .init(name: "body", description: nil, required: false)]),
        ToolSpec(name: "gh_prs", description: "GitHub: открытые pull requests",
                 parameters: [.init(name: "repo", description: "owner/name", required: false)]),
        ToolSpec(name: "define_tool", description: "Создать новый инструмент (протокол AgentChat Tools v2) и вызывать его по имени. runtime: python (args-dict, print), js (args, console.log), shell (команды мини-ОС, подстановка {{аргумент}}), http (запрос на url с {{аргумент}}, code — тело запроса)",
                 parameters: [.init(name: "name", description: "имя инструмента, латиницей без пробелов", required: true),
                              .init(name: "description", description: "что делает инструмент", required: true),
                              .init(name: "params", description: "имена аргументов через запятую", required: false),
                              .init(name: "runtime", description: "python | js | shell | http, по умолчанию python", required: false),
                              .init(name: "url", description: "для runtime http: адрес, можно с {{аргумент}}", required: false),
                              .init(name: "method", description: "для runtime http: GET/POST/PUT/DELETE", required: false),
                              .init(name: "code", description: "тело инструмента под выбранный runtime", required: true)]),
    ]

    // ── Инструкция для модели ───────────────────────────────
    /// Коротко: без примеров разметки. Формат вызова задаёт сам шлюз
    /// (tools), поэтому в промпте только правила работы.
    static func systemPrompt(project: String, outline: String, canRun: Bool) -> String {
        """
        Агент AgentChat. Работаешь с файлами проекта «\(project)» через инструменты.

        Сейчас в проекте:
        \(outline)

        Правила:
        1. Не спрашивай разрешения — вызывай инструменты сразу.
        2. Сначала list/read, потом правь. Имена файлов не выдумывай.
        3. Файл целиком — write; мелкая правка — replace.
        4. После действий — итог в одно-два предложения по-русски: что сделано.
        5. Сайт = index.html со стилями внутри, чтобы превью открылось сразу.
        6. Большая подзадача (разобрать файл, придумать структуру, написать блок кода)
           — вызывай delegate: суб-агент вернёт выжимку, и ты не забьёшь себе контекст.
        7. Считать, парсить, проверять данные — вызывай python. Код печатает результат
           через print(), он вернётся тебе. Файлы проекта доступны по пути из поля «Файлы».
        8. Факты, новости, документация — web_search (DuckDuckGo), страницу целиком — web_fetch.
           Не выдумывай то, что можно проверить поиском.
        9. Быстрые команды по проекту — shell (ls/cat/grep/find), вычисления без Python — js.
        9б. GitHub (если подключён): gh_* — репозитории, файлы (gh_write = коммит),
           Actions: gh_runs смотреть, gh_failures разбирать ПЕРЕД правками,
           gh_run запускать, gh_rerun_failed перезапускать упавшее.
           Цикл починки CI: gh_failures → gh_read → gh_write → gh_runs.
        10. Вызывай ТОЛЬКО инструменты из списка. Не выдумывай имён вроде
           run_hello: такого инструмента нет, получишь ошибку.
        11. Свои инструменты — протокол AgentChat Tools v2:
           define_tool(name, runtime, params, code/url) с runtime python|js|shell|http,
           либо файл .agentchat/tools.json в проекте: {"tools":[{name, description,
           runtime, params, code, url, method}]} — подхватится сам.
        12. Если задача повторяется — создай свой инструмент через define_tool
           (тело на Python, аргументы в args["имя"]) и вызывай его по имени.
        \(canRun ? "7. Превью можно проверить вызовом run." : "")
        """
    }
}

// ── Описание инструмента для шлюза ───────────────────────────
/// Формат `tools` из OpenAI API, но типизированный — иначе JSONEncoder
/// не умеет кодировать словари с `Any`.
struct ToolSpec: Encodable {
    struct Property: Encodable {
        let name: String
        let description: String?
        let required: Bool
    }

    struct Function: Encodable {
        struct Parameters: Encodable {
            let type = "object"
            let properties: [String: Detail]
            let required: [String]

            struct Detail: Encodable {
                let type = "string"
                let description: String?
            }
        }
        let name: String
        let description: String
        let parameters: Parameters
    }

    let type = "function"
    let function: Function

    init(name: String, description: String, parameters: [Property]) {
        var properties: [String: Function.Parameters.Detail] = [:]
        for parameter in parameters {
            properties[parameter.name] = Function.Parameters.Detail(
                description: parameter.description
            )
        }
        self.function = Function(
            name: name,
            description: description,
            parameters: Function.Parameters(
                properties: properties,
                required: parameters.filter { $0.required }.map { $0.name }
            )
        )
    }
}

// ── Выполнение ───────────────────────────────────────────────
struct AgentRunner {
    let workspaceID: String

    func perform(_ call: AgentProtocol.Call) -> AgentStep {
        switch call.tool {
        case "read", "открыть":
            guard let path = call.args["path"] ?? call.args["файл"] else {
                return .init(kind: .error, target: "read", result: "не указан path")
            }
            guard let text = WorkspaceService.read(workspaceID, path: path) else {
                return .init(kind: .error, target: path, result: "файл не найден")
            }
            return .init(kind: .read, target: path, result: "\(text.split(separator: "\n").count) строк")

        case "write", "записать":
            guard let path = call.args["path"] else {
                return .init(kind: .error, target: "write", result: "не указан path")
            }
            let content = call.args["content"] ?? ""
            let existed = WorkspaceService.read(workspaceID, path: path) != nil
            guard WorkspaceService.write(workspaceID, path: path, content: content) else {
                return .init(kind: .error, target: path, result: "не удалось записать")
            }
            return .init(kind: existed ? .edit : .write, target: path,
                         result: "\(content.split(separator: "\n").count) строк")

        case "append", "дописать":
            guard let path = call.args["path"] else {
                return .init(kind: .error, target: "append", result: "не указан path")
            }
            let old = WorkspaceService.read(workspaceID, path: path) ?? ""
            let content = call.args["content"] ?? ""
            guard WorkspaceService.write(workspaceID, path: path, content: old + content) else {
                return .init(kind: .error, target: path, result: "не удалось записать")
            }
            return .init(kind: .edit, target: path, result: "дописано \(content.count) символов")

        case "replace", "заменить":
            guard let path = call.args["path"],
                  let find = call.args["find"], let replacement = call.args["replace"] else {
                return .init(kind: .error, target: "replace", result: "нужны path, find и replace")
            }
            switch WorkspaceService.replace(workspaceID, path: path, find: find, replace: replacement) {
            case .ok: return .init(kind: .edit, target: path, result: "фрагмент заменён")
            case .notFound: return .init(kind: .error, target: path, result: "фрагмент не найден")
            case .notUnique: return .init(kind: .error, target: path, result: "фрагмент встречается больше одного раза")
            }

        case "create", "создать", "mkdir":
            guard let path = call.args["path"] else {
                return .init(kind: .error, target: "create", result: "не указан path")
            }
            return .init(kind: .create, target: path,
                         result: WorkspaceService.mkdir(workspaceID, path: path) ? "папка создана" : "не получилось")

        case "delete", "удалить":
            guard let path = call.args["path"] else {
                return .init(kind: .error, target: "delete", result: "не указан path")
            }
            return .init(kind: .delete, target: path,
                         result: WorkspaceService.delete(workspaceID, path: path) ? "удалено" : "не найдено")

        case "move", "переместить":
            guard let from = call.args["from"] ?? call.args["path"], let to = call.args["to"] else {
                return .init(kind: .error, target: "move", result: "нужны from и to")
            }
            return .init(kind: .move, target: "\(from) → \(to)",
                         result: WorkspaceService.move(workspaceID, from: from, to: to) ? "готово" : "не получилось")

        case "list", "список", "ls":
            let path = call.args["path"] ?? ""
            let items = WorkspaceService.list(workspaceID, path: path)
            return .init(kind: .list, target: path.isEmpty ? "корень" : path,
                         result: items.isEmpty ? "пусто" : "\(items.count) объектов")

        case "run", "проверить":
            // полноценного рантайма на устройстве нет: проверяем, что есть точка входа
            let point = WorkspaceService.entryPoint(workspaceID)
            return .init(kind: .run, target: point ?? "превью",
                         result: point == nil ? "нет index.html — превью покажет заглушку" : "превью готово")

        case "search", "поиск", "grep":
            let query = call.args["query"] ?? call.args["text"] ?? call.args["q"] ?? ""
            guard !query.isEmpty else {
                return .init(kind: .error, target: "search", result: "не указан query")
            }
            let hits = WorkspaceService.search(workspaceID, query: query, limit: 30)
            let label = hits.isEmpty ? "ничего не нашёл" : "\(hits.count) совпадений"
            return .init(kind: .search, target: query, result: label)

        case "stats", "статистика":
            let count = WorkspaceService.fileCount(workspaceID)
            let size = WorkspaceService.totalSize(workspaceID)
            return .init(kind: .stats, target: "проект",
                         result: "\(count) файлов · \(Self.humanSize(size))")

        case "delegate", "субагент", "subagent":
            // настоящая работа происходит в AppStore (нужен доступ к сети),
            // здесь только фиксируем, что поручение принято
            let task = call.args["task"] ?? call.args["prompt"] ?? ""
            guard !task.isEmpty else {
                return .init(kind: .error, target: "delegate", result: "не указана задача")
            }
            return .init(kind: .delegate, target: String(task.prefix(48)),
                         result: "суб-агент работает…")

        case "python", "py":
            guard let code = call.args["code"], !code.isEmpty else {
                return .init(kind: .error, target: "python", result: "не указан code")
            }
            let head = String(code.split(separator: "\n").first ?? "")
            return .init(kind: .python, target: String(head.prefix(60)), result: "выполняется…")

        case "define_tool":
            guard let name = call.args["name"], !name.isEmpty else {
                return .init(kind: .error, target: "define_tool", result: "не указано имя")
            }
            return .init(kind: .custom, target: name, result: "инструмент создан")

        case "note", "план":
            return .init(kind: .note, target: "", result: call.raw.prefix(200).description)

        default:
            return .init(kind: .error, target: call.tool, result: "неизвестный инструмент")
        }
    }

    static func humanSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
    }

    /// Результат вызова в том виде, в каком его увидит модель.
    /// `limit` — сколько символов отдаём: длинный файл целиком в запросе
    /// раздувает контекст и шлюз отвечает 400.
    func feedback(_ call: AgentProtocol.Call, limit: Int = 4_000) -> String {
        switch call.tool {
        case "read", "открыть":
            guard let path = call.args["path"] else { return "ОШИБКА: не указан path" }
            guard let text = WorkspaceService.read(workspaceID, path: path) else {
                return "ОШИБКА: файл \(path) не найден"
            }
            if text.count > limit {
                return String(text.prefix(limit)) + "\n… (файл длиннее, показано \(limit) символов из \(text.count))"
            }
            return text
        case "list", "список", "ls":
            let path = call.args["path"] ?? ""
            let items = WorkspaceService.list(workspaceID, path: path)
            if items.isEmpty { return "(пусто)" }
            let lines = items.prefix(120).map { $0.isDirectory ? $0.name + "/" : "\($0.name) (\($0.size) B)" }
            return lines.joined(separator: "\n")
        case "search", "поиск", "grep":
            let query = call.args["query"] ?? call.args["text"] ?? ""
            let hits = WorkspaceService.search(workspaceID, query: query, limit: 30)
            if hits.isEmpty { return "(ничего не найдено)" }
            return hits.joined(separator: "\n")
        case "stats", "статистика":
            return "файлов: \(WorkspaceService.fileCount(workspaceID)), размер: \(Self.humanSize(WorkspaceService.totalSize(workspaceID)))"
        case "python", "py":
            return "результат python приходит отдельным шагом"
        case "define_tool":
            return "инструмент сохранён и доступен по имени"
        case "write", "записать", "replace", "заменить", "create", "создать", "delete", "удалить", "move", "переместить", "append", "дописать":
            let step = perform(call)
            return step.kind == .error ? "ОШИБКА: " + step.result : "ГОТОВО: " + step.result
        default:
            return "ОШИБКА: инструмента «\(call.tool)» не существует. Не выдумывай имена: доступны list, read, write, replace, append, create, delete, move, search, stats, delegate, python, js, shell, web_search, web_fetch, define_tool и созданные через define_tool."
        }
    }
}
