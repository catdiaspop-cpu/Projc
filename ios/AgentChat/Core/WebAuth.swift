import SwiftUI
import SafariServices
import UIKit

// ─────────────────────────────────────────────────────────────
//  Браузер внутри приложения для входа. Нужен именно Safari
//  (SFSafariViewController), а не WKWebView: GitHub не любит
//  встроенные webview для логина, а Safari ещё и подхватывает
//  уже открытую сессию GitHub в системе.
// ─────────────────────────────────────────────────────────────

@MainActor
final class WebAuth: NSObject, ObservableObject, SFSafariViewControllerDelegate {
    static let shared = WebAuth()

    @Published private(set) var isOpen = false
    private var controller: SFSafariViewController?
    private var onClose: (() -> Void)?

    func open(_ url: URL, onClose: (() -> Void)? = nil) {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.keyWindow?.rootViewController
        else { return }

        let safari = SFSafariViewController(url: url)
        safari.delegate = self
        safari.preferredControlTintColor = UIColor(Theme.accent)
        safari.dismissButtonStyle = .close

        var top = root
        while let presented = top.presentedViewController { top = presented }

        self.controller = safari
        self.onClose = onClose
        self.isOpen = true
        top.present(safari, animated: true)
    }

    func close() {
        controller?.dismiss(animated: true)
        controller = nil
        isOpen = false
        onClose = nil
    }

    // нажали «Закрыть» в браузере — вход мог и не завершиться
    nonisolated func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        Task { @MainActor in
            let callback = self.onClose
            self.controller = nil
            self.isOpen = false
            self.onClose = nil
            callback?()
        }
    }
}
