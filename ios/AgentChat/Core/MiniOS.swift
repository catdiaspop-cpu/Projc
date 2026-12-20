import Foundation

// ─────────────────────────────────────────────────────────────
//  Локальная мини-ОС агента.
//
//  Файлы проекта — это «диск». Поверх него — команды в духе Unix:
//  ls, cd, pwd, cat, head, tail, touch, mkdir, rm, mv, cp, echo,
//  grep, wc, find, tree, stat, df, date, uname, history, clear,
//  help. Цепочки через `;` и `&&` поддерживаются, `$?` — код
//  завершения предыдущей команды.
//
//  `python <код>` и `node <код>` уходят во внешние исполнители
//  (Pyodide / JavaScriptCore), а `sh` повторяет команды из истории.
// ─────────────────────────────────────────────────────────────

struct ShellResult: Equatable {
    var output: String
    var ok: Bool
}

enum MiniOS {

    /// Текущая папка живёт в памяти приложения: «cd» меняет её,
    /// пока открыт чат. Разные чаты — разные папки.
    private static var cwd: [String: String] = [:]

    static func currentDir(_ workspace: String) -> String {
        cwd[workspace] ?? ""
    }

    static func setDir(_ workspace: String, _ dir: String) {
        cwd[workspace] = dir
    }

