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
    }

    struct Parsed {
        /// текст, который показываем пользователю как ответ агента
        let prose: String
        /// что просит сделать модель
        let calls: [Call]
    }

    /// Блоки вида:
    /// ```tool
    /// write path="src/App.jsx"
    /// <содержимое файла>
    /// ```
    ///
    /// Модели любят писать и по-своему: ` ``` tool `, ` ```tool:write `,
    /// тройные обратные кавычки без закрывающих в конце ответа. Все эти
    /// варианты понимаем — иначе агент «замолкал» посреди работы.
    static func parse(_ text: String, workspace: String? = nil) -> Parsed {
        var prose = text
        var calls: [Call] = []

        while let start = toolFenceStart(in: prose) {
            guard let end = prose.range(of: "```", range: start.upperBound..<prose.endIndex) else {
                // Блок не закрыт: обычно значит, что ответ оборвался.
                // Берём остаток как тело — так действие всё равно выполнится.
                let block = String(prose[start.upperBound...])
                if let call = parseBlock(block), isKnownTool(call.tool) {
                    calls.append(call)
                    prose.removeSubrange(start.lowerBound..<prose.endIndex)
                }
                break
            }
            let block = String(prose[start.upperBound..<end.lowerBound])
            if let call = parseBlock(block), isKnownTool(call.tool) {
                calls.append(call)
            }
            prose.removeSubrange(start.lowerBound..<end.upperBound)
        }

        // Модель могла ответить нативным вызовом в JSON — тоже разбираем.
        if calls.isEmpty, let json = jsonCalls(in: prose) {
            calls = json.calls
            prose = json.prose
        }

        var cleaned = prose.trimmingCharacters(in: .whitespacesAndNewlines)
        // Модель написала «сейчас вызову инструмент», но самого блока нет:
        // считаем это вызовом по тексту, чтобы не обрывать диалог.
        if calls.isEmpty, let call = guessedCall(in: cleaned, workspace: workspace) {
            calls = [call]
            cleaned = ""
        } else if calls.isEmpty {
            cleaned = stripDanglingFence(cleaned)
        }

        return Parsed(prose: cleaned, calls: calls)
    }

    /// Начало блока инструмента в любом из ходовых написаний.
    private static func toolFenceStart(in text: String) -> Range<String.Index>? {
        var best: Range<String.Index>?
        for marker in ["```tool", "``` tool", "```Tool", "```TOOL"] {
            if let r = text.range(of: marker) {
                if best == nil || r.lowerBound < best!.lowerBound { best = r }
            }
        }
        return best
    }

    private static func stripDanglingFence(_ text: String) -> String {
        var out = text
        if let r = out.range(of: "```tool") { out = String(out[out.startIndex..<r.lowerBound]) }
        if out.hasSuffix("```") { out.removeLast(3) }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let knownTools: Set<String> = [
        "read", "открыть", "write", "записать", "replace", "заменить",
        "create", "создать", "mkdir", "delete", "удалить", "move", "переместить",
        "list", "список", "ls", "run", "проверить", "note", "план",
    ]

    static func isKnownTool(_ tool: String) -> Bool { knownTools.contains(tool.lowercased()) }

    // ── Нативные вызовы ───────────────────────────────────────
    /// `{"tool":"write","path":"a.html","content":"…"}` или OpenAI-подобный
    /// `{"name":"write","arguments":{…}}` — достаём как обычный Call.
    private static func jsonCalls(in text: String) -> (prose: String, calls: [Call])? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"), start < end else { return nil }
        var json = String(text[start...end])
        // голые переводы строк внутри строк ломают парсер — экранируем
        json = json.replacingOccurrences(of: "\n", with: "\\n")
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else { return nil }

        var items: [[String: Any]] = []
        if let dict = root as? [String: Any] {
            if let arr = dict["tool_calls"] as? [[String: Any]] { items = arr }
            else if let arr = dict["calls"] as? [[String: Any]] { items = arr }
            else if dict["tool"] != nil || dict["name"] != nil { items = [dict] }
            else if let function = dict["function"] as? [String: Any] { items = [function] }
        } else if let arr = root as? [[String: Any]] {
            items = arr
        }
        guard !items.isEmpty else { return nil }

        var calls: [Call] = []
        for item in items {
            var dict = item
            if let fn = item["function"] as? [String: Any] {
                dict = fn
                if let args = fn["arguments"] as? String,
                   let d = args.data(using: .utf8),
                   let parsed = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                    dict.merge(parsed) { _, new in new }
                } else if let args = fn["arguments"] as? [String: Any] {
                    dict.merge(args) { _, new in new }
                }
            }
            let tool = (dict["tool"] as? String ?? dict["name"] as? String ?? "").lowercased()
            guard isKnownTool(tool) else { continue }
            var args: [String: String] = [:]
            for (k, v) in dict where !["tool", "name", "arguments", "function"].contains(k) {
                if let str = v as? String { args[k] = str }
                else if let n = v as? NSNumber { args[k] = n.stringValue }
            }
            calls.append(Call(tool: tool, args: args, raw: json))
        }
        guard !calls.isEmpty else { return nil }

        var prose = text
        prose.removeSubrange(start...end)
        return (prose.trimmingCharacters(in: .whitespacesAndNewlines), calls)
    }

    /// Последний шанс: модель написала «вызываю write для index.html» и
    /// остановилась. Достаём имя инструмента и путь из текста.
    private static func guessedCall(in text: String, workspace: String?) -> Call? {
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        let verbs: [(String, [String])] = [
            ("write", ["запишу", "записать", "создам файл", "запишу файл", "write"]),
            ("replace", ["заменю", "поменяю", "исправлю", "replace"]),
            ("read", ["прочитаю", "открою", "read"]),
            ("list", ["посмотрю", "покажу список", "list"]),
        ]
        guard let verb = verbs.first(where: { pair in pair.1.contains(where: { lower.contains($0) }) })?.0 else {
            return nil
        }
        // путь: что-то похожее на файл, желательно существующий
        let tokens = text.split(whereSeparator: { " \n\t\"'`()[]{}<>«»,;".contains($0) }).map(String.init)
        let candidates = tokens.filter { token in
            token.contains(".") && !token.contains("://") && token.count < 80
        }
        let existing = workspace.map { ws in
            candidates.filter { WorkspaceService.read(ws, path: $0) != nil }
        } ?? []
        guard let path = existing.first ?? candidates.first else { return nil }
        if verb == "write" { return nil }  // содержимого нет — писать нечего
        return Call(tool: verb, args: ["path": path], raw: text)
    }

    /// Один блок: заголовок с инструментом и аргументами + тело.
    static func parseBlock(_ block: String) -> Call? {
        let lines = block.split(separator: "\n", omittingEmptySubsequences: false)
        guard let head = lines.first else { return nil }
        var header = head.trimmingCharacters(in: .whitespaces)
        // «tool: write path=…» тоже понимаем
        if header.lowercased().hasPrefix("tool:") {
            header = String(header.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        }
        guard !header.isEmpty else { return nil }

        let parts = header.split(separator: " ", maxSplits: 1).map(String.init)
        let tool = parts[0].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":"))
        guard isKnownTool(tool) else { return nil }
        let rest = parts.count > 1 ? parts[1] : ""

        var args = parseArgs(rest)
        let body = lines.dropFirst().joined(separator: "\n")
        if !body.isEmpty {
            if tool == "write" || tool == "записать" {
                args["content"] = stripOuterFence(body)
            } else if tool == "replace" || tool == "заменить" {
                // тело вида: FIND\n---\nREPLACE
                let halves = body.components(separatedBy: "\n---\n")
                if halves.count > 1 {
                    args["find"] = halves.first ?? ""
                    args["replace"] = halves.dropFirst().joined(separator: "\n---\n")
                }
            }
        }
        return Call(tool: tool, args: args, raw: String(block))
    }

    /// `path="src/a.js" content="..."` → словарь. Кавычки любые.
    static func parseArgs(_ raw: String) -> [String: String] {
        var out: [String: String] = [:]
        var index = raw.startIndex
        while index < raw.endIndex {
            // ключ
            guard let eq = raw[index...].firstIndex(of: "=") else { break }
            let key = raw[index..<eq].trimmingCharacters(in: CharacterSet(charactersIn: " \n\t,"))
            var value = ""
            var cursor = raw.index(after: eq)
            if cursor < raw.endIndex, raw[cursor] == "\"" || raw[cursor] == "'" {
                let quote = raw[cursor]
                cursor = raw.index(after: cursor)
                while cursor < raw.endIndex, raw[cursor] != quote {
                    value.append(raw[cursor]); cursor = raw.index(after: cursor)
                }
                if cursor < raw.endIndex { cursor = raw.index(after: cursor) }
            } else {
                while cursor < raw.endIndex, raw[cursor] != " " {
                    value.append(raw[cursor]); cursor = raw.index(after: cursor)
                }
            }
            if !key.isEmpty { out[key] = value }
            index = cursor
            while index < raw.endIndex, raw[index] == " " { index = raw.index(after: index) }
        }
        return out
    }

    private static func stripOuterFence(_ body: String) -> String {
        var text = body
        if text.hasSuffix("\n") { text.removeLast() }
        return text
    }

    // ── Инструкция для модели ───────────────────────────────
    static func systemPrompt(project: String, outline: String, canRun: Bool) -> String {
        """
        Ты — агент внутри приложения AgentChat и работаешь с файлами проекта \
        пользователя прямо на его телефоне.

        Проект: \(project)
        Файлы сейчас:
        \(outline)

        ── Как вызывать инструменты ──
        Один инструмент — один блок. Заголовок блока и есть вызов,
        тело блока — содержимое файла:

        ```tool
        write path="index.html"
        <!doctype html>
        <html><body><h1>Привет</h1></body></html>
        ```

        Несколько действий подряд — несколько блоков подряд в одном ответе.
        Никаких объяснений внутри блока, только путь в заголовке и тело.

        Инструменты:
        - read path="index.html" — прочитать файл
        - write path="index.html" — создать или перезаписать файл (тело — файл целиком)
        - replace path="index.html" — заменить фрагмент: старый текст, строка ---, новый текст
        - create path="assets" — создать папку
        - delete path="old.js" — удалить
        - move from="a.js" to="b.js" — переместить
        - list path="." — что лежит в папке
        - run — проверить, что превью открывается

        ── Правила ──
        1. Действуй сразу. Если нужно посмотреть файлы — вызови `list` или `read`
           в этом же ответе, не спрашивай разрешения и не заканчивай ответ фразой
           «сейчас вызову инструмент».
        2. После каждого вызова ты получишь его результат и продолжишь работу.
           Поэтому доводи дело до конца: вызови инструменты, потом скажи итог.
        3. Пиши файлы целиком через write, если правок больше двух. Для мелкой
           правки — replace.
        4. Не выдумывай имена файлов: сначала list/read, потом правь.
        5. Итог — одно-два предложения по-русски: что сделано. Без воды и
           без пересказа кода.
        6. Если просят сайт — сделай минимальный рабочий проект: index.html
           (+ стили и скрипт при необходимости), чтобы превью открылось сразу.
        \(canRun ? "7. Можешь проверить превью через `run`." : "")
        """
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

        case "note", "план":
            return .init(kind: .note, target: "", result: call.raw.prefix(200).description)

        default:
            return .init(kind: .error, target: call.tool, result: "неизвестный инструмент")
        }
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
        case "write", "записать", "replace", "заменить", "create", "создать", "delete", "удалить", "move", "переместить":
            let step = perform(call)
            return step.kind == .error ? "ОШИБКА: " + step.result : "ГОТОВО: " + step.result
        default:
            return "неизвестный инструмент"
        }
    }
}
