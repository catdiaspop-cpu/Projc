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
    static func parse(_ text: String) -> Parsed {
        var prose = text
        var calls: [Call] = []

        // вырезаем блоки ```tool … ```
        while let start = prose.range(of: "```tool") {
            guard let end = prose.range(of: "```", range: start.upperBound..<prose.endIndex) else { break }
            let block = String(prose[start.upperBound..<end.lowerBound])
            if let call = parseBlock(block) { calls.append(call) }
            prose.removeSubrange(start.lowerBound..<end.upperBound)
        }

        return Parsed(
            prose: prose.trimmingCharacters(in: .whitespacesAndNewlines),
            calls: calls
        )
    }

    static func parseBlock(_ block: String) -> Call? {
        let lines = block.split(separator: "\n", omittingEmptySubsequences: false)
        guard let head = lines.first else { return nil }
        let header = head.trimmingCharacters(in: .whitespaces)
        guard !header.isEmpty else { return nil }

        // первое слово — имя инструмента
        let parts = header.split(separator: " ", maxSplits: 1).map(String.init)
        let tool = parts[0].lowercased()
        let rest = parts.count > 1 ? parts[1] : ""

        var args = parseArgs(rest)
        let body = lines.dropFirst().joined(separator: "\n")
        if !body.isEmpty {
            if tool == "write" { args["content"] = stripOuterFence(body) }
            else if tool == "replace" {
                // тело вида: FIND\n---\nREPLACE
                let halves = body.components(separatedBy: "\n---\n")
                args["find"] = halves.first ?? ""
                args["replace"] = halves.count > 1 ? halves.dropFirst().joined(separator: "\n---\n") : ""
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
        Ты — агент в приложении AgentChat. Ты работаешь с файлами проекта пользователя \
        и правишь их прямо в приложении.

        Проект: \(project)
        Сейчас внутри:
        \(outline)

        Чтобы что-то сделать, пиши блок в таком виде:

        ```tool
        список path="."
        ```

        Доступные инструменты:
        - `read path="src/App.jsx"` — прочитать файл
        - `write path="src/App.jsx"` — записать файл, содержимое ниже блока
        - `replace path="src/App.jsx"` — заменить фрагмент: сначала старый текст, потом строка ---, потом новый
        - `create path="src"` — создать папку
        - `delete path="old.js"` — удалить
        - `move from="a.js" to="b.js"` — переместить
        - `список path="."` — посмотреть содержимое папки

        Правила:
        1. Сначала посмотри файлы, потом правь. Не выдумывай имена файлов.
        2. Пиши в блоки ` ```tool ` только то, что реально нужно: по одному действию за блок.
        3. Весь текст файла — внутри блока, без лишних пояснений.
        4. После действий коротко скажи пользователю, что сделано. Без воды.
        5. Если просят «сделай сайт» — сделай минимальный рабочий проект: index.html + стили + скрипт. Он должен открыться в превью сразу.
        \(canRun ? "6. Можешь проверить HTML-структуру через `run`." : "")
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
            let text = items.map { $0.isDirectory ? $0.name + "/" : $0.name }.joined(separator: ", ")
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
    func feedback(_ call: AgentProtocol.Call) -> String {
        switch call.tool {
        case "read", "открыть":
            guard let path = call.args["path"] else { return "ОШИБКА: не указан path" }
            return WorkspaceService.read(workspaceID, path: path) ?? "ОШИБКА: файл \(path) не найден"
        case "list", "список", "ls":
            let path = call.args["path"] ?? ""
            let items = WorkspaceService.list(workspaceID, path: path)
            if items.isEmpty { return "(пусто)" }
            return items.map { $0.isDirectory ? $0.name + "/" : "\($0.name) (\($0.size) B)" }.joined(separator: "\n")
        case "write", "записать", "replace", "заменить", "create", "создать", "delete", "удалить", "move", "переместить":
            let step = perform(call)
            return step.kind == .error ? "ОШИБКА: " + step.result : "ГОТОВО: " + step.result
        default:
            return "неизвестный инструмент"
        }
    }
}
