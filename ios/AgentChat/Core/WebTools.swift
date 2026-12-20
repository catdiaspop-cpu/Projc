import Foundation

// ─────────────────────────────────────────────────────────────
//  Веб-инструменты агента: поиск DuckDuckGo (без ключа, мгновенно)
//  и чтение страницы в текст. Никаких API-ключей и аккаунтов.
// ─────────────────────────────────────────────────────────────

enum WebTools {

    private static var session: URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    private static func get(_ url: URL) async throws -> String {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 AgentChat/1.0",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "web", code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"])
        }
        return String(decoding: data, as: UTF8.self)
    }

    // ── Поиск DuckDuckGo ────────────────────────────────────
    /// Мгновенный поиск через HTML-выдачу DDG. Возвращает заголовок,
    /// ссылку и сниппет каждой выдачи — модель читает это сразу.
    static func search(_ query: String, limit: Int = 6) async -> String {
        let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let url = URL(string: "https://html.duckduckgo.com/html/?q=\(q)") else {
            return "ОШИБКА: плохой запрос"
        }
        do {
            let html = try await get(url)
            let results = parseResults(html, limit: limit)
            if results.isEmpty { return "(DuckDuckGo ничего не нашёл по запросу «\(query)»)" }
            return results.enumerated().map { i, r in
                "\(i + 1). \(r.title)\n   \(r.url)\n   \(r.snippet)"
            }.joined(separator: "\n")
        } catch {
            return "ОШИБКА поиска: \(error.localizedDescription)"
        }
    }

    struct Result { let title: String; let url: String; let snippet: String }

    static func parseResults(_ html: String, limit: Int) -> [Result] {
        // выдачи DDG: <a class="result__a" href="//duckduckgo.com/l/?uddg=…">заголовок</a>
        // сниппет: <a class="result__snippet">…</a>
        var out: [Result] = []
        let linkPattern = #"<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#
        let snippetPattern = #"<a[^>]*class="result__snippet"[^>]*>(.*?)</a>"#
        guard let linkRegex = try? NSRegularExpression(pattern: linkPattern, options: [.dotMatchesLineSeparators]),
              let snippetRegex = try? NSRegularExpression(pattern: snippetPattern, options: [.dotMatchesLineSeparators]) else {
            return out
        }
        let range = NSRange(html.startIndex..., in: html)
        let links = linkRegex.matches(in: html, range: range)
        let snippets = snippetRegex.matches(in: html, range: range)
        for (i, match) in links.prefix(limit).enumerated() {
            guard let hrefRange = Range(match.range(at: 1), in: html),
                  let titleRange = Range(match.range(at: 2), in: html) else { continue }
            var href = String(html[hrefRange])
            // DDG заворачивает ссылки: //duckduckgo.com/l/?uddg=<urlencoded>
            if let uddg = href.components(separatedBy: "uddg=").last?.components(separatedBy: "&").first,
               let decoded = uddg.removingPercentEncoding {
                href = decoded
            }
            if href.hasPrefix("//") { href = "https:" + href }
            let snippet = i < snippets.count
                ? stripTags(String(html[Range(snippets[i].range(at: 1), in: html) ?? html.startIndex..<html.startIndex]))
                : ""
            out.append(Result(title: stripTags(String(html[titleRange])), url: href, snippet: snippet))
        }
        return out
    }

    // ── Чтение страницы ─────────────────────────────────────
    /// Скачивает URL и отдаёт чистый текст (без тегов и скриптов).
    static func fetch(_ rawURL: String, limit: Int = 6_000) async -> String {
        var string = rawURL.trimmingCharacters(in: .whitespaces)
        if !string.hasPrefix("http") { string = "https://" + string }
        guard let url = URL(string: string) else { return "ОШИБКА: плохой URL" }
        do {
            let html = try await get(url)
            var text = stripTags(html)
            text = text.replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
            // схлопываем пустые строки
            let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            text = lines.joined(separator: "\n")
            if text.isEmpty { return "(страница пустая или всё уехало в JS)" }
            return text.count > limit ? String(text.prefix(limit)) + "\n… (сокращено)" : text
        } catch {
            return "ОШИБКА чтения страницы: \(error.localizedDescription)"
        }
    }

    /// HTTP-инструмент протокола: {{аргумент}} подставляется из args
    /// (в URL — с percent-encoding, в тело — как есть).
    static func request(url rawURL: String, method: String, body: String,
                        args: [String: String]) async -> String {
        var urlString = rawURL
        var bodyText = body
        for (key, value) in args {
            let encoded = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            urlString = urlString.replacingOccurrences(of: "{{\(key)}}", with: encoded)
            bodyText = bodyText.replacingOccurrences(of: "{{\(key)}}", with: value)
        }
        guard let url = URL(string: urlString) else { return "ОШИБКА http: плохой URL \(urlString)" }
        var request = URLRequest(url: url)
        request.httpMethod = method.uppercased()
        request.timeoutInterval = 20
        request.setValue("AgentChat-Tool/2.0", forHTTPHeaderField: "User-Agent")
        if !bodyText.isEmpty && request.httpMethod != "GET" {
            request.httpBody = Data(bodyText.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(decoding: data, as: UTF8.self)
            let clipped = text.count > 5_000 ? String(text.prefix(5_000)) + "\n… (сокращено)" : text
            return "HTTP \(code)\n\(clipped)"
        } catch {
            return "ОШИБКА http: \(error.localizedDescription)"
        }
    }

    static func stripTags(_ html: String) -> String {
        var s = html
        // вырезаем script/style целиком
        for tag in ["script", "style", "noscript"] {
            while let open = s.range(of: "<\(tag)", options: .caseInsensitive),
                  let close = s.range(of: "</\(tag)>", options: .caseInsensitive, range: open.lowerBound..<s.endIndex) {
                s.removeSubrange(open.lowerBound..<close.upperBound)
            }
        }
        var out = ""
        var inTag = false
        for ch in s {
            if ch == "<" { inTag = true; out.append("\n"); continue }
            if ch == ">" { inTag = false; continue }
            if !inTag { out.append(ch) }
        }
        return out
    }
}
