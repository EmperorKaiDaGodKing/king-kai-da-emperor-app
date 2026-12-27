import UIKit
import WebKit
import Network

// Embedded loopback HTTP server on 127.0.0.1 so IndexedDB, localStorage,
// Web Crypto (SHA-256 PIN lock), and relative assets work identically to HTTPS hosting.
final class LocalWebServer {
    private let rootURL: URL
    private let queue = DispatchQueue(label: "info.kaidagodsemperor.ios.http", qos: .userInitiated)
    private var listener: NWListener?
    private(set) var port: UInt16 = 0

    init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL
    }

    func start(preferredPort: UInt16 = 47821, completion: @escaping (Result<UInt16, Error>) -> Void) {
        startListener(port: preferredPort) { [weak self] result in
            switch result {
            case .success(let p):
                completion(.success(p))
            case .failure:
                self?.startListener(port: 0, completion: completion)
            }
        }
    }

    private func startListener(port desiredPort: UInt16, completion: @escaping (Result<UInt16, Error>) -> Void) {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let nwPort = desiredPort == 0 ? NWEndpoint.Port.any : (NWEndpoint.Port(rawValue: desiredPort) ?? .any)
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
            let newListener = try NWListener(using: params)
            self.listener = newListener

            var finished = false
            newListener.stateUpdateHandler = { [weak self] state in
                guard !finished else { return }
                switch state {
                case .ready:
                    finished = true
                    let boundPort = newListener.port?.rawValue ?? desiredPort
                    self?.port = boundPort
                    completion(.success(boundPort))
                case .failed(let error):
                    finished = true
                    newListener.cancel()
                    completion(.failure(error))
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] conn in
                self?.handle(connection: conn)
            }
            newListener.start(queue: queue)
        } catch {
            completion(.failure(error))
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self = self, let data = data, let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let firstLine = requestText.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let parts = firstLine.split(separator: " ")
            let method = parts.count > 0 ? String(parts[0]) : "GET"
            let rawPath = parts.count > 1 ? String(parts[1]) : "/"

            if method != "GET" && method != "HEAD" {
                self.sendResponse(connection: connection, status: "405 Method Not Allowed", mime: "text/plain; charset=utf-8", body: Data("Method Not Allowed".utf8), headOnly: false)
                return
            }

            let pathOnly = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"
            let decoded = pathOnly.removingPercentEncoding ?? pathOnly
            let relative = (decoded == "/" || decoded.isEmpty) ? "index.html" : String(decoded.dropFirst())
            let candidate = self.rootURL.appendingPathComponent(relative).standardizedFileURL

            guard candidate.path.hasPrefix(self.rootURL.path),
                  FileManager.default.fileExists(atPath: candidate.path),
                  let body = try? Data(contentsOf: candidate) else {
                self.sendResponse(connection: connection, status: "404 Not Found", mime: "text/plain; charset=utf-8", body: Data("Not Found".utf8), headOnly: method == "HEAD")
                return
            }

            let mime = self.mimeType(for: candidate.pathExtension.lowercased())
            self.sendResponse(connection: connection, status: "200 OK", mime: mime, body: body, headOnly: method == "HEAD")
        }
    }

    private func sendResponse(connection: NWConnection, status: String, mime: String, body: Data, headOnly: Bool) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(mime)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-cache\r\n"
        header += "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        if !headOnly {
            payload.append(body)
        }
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "css":         return "text/css; charset=utf-8"
        case "js":          return "application/javascript; charset=utf-8"
        case "json":        return "application/json; charset=utf-8"
        case "png":         return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif":         return "image/gif"
        case "webp":        return "image/webp"
        case "svg":         return "image/svg+xml"
        case "ico":         return "image/x-icon"
        default:            return "application/octet-stream"
        }
    }
}

final class VaultViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private var webView: WKWebView!
    private var server: LocalWebServer?
    private var baseURL: URL?
    private var downloadDestURL: URL?

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 11.0 / 255.0, green: 10.0 / 255.0, blue: 13.0 / 255.0, alpha: 1.0)

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        webView = WKWebView(frame: view.bounds, configuration: config)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isOpaque = false
        webView.backgroundColor = view.backgroundColor
        webView.scrollView.backgroundColor = view.backgroundColor
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.navigationDelegate = self
        webView.uiDelegate = self
        view.addSubview(webView)

        guard let webDir = Bundle.main.resourceURL?.appendingPathComponent("web"),
              FileManager.default.fileExists(atPath: webDir.appendingPathComponent("index.html").path) else {
            showSimpleAlert("Bundled web assets are missing inside KingKaiDaEmperor.app.")
            return
        }

        let localServer = LocalWebServer(rootURL: webDir)
        self.server = localServer
        localServer.start { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .success(let port):
                    let url = URL(string: "http://127.0.0.1:\(port)/")!
                    self.baseURL = url
                    self.webView.load(URLRequest(url: url))
                case .failure(let error):
                    self.showSimpleAlert("Could not start local server: \(error.localizedDescription)")
                }
            }
        }
    }

    deinit {
        server?.stop()
    }

    private func isLocalURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost"
    }

    private func showSimpleAlert(_ message: String) {
        let ac = UIAlertController(title: "King Kai Da Emperor", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "OK", style: .default))
        present(ac, animated: true)
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = (url.scheme ?? "").lowercased()
        if scheme == "blob" || scheme == "data" || scheme == "about" {
            decisionHandler(.allow)
            return
        }
        if isLocalURL(url) || webView != self.webView {
            decisionHandler(.allow)
            return
        }
        if navigationAction.navigationType == .linkActivated {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            let host = (url.host ?? "").lowercased()
            let isAuth = host.contains("accounts.google.com") || host.contains("googleapis.com")
            if !isAuth && !isLocalURL(url) && url.scheme?.lowercased() != "about" {
                UIApplication.shared.open(url)
                return nil
            }
        }
        let vc = UIViewController()
        vc.title = "Sign In"
        let child = WKWebView(frame: .zero, configuration: configuration)
        child.navigationDelegate = self
        child.uiDelegate = self
        vc.view = child
        vc.navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(closePopup))
        let nav = UINavigationController(rootViewController: vc)
        present(nav, animated: true)
        return child
    }

    @objc private func closePopup() {
        presentedViewController?.dismiss(animated: true)
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView != self.webView {
            presentedViewController?.dismiss(animated: true)
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let ac = UIAlertController(title: "King Kai Da Emperor", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(ac, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let ac = UIAlertController(title: "King Kai Da Emperor", message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        ac.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(ac, animated: true)
    }

    // MARK: - WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let name = suggestedFilename.isEmpty ? "vault-export.json" : suggestedFilename
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        self.downloadDestURL = dest
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloadDestURL else { return }
        DispatchQueue.main.async {
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let pop = share.popoverPresentationController {
                pop.sourceView = self.view
                pop.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1, height: 1)
                pop.permittedArrowDirections = []
            }
            self.present(share, animated: true)
        }
    }
}

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let win = UIWindow(frame: UIScreen.main.bounds)
        win.backgroundColor = UIColor(red: 11.0 / 255.0, green: 10.0 / 255.0, blue: 13.0 / 255.0, alpha: 1.0)
        win.rootViewController = VaultViewController()
        win.makeKeyAndVisible()
        self.window = win
        return true
    }
}