    /// Разбор строки на слова с поддержкой кавычек.
    static func tokenize(_ line: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quote: Character?
        for char in line {
            if let q = quote {
                if char == q { quote = nil } else { current.append(char) }
                continue
            }
            if char == "\"" || char == "'" {
                quote = char
                continue
            }
            if char == " " || char == "\t" {
                if !current.isEmpty { out.append(current); current = "" }
                continue
            }
            current.append(char)
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Склейка относительного пути с текущей папкой. Возвращает nil,
    /// если путь пытается выйти за пределы проекта.
    static func resolve(_ workspace: String, _ raw: String) -> String? {
        if raw.isEmpty { return "" }
        if raw.hasPrefix("/") {
            let trimmed = raw.dropFirst()
            return normalized(String(trimmed))
        }
        let base = currentDir(workspace)
        let joined = base.isEmpty ? raw : base + "/" + raw
        return normalized(joined)
    }

    private static func normalized(_ path: String) -> String? {
        var parts: [String] = []
        for part in path.split(separator: "/") {
            switch part {
            case ".", "": continue
            case "..":
                if parts.isEmpty { return nil }
                parts.removeLast()
            default:
                parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }

    /// Код завершения последней команды — для `$?` в цепочках.
    private static var lastCode: [String: Int] = [:]

    /// Разрезать строку на команды по `;` и `&&` вне кавычек.
    static func splitChain(_ line: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quote: Character?
        var i = line.startIndex
        while i < line.endIndex {
            let ch = line[i]
            if let q = quote {
                current.append(ch)
                if ch == q { quote = nil }
                i = line.index(after: i); continue
            }
            if ch == "\"" || ch == "'" { quote = ch; current.append(ch); i = line.index(after: i); continue }
            if ch == ";" {
                out.append(current); current = ""
                i = line.index(after: i); continue
            }
            if ch == "&" {
                let next = line.index(after: i)
                if next < line.endIndex && line[next] == "&" {
                    out.append(current); current = ""
                    i = line.index(after: next); continue
                }
            }
            current.append(ch)
            i = line.index(after: i)
        }
        out.append(current)
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Выполнить строку: поддерживаем цепочки `cmd1; cmd2` и `cmd1 && cmd2`,
    /// подстановку `$?` и игнорируем флаги вроде -la.
    static func run(_ line: String, workspace: String, history: [String]) -> ShellResult {
        let parts = splitChain(line)
        guard parts.count > 1 else { return runSingle(line, workspace: workspace, history: history) }
        var outputs: [String] = []
        var ok = true
        for part in parts {
            let expanded = part.replacingOccurrences(of: "$?", with: String(lastCode[workspace] ?? 0))
            let result = runSingle(expanded, workspace: workspace, history: history)
            lastCode[workspace] = result.ok ? 0 : 1
            if !result.output.isEmpty { outputs.append(result.output) }
            ok = result.ok
            if result.output == "__clear__" { return result }
        }
        return ShellResult(output: outputs.joined(separator: "\n"), ok: ok)
    }

    /// Выполнить одну команду. Python/JS ловим отдельно — их исполняет AppStore.
    static func runSingle(_ line: String, workspace: String, history: [String]) -> ShellResult {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ShellResult(output: "", ok: true) }
        let args = tokenize(trimmed)
        guard let command = args.first else { return ShellResult(output: "", ok: true) }
        let rest = Array(args.dropFirst())

        switch command {
        case "pwd":
            let dir = currentDir(workspace)
            return ShellResult(output: "/" + (dir.isEmpty ? "" : dir), ok: true)

        case "ls":
            let target = rest.first(where: { !$0.hasPrefix("-") }) ?? ""
            let path = target.isEmpty ? currentDir(workspace) : (resolve(workspace, target) ?? currentDir(workspace))
            let entries = WorkspaceService.list(workspace, path: path)
            if entries.isEmpty { return ShellResult(output: "(пусто)", ok: true) }
            let lines = entries.map { entry in
                entry.isDirectory ? entry.name + "/" : entry.name
            }
            return ShellResult(output: lines.joined(separator: "  "), ok: true)

        case "cd":
            let target = rest.first ?? ""
            if target.isEmpty || target == "~" {
                setDir(workspace, "")
                return ShellResult(output: "", ok: true)
            }
            guard let path = resolve(workspace, target) else {
                return ShellResult(output: "cd: нельзя выйти за пределы проекта", ok: false)
            }
            // проверим, что это папка
            if !path.isEmpty {
                let entries = WorkspaceService.list(workspace, path: path)
                let parent = path.contains("/") ? String(path[..<path.lastIndex(of: "/")!]) : ""
                let parentEntries = WorkspaceService.list(workspace, path: parent)
                let exists = parentEntries.contains { $0.path == path && $0.isDirectory }
                if !exists {
                    _ = entries
                    return ShellResult(output: "cd: нет такой папки: \(target)", ok: false)
                }
            }
            setDir(workspace, path)
            return ShellResult(output: "", ok: true)

        case "cat":
            guard let target = rest.first else { return ShellResult(output: "cat: укажи файл", ok: false) }
            guard let path = resolve(workspace, target) else { return ShellResult(output: "cat: плохой путь", ok: false) }
            guard let text = WorkspaceService.read(workspace, path: path) else {
                return ShellResult(output: "cat: нет файла: \(target)", ok: false)
            }
            return ShellResult(output: text, ok: true)

        case "head":
            guard let target = rest.first else { return ShellResult(output: "head: укажи файл", ok: false) }
            guard let path = resolve(workspace, target),
                  let text = WorkspaceService.read(workspace, path: path) else {
                return ShellResult(output: "head: нет файла: \(target)", ok: false)
            }
            return ShellResult(output: text.split(separator: "\n").prefix(20).joined(separator: "\n"), ok: true)

        case "tail":
            guard let target = rest.first else { return ShellResult(output: "tail: укажи файл", ok: false) }
            guard let path = resolve(workspace, target),
                  let text = WorkspaceService.read(workspace, path: path) else {
                return ShellResult(output: "tail: нет файла: \(target)", ok: false)
            }
            return ShellResult(output: text.split(separator: "\n").suffix(20).joined(separator: "\n"), ok: true)

        case "wc":
            guard let target = rest.first else { return ShellResult(output: "wc: укажи файл", ok: false) }
            guard let path = resolve(workspace, target),
                  let text = WorkspaceService.read(workspace, path: path) else {
                return ShellResult(output: "wc: нет файла: \(target)", ok: false)
            }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
            let words = text.split { $0 == " " || $0 == "\n" || $0 == "\t" }.count
            let summary = "\(lines) строк, \(words) слов, \(text.count) символов  \(target)"
            return ShellResult(output: summary, ok: true)

        case "touch":
            guard let target = rest.first else { return ShellResult(output: "touch: укажи файл", ok: false) }
            guard let path = resolve(workspace, target) else { return ShellResult(output: "touch: плохой путь", ok: false) }
            if WorkspaceService.read(workspace, path: path) == nil {
                guard WorkspaceService.write(workspace, path: path, content: "") else {
                    return ShellResult(output: "touch: не удалось создать \(target)", ok: false)
                }
            }
            return ShellResult(output: "", ok: true)

        case "mkdir":
            guard let target = rest.first else { return ShellResult(output: "mkdir: укажи папку", ok: false) }
            guard let path = resolve(workspace, target) else { return ShellResult(output: "mkdir: плохой путь", ok: false) }
            let ok = WorkspaceService.mkdir(workspace, path: path)
            return ShellResult(output: ok ? "" : "mkdir: не получилось", ok: ok)

        case "rm":
            let target = rest.last ?? ""
            guard !target.isEmpty, !target.hasPrefix("-") else {
                return ShellResult(output: "rm: укажи файл", ok: false)
            }
            guard let path = resolve(workspace, target) else { return ShellResult(output: "rm: плохой путь", ok: false) }
            let ok = WorkspaceService.delete(workspace, path: path)
            return ShellResult(output: ok ? "" : "rm: нет такого: \(target)", ok: ok)

        case "mv":
            guard rest.count >= 2 else { return ShellResult(output: "mv: mv откуда куда", ok: false) }
            guard let from = resolve(workspace, rest[0]), let to = resolve(workspace, rest[1]) else {
                return ShellResult(output: "mv: плохой путь", ok: false)
            }
            let ok = WorkspaceService.move(workspace, from: from, to: to)
            return ShellResult(output: ok ? "" : "mv: не получилось", ok: ok)

        case "cp":
            guard rest.count >= 2 else { return ShellResult(output: "cp: cp откуда куда", ok: false) }
            guard let from = resolve(workspace, rest[0]), let to = resolve(workspace, rest[1]),
                  let text = WorkspaceService.read(workspace, path: from) else {
                return ShellResult(output: "cp: нет файла-источника", ok: false)
            }
            let ok = WorkspaceService.write(workspace, path: to, content: text)
            return ShellResult(output: ok ? "" : "cp: не удалось записать", ok: ok)

        case "echo":
            // `echo текст > файл` — простое перенаправление
            if let arrow = rest.firstIndex(of: ">"), arrow > 0 {
                let text = rest[..<arrow].joined(separator: " ")
                let name = rest[(arrow + 1)...].joined(separator: " ")
                guard let path = resolve(workspace, name) else { return ShellResult(output: "echo: плохой путь", ok: false) }
                let ok = WorkspaceService.write(workspace, path: path, content: text + "\n")
                return ShellResult(output: ok ? "" : "echo: не удалось записать", ok: ok)
            }
            return ShellResult(output: rest.joined(separator: " "), ok: true)

        case "grep":
            let query = rest.first ?? ""
            guard !query.isEmpty else { return ShellResult(output: "grep: что ищем?", ok: false) }
            let hits = WorkspaceService.search(workspace, query: query, limit: 40)
            if hits.isEmpty { return ShellResult(output: "(ничего не найдено)", ok: true) }
            return ShellResult(output: hits.joined(separator: "\n"), ok: true)

        case "find":
            let query = rest.joined(separator: " ")
            let all = WorkspaceService.list(workspace, path: "")
            let matches = all.filter { query.isEmpty || $0.name.lowercased().contains(query.lowercased()) }
            if matches.isEmpty { return ShellResult(output: "(ничего не найдено)", ok: true) }
            let paths: [String] = matches.map { $0.path }
            return ShellResult(output: paths.joined(separator: "\n"), ok: true)

        case "tree":
            return ShellResult(output: WorkspaceService.outline(workspace), ok: true)

        case "stat":
            let target = rest.first ?? ""
            guard !target.isEmpty, let path = resolve(workspace, target) else {
                return ShellResult(output: "stat: укажи файл", ok: false)
            }
            let parent = path.contains("/") ? String(path[..<path.lastIndex(of: "/")!]) : ""
            let entries = WorkspaceService.list(workspace, path: parent)
            guard let entry = entries.first(where: { $0.path == path }) else {
                return ShellResult(output: "stat: нет такого: \(target)", ok: false)
            }
            let kind = entry.isDirectory ? "папка" : "файл"
            return ShellResult(output: "\(entry.path) · \(kind) · \(AgentRunner.humanSize(entry.size))", ok: true)

        case "df":
            let count = WorkspaceService.fileCount(workspace)
            let size = WorkspaceService.totalSize(workspace)
            return ShellResult(output: "проект: \(count) файлов, \(AgentRunner.humanSize(size))", ok: true)

        case "date":
            let formatter = DateFormatter()
            formatter.dateFormat = "dd.MM.yyyy HH:mm:ss"
            return ShellResult(output: formatter.string(from: Date()), ok: true)

        case "uname":
            return ShellResult(output: "AgentOS 1.0 · iOS · \(UIDeviceName)", ok: true)

        case "history":
            var lines: [String] = []
            for (i, item) in history.enumerated() {
                lines.append("\(i + 1)  \(item)")
            }
            let joined = lines.joined(separator: "\n")
            return ShellResult(output: joined.isEmpty ? "(пусто)" : joined, ok: true)

        case "clear":
            return ShellResult(output: "__clear__", ok: true)

        case "help":
            return ShellResult(output: helpText, ok: true)

        default:
            return ShellResult(output: "\(command): команда не найдена. Напиши help — покажу список.", ok: false)
        }
    }

    static var helpText: String {
        """
        Доступные команды:
          ls [папка]            файлы и папки
          cd [папка]            перейти в папку (cd .. — наверх)
          pwd                   где мы сейчас
          cat <файл>            показать файл целиком
          head / tail <файл>    первые / последние 20 строк
          wc <файл>             строки, слова, символы
          touch <файл>          создать пустой файл
          mkdir <папка>         создать папку
          rm <файл|папка>       удалить
          mv <откуда> <куда>    переместить или переименовать
          cp <откуда> <куда>    копировать
          echo <текст> > <файл> записать текст в файл
          grep <текст>          поиск по всем файлам
          find <имя>            найти файл по имени
          tree                  всё дерево проекта
          stat <файл>           размер и тип
          df                    сколько файлов и места
          date                  время
          uname                 система
          history               история команд
          clear                 очистить экран
          python <код>          выполнить Python (или открой вкладку Python)
          node <код>            выполнить JavaScript
        """
    }
}

private let UIDeviceName = "iPhone"
