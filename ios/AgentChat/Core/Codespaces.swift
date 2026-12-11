import Foundation

// ─────────────────────────────────────────────────────────────
//  Codespaces через REST API: создать, найти, запустить, остановить.
//  Адрес моста считается из имени codespace: порт 8080 отдаётся по
//  https://<name>-8080.app.github.dev — вводить URL руками не нужно.
// ─────────────────────────────────────────────────────────────

struct Codespace: Identifiable, Decodable, Equatable {
    let name: String
    let state: String
    let webURL: String?
    let repository: String?

    var id: String { name }

    var isRunning: Bool { state.lowercased() == "available" || state.lowercased() == "starting" }
    var isStopped: Bool { state.lowercased() == "shutdown" || state.lowercased() == "stopped" }

    var stateTitle: String {
        switch state.lowercased() {
        case "available": return "работает"
        case "starting": return "запускается"
        case "shutdown", "stopped": return "остановлен"
        case "creating", "queued": return "создаётся"
        case "unavailable": return "недоступен"
        default: return state
        }
    }

    private enum CodingKeys: String, CodingKey {
        case name, state
        case webURL = "web_url"
        case repository
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        name = try box.decode(String.self, forKey: .name)
        state = try box.decodeIfPresent(String.self, forKey: .state) ?? "unknown"
        webURL = try box.decodeIfPresent(String.self, forKey: .webURL)

        // repository приходит объектом — берём полное имя
        if let repo = try? box.decode(RepoRef.self, forKey: .repository) {
            repository = repo.fullName
        } else {
            repository = try? box.decode(String.self, forKey: .repository)
        }
    }

    init(name: String, state: String, webURL: String?, repository: String?) {
        self.name = name
        self.state = state
        self.webURL = webURL
        self.repository = repository
    }

    private struct RepoRef: Decodable { let fullName: String?
        private enum Keys: String, CodingKey { case fullName = "full_name" }
        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: Keys.self)
            fullName = try box.decodeIfPresent(String.self, forKey: .fullName)
        }
    }

    /// Адрес моста на публичном порту codespace.
    func bridgeURL(port: Int = 8080) -> URL? {
        URL(string: "https://\(name)-\(port).app.github.dev")
    }
}

enum BridgeHealth: Equatable {
    case ok(driver: String, codex: String, model: String)
    /// 200 пришёл, но это не наш JSON: адрес живой, а внутри — что-то другое.
    case aliveNotBridge(Int)
    case http(Int)
    case unreachable

    /// Мост (или хотя бы адрес) ответил: сеть и порт в порядке.
    var isOK: Bool {
        if case .ok = self { return true }
        if case .aliveNotBridge = self { return true }
        return false
    }

    /// Именно наш мост ответил по /health — только тогда адрес готов для чата.
    var isBridge: Bool { if case .ok = self { return true }; return false }

    /// Короткая подпись для строки статуса: «200 · драйвер codex».
    var shortTitle: String {
        switch self {
        case .ok(let driver, _, _): return "отвечает · \(driver)"
        case .aliveNotBridge(let code): return "\(code) · не мост"
        case .http(401): return "401 · не пускает"
        case .http(404): return "404 · порт не проброшен"
        case .http(let code): return "HTTP \(code)"
        case .unreachable: return "нет связи"
        }
    }

    var title: String {
        switch self {
        case .ok(let driver, let codex, let model):
            return "мост жив · драйвер \(driver) · codex \(codex) · \(model)"
        case .aliveNotBridge(let code):
            return "HTTP \(code), но ответ не от моста: по этому адресу живёт что-то другое"
        case .http(404):
            return "404: порт 8080 не проброшен — внутри codespace ничего не слушает"
        case .http(401):
            return "401: мост просит ключ"
        case .http(let code):
            return "мост ответил HTTP \(code)"
        case .unreachable:
            return "адрес недоступен"
        }
    }
}

enum GitHubCodespaces {
    static let port = 8080

