import Foundation
import SwiftUI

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

    private var pollTask: Task<Void, Never>?
    private let keychainAccount = "github-token"

    var token: String { Keychain.get(keychainAccount) }
    var isSignedIn: Bool { !token.isEmpty }
    var bridgeAddress: String? {
        codespace?.bridgeURL(port: GitHubCodespaces.port)?.absoluteString
    }

    init() {
        if isSignedIn {
            phase = .signedIn
            Task {
                await refreshUser()
                await refreshCodespaces()
            }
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
                self.phase = .waitingForUser(code: device.userCode, secondsLeft: device.expiresIn)

                let token = try await GitHub.pollForToken(device) { seconds in
                    Task { @MainActor in
                        if case .waitingForUser(_, _) = self.phase {
                            self.phase = .waitingForUser(code: device.userCode, secondsLeft: seconds)
                        }
                    }
                }
                Keychain.set(token, for: self.keychainAccount)
                self.phase = .signedIn
                Haptics.success()
                await self.refreshUser()
                await self.refreshCodespaces()
            } catch is CancellationError {
                self.phase = self.isSignedIn ? .signedIn : .idle
            } catch {
                self.phase = .failed(Self.explain(error))
                Haptics.error()
            }
            self.busy = false
        }
    }

    func cancelSignIn() {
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
