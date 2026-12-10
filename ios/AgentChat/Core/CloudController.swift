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
    @Published var devcontainerPath: String = ".devcontainer/agy/devcontainer.json"
    @Published private(set) var busy = false
    /// client_id есть прямо в приложении: вписывается в настройках, не в сборке.
    @Published var clientIDField: String = ""

    private var pollTask: Task<Void, Never>?
    private let keychainAccount = "github-token"

    var token: String { Keychain.get(keychainAccount) }
    var isSignedIn: Bool { !token.isEmpty }
    var bridgeAddress: String? {
        codespace?.bridgeURL(port: GitHubCodespaces.port)?.absoluteString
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
        if let all = try? await GitHubCodespaces.list(token: token) {
            let target = repoFullName.lowercased()
            codespace = all.first { ($0.repository ?? "").lowercased() == target } ?? all.first
            if let c = codespace, c.state.lowercased() == "available" { phase = .ready }
        }
    }

    /// Поднять codex-окружение и вернуть адрес моста.
    @discardableResult
    func bootBridge() async -> String? {
        guard isSignedIn, !busy else { return bridgeAddress }
        busy = true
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
                devcontainerPath: devcontainerPath.isEmpty ? nil : devcontainerPath
            )
            codespace = created
            phase = .starting(label: created.stateTitle)

            let ready = try await GitHubCodespaces.waitUntilReady(token: token, name: created.name) { label in
                Task { @MainActor in self.phase = .starting(label: label) }
            }
            codespace = ready

            guard ready.state.lowercased() == "available" else {
                phase = .failed("Codespace не запустился: \(ready.stateTitle)")
                busy = false
                return nil
            }

            // мосту нужно время поднять процесс после старта контейнера
            phase = .starting(label: "мост поднимается")
            try? await Task.sleep(nanoseconds: 6_000_000_000)

            phase = .ready
            busy = false
            Haptics.success()
            return ready.bridgeURL(port: GitHubCodespaces.port)?.absoluteString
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
        await refreshCodespaces()
        phase = .signedIn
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
