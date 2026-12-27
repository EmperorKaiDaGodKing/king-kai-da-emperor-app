import Cocoa
import WebKit
import Network

// Lightweight embedded static HTTP server on 127.0.0.1 so IndexedDB, localStorage,
// Web Crypto (SHA-256 PIN lock), and relative assets work identically to HTTPS hosting.
final class LocalWebServer {
    private let rootURL: URL
    private let queue = DispatchQueue(label: "info.kaidagodsemperor.app.http", qos: .userInitiated)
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

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!
    private var server: LocalWebServer!
    private var baseURL: URL!
    private var popupWindows: [NSWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()

        guard let webDir = Bundle.main.resourceURL?.appendingPathComponent("web"),
              FileManager.default.fileExists(atPath: webDir.appendingPathComponent("index.html").path) else {
            showFatalAlert("Bundled web assets are missing inside King Kai Da Emperor.app.")
            return
        }

        server = LocalWebServer(rootURL: webDir)
        server.start { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .success(let port):
                    self.baseURL = URL(string: "http://127.0.0.1:\(port)/")!
                    self.setupMainWindow()
                case .failure(let error):
                    self.showFatalAlert("Could not start local app server: \(error.localizedDescription)")
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        server?.stop()
    }

    private func setupMainWindow() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let rect = NSRect(x: 0, y: 0, width: 1200, height: 840)
        window = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "King Kai Da Emperor"
        window.minSize = NSSize(width: 420, height: 600)
        window.backgroundColor = NSColor(red: 11.0 / 255.0, green: 10.0 / 255.0, blue: 13.0 / 255.0, alpha: 1.0)
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        window.setFrameAutosaveName("KingKaiDaEmperorMainWindow")

        webView = WKWebView(frame: window.contentView!.bounds, configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.setValue(false, forKey: "drawsBackground")

        window.contentView?.addSubview(webView)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        webView.load(URLRequest(url: baseURL))
    }

    private func setupMenus() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About King Kai Da Emperor", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit King Kai Da Emperor", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // Edit menu (enables Cmd+C/V/X/A/Z in Vault inputs)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // View menu (quick navigation between Public Hub and Private Vault)
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Public Hub", action: #selector(openPublicHub), keyEquivalent: "1")
        viewMenu.addItem(withTitle: "Open Private Vault", action: #selector(openPrivateVault), keyEquivalent: "2")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Reload", action: #selector(reloadApp), keyEquivalent: "r")
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // Window menu
        let winItem = NSMenuItem()
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        winItem.submenu = winMenu
        mainMenu.addItem(winItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func openPublicHub() {
        guard let baseURL = baseURL else { return }
        webView?.load(URLRequest(url: baseURL))
    }

    @objc private func openPrivateVault() {
        guard let baseURL = baseURL,
              let vaultURL = URL(string: baseURL.absoluteString + "#vault") else { return }
        webView?.load(URLRequest(url: vaultURL))
    }

    @objc private func reloadApp() {
        webView?.reload()
    }

    private func isLocalAppURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "localhost"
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
        if isLocalAppURL(url) {
            decisionHandler(.allow)
            return
        }
        // Allow OAuth popups in child popup windows; open regular external links in default browser
        if webView != self.webView {
            decisionHandler(.allow)
            return
        }
        if navigationAction.navigationType == .linkActivated {
            NSWorkspace.shared.open(url)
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
            let isAuthPopup = host.contains("accounts.google.com") || host.contains("googleapis.com")
            if !isAuthPopup && !isLocalAppURL(url) && url.scheme?.lowercased() != "about" {
                NSWorkspace.shared.open(url)
                return nil
            }
        }
        let popup = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        popup.title = "Sign In"
        popup.center()
        let child = WKWebView(frame: popup.contentView!.bounds, configuration: configuration)
        child.autoresizingMask = [.width, .height]
        child.navigationDelegate = self
        child.uiDelegate = self
        popup.contentView?.addSubview(child)
        popup.makeKeyAndOrderFront(nil)
        popupWindows.append(popup)
        return child
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let win = webView.window, win != self.window {
            win.close()
            popupWindows.removeAll { $0 == win }
        }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.beginSheetModal(for: window) { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = "King Kai Da Emperor"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "King Kai Da Emperor"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { resp in
            completionHandler(resp == .alertFirstButtonReturn)
        }
    }

    // MARK: - WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename.isEmpty ? "vault-export.json" : suggestedFilename
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { resp in
            completionHandler(resp == .OK ? panel.url : nil)
        }
    }

    private func showFatalAlert(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "King Kai Da Emperor"
        alert.informativeText = message
        alert.runModal()
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
