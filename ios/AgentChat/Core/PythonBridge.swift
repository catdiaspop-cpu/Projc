import Foundation
import Combine
import WebKit
import UIKit

// ─────────────────────────────────────────────────────────────
//  Python-консоль агента на Pyodide (CPython → WebAssembly).
//
//  Почему движок «не скачивался»: WKWebView создавался с frame .zero,
//  isHidden = true и НИКОГДА не добавлялся в иерархию окна. iOS душит
//  такие WebView: сеть и таймеры замирают, loadPyodide висит вечно.
//  Теперь WebView честно живёт в окне (1×1, alpha 0.01, без касаний),
//  загрузка идёт по этапам с прогрессом и таймаутом, а при сбое
//  пробуется второй CDN.
// ─────────────────────────────────────────────────────────────

@MainActor
final class PythonBridge: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    @Published var ready = false
    @Published var loading = false
    @Published var lastError: String?
    /// Человеческий этап загрузки: «скачиваю runtime», «собираю пакеты»…
    @Published var loadStage = ""
    /// Секунды текущей загрузки — чтобы ожидание не казалось бесконечным.
    @Published var loadSeconds = 0
    /// 0…1, оценка по этапам (точный размер Pyodide не отдаёт).
    @Published var loadProgress: Double = 0

    private var webView: WKWebView?
    private var pending: [String: CheckedContinuation<String, Never>] = [:]
    private var loadContinuation: CheckedContinuation<Bool, Never>?
    private var tickTask: Task<Void, Never>?
    private var loadAttempt = 0

    /// CDN по очереди: основной и запасной.
    private let cdns = [
        "https://cdn.jsdelivr.net/pyodide/v0.26.4/full/",
        "https://unpkg.com/pyodide@0.26.4/full/",
    ]
    private let loadTimeout: TimeInterval = 120

    static let shared = PythonBridge()
    private override init() { super.init() }

    // ── Загрузка ────────────────────────────────────────────
    @discardableResult
    func ensureEngine() async -> Bool {
        if ready { return true }
        if loading {
            while loading { try? await Task.sleep(nanoseconds: 150_000_000) }
            return ready
        }
        loading = true
        lastError = nil
        loadSeconds = 0
        loadProgress = 0.02
        loadStage = "подключаюсь…"
        startTicker()
        defer {
            loading = false
            tickTask?.cancel()
            if !ready { loadStage = "" }
        }

        for (index, cdn) in cdns.enumerated() {
            loadStage = index == 0 ? "скачиваю Pyodide…" : "пробую запасной сервер…"
            let view = makeWebView()
            attach(view)
            webView = view
            loadAttempt += 1
            let attempt = loadAttempt
            let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                loadContinuation = cont
                view.loadHTMLString(Self.html(cdn: cdn), baseURL: URL(string: "https://agentchat.local/"))
                // таймаут: раньше его не было — отсюда «вечное ожидание»
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(self?.loadTimeout ?? 120) * 1_000_000_000)
                    guard let self, self.loadAttempt == attempt, self.loadContinuation != nil else { return }
                    self.lastError = "Загрузка заняла больше \(Int(self.loadTimeout)) с. Проверь интернет и нажми ещё раз."
                    self.loadContinuation?.resume(returning: false)
                    self.loadContinuation = nil
                }
            }
            ready = ok
            if ok {
                loadProgress = 1
                loadStage = "готово"
                return true
            }
            view.removeFromSuperview()
            webView = nil
        }
        if lastError == nil {
            lastError = "Не удалось загрузить движок Python. Нужна сеть для первого запуска."
        }
        return false
    }

    private func startTicker() {
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.loading else { return }
                self.loadSeconds += 1
                // ползём к 90% по времени: честный прогресс Pyodide не отдаёт
                if self.loadProgress < 0.9 {
                    self.loadProgress = min(0.9, self.loadProgress + 0.008)
                }
            }
        }
    }

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "py")
        config.websiteDataStore = .default()   // кэш Pyodide переживает перезапуск
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        view.navigationDelegate = self
        view.isUserInteractionEnabled = false
        view.alpha = 0.01
        view.scrollView.isScrollEnabled = false
        return view
    }

    /// Ключевой фикс: WebView обязан жить в окне, иначе iOS его душит.
    private func attach(_ view: WKWebView) {
        func tryAttach() {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow })
                    ?? scenes.first?.windows.first else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { tryAttach() }
                return
            }
            window.addSubview(view)
        }
        tryAttach()
    }

    // ── JavaScript (без Pyodide) ────────────────────────────
    func runJS(_ code: String, timeout: TimeInterval = 20) async -> String {
        guard let view = webView else {
            let fresh = makeWebView()
            attach(fresh)
            webView = fresh
            fresh.loadHTMLString("<!doctype html><html><body></body></html>", baseURL: nil)
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if !fresh.isLoading { break }
            }
            return await runJS(code, timeout: timeout)
        }
        let id = UUID().uuidString
        let payload = Self.escapeForJS(code)
        let js = """
        (function(){
          var out = [];
          var oldLog = console.log;
          console.log = function() { out.push(Array.prototype.slice.call(arguments).join(' ')); };
          var result, error = '';
          try { result = eval(`\(payload)`); } catch (e) { error = String(e); }
          console.log = oldLog;
          var text = out.join('\\n');
          if (result !== undefined) { text += (text ? '\\n' : '') + String(result); }
          if (error) { text = 'ОШИБКА: ' + error; }
          window.webkit.messageHandlers.py.postMessage({ type: 'result', id: '\(id)', ok: !error, stdout: text, stderr: '' });
        })();
        """
        return await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            pending[id] = cont
            view.evaluateJavaScript(js) { _, error in
                if let error {
                    Task { @MainActor in self.finish(id, "ОШИБКА запуска JS: \(error.localizedDescription)") }
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self.finish(id, "ОШИБКА: JS не ответил за \(Int(timeout)) с.")
            }
        }
    }

    // ── Python ──────────────────────────────────────────────
    func run(_ code: String, timeout: TimeInterval = 45) async -> String {
        guard await ensureEngine() else {
            return "ОШИБКА: движок Python не установлен. " + (lastError ?? "")
        }
        let id = UUID().uuidString
        let payload = Self.escapeForJS(code)
        // IIFE обязателен: agentchatRun — async, а evaluateJavaScript
        // падает на возвращённом Promise («unsupported type») и результат
        // через postMessage терялся. Отсюда «ОШИБКА запуска» на пустом месте.
        let js = "(function(){ window.agentchatRun('\(id)', `\(payload)`); })();"
        return await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            pending[id] = cont
            webView?.evaluateJavaScript(js) { _, error in
                if let error {
                    Task { @MainActor in self.finish(id, "ОШИБКА запуска: \(error.localizedDescription)") }
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self.finish(id, "ОШИБКА: Python не ответил за \(Int(timeout)) с (возможен бесконечный цикл).")
            }
        }
    }

    private func finish(_ id: String, _ value: String) {
        guard let cont = pending.removeValue(forKey: id) else { return }
        cont.resume(returning: value)
    }

    // ── Сообщения из WebView ────────────────────────────────
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        switch body["type"] as? String ?? "" {
        case "ready":
            ready = true
            loadProgress = 1
            loadContinuation?.resume(returning: true)
            loadContinuation = nil
        case "error":
            lastError = body["message"] as? String ?? "неизвестная ошибка"
            loadContinuation?.resume(returning: false)
            loadContinuation = nil
        case "progress":
            if let stage = body["stage"] as? String { loadStage = stage }
            if let p = body["p"] as? Double { loadProgress = max(loadProgress, p) }
        case "result":
            let id = body["id"] as? String ?? ""
            let ok = body["ok"] as? Bool ?? false
            let out = body["stdout"] as? String ?? ""
            let err = body["stderr"] as? String ?? ""
            var text = ""
            if !out.isEmpty { text += out.trimmingCharacters(in: .newlines) }
            if !err.isEmpty {
                if !text.isEmpty { text += "\n" }
                text += "stderr:\n" + err.trimmingCharacters(in: .newlines)
            }
            if text.isEmpty { text = ok ? "(выполнено, вывода нет)" : "(ошибка без текста)" }
            finish(id, text)
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        lastError = error.localizedDescription
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        lastError = error.localizedDescription
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
    }

    // ── HTML-обёртка ────────────────────────────────────────
    private static func escapeForJS(_ code: String) -> String {
        code
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "${", with: "\\${")
    }

    private static func html(cdn: String) -> String {
        """
        <!doctype html>
        <html>
        <head><meta charset="utf-8"><meta name="viewport" content="width=device-width"></head>
        <body>
        <script>
        (function() {
          function post(obj) {
            try { window.webkit.messageHandlers.py.postMessage(obj); } catch (e) {}
          }
          window.pyodide = null;
          window.agentchatRun = async function(id, code) {
            if (!window.pyodide) {
              post({ type: 'result', id: id, ok: false, stdout: '', stderr: 'движок ещё не загружен' });
              return;
            }
            var out = [], err = [];
            var ok = true;
            try {
              window.pyodide.setStdout({ batched: function(s) { out.push(s); } });
              window.pyodide.setStderr({ batched: function(s) { err.push(s); } });
              await window.pyodide.runPythonAsync(code);
            } catch (e) {
              ok = false;
              err.push(String(e && e.message ? e.message : e));
            }
            post({ type: 'result', id: id, ok: ok, stdout: out.join('\\n'), stderr: err.join('\\n') });
          };

          async function boot() {
            try {
              post({ type: 'progress', stage: 'скачиваю runtime…', p: 0.15 });
              await new Promise(function(res, rej) {
                var s = document.createElement('script');
                s.src = '\(cdn)pyodide.js';
                s.onload = res;
                s.onerror = function() { rej(new Error('не удалось скачать Pyodide')); };
                document.head.appendChild(s);
              });
              post({ type: 'progress', stage: 'запускаю Python…', p: 0.45 });
              window.pyodide = await loadPyodide({ indexURL: '\(cdn)' });
              post({ type: 'progress', stage: 'почти готово…', p: 0.9 });
              post({ type: 'ready' });
            } catch (e) {
              post({ type: 'error', message: String(e && e.message ? e.message : e) });
            }
          }
          boot();
        })();
        </script>
        </body>
        </html>
        """
    }
}
