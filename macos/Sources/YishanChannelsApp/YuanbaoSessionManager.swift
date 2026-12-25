import AppKit
import Foundation
import WebKit

/// 管理内置 WKWebView 的腾讯元宝登录态（不读取第三方浏览器钥匙串，也不将明文 Cookie 落盘）
@MainActor
final class YuanbaoSessionManager: ObservableObject {
    static let yuanbaoURL = URL(string: "https://yuanbao.tencent.com/")!
    private static let authCookieNames: Set<String> = [
        "hy_token",
        "hy_user",
        "hy_source",
        "p_skey",
        "skey",
    ]

    @Published private(set) var isLoggedIn: Bool = false
    @Published private(set) var isChecking: Bool = false

    private var loginWindowController: YuanbaoLoginWindowController?

    init() {
        Task { await refreshStatus() }
    }

    private func relevantCookies() async -> [HTTPCookie] {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let allCookies: [HTTPCookie] = await withCheckedContinuation { cont in
            store.getAllCookies { cookies in
                cont.resume(returning: cookies)
            }
        }
        return allCookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            return domain.contains("yuanbao.tencent.com") || domain == ".tencent.com" || domain == "tencent.com"
        }
    }

    func refreshStatus() async {
        isChecking = true
        defer { isChecking = false }
        let cookies = await relevantCookies()
        isLoggedIn = cookies.contains { cookie in
            Self.authCookieNames.contains(cookie.name) && !cookie.value.isEmpty
        }
    }

    /// 仅在内存中构造本次请求所需的 Cookie Header
    func cookieHeaderForYuanbao() async -> String {
        let cookies = await relevantCookies()
        let valid = cookies.filter { cookie in
            if let exp = cookie.expiresDate, exp < Date() {
                return false
            }
            return !cookie.value.isEmpty
        }
        // 同名 cookie 以 yuanbao.tencent.com 优先
        var map: [String: String] = [:]
        for cookie in valid.sorted(by: { $0.domain.count < $1.domain.count }) {
            map[cookie.name] = cookie.value
        }
        return map.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    func openLoginWindow(onLoginDetected: (() -> Void)? = nil) {
        if let existing = loginWindowController {
            existing.showAndFocus()
            return
        }
        let controller = YuanbaoLoginWindowController(
            onAuthChanged: { [weak self] loggedIn in
                Task { @MainActor in
                    await self?.refreshStatus()
                    if loggedIn {
                        onLoginDetected?()
                    }
                }
            },
            onClose: { [weak self] in
                self?.loginWindowController = nil
                Task { await self?.refreshStatus() }
            }
        )
        loginWindowController = controller
        controller.showAndFocus()
    }

    func clearSession() async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let tencentRecords = records.filter { $0.displayName.lowercased().contains("tencent") || $0.displayName.lowercased().contains("yuanbao") }
        await store.removeData(ofTypes: types, for: tencentRecords)
        await refreshStatus()
    }
}

@MainActor
final class YuanbaoLoginWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
    private let webView: WKWebView
    private let statusLabel = NSTextField(labelWithString: "请扫码或登录腾讯元宝，登录成功后会自动同步到一闪下载助手")
    private let reloadButton = NSButton(title: "刷新页面", target: nil, action: nil)
    private let onAuthChanged: (Bool) -> Void
    private let onClose: () -> Void
    private var notifiedLoggedIn = false

    private static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"

    private static let authCookieNames: Set<String> = [
        "hy_token",
        "hy_user",
        "hy_source",
        "p_skey",
        "skey",
    ]

    init(onAuthChanged: @escaping (Bool) -> Void, onClose: @escaping () -> Void) {
        self.onAuthChanged = onAuthChanged
        self.onClose = onClose

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        self.webView = WKWebView(frame: .zero, configuration: config)
        self.webView.customUserAgent = Self.safariUserAgent

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "登录腾讯元宝 — 一闪实验室"
        window.minSize = NSSize(width: 640, height: 540)
        window.center()

        super.init(window: window)
        window.delegate = self

        let rootView = NSView(frame: window.contentRect(forFrameRect: window.frame))
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail

        reloadButton.bezelStyle = .rounded
        reloadButton.controlSize = .small
        reloadButton.target = self
        reloadButton.action = #selector(reloadPage)

        let banner = NSView()
        banner.wantsLayer = true
        banner.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        banner.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        reloadButton.translatesAutoresizingMaskIntoConstraints = false
        webView.translatesAutoresizingMaskIntoConstraints = false

        banner.addSubview(statusLabel)
        banner.addSubview(reloadButton)
        rootView.addSubview(banner)
        rootView.addSubview(webView)

        NSLayoutConstraint.activate([
            banner.topAnchor.constraint(equalTo: rootView.topAnchor),
            banner.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            banner.heightAnchor.constraint(equalToConstant: 38),

            statusLabel.leadingAnchor.constraint(equalTo: banner.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: reloadButton.leadingAnchor, constant: -10),
            statusLabel.centerYAnchor.constraint(equalTo: banner.centerYAnchor),

            reloadButton.trailingAnchor.constraint(equalTo: banner.trailingAnchor, constant: -12),
            reloadButton.centerYAnchor.constraint(equalTo: banner.centerYAnchor),

            webView.topAnchor.constraint(equalTo: banner.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
        ])

        window.contentView = rootView

        webView.navigationDelegate = self
        webView.uiDelegate = self
        WKWebsiteDataStore.default().httpCookieStore.add(self)
        webView.load(URLRequest(url: YuanbaoSessionManager.yuanbaoURL))
    }

    @objc private func reloadPage() {
        webView.reload()
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, navigationAction.request.url != nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showAndFocus() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor [weak self] in
            await self?.checkCookies(in: cookieStore)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            await self?.checkCookies(in: WKWebsiteDataStore.default().httpCookieStore)
        }
    }

    private func checkCookies(in cookieStore: WKHTTPCookieStore) async {
        let cookies: [HTTPCookie] = await withCheckedContinuation { cont in
            cookieStore.getAllCookies { cont.resume(returning: $0) }
        }
        let loggedIn = cookies.contains { cookie in
            let d = cookie.domain.lowercased()
            return (d.contains("yuanbao.tencent.com") || d == ".tencent.com")
                && Self.authCookieNames.contains(cookie.name)
                && !cookie.value.isEmpty
        }
        if loggedIn {
            statusLabel.stringValue = "✓ 已检测到腾讯元宝登录态，可以关闭此窗口返回下载。"
            statusLabel.textColor = .systemGreen
            if !notifiedLoggedIn {
                notifiedLoggedIn = true
                onAuthChanged(true)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        WKWebsiteDataStore.default().httpCookieStore.remove(self)
        onClose()
    }
}