    /// Ключ шлюза на мост: мост запишет его в server/.env и сам будет им
    /// ходить в agentrouter. В приложении ключ после этого не нужен.
    static func configure(token: String, baseURL: URL, key: String, model: String?) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/config"))
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 25
        var body: [String: Any] = ["ok": true]
        if !key.isEmpty { body["key"] = key }
        if let model, !model.isEmpty { body["model"] = model }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw GitHubError.status(http.statusCode, readable(String(data: data, encoding: .utf8) ?? ""))
        }
    }

    private static func request(_ path: String, method: String = "GET", token: String,
                                body: [String: Any]? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.github.com" + path)!)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("AgentChat", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 40
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private static func send(_ request: URLRequest) async throws -> Any {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubError.badResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw GitHubError.status(http.statusCode, readable(text))
        }
        return (try? JSONSerialization.jsonObject(with: data)) ?? [:]
    }

    private static func readable(_ raw: String) -> String {
        if let json = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
           let message = json["message"] as? String {
            return message
        }
        return String(raw.prefix(160))
    }

    static func list(token: String) async throws -> [Codespace] {
        let json = try await send(request("/user/codespaces?per_page=30", token: token))
        guard let dict = json as? [String: Any],
              let items = dict["codespaces"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            let repo = (item["repository"] as? [String: Any])?["full_name"] as? String
            return Codespace(
                name: name,
                state: item["state"] as? String ?? "unknown",
                webURL: item["web_url"] as? String,
                repository: repo
            )
        }
    }

    /// Найти codespace для репозитория или создать новый.
    /// `recreate` — снести текущий и собрать заново, когда внутри нет моста
    /// (например, окружение создано раньше, без .devcontainer в корне).
    static func ensure(token: String, owner: String, repo: String,
                       devcontainerPath: String?, idleMinutes: Int = 60,
                       recreate: Bool = false) async throws -> Codespace {
        var existing = try await list(token: token)
        let target = "\(owner)/\(repo)"
        if recreate {
            for item in existing where (item.repository ?? "").caseInsensitiveCompare(target) == .orderedSame {
                try? await delete(token: token, name: item.name)
            }
            existing.removeAll { ($0.repository ?? "").caseInsensitiveCompare(target) == .orderedSame }
        }
        if let found = existing.first(where: { ($0.repository ?? "").caseInsensitiveCompare(target) == .orderedSame }) {
            if found.isStopped {
                return try await start(token: token, name: found.name)
            }
            return found
        }

        // создание требует внутренний id репозитория
        let repoInfo = try await send(request("/repos/\(owner)/\(repo)", token: token))
        guard let dict = repoInfo as? [String: Any], let repoID = dict["id"] as? Int else {
            throw GitHubError.badResponse
        }

        var body: [String: Any] = [
            "repository_id": repoID,
            "idle_timeout_minutes": idleMinutes,
        ]
        if let devcontainerPath { body["devcontainer_path"] = devcontainerPath }

        let created = try await send(request("/user/codespaces", method: "POST", token: token, body: body))
        guard let json = created as? [String: Any], let name = json["name"] as? String else {
            throw GitHubError.badResponse
        }
        return Codespace(
            name: name,
            state: json["state"] as? String ?? "creating",
            webURL: json["web_url"] as? String,
            repository: "\(owner)/\(repo)"
        )
    }

    static func start(token: String, name: String) async throws -> Codespace {
        let json = try await send(request("/user/codespaces/\(name)/start", method: "POST", token: token))
        guard let dict = json as? [String: Any], let n = dict["name"] as? String else {
            throw GitHubError.badResponse
        }
        return Codespace(
            name: n,
            state: dict["state"] as? String ?? "starting",
            webURL: dict["web_url"] as? String,
            repository: (dict["repository"] as? [String: Any])?["full_name"] as? String
        )
    }

    /// Ошибку НЕ глотаем: раньше `try?` превращал любой отказ GitHub в тишину,
    /// и казалось, что кнопка «не работает».
    static func delete(token: String, name: String) async throws {
        let request = request("/user/codespaces/\(name)", method: "DELETE", token: token)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.badResponse }
        // 202 — принято, 204 — уже нет; дальше 404 значит «и так удалён»
        guard (200..<300).contains(http.statusCode) || http.statusCode == 404 else {
            throw GitHubError.status(http.statusCode, readable(String(data: data, encoding: .utf8) ?? ""))
        }
    }

    /// Удалить и дождаться, пока GitHub действительно забудет окружение.
    @discardableResult
    static func deleteAndWait(token: String, name: String,
                              timeout: TimeInterval = 60) async throws -> Bool {
        try await delete(token: token, name: name)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let still = (try? await list(token: token))?.contains(where: { $0.name == name }) ?? false
            if !still { return true }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
        return false
    }

    static func stop(token: String, name: String) async throws {
        _ = try await send(request("/user/codespaces/\(name)/stop", method: "POST", token: token))
    }

    /// Адрес окружения, опубликованный мостом в ветке `bridge-endpoint`.
    /// Это и есть аналог того, как codex находит свой сервер: приложению
    /// не нужно знать имя контейнера — адрес лежит в репозитории.
    static func readEndpoint(token: String, repo: String,
                             ref: String = "bridge-endpoint") async -> PublishedEndpoint? {
        let url = URL(string: "https://api.github.com/repos/\(repo)/contents/.bridge-endpoint.json?ref=\(ref)")!
        var request = URLRequest(url: url)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AgentChat", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
        struct Payload: Decodable { let content: String? }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let encoded = payload.content?.replacingOccurrences(of: "\n", with: ""),
              let raw = Data(base64Encoded: encoded) else { return nil }
        return try? JSONDecoder().decode(PublishedEndpoint.self, from: raw)
    }

    /// Что мост о себе публикует.
    struct PublishedEndpoint: Decodable {
        let url: String
        let port: Int?
        let codespace: String?
        let owner: String?
        let updated: String?

        var apiBase: String { url.trimmedTrailingSlashes + "/v1" }
    }

    /// Проверка, что на порту действительно живёт наш мост.
    /// 404 от GitHub означает «порт не проброшен»: внутри ничего не слушает.
    /// Адрес туннеля, который мост сам о себе сообщает (если есть).
    static func probeTunnel(baseURL: URL, timeout: TimeInterval = 20) async -> String? {
        var request = URLRequest(url: baseURL.appendingPathComponent("health"))
        request.timeoutInterval = timeout
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["bridge"] as? String == "agent-chat" else { return nil }
        let tunnel = json["tunnel"] as? String ?? ""
        return tunnel.hasPrefix("https://") ? tunnel : nil
    }

    static func probeBridge(baseURL: URL, timeout: TimeInterval = 20) async -> BridgeHealth {
        var request = URLRequest(url: baseURL.appendingPathComponent("health"))
        request.timeoutInterval = timeout
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unreachable }
            if http.statusCode == 200,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               json["bridge"] as? String == "agent-chat" {
                return .ok(
                    driver: json["driver"] as? String ?? "?",
                    codex: json["codex"] as? String ?? "?",
                    model: json["model"] as? String ?? "?"
                )
            }
            // 200, но не JSON — адрес работает, просто на нём не мост.
            if (200..<300).contains(http.statusCode) { return .aliveNotBridge(http.statusCode) }
            return .http(http.statusCode)
        } catch {
            return .unreachable
        }
    }

    /// Ждём, пока codespace станет доступным. Возвращает последнее известное состояние.
    static func waitUntilReady(token: String, name: String,
                               timeout: TimeInterval = 240,
                               onState: @escaping (String) -> Void = { _ in }) async throws -> Codespace {
        let deadline = Date().addingTimeInterval(timeout)
        var last = Codespace(name: name, state: "starting", webURL: nil, repository: nil)

        while Date() < deadline {
            try Task.checkCancellation()
            let all = try await list(token: token)
            if let current = all.first(where: { $0.name == name }) {
                last = current
                onState(current.stateTitle)
                if current.state.lowercased() == "available" { return current }
            }
            try await Task.sleep(nanoseconds: 4_000_000_000)
        }
        return last
    }
}
