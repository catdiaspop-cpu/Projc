import Foundation
import SwiftUI
import UIKit

// ─────────────────────────────────────────────────────────────
//  Связка «GitHub → codespace → мост». Живёт отдельно от AppStore,
//  чтобы чат не знал ничего про облако, а облако — про сообщения.
// ─────────────────────────────────────────────────────────────

@MainActor
final class CloudController: ObservableObject {

    enum Phase: Equatable {
        case idle
        case requestingCode
        case waitingForUser(code: String, secondsLeft: Int)
        case signedIn
        case creating
        case starting(label: String)
        case ready
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var login: String = ""
    @Published private(set) var codespace: Codespace?
    @Published var repoFullName: String = "catdiaspop-cpu/Projc"
    /// Пусто = корневой .devcontainer/devcontainer.json: именно его видит Codespaces.
    @Published var devcontainerPath: String = ""
    @Published private(set) var health: BridgeHealth?
    /// Нужно пересобрать окружение: мост внутри не отвечает.
    @Published var needsRebuild = false
    @Published private(set) var busy = false
    /// client_id есть прямо в приложении: вписывается в настройках, не в сборке.
    @Published var clientIDField: String = ""
    /// Короткие пометки о шагах подключения: видно, где именно застряли.
    @Published private(set) var log: [String] = []
    /// Все codespace аккаунта: видно, что накопилось, и можно удалить лишние.
    @Published private(set) var all: [Codespace] = []
    /// Последняя причина отказа — показывается в настройках рядом с кнопкой.
    @Published var lastError: String?

    private var pollTask: Task<Void, Never>?
    /// Номер текущей попытки подъёма. Запоздалое сообщение о шаге от прошлой
    /// попытки не должно перетирать «готово» — из-за этого статус залипал
    /// на «мост поднимается» уже после 200 от /health.
    private var bootGeneration = 0
    private let keychainAccount = "github-token"

    var token: String { Keychain.get(keychainAccount) }
    var isSignedIn: Bool { !token.isEmpty }
    var bridgeAddress: String? {
        bridgeURL?.absoluteString
    }

    /// Адрес моста: из codespace, а если его ещё нет — догадываемся по имени
    /// репозитория нельзя, поэтому берём сохранённый в настройках.
    var bridgeURL: URL? {
        codespace?.bridgeURL(port: GitHubCodespaces.port)
    }

    /// Полный адрес с /v1 — то, что вставляется в Base URL.
    var bridgeAPI: String? {
        bridgeAddress.map { $0.trimmedTrailingSlashes + "/v1" }
    }

    init() {
        clientIDField = GitHub.clientID
        if isSignedIn {
            phase = .signedIn
            Task {
                await refreshUser()
                await refreshCodespaces()
            }
        }
    }

    var clientID: String { GitHub.clientID }
    /// Зашитый client_id (если однажды появится) — тогда поле не нужно.
    var isBundledClientID: Bool { GitHub.bundledClientID.isEmpty == false }
    var canUseDeviceFlow: Bool { GitHub.isConfigured }

    func saveClientID(_ value: String) {
        GitHub.saveClientID(value)
        clientIDField = GitHub.clientID
        objectWillChange.send()
    }

    /// Вход по токену: вставил — проверил — готово. Без OAuth-приложения,
    /// без пересборки, без настроек репозитория.
    func signInWithToken(_ raw: String) async -> Bool {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count > 15 else {
            phase = .failed("Токен слишком короткий — скопируй целиком.")
            return false
        }
        busy = true
        phase = .requestingCode
        do {
            let user = try await GitHub.currentUser(token: token)
            Keychain.set(token, for: keychainAccount)
            login = user.name ?? user.login
            phase = .signedIn
            Haptics.success()
            busy = false
            await refreshCodespaces()
            return true
        } catch {
            phase = .failed(Self.explain(error))
            Haptics.error()
            busy = false
            return false
        }
    }

