import SwiftUI
import AppKit
import WebKit
import NetScopeCore

@MainActor final class ManagementBrowser: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    private(set) lazy var webView: WKWebView = makeWebView()
    @Published private var addressField = ManagementAddressField("http://192.168.1.1")
    @Published private(set) var title = ""
    @Published private(set) var loading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var errorMessage: String?
    private let navigationState = ManagementNavigation<WKNavigation>()
    private var titleObservation: NSKeyValueObservation?
    private var loadingObservation: NSKeyValueObservation?
    private var urlObservation: NSKeyValueObservation?
    private var historyDestination: (navigation: WKNavigation, url: URL)?
    var address: String { addressField.text }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        titleObservation = webView.observe(\.title, options: [.new]) { [weak self] _, _ in
            // Read the live title on the main actor. A queued KVO observation can
            // run after a newer page has already committed.
            Task { @MainActor in self?.updateTitle() }
        }
        loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateWhenLoadingEnds() }
        }
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.updateWhenLoadingEnds() }
        }
        return webView
    }

    func editAddress(_ value: String) { addressField.edit(value) }

    func load(_ value: String? = nil) {
        load(value ?? address, preservingDraft: false)
    }

    private func load(_ value: String, preservingDraft: Bool) {
        do {
            let url = try ManagementAddress.webURL(value)
            if preservingDraft { addressField.pageChanged(to: url.absoluteString) }
            else { addressField.submit(url.absoluteString) }
            title = url.host ?? T("管理页面")
            errorMessage = nil
            track(webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)))
        } catch { errorMessage = error.localizedDescription }
    }

    func goBack() {
        let destination = webView.backForwardList.backItem?.url
        track(webView.goBack(), historyURL: destination)
    }
    func goForward() {
        let destination = webView.backForwardList.forwardItem?.url
        track(webView.goForward(), historyURL: destination)
    }
    func reload() { track(webView.reload()) }

    func stop() {
        navigationState.invalidate()
        historyDestination = nil
        webView.stopLoading()
        loading = false
    }

    private func track(_ navigation: WKNavigation?, historyURL: URL? = nil) {
        guard let navigation else { return }
        navigationState.requested(navigation)
        historyDestination = historyURL.map { (navigation, $0) }
    }

    private func updateWhenLoadingEnds() {
        guard !webView.isLoading else { return }
        // Same-document history can finish without a commit event. Accept its
        // URL only when it matches the destination of the still-current request.
        if navigationState.awaitingCommit {
            guard let destination = historyDestination, webView.url == destination.url,
                  navigationState.committed(destination.navigation) else { return }
            historyDestination = nil
            updatePage()
        }
        loading = false
    }

    private func updateTitle() {
        guard !navigationState.awaitingCommit, let url = webView.url else { return }
        let pageTitle = webView.title
        title = pageTitle.flatMap { $0.isEmpty ? nil : $0 } ?? url.host ?? T("管理页面")
    }

    private func updatePage() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let url = webView.url { addressField.pageChanged(to: url.absoluteString) }
        updateTitle()
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard navigationState.started(navigation) else { return }
        loading = true
        errorMessage = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard navigationState.committed(navigation) else { return }
        historyDestination = nil
        updatePage()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigationState.finished(navigation) else { return }
        historyDestination = nil
        updatePage()
        loading = webView.isLoading
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(navigation, error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(navigation, error) }
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        guard method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest else {
            completionHandler(.performDefaultHandling, nil); return
        }
        let user = NSTextField(string: ""), password = NSSecureTextField(string: "")
        user.placeholderString = T("用户名"); password.placeholderString = T("密码")
        let stack = NSStackView(views: [user, password]); stack.orientation = .vertical; stack.spacing = 8
        stack.frame.size = NSSize(width: 320, height: 64)
        dialog(message: F("%@:%@ 请求认证", challenge.protectionSpace.host, challenge.protectionSpace.port), buttons: ["登录", "取消"], accessory: stack) { response in
            if response == .alertFirstButtonReturn {
                completionHandler(.useCredential, URLCredential(user: user.stringValue, password: password.stringValue, persistence: .none))
            } else { completionHandler(.cancelAuthenticationChallenge, nil) }
            password.stringValue = ""
        }
    }
    private func failed(_ navigation: WKNavigation?, _ error: Error) {
        guard navigationState.finished(navigation) else { return }
        historyDestination = nil
        updatePage()
        loading = webView.isLoading
        let underlying = error as NSError
        if underlying.domain != NSURLErrorDomain || underlying.code != NSURLErrorCancelled { errorMessage = error.localizedDescription }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme?.lowercased()
        decisionHandler(scheme == "http" || scheme == "https" || scheme == "about" ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            load(url.absoluteString, preservingDraft: true)
        }
        return nil
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        dialog(message: message, buttons: ["确定"]) { _ in completionHandler() }
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        dialog(message: message, buttons: ["确定", "取消"]) { completionHandler($0 == .alertFirstButtonReturn) }
    }
    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let field = NSTextField(string: defaultText ?? ""); field.frame.size = NSSize(width: 320, height: 26)
        dialog(message: prompt, buttons: ["确定", "取消"], accessory: field) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }
    private func dialog(message: String, buttons: [String], accessory: NSView? = nil, done: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let window = webView.window else { done(.cancel); return }
        let alert = NSAlert(); alert.messageText = webView.url?.host ?? T("网页提示"); alert.informativeText = message
        alert.accessoryView = accessory
        for button in buttons { alert.addButton(withTitle: T(button)) }
        alert.beginSheetModal(for: window, completionHandler: done)
    }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard let window = webView.window else { completionHandler(nil); return }
        let panel = NSOpenPanel(); panel.canChooseFiles = true; panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }
    func openExternal() {
        if let url = try? ManagementAddress.webURL(address) { NSWorkspace.shared.open(url) }
    }
}

struct WebViewHost: NSViewRepresentable {
    let browser: ManagementBrowser
    func makeNSView(context: Context) -> WKWebView { browser.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct ManagementBrowserView: View {
    @ObservedObject var browser: ManagementBrowser
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button { browser.goBack() } label: { Image(systemName: "chevron.left") }.disabled(!browser.canGoBack)
                Button { browser.goForward() } label: { Image(systemName: "chevron.right") }.disabled(!browser.canGoForward)
                TextField("http://192.168.1.1", text: Binding(get: { browser.address }, set: { browser.editAddress($0) }))
                    .textFieldStyle(.roundedBorder).onSubmit { browser.load() }
                Button(browser.loading ? T("停止") : T("刷新")) { if browser.loading { browser.stop() } else { browser.reload() } }
                Button(T("访问")) { browser.load() }.buttonStyle(.borderedProminent)
                Button(T("系统浏览器")) { browser.openExternal() }
            }.padding(12).background(Palette.panel, in: RoundedRectangle(cornerRadius: 10))
            if let error = browser.errorMessage {
                Text(error).font(.system(size: 12)).foregroundStyle(.orange).textSelection(.enabled)
            }
            if browser.loading { ProgressView().controlSize(.small) }
            WebViewHost(browser: browser).frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white).clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
                Text(browser.title.isEmpty ? T("路由器网页管理") : browser.title).font(.system(size: 11)).lineLimit(1)
                Spacer()
                Text(T("会话 Cookie 保存在内存 · 支持网页文件选择 · HTTPS 按系统校验证书"))
                    .font(.system(size: 10)).foregroundStyle(Palette.muted)
            }
        }
    }
}
