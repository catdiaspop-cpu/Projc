import Foundation

// ─────────────────────────────────────────────────────────────
//  GitHub-клиент агента: настоящий REST API api.github.com.
//  Токен (PAT) лежит в Keychain. Умеет репозитории, файлы
//  (читать/писать/удалять = коммиты), ветки, коммиты, Actions
//  (список, запуск workflow_dispatch, перезапуск, разбор падений
//  по job/steps и аннотациям), issues и pull requests.
// ─────────────────────────────────────────────────────────────

struct GitHubService {
    let token: String
    /// Репозиторий по умолчанию "owner/name", если инструмент не указал свой.
    var defaultRepo: String = ""

    var configured: Bool { !token.trimmingCharacters(in: .whitespaces).isEmpty }

    private func repo(_ arg: String?) -> String? {
        let value = (arg?.isEmpty == false ? arg! : defaultRepo)
            .trimmingCharacters(in: .whitespaces)
        return value.contains("/") ? value : nil
    }

    // ── Транспорт ───────────────────────────────────────────
    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async -> (status: Int, json: Any?, raw: String) {
        guard let url = URL(string: "https://api.github.com" + path) else {
            return (0, nil, "плохой URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("AgentChat-iOS", forHTTPHeaderField: "User-Agent")
        if let body {
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let raw = String(decoding: data, as: UTF8.self)
            let json = raw.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            return (status, json, raw)
        } catch {
            return (-1, nil, error.localizedDescription)
        }
    }

    private func fail(_ status: Int, _ raw: String) -> String {
        if status == 401 { return "ОШИБКА GitHub: токен не принят (401). Нужен PAT с правами repo + workflow." }
        if status == 403 { return "ОШИБКА GitHub: нет прав (403). Для Actions нужен scope workflow. Ответ: \(String(raw.prefix(200)))" }
        if status == 404 { return "ОШИБКА GitHub: не найдено (404) — проверь owner/repo и права токена." }
        if status == -1 { return "ОШИБКА GitHub: сеть — \(raw)" }
        return "ОШИБКА GitHub: HTTP \(status) \(String(raw.prefix(300)))"
    }

    private func esc(_ path: String) -> String {
        path.split(separator: "/").map {
            $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0)
        }.joined(separator: "/")
    }

    // ── Аккаунт и репозитории ───────────────────────────────
    func me() async -> String {
        let r = await request("/user")
        guard r.status == 200, let d = r.json as? [String: Any] else { return fail(r.status, r.raw) }
        return "вошёл как \(d["login"] as? String ?? "?") (\(d["name"] as? String ?? "")) · публичных репозиториев: \((d["public_repos"] as? NSNumber)?.intValue ?? 0)"
    }

    func repos() async -> String {
        let r = await request("/user/repos?per_page=30&sort=updated")
        guard r.status == 200, let list = r.json as? [[String: Any]] else { return fail(r.status, r.raw) }
        if list.isEmpty { return "(нет репозиториев)" }
        return list.map { repo in
            let priv = (repo["private"] as? Bool ?? false) ? "private" : "public"
            return "\(repo["full_name"] as? String ?? "?") · \(priv) · обновлён \(String((repo["updated_at"] as? String ?? "").prefix(10)))"
        }.joined(separator: "\n")
    }

    func repoInfo(_ arg: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name (или задай репозиторий в настройках)" }
        let r = await request("/repos/\(name)")
        guard r.status == 200, let d = r.json as? [String: Any] else { return fail(r.status, r.raw) }
        return """
        \(d["full_name"] as? String ?? name)
        описание: \(d["description"] as? String ?? "—")
        ветка по умолчанию: \(d["default_branch"] as? String ?? "main") · язык: \(d["language"] as? String ?? "—")
        звёзды: \((d["stargazers_count"] as? NSNumber)?.intValue ?? 0) · открытые issues: \((d["open_issues_count"] as? NSNumber)?.intValue ?? 0)
        """
    }

    // ── Файлы (= коммиты через Contents API) ────────────────
    func list(_ arg: String?, path: String, ref: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        var p = "/repos/\(name)/contents/\(esc(path))"
        if let ref, !ref.isEmpty { p += "?ref=\(ref)" }
        let r = await request(p)
        guard r.status == 200 else { return fail(r.status, r.raw) }
        if let list = r.json as? [[String: Any]] {
            if list.isEmpty { return "(пусто)" }
            return list.map { item in
                (item["type"] as? String == "dir" ? "📁 " : "📄 ") + (item["path"] as? String ?? "?")
            }.joined(separator: "\n")
        }
        if let d = r.json as? [String: Any] {
            return "это файл: \(d["path"] as? String ?? path), размер \((d["size"] as? NSNumber)?.intValue ?? 0) B. Прочитай его через gh_read."
        }
        return fail(r.status, r.raw)
    }

    func read(_ arg: String?, path: String, ref: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        var p = "/repos/\(name)/contents/\(esc(path))"
        if let ref, !ref.isEmpty { p += "?ref=\(ref)" }
        let r = await request(p)
        guard r.status == 200, let d = r.json as? [String: Any] else { return fail(r.status, r.raw) }
        guard let b64 = d["content"] as? String,
              let data = Data(base64Encoded: b64.replacingOccurrences(of: "\n", with: "")) else {
            return "ОШИБКА: файл не текстовый или больше 1 МБ (Contents API его не отдаёт)."
        }
        let text = String(decoding: data, as: UTF8.self)
        return text.count > 8_000 ? String(text.prefix(8_000)) + "\n… (сокращено, всего \(text.count))" : text
    }

    /// Текущий sha файла (nil — файла нет).
    private func sha(of name: String, path: String, branch: String?) async -> String? {
        var p = "/repos/\(name)/contents/\(esc(path))"
        if let branch, !branch.isEmpty { p += "?ref=\(branch)" }
        let r = await request(p)
        return (r.json as? [String: Any])?["sha"] as? String
    }

    func write(_ arg: String?, path: String, content: String, message: String, branch: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        var body: [String: Any] = [
            "message": message.isEmpty ? "update \(path) via AgentChat" : message,
            "content": Data(content.utf8).base64EncodedString(),
        ]
        if let branch, !branch.isEmpty { body["branch"] = branch }
        if let existing = await sha(of: name, path: path, branch: branch) { body["sha"] = existing }
        let r = await request("/repos/\(name)/contents/\(esc(path))", method: "PUT", body: body)
        guard r.status == 200 || r.status == 201, let d = r.json as? [String: Any],
              let commit = d["commit"] as? [String: Any] else { return fail(r.status, r.raw) }
        return "закоммичено в \(name): \(path) · commit \(String((commit["sha"] as? String ?? "").prefix(7))) · \(commit["message"] as? String ?? "")"
    }

    func delete(_ arg: String?, path: String, message: String, branch: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        guard let existing = await sha(of: name, path: path, branch: branch) else {
            return "ОШИБКА: файл \(path) не найден в \(name)"
        }
        var body: [String: Any] = ["message": message.isEmpty ? "delete \(path) via AgentChat" : message, "sha": existing]
        if let branch, !branch.isEmpty { body["branch"] = branch }
        let r = await request("/repos/\(name)/contents/\(esc(path))", method: "DELETE", body: body)
        guard r.status == 200 else { return fail(r.status, r.raw) }
        return "удалено из \(name): \(path)"
    }

    // ── Ветки и коммиты ─────────────────────────────────────
    func branches(_ arg: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        let r = await request("/repos/\(name)/branches?per_page=50")
        guard r.status == 200, let list = r.json as? [[String: Any]] else { return fail(r.status, r.raw) }
        return list.map { $0["name"] as? String ?? "?" }.joined(separator: "\n")
    }

    func commits(_ arg: String?, branch: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        var p = "/repos/\(name)/commits?per_page=10"
        if let branch, !branch.isEmpty { p += "&sha=\(branch)" }
        let r = await request(p)
        guard r.status == 200, let list = r.json as? [[String: Any]] else { return fail(r.status, r.raw) }
        return list.map { item in
            let commit = item["commit"] as? [String: Any] ?? [:]
            let msg = String((commit["message"] as? String ?? "").split(separator: "\n").first ?? "")
            return "\(String((item["sha"] as? String ?? "").prefix(7))) \(msg)"
        }.joined(separator: "\n")
    }

    // ── Actions ─────────────────────────────────────────────
    func workflows(_ arg: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        let r = await request("/repos/\(name)/actions/workflows")
        guard r.status == 200, let d = r.json as? [String: Any],
              let list = d["workflows"] as? [[String: Any]] else { return fail(r.status, r.raw) }
        if list.isEmpty { return "(нет workflow — нужны файлы .github/workflows/*.yml)" }
        return list.map { w in
            "id \((w["id"] as? NSNumber)?.intValue ?? 0) · \(w["name"] as? String ?? "?") · \(w["path"] as? String ?? "") · \(w["state"] as? String ?? "")"
        }.joined(separator: "\n")
    }

    func runs(_ arg: String?, limit: Int = 8) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        let r = await request("/repos/\(name)/actions/runs?per_page=\(limit)")
        guard r.status == 200, let d = r.json as? [String: Any],
              let list = d["workflow_runs"] as? [[String: Any]] else { return fail(r.status, r.raw) }
        if list.isEmpty { return "(прогонов ещё не было)" }
        return list.map { run in
            let status = run["status"] as? String ?? "?"
            let conclusion = run["conclusion"] as? String ?? "—"
            let icon = conclusion == "success" ? "✅" : (conclusion == "failure" ? "❌" : "⏳")
            return "\(icon) run \((run["id"] as? NSNumber)?.intValue ?? 0) · \(run["name"] as? String ?? "?") · ветка \(run["head_branch"] as? String ?? "?") · \(status)/\(conclusion) · \(String((run["created_at"] as? String ?? "").prefix(16)))"
        }.joined(separator: "\n")
    }

