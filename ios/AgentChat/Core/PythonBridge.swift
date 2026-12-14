import Foundation
import Combine
import WebKit

// ─────────────────────────────────────────────────────────────
//  Python-консоль агента.
//
//  На iPhone нет системного Python, но он прекрасно живёт в WKWebView:
//  страница с Pyodide (CPython в WebAssembly) позволяет выполнять код
//  прямо в песочнице приложения. Мост работает так:
//    1. WebView загружает локальную HTML-обёртку (без внешних JS-библиотек).
//    2. Пользователь жмёт «Установить движок» — с CDN один раз
//       скачивается Pyodide; дальше он кэшируется WebKit.
//    3. Любой `python`-вызов модели уходит в WebView, результат
//       возвращается строкой: stdout + stderr + код выхода.
//  Если сети нет и движок не установлен — модель получает честное
//  «Python не установлен», а не непонятную ошибку.
// ─────────────────────────────────────────────────────────────

@MainActor
final class PythonBridge: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    /// Готов ли движок выполнять код.
    @Published var ready = false
    /// Идёт скачивание Pyodide.
    @Published var loading = false
    /// Последняя ошибка загрузки или выполнения.
    @Published var lastError: String?

    private var webView: WKWebView?
    private var pending: [String: CheckedContinuation<String, Never>] = [:]
    private var loadContinuation: CheckedContinuation<Bool, Never>?
    private let cdn = "https://cdn.jsdelivr.net/pyodide/v0.26.4/full/"

    /// Один общий мост на приложение: WebView живёт всё время работы.
    static let shared = PythonBridge()

    private override init() {
        super.init()
    }

    // ── Загрузка движка ─────────────────────────────────────
    /// Создаёт WebView и поднимает Pyodide. Возвращает true, если всё готово.
    /// Параллельные вызовы ждут одну и ту же загрузку.
    @discardableResult
    func ensureEngine() async -> Bool {
        if ready { return true }
        if loading {
            while loading {
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            return ready
        }
        loading = true
        lastError = nil

        let view = makeWebView()
        webView = view

        let ok = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            loadContinuation = cont
            view.loadHTMLString(Self.html(cdn: cdn), baseURL: URL(string: "https://agentchat.local/"))
        }
        loading = false
        ready = ok
        if !ok && lastError == nil {
            lastError = "Не удалось загрузить движок Python. Нужна сеть для первого запуска."
        }
        return ok
    }

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "py")
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.isHidden = true
        return view
    }

    // ── JavaScript ──────────────────────────────────────────
    /// Выполняет JS в том же WebView (WebKit), без загрузки Pyodide.
    /// Возвращает то, что попало в console.log, плюс значение выражения.
    func runJS(_ code: String, timeout: TimeInterval = 20) async -> String {
        guard let view = webView else {
            // WebView ещё не создан — поднимаем лёгкую страницу без Pyodide
            let fresh = makeWebView()
            webView = fresh
            fresh.loadHTMLString("<!doctype html><html><body></body></html>", baseURL: nil)
            // ждём, пока страница реально загрузится (максимум 2 с)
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
        let result: String = await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            pending[id] = cont
            view.evaluateJavaScript(js) { _, error in
                if let error {
                    Task { @MainActor in
                        self.finish(id, "ОШИБКА запуска JS: \(error.localizedDescription)")
                    }
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self.finish(id, "ОШИБКА: JS не ответил за \(Int(timeout)) с.")
            }
        }
        return result
    }

    // ── Выполнение кода ─────────────────────────────────────
    /// Запускает Python-код и возвращает человекочитаемый результат.
    func run(_ code: String, timeout: TimeInterval = 45) async -> String {
        guard await ensureEngine() else {
            return "ОШИБКА: движок Python не установлен. " + (lastError ?? "")
        }

        let id = UUID().uuidString
        let payload = Self.escapeForJS(code)
        let js = "window.agentchatRun('\(id)', `\(payload)`);"

        let result: String = await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            pending[id] = cont
            webView?.evaluateJavaScript(js) { _, error in
                if let error {
                    Task { @MainActor in
                        self.finish(id, "ОШИБКА запуска: \(error.localizedDescription)")
                    }
                }
            }
            // страховка по времени: модель не должна ждать вечно
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                self.finish(id, "ОШИБКА: Python не ответил за \(Int(timeout)) с (возможен бесконечный цикл).")
            }
        }
        return result
    }

    private func finish(_ id: String, _ value: String) {
        guard let cont = pending.removeValue(forKey: id) else { return }
        cont.resume(returning: value)
    }

    // ── Сообщения из WebView ────────────────────────────────
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let type = body["type"] as? String ?? ""
        switch type {
        case "ready":
            ready = true
            loading = false
            loadContinuation?.resume(returning: true)
            loadContinuation = nil
        case "error":
            let msg = body["message"] as? String ?? "неизвестная ошибка"
            lastError = msg
            loading = false
            loadContinuation?.resume(returning: false)
            loadContinuation = nil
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
        case "progress":
            // Pyodide ещё грузится (первый запуск) — не ошибка
            break
        default:
            break
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        lastError = error.localizedDescription
        loading = false
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        lastError = error.localizedDescription
        loading = false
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
          window.agentchatLoading = false;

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
            if (window.pyodide || window.agentchatLoading) return;
            window.agentchatLoading = true;
            try {
              if (!document.querySelector('script[data-pyodide]')) {
                await new Promise(function(res, rej) {
                  var s = document.createElement('script');
                  s.src = '\(cdn)pyodide.js';
                  s.setAttribute('data-pyodide', '1');
                  s.onload = res;
                  s.onerror = function() { rej(new Error('не удалось скачать Pyodide (нет сети?)')); };
                  document.head.appendChild(s);
                });
              }
              window.pyodide = await loadPyodide({ indexURL: '\(cdn)' });
              post({ type: 'ready' });
            } catch (e) {
              post({ type: 'error', message: String(e && e.message ? e.message : e) });
            } finally {
              window.agentchatLoading = false;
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
