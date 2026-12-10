import Foundation

// ─────────────────────────────────────────────────────────────
//  GitHub по протоколу device flow: телефон показывает код,
//  ты вводишь его на github.com/login/device, приложение само
//  получает токен. Секрет приложения не нужен — только client_id.
// ─────────────────────────────────────────────────────────────

enum GitHubError: LocalizedError {
    case badResponse
    case status(Int, String)
    case expired
    case denied
    case slowDown

    var errorDescription: String? {
        switch self {
        case .badResponse:
            return "GitHub ответил неожиданно. Попробуй ещё раз."
        case .status(let code, let message):
            return "GitHub: HTTP \(code). \(message)"
        case .expired:
            return "Код истёк — начни вход заново."
        case .denied:
            return "Вход отменён на стороне GitHub."
        case .slowDown:
            return "GitHub просит опрашивать реже."
        }
    }
}

struct DeviceCode {
    let deviceCode: String
    let userCode: String
    let verificationURI: String
    let expiresIn: Int
    let interval: Int
}

struct GitHubUser {
    let login: String
    let name: String?
    let avatarURL: URL?
}

enum GitHub {

    // ── Конфигурация приложения ─────────────────────────────
    //  client_id публичен по своей природе: OAuth App для device flow
    //  не использует секрет. Регистрируется один раз в GitHub.
    //  client_id можно вписать прямо в приложении: он не секрет,
    //  и тогда пересобирать из-за него не нужно.
    private static let clientIDKey = "github.clientid.v1"

    static var bundledClientID: String {
        ((Bundle.main.object(forInfoDictionaryKey: "GitHubClientID") as? String) ?? "")
            .trimmingCharacters(in: .whitespaces)
    }

    static var clientID: String {
        if let saved = UserDefaults.standard.string(forKey: clientIDKey),
           !saved.trimmingCharacters(in: .whitespaces).isEmpty {
            return saved.trimmingCharacters(in: .whitespaces)
        }
        return bundledClientID
    }

    static func saveClientID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            UserDefaults.standard.removeObject(forKey: clientIDKey)
        } else {
            UserDefaults.standard.set(trimmed, forKey: clientIDKey)
        }
    }

    static let scope = "codespace repo"

    static var isConfigured: Bool { !clientID.isEmpty }

    /// Готовая ссылка: scopes и описание уже отмечены,
    /// остаётся нажать «Generate token».
    static var newTokenURL: URL {
        var components = URLComponents(string: "https://github.com/settings/tokens/new")!
        components.queryItems = [
            URLQueryItem(name: "scopes", value: "codespace,repo"),
            URLQueryItem(name: "description", value: "Agent Chat — codex в облаке"),
        ]
        return components.url!
    }

    // ── Шаг 1: получить код для пользователя ────────────────
    static func requestDeviceCode() async throws -> DeviceCode {
        guard isConfigured else {
            throw GitHubError.status(0, "не задан client_id OAuth App — см. ios/README.md")
        }
        var request = URLRequest(url: URL(string: "https://github.com/login/device/code")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form([
            "client_id": clientID,
            "scope": scope,
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw GitHubError.status(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let device = json["device_code"] as? String,
              let user = json["user_code"] as? String,
              let uri = json["verification_uri"] as? String
        else { throw GitHubError.badResponse }

        return DeviceCode(
            deviceCode: device,
            userCode: user,
            verificationURI: uri,
            expiresIn: json["expires_in"] as? Int ?? 900,
            interval: json["interval"] as? Int ?? 5
        )
    }

    // ── Шаг 2: опрос до получения токена ────────────────────
    static func pollForToken(_ device: DeviceCode,
                             onTick: @escaping (Int) -> Void = { _ in }) async throws -> String {
        let deadline = Date().addingTimeInterval(TimeInterval(device.expiresIn))
        var interval = max(device.interval, 5)

        while Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)

            var request = URLRequest(url: URL(string: "https://github.com/login/oauth/access_token")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = form([
                "client_id": clientID,
                "device_code": device.deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            ])

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { throw GitHubError.badResponse }

            if let token = json["access_token"] as? String, !token.isEmpty {
                return token
            }

            switch json["error"] as? String {
            case "authorization_pending":
                onTick(Int(max(0, deadline.timeIntervalSinceNow)))
                continue
            case "slow_down":
                interval += 5
                continue
            case "expired_token":
                throw GitHubError.expired
            case "access_denied":
                throw GitHubError.denied
            case let other?:
                throw GitHubError.status(http.statusCode, other)
            default:
                throw GitHubError.badResponse
            }
        }
        throw GitHubError.expired
    }

    // ── Кто вошёл ───────────────────────────────────────────
    static func currentUser(token: String) async throws -> GitHubUser {
        var request = URLRequest(url: URL(string: "https://api.github.com/user")!)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let login = json["login"] as? String
        else { throw GitHubError.badResponse }

        return GitHubUser(
            login: login,
            name: json["name"] as? String,
            avatarURL: (json["avatar_url"] as? String).flatMap(URL.init(string:))
        )
    }

    private static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")   // как требует RFC 3986
        let body = fields
            .map { key, value in
                "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
            }
            .joined(separator: "&")
        return Data(body.utf8)
    }
}