    /// Запуск workflow (workflow_dispatch).
    func dispatch(_ arg: String?, workflow: String, ref: String) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        guard !workflow.isEmpty else { return "ОШИБКА: укажи workflow (id или имя файла, см. gh_workflows)" }
        let r = await request("/repos/\(name)/actions/workflows/\(esc(workflow))/dispatches",
                              method: "POST", body: ["ref": ref.isEmpty ? "main" : ref])
        if r.status == 204 { return "workflow \(workflow) запущен на ветке \(ref.isEmpty ? "main" : ref) в \(name). Проверь gh_runs через минуту." }
        if r.status == 404 || r.status == 422 {
            return "ОШИБКА: workflow не запустился (HTTP \(r.status)). Частые причины: у workflow нет триггера workflow_dispatch, не та ветка или нет scope workflow у токена."
        }
        return fail(r.status, r.raw)
    }

    func rerun(_ arg: String?, runID: String, failedOnly: Bool) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        guard !runID.isEmpty else { return "ОШИБКА: укажи run_id (см. gh_runs)" }
        let suffix = failedOnly ? "rerun-failed-jobs" : "rerun"
        let r = await request("/repos/\(name)/actions/runs/\(runID)/\(suffix)", method: "POST")
        if r.status == 201 || r.status == 204 { return "прогон \(runID) перезапущен\(failedOnly ? " (только упавшие jobs)" : "") в \(name)" }
        return fail(r.status, r.raw)
    }

    /// Разбор падения: jobs, упавшие шаги и аннотации — этого хватает,
    /// чтобы чинить без скачивания zip-логов.
    func failures(_ arg: String?, runID: String) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        guard !runID.isEmpty else { return "ОШИБКА: укажи run_id (см. gh_runs)" }
        let r = await request("/repos/\(name)/actions/runs/\(runID)/jobs?per_page=50")
        guard r.status == 200, let d = r.json as? [String: Any],
              let jobs = d["jobs"] as? [[String: Any]] else { return fail(r.status, r.raw) }
        var out: [String] = []
        for job in jobs {
            let conclusion = job["conclusion"] as? String ?? job["status"] as? String ?? "?"
            out.append("job \(job["name"] as? String ?? "?"): \(conclusion)")
            if conclusion == "failure", let steps = job["steps"] as? [[String: Any]] {
                for step in steps where (step["conclusion"] as? String) == "failure" {
                    out.append("  ❌ шаг \((step["number"] as? NSNumber)?.intValue ?? 0): \(step["name"] as? String ?? "?")")
                }
            }
            // аннотации check-run
            if let checkID = (job["check_run_url"] as? String)?.split(separator: "/").last {
                let a = await request("/repos/\(name)/check-runs/\(checkID)/annotations")
                if let notes = a.json as? [[String: Any]] {
                    for note in notes.prefix(5) {
                        out.append("  ⚠️ \(note["path"] as? String ?? ""):\((note["start_line"] as? NSNumber)?.intValue ?? 0) \(note["message"] as? String ?? "")")
                    }
                }
            }
        }
        return out.isEmpty ? "(jobs не нашлись)" : out.joined(separator: "\n")
    }

    // ── Issues и PR ─────────────────────────────────────────
    func issues(_ arg: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        let r = await request("/repos/\(name)/issues?state=open&per_page=15")
        guard r.status == 200, let list = r.json as? [[String: Any]] else { return fail(r.status, r.raw) }
        let onlyIssues = list.filter { $0["pull_request"] == nil }
        if onlyIssues.isEmpty { return "(открытых issues нет)" }
        return onlyIssues.map { "#\(( $0["number"] as? NSNumber)?.intValue ?? 0) \($0["title"] as? String ?? "?")" }.joined(separator: "\n")
    }

    func createIssue(_ arg: String?, title: String, body: String) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        guard !title.isEmpty else { return "ОШИБКА: укажи title" }
        let r = await request("/repos/\(name)/issues", method: "POST", body: ["title": title, "body": body])
        guard r.status == 201, let d = r.json as? [String: Any] else { return fail(r.status, r.raw) }
        return "issue создана: #\((d["number"] as? NSNumber)?.intValue ?? 0) \(d["html_url"] as? String ?? "")"
    }

    func pullRequests(_ arg: String?) async -> String {
        guard let name = repo(arg) else { return "ОШИБКА: укажи repo вида owner/name" }
        let r = await request("/repos/\(name)/pulls?state=open&per_page=15")
        guard r.status == 200, let list = r.json as? [[String: Any]] else { return fail(r.status, r.raw) }
        if list.isEmpty { return "(открытых PR нет)" }
        return list.map { pr in
            let head = (pr["head"] as? [String: Any])?["ref"] as? String ?? "?"
            let base = (pr["base"] as? [String: Any])?["ref"] as? String ?? "?"
            return "#\((pr["number"] as? NSNumber)?.intValue ?? 0) \(pr["title"] as? String ?? "?") · \(head) → \(base)"
        }.joined(separator: "\n")
    }
}
