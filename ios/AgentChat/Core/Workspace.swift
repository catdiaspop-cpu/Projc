import Foundation

// ─────────────────────────────────────────────────────────────
//  Файловая система проекта чата.
//
//  У каждого агентского чата своя папка внутри контейнера приложения:
//    Documents/Projects/<workspaceID>/
//
//  Всё, что делает агент (читает, создаёт, правит, удаляет), проходит
//  через WorkspaceService. Он же защищает от выхода за пределы папки,
//  чтобы модель не могла тронуть чужие файлы.
// ─────────────────────────────────────────────────────────────

enum WorkspaceService {

    // ── Пути ────────────────────────────────────────────────
    static var root: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Projects", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func url(for workspaceID: String) -> URL {
        root.appendingPathComponent(workspaceID, isDirectory: true)
    }

    static func ensure(_ workspaceID: String) {
        let dir = url(for: workspaceID)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }

    static func exists(_ workspaceID: String) -> Bool {
        FileManager.default.fileExists(atPath: url(for: workspaceID).path)
    }

    static func deleteWorkspace(_ workspaceID: String) {
        try? FileManager.default.removeItem(at: url(for: workspaceID))
    }

    // ── Защита от выхода за пределы папки ───────────────────
    /// Приводим путь модели к безопасному виду: без «..», без абсолютных
    /// путей и без ведущих слэшей. Всё остальное считаем ошибкой.
    static func safePath(_ workspaceID: String, _ raw: String) -> URL? {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        path = path.replacingOccurrences(of: "\\", with: "/")
        guard !path.hasPrefix("/") else { return nil }
        let parts = path.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
        guard !parts.contains("..") else { return nil }
        guard !parts.isEmpty else { return nil }
        // скрытые служебные папки трогать нельзя
        if parts.first?.hasPrefix(".git") == true { return nil }
        var url = url(for: workspaceID)
        for part in parts { url.appendPathComponent(part) }
        return url
    }

    // ── Чтение ──────────────────────────────────────────────
    struct Entry: Identifiable, Hashable {
        var id: String { path }
        let path: String
        let name: String
        let isDirectory: Bool
        let size: Int
    }

    static func list(_ workspaceID: String, path: String = "", limit: Int = 400) -> [Entry] {
        let dir = path.isEmpty ? url(for: workspaceID) : (safePath(workspaceID, path) ?? url(for: workspaceID))
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return items
            .sorted { a, b in
                let ad = (try? a.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let bd = (try? b.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if ad != bd { return ad }                       // папки выше
                return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
            }
            .prefix(limit)
            .map { item in
                let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                let name = item.lastPathComponent
                let rel = path.isEmpty ? name : path + "/" + name
                return Entry(
                    path: rel,
                    name: name,
                    isDirectory: values?.isDirectory ?? false,
                    size: values?.fileSize ?? 0
                )
            }
    }

    static func read(_ workspaceID: String, path: String, maxBytes: Int = 200_000) -> String? {
        guard let url = safePath(workspaceID, path) else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        if data.count > maxBytes { return String(decoding: data.prefix(maxBytes), as: UTF8.self) + "\n… (файл длиннее, показана часть)" }
        return String(decoding: data, as: UTF8.self)
    }

    // ── Запись ──────────────────────────────────────────────
    @discardableResult
    static func write(_ workspaceID: String, path: String, content: String) -> Bool {
        guard let url = safePath(workspaceID, path) else { return false }
        let dir = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return (try? content.data(using: .utf8)?.write(to: url, options: .atomic)) != nil
    }

    @discardableResult
    static func mkdir(_ workspaceID: String, path: String) -> Bool {
        guard let url = safePath(workspaceID, path) else { return false }
        return (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil
    }

    /// Замена фрагмента: точная строка → новая. Требуем уникальность,
    /// иначе правим не ту часть файла.
    enum EditResult { case ok, notFound, notUnique }
    static func replace(_ workspaceID: String, path: String, find: String, replace: String) -> EditResult {
        guard let current = read(workspaceID, path: path) else { return .notFound }
        let hits = current.components(separatedBy: find).count - 1
        if hits == 0 { return .notFound }
        if hits > 1 { return .notUnique }
        let updated = current.replacingOccurrences(of: find, with: replace)
        return write(workspaceID, path: path, content: updated) ? .ok : .notFound
    }

    @discardableResult
    static func delete(_ workspaceID: String, path: String) -> Bool {
        guard let url = safePath(workspaceID, path) else { return false }
        return (try? FileManager.default.removeItem(at: url)) != nil
    }

    @discardableResult
    static func move(_ workspaceID: String, from: String, to: String) -> Bool {
        guard let a = safePath(workspaceID, from), let b = safePath(workspaceID, to) else { return false }
        try? FileManager.default.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? FileManager.default.moveItem(at: a, to: b)) != nil
    }

    // ── Дерево для показа в интерфейсе ──────────────────────
    struct Node: Identifiable {
        var id: String { path }
        let path: String
        let name: String
        let isDirectory: Bool
        var children: [Node] = []
    }

    static func tree(_ workspaceID: String, depth: Int = 3) -> [Node] {
        func walk(_ path: String, level: Int) -> [Node] {
            list(workspaceID, path: path).compactMap { entry in
                var node = Node(path: entry.path, name: entry.name, isDirectory: entry.isDirectory)
                if entry.isDirectory, level < depth {
                    node.children = walk(entry.path, level: level + 1)
                }
                return node
            }
        }
        return walk("", level: 0)
    }

    /// Короткий список файлов — чтобы вставить в промпт агента.
    static func outline(_ workspaceID: String, limit: Int = 120) -> String {
        var lines: [String] = []
        func walk(_ path: String, level: Int, prefix: String) {
            guard lines.count < limit else { return }
            for entry in list(workspaceID, path: path) {
                guard lines.count < limit else { return }
                let pad = String(repeating: "  ", count: level)
                if entry.isDirectory {
                    lines.append("\(pad)\(entry.name)/")
                    walk(entry.path, level: level + 1, prefix: "")
                } else {
                    lines.append("\(pad)\(entry.name)  (\(entry.size) B)")
                }
            }
        }
        walk("", level: 0, prefix: "")
        return lines.isEmpty ? "пусто" : lines.joined(separator: "\n")
    }

    /// Поиск строки по всем текстовым файлам: «файл:строка» — для модели
    /// и для человека. Бинарные и слишком большие файлы пропускаем.
    static func search(_ workspaceID: String, query: String, limit: Int = 40) -> [String] {
        let needle = query.lowercased()
        guard !needle.isEmpty else { return [] }
        var hits: [String] = []

        func walk(_ path: String) {
            guard hits.count < limit else { return }
            for entry in list(workspaceID, path: path) {
                guard hits.count < limit else { return }
                if entry.isDirectory {
                    walk(entry.path)
                    continue
                }
                guard entry.size < 120_000 else { continue }
                let ext = (entry.name as NSString).pathExtension.lowercased()
                if ["png", "jpg", "jpeg", "gif", "webp", "heic", "pdf", "zip", "ttf", "otf"].contains(ext) { continue }
                guard let text = read(workspaceID, path: entry.path, maxBytes: 120_000) else { continue }
                for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    guard line.lowercased().contains(needle) else { continue }
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    hits.append("\(entry.path):\(index + 1): \(trimmed.prefix(160))")
                    if hits.count >= limit { return }
                }
            }
        }
        walk("")
        return hits
    }

    /// Сколько всего файлов и места — для шага «проект».
    static func totalSize(_ workspaceID: String) -> Int {
        var total = 0
        func walk(_ path: String) {
            for entry in list(workspaceID, path: path) {
                if entry.isDirectory { walk(entry.path) } else { total += entry.size }
            }
        }
        walk("")
        return total
    }

    /// Путь проекта для передачи во внешний рантайм (Python-консоль).
    static func absolutePath(_ workspaceID: String) -> String {
        url(for: workspaceID).path
    }

    static func isWebProject(_ workspaceID: String) -> Bool {
        let files = list(workspaceID)
        let names = Set(files.map { $0.name.lowercased() })
        return names.contains("index.html") ||
               names.contains("package.json") ||
               names.contains("app.js") ||
               names.contains("main.jsx")
    }

    static func entryPoint(_ workspaceID: String) -> String? {
        let files = list(workspaceID)
        if files.contains(where: { $0.name.lowercased() == "index.html" }) { return "index.html" }
        // ищем index.html на глубине 2 (типично для Vite: /public или корень)
        for dir in files where dir.isDirectory {
            let inner = list(workspaceID, path: dir.path)
            if let hit = inner.first(where: { $0.name.lowercased() == "index.html" }) { return hit.path }
        }
        return nil
    }

    static func fileCount(_ workspaceID: String) -> Int {
        var count = 0
        func walk(_ path: String) {
            for entry in list(workspaceID, path: path) {
                if entry.isDirectory { walk(entry.path) } else { count += 1 }
            }
        }
        walk("")
        return count
    }
}