    // ── Вход ────────────────────────────────────────────────
    func signIn() {
        guard !busy else { return }
        busy = true
        phase = .requestingCode

        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let device = try await GitHub.requestDeviceCode()

                // код в буфер: в браузере останется только вставить его
                UIPasteboard.general.string = device.userCode
                self.phase = .waitingForUser(code: device.userCode, secondsLeft: device.expiresIn)
                Haptics.tap()

                // и сразу открываем страницу подтверждения — как «войти через GitHub»
                if let url = URL(string: device.verificationURI) {
                    WebAuth.shared.open(url)
                }

                let token = try await GitHub.pollForToken(device) { seconds in
                    Task { @MainActor in
                        if case .waitingForUser(_, _) = self.phase {
                            self.phase = .waitingForUser(code: device.userCode, secondsLeft: seconds)
                        }
                    }
                }
                Keychain.set(token, for: self.keychainAccount)
                WebAuth.shared.close()
                self.phase = .signedIn
                Haptics.success()
                await self.refreshUser()
                await self.refreshCodespaces()
            } catch is CancellationError {
                WebAuth.shared.close()
                self.phase = self.isSignedIn ? .signedIn : .idle
            } catch {
                self.phase = .failed(Self.explain(error))
                Haptics.error()
            }
            self.busy = false
        }
    }

    func cancelSignIn() {
        WebAuth.shared.close()
        pollTask?.cancel()
        pollTask = nil
        busy = false
        phase = isSignedIn ? .signedIn : .idle
    }

    func signOut() {
        Keychain.remove(keychainAccount)
        codespace = nil
        login = ""
        phase = .idle
    }

    func refreshUser() async {
        guard isSignedIn else { return }
        if let user = try? await GitHub.currentUser(token: token) {
            login = user.name ?? user.login
        }
    }

    // ── Codespaces ──────────────────────────────────────────
    func refreshCodespaces() async {
        guard isSignedIn else { return }
        if let list = try? await GitHubCodespaces.list(token: token) {
            all = list
            let target = repoFullName.lowercased()
            let mine = list.filter { ($0.repository ?? "").lowercased() == target }
            // предпочитаем работающий: остановленный не спасёт от «мост не отвечает»
            codespace = mine.first(where: { $0.state.lowercased() == "available" })
                ?? mine.first
                ?? list.first
            // ВАЖНО: «codespace запущен» ≠ «мост отвечает». Раньше здесь
            // ставилось ready по одному лишь состоянию контейнера, и статус
            // зелёный вспыхивал раньше, чем мост успевал подняться.
            if let c = codespace, c.state.lowercased() == "available" { phase = .signedIn }
            logStatus()
        }
    }

    /// Одна последняя пометка вместо растущего списка.
    private func logLast(_ line: String) {
        log = [line]
    }

    /// Одна строка о том, что нашлось: сколько всего окружений и какое выбрано.
    private func logStatus() {
        guard !all.isEmpty else { log = ["окружений нет"]; return }
        var lines = ["окружений: \(all.count)"]
        if let c = codespace {
            lines.append("выбрано: \(c.name) · \(c.stateTitle)")
        }
        log = lines
    }

    /// Удалить любое окружение аккаунта по имени. Если удалили текущее —
    /// сразу подхватываем следующее, чтобы не остаться с мёртвым адресом.
    @discardableResult
    func remove(name: String) async -> Bool {
        if let why = deleteProblem(name) { lastError = why; return false }
        busy = true
        defer { busy = false }
        let wasCurrent = codespace?.name == name
        do {
            let gone = try await GitHubCodespaces.deleteAndWait(token: token, name: name)
            if !gone {
                lastError = "GitHub принял запрос, но окружение \(name) всё ещё в списке. Обычно помогает повторить через полминуты."
                return false
            }
            Haptics.success()
        } catch {
            lastError = Self.explain(error)
            Haptics.error()
            return false
        }
        await refreshCodespaces()
        if wasCurrent {
            health = nil
            needsRebuild = false
            phase = .signedIn
        }
        return true
    }

    /// Чего не хватает для удаления. Говорим это ДО запроса: иначе кнопка
    /// молчит, а человек не понимает почему.
    private func deleteProblem(_ name: String) -> String? {
        if !isSignedIn { return "Сначала войди через GitHub — без токена удалять нечем." }
        if token.count < 20 { return "Токен GitHub не сохранён целиком — выйди и войди заново." }
        if !name.contains("-") || name.count < 6 {
            return "Имя окружения выглядит неверно: \(name)."
        }
        return nil
    }

    /// Снести всё лишнее у этого репозитория и оставить одно рабочее.
    func removeAllForRepo() async -> Int {
        guard isSignedIn else {
            lastError = "Сначала войди через GitHub."
            return 0
        }
        let target = repoFullName.lowercased()
        let victims = all.isEmpty ? (try? await GitHubCodespaces.list(token: token)) ?? [] : all
        let mine = victims.filter { ($0.repository ?? "").lowercased() == target }
        var removed = 0
        var problems: [String] = []
        for item in mine {
            do {
                _ = try await GitHubCodespaces.deleteAndWait(token: token, name: item.name)
                removed += 1
            } catch {
                problems.append("\(item.name): \(Self.explain(error))")
            }
        }
        lastError = problems.isEmpty ? nil : problems.joined(separator: "\n")
        codespace = nil
        health = nil
        needsRebuild = false
        phase = .signedIn
        await refreshCodespaces()
        Haptics.success()
        return removed
    }

    /// Найти работающий мост сам, без подъёма окружения:
    ///   1) адрес из репозитория (ветка bridge-endpoint)
    ///   2) адрес Codespaces
    ///   3) туннель, о котором сообщает сам мост
    /// Возвращает рабочий адрес и делает его текущим.
    @discardableResult
    func discover(stayQuiet: Bool = false) async -> String? {
        guard isSignedIn else { return nil }
        if !stayQuiet { busy = true }
        defer { if !stayQuiet { busy = false } }
        endpointNote = nil

        // 1. опубликованный адрес
        if let published = await GitHubCodespaces.readEndpoint(token: token, repo: repoFullName) {
            if let live = await verify(published.apiBase, note: "адрес из репозитория") {
                return live
            } else {
                endpointNote = "в репозитории лежит устаревший адрес — возможно, окружение остановлено"
            }
        }

        // 2. адрес Codespaces
        await refreshCodespaces()
        if let base = bridgeAddress {
            if let tunnel = await GitHubCodespaces.probeTunnel(baseURL: URL(string: base)!) {
                lastFound = tunnel
            }
            if let live = await verify(base + "/v1", note: "адрес Codespaces") {
                return live
            }
        }

        // 3. туннель, который назвал сам мост
        if let tunnel = lastFound, let live = await verify(tunnel + "/v1", note: "туннель моста") {
            return live
        }

        endpointNote = endpointNote ?? "живой мост не найден: подними окружение или нажми «Пересоздать»"
        return nil
    }

    /// Репозиторий, к которому привязаны окружения.
    var repositoryHint: String { repoFullName }

    /// Публичный адрес туннеля, если мост его сообщил.
    @Published private(set) var lastFound: String?
    /// Пометка о поиске адреса — показывается в настройках.
    @Published private(set) var endpointNote: String?

    /// Проверить адрес и, если это наш мост, сделать его рабочим.
    private func verify(_ apiBase: String, note: String) async -> String? {
        guard let url = URL(string: apiBase.trimmedTrailingSlashes + "/health") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["bridge"] as? String == "agent-chat" else { return nil }
        health = .ok(
            driver: json["driver"] as? String ?? "auto",
            codex: json["codex"] as? String ?? "?",
            model: json["model"] as? String ?? "?"
        )
        needsRebuild = false
        phase = .ready
        let base = apiBase.trimmedTrailingSlashes
        endpointNote = "мост найден: \(note)"
        // внутренний пароль моста забираем здесь же — он нужен для запросов
        if let internalToken = json["token"] as? String, !internalToken.isEmpty {
            bridgeSecret = internalToken
        }
        return base
    }

    /// Внутренний пароль моста: приходит в /health после подтверждения GitHub.
    @Published var bridgeSecret: String = ""

    /// Один шаг для пользователя: поднять окружение, отдать мосту ключ шлюза
    /// (если он вписан) и вернуть адрес, который сразу годится для чата.
    @discardableResult
    func connect(apiKey: String, model: String, recreate: Bool = false) async -> String? {
        guard let address = await bootBridge(recreate: recreate) else { return nil }
        guard let base = URL(string: address) else { return address }
        let key = apiKey.trimmingCharacters(in: .whitespaces)
        do {
            // Ключ не обязателен: без него мост просто останется с тем,
            // что уже лежит в его .env. Модель передаём всегда.
            try await GitHubCodespaces.configure(token: token, baseURL: base, key: key, model: model)
            logLast(key.isEmpty ? "мост принял модель" : "ключ передан мосту")
        } catch {
            logLast("мост не принял настройки: \(Self.explain(error))")
        }
        return address
    }

    func bootBridge(recreate: Bool = false) async -> String? {
        guard isSignedIn, !busy else { return bridgeAddress }
        busy = true
        bootGeneration += 1
        let generation = bootGeneration
        phase = .creating

        let parts = repoFullName.split(separator: "/")
        guard parts.count == 2 else {
            phase = .failed("Репозиторий должен быть в виде owner/repo")
            busy = false
            return nil
        }
        let owner = String(parts[0]), repo = String(parts[1])

        do {
            let created = try await GitHubCodespaces.ensure(
                token: token, owner: owner, repo: repo,
                devcontainerPath: devcontainerPath.isEmpty ? nil : devcontainerPath,
                recreate: recreate
            )
            codespace = created
            phase = .starting(label: created.stateTitle)

            let ready = try await GitHubCodespaces.waitUntilReady(token: token, name: created.name) { label in
                Task { @MainActor in
                    // только если это всё ещё наша попытка и мы действительно ждём
                    guard self.bootGeneration == generation, self.busy else { return }
                    self.phase = .starting(label: label)
                }
            }
            codespace = ready

            guard ready.state.lowercased() == "available" else {
                phase = .failed("Codespace не запустился: \(ready.stateTitle)")
                busy = false
                return nil
            }

            guard let base = ready.bridgeURL(port: GitHubCodespaces.port) else {
                phase = .failed("Не смог собрать адрес моста")
                busy = false
                return nil
            }

            // ждём не «на глаз», а по факту: пока /health не ответит 200.
            // 404 здесь значит «порт не проброшен», и это надо показать честно.
            if bootGeneration == generation { phase = .starting(label: "мост поднимается") }
            var last: BridgeHealth = .unreachable
            // Первый старт ставит зависимости (минуты), поэтому ждём дольше.
            for attempt in 0..<24 {
                try Task.checkCancellation()
                last = await GitHubCodespaces.probeBridge(baseURL: base, timeout: 12)
                health = last
                if last.isBridge { break }   // живой-но-не-мост ещё может «дорасти»
                // первые попытки 404/недоступности — это нормально: контейнер ещё стартует
                let pause: UInt64 = attempt < 6 ? 5_000_000_000 : 10_000_000_000
                try? await Task.sleep(nanoseconds: pause)
            }

            busy = false
            if last.isBridge {
                needsRebuild = false
                phase = .ready
                Haptics.success()
                return base.absoluteString
            }

            needsRebuild = true
            phase = .failed(Self.explainHealth(last))
            Haptics.error()
            // Адрес всё равно возвращаем: он верный, пусть человек вставит его
            // руками или нажмёт «Проверить связь» позже.
            return base.absoluteString
        } catch {
            phase = .failed(Self.explain(error))
            busy = false
            Haptics.error()
            return nil
        }
    }

    func stopBridge() async {
        guard isSignedIn, let name = codespace?.name else { return }
        busy = true
        defer { busy = false }
        try? await GitHubCodespaces.stop(token: token, name: name)
        health = nil
        needsRebuild = false
        await refreshCodespaces()
        phase = .signedIn
    }

    /// 404 в Codespaces — самая частая и самая непонятная ошибка,
    /// поэтому объясняем её отдельно, а не «HTTP 404».
    static func explainHealth(_ health: BridgeHealth) -> String {
        switch health {
        case .ok:
            return ""
        case .http(404):
            return "GitHub отвечает 404: внутри codespace на порту 8080 никто не слушает. Обычно это значит, что окружение собрано без нашего devcontainer. Нажми «Пересобрать окружение» — оно создастся заново из репозитория."
        case .aliveNotBridge(let code):
            return "Адрес живой (HTTP \(code)), но по нему отвечает не мост. Значит, порт 8080 отдан старому контейнеру или setup не доехал. Нажми «Пересоздать окружение с нуля» и дождись готовности."
        case .http(let code):
            return "Мост ответил HTTP \(code)."
        case .unreachable:
            return "Адрес не открывается. Проверь интернет и что codespace в состоянии «работает»."
        }
    }

    /// Полная картина с моста: логи старта видно прямо в настройках,
    /// без захода в терминал Codespaces.
    @Published private(set) var diagnostic: String?
    @Published private(set) var diagnosing = false

    func runDiagnostics() async {
        guard let base = bridgeURL else {
            diagnostic = "Адреса моста ещё нет: сначала подними окружение."
            return
        }
        diagnosing = true
        defer { diagnosing = false }
        var request = URLRequest(url: base.appendingPathComponent("api/diag"))
        request.timeoutInterval = 20
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                diagnostic = code == 401
                    ? "401: диагностика не пустила. Войди через GitHub заново."
                    : "Диагностика недоступна: HTTP \(code).\n\nЗначит, по адресу отвечает не мост — окружение надо пересоздать."
                return
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                diagnostic = "По адресу ответило что-то не наше (не JSON от моста).\n\nСамая частая причина: на порту 8080 висит заглушка GitHub, потому что внутри контейнера мост не запустился. Нажми «Пересоздать окружение с нуля», затем «Диагностика моста» ещё раз."
                return
            }
            var lines: [String] = []
            lines.append("мост: \(json["bridge"] as? String ?? "?") · node \(json["node"] as? String ?? "?")")
            lines.append("драйвер: \(json["driver"] as? String ?? "?") · codex: \(json["codex"] as? String ?? "?")")
            lines.append("ключ шлюза: \((json["configured"] as? Bool ?? false) ? "есть" : "нет")")
            lines.append("владелец: \(json["owner"] as? String ?? "?")")
            if let log = json["bootstrapLog"] as? String, !log.isEmpty {
                lines.append("\n— старт окружения —\n" + String(log.suffix(1200)))
            }
            if let log = json["bridgeLog"] as? String, !log.isEmpty {
                lines.append("\n— лог моста —\n" + String(log.suffix(1200)))
            }
            diagnostic = lines.joined(separator: "\n")
        } catch {
            diagnostic = "Мост недоступен: \(Self.explain(error))"
        }
    }

    /// Проверить текущий мост, не поднимая ничего.
    func recheck() async {
        guard let base = bridgeURL else { return }
        busy = true
        defer { busy = false }
        let result = await GitHubCodespaces.probeBridge(baseURL: base)
        health = result
        needsRebuild = !result.isBridge
        if result.isBridge {
            phase = .ready
        } else if case .aliveNotBridge = result {
            phase = .failed(Self.explainHealth(result))
        } else if case .failed = phase {
            // причину уже объяснили — не затираем её
        } else {
            phase = .failed(Self.explainHealth(result))
        }
    }

    // ── Ошибки по-человечески ───────────────────────────────
    static func explain(_ error: Error) -> String {
        if let gh = error as? GitHubError { return gh.errorDescription ?? "Ошибка GitHub" }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet: return "Нет интернета."
            case .timedOut: return "GitHub не ответил вовремя."
            default: return "Сеть: \(url.localizedDescription)"
            }
        }
        return error.localizedDescription
    }
}
