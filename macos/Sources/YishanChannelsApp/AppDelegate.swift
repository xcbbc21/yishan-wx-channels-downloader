import AppKit
import SphCore
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let settings = AppSettings()
    let sessionManager = YuanbaoSessionManager()
    lazy var store = DownloadQueueStore(settings: settings, sessionManager: sessionManager)
    private var clipboardWatcher: ClipboardWatcher!

    private var statusItem: NSStatusItem!
    private var mainWindow: NSWindow?

    private static var canUseNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Self.canUseNotifications {
            UNUserNotificationCenter.current().delegate = self
        }
        store.requestNotificationPermissionIfNeeded()

        store.onRequestShowWindow = { [weak self] in
            self?.showMainWindow()
        }

        // 启动时设置菜单栏图标（一闪实验室翠鸟单色模板图标）
        setupStatusItem()

        // 设置剪贴板监听（仅微信视频号）
        clipboardWatcher = ClipboardWatcher { [weak self] target in
            guard let self, self.settings.clipboardMonitoringEnabled else { return }
            self.store.handleIncomingTarget(target, fromClipboard: true)
        }
        clipboardWatcher.start()

        // 设置 App 图标
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }

        // 首次打开时弹出主窗口，方便确认状态或登录元宝
        showMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 关闭窗口后保持在菜单栏运行，不中断剪贴板监听
        return false
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            if let img = loadMenuBarIcon() {
                img.isTemplate = true
                img.size = NSSize(width: 18, height: 18)
                button.image = img
            } else {
                button.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: "一闪｜视频号下载助手")
            }
            button.toolTip = "一闪｜微信视频号下载助手"
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func loadMenuBarIcon() -> NSImage? {
        if let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()

        let header = NSMenuItem(title: "一闪｜微信视频号下载助手", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let sessionText = sessionManager.isLoggedIn ? "● 已连接腾讯元宝" : "● 未登录腾讯元宝（需登录一次）"
        let sessionStatus = NSMenuItem(title: sessionText, action: nil, keyEquivalent: "")
        sessionStatus.isEnabled = false
        menu.addItem(sessionStatus)

        menu.addItem(.separator())

        let openWin = NSMenuItem(title: "打开预览与下载窗口", action: #selector(showMainWindowAction), keyEquivalent: "o")
        openWin.target = self
        menu.addItem(openWin)

        let parseNow = NSMenuItem(title: "立即解析当前剪贴板", action: #selector(parseClipboardNowAction), keyEquivalent: "v")
        parseNow.target = self
        menu.addItem(parseNow)

        menu.addItem(.separator())

        // 监听开关
        let watchItem = NSMenuItem(title: "监听剪贴板（仅微信视频号）", action: #selector(toggleMonitoringAction), keyEquivalent: "")
        watchItem.target = self
        watchItem.state = settings.clipboardMonitoringEnabled ? .on : .off
        menu.addItem(watchItem)

        // 双模式单选切换
        let previewModeItem = NSMenuItem(title: "默认：弹出预览卡片，手动点下载", action: #selector(setPreviewModeAction), keyEquivalent: "")
        previewModeItem.target = self
        previewModeItem.state = !settings.autoDownloadOnClipboard ? .on : .off
        menu.addItem(previewModeItem)

        let autoModeItem = NSMenuItem(title: "自动模式：捕捉到链接后自动下载", action: #selector(setAutoDownloadModeAction), keyEquivalent: "")
        autoModeItem.target = self
        autoModeItem.state = settings.autoDownloadOnClipboard ? .on : .off
        menu.addItem(autoModeItem)

        menu.addItem(.separator())

        let loginItem = NSMenuItem(
            title: sessionManager.isLoggedIn ? "管理腾讯元宝登录..." : "登录腾讯元宝...",
            action: #selector(openYuanbaoLoginAction),
            keyEquivalent: ""
        )
        loginItem.target = self
        menu.addItem(loginItem)

        let refreshItem = NSMenuItem(title: "刷新元宝登录态", action: #selector(refreshYuanbaoAction), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(refreshItem)

        menu.addItem(.separator())

        let openDirItem = NSMenuItem(title: "打开下载文件夹", action: #selector(openDownloadDirAction), keyEquivalent: "")
        openDirItem.target = self
        menu.addItem(openDirItem)

        let chooseDirItem = NSMenuItem(title: "更改下载文件夹...", action: #selector(chooseDownloadDirAction), keyEquivalent: "")
        chooseDirItem.target = self
        menu.addItem(chooseDirItem)

        // 视频编码子菜单
        let codecMenu = NSMenu()
        for codec in VideoCodecPreference.allCases {
            let item = NSMenuItem(title: codec.displayName, action: #selector(selectCodecAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = codec.rawValue
            item.state = settings.preferredCodec == codec ? .on : .off
            codecMenu.addItem(item)
        }
        let codecRoot = NSMenuItem(title: "视频编码偏好", action: nil, keyEquivalent: "")
        codecRoot.submenu = codecMenu
        menu.addItem(codecRoot)

        // 图集保存方式子菜单
        let picMenu = NSMenu()
        for mode in PictureSaveMode.allCases {
            let item = NSMenuItem(title: mode.displayName, action: #selector(selectPicModeAction(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = settings.pictureSaveMode == mode ? .on : .off
            picMenu.addItem(item)
        }
        let picRoot = NSMenuItem(title: "图集保存方式", action: nil, keyEquivalent: "")
        picRoot.submenu = picMenu
        menu.addItem(picRoot)

        let notifyItem = NSMenuItem(title: "下载完成系统通知", action: #selector(toggleNotificationsAction), keyEquivalent: "")
        notifyItem.target = self
        notifyItem.state = settings.showNotifications ? .on : .off
        menu.addItem(notifyItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 一闪｜微信视频号下载助手", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    func showMainWindow() {
        if mainWindow == nil {
            let rootView = MainWindowView(store: store, settings: settings, sessionManager: sessionManager)
            let hosting = NSHostingController(rootView: rootView)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "一闪｜微信视频号下载助手"
            window.minSize = NSSize(width: 460, height: 420)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("YishanWxChannelsMainWindow")
            window.contentViewController = hosting
            if !window.setFrameUsingName("YishanWxChannelsMainWindow") {
                window.center()
            }
            mainWindow = window
        }

        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Menu Actions

    @objc private func showMainWindowAction() {
        showMainWindow()
    }

    @objc private func parseClipboardNowAction() {
        if let text = NSPasteboard.general.string(forType: .string) {
            store.submitManualInput(text)
        } else {
            showMainWindow()
        }
    }

    @objc private func toggleMonitoringAction() {
        settings.clipboardMonitoringEnabled.toggle()
    }

    @objc private func setPreviewModeAction() {
        settings.autoDownloadOnClipboard = false
    }

    @objc private func setAutoDownloadModeAction() {
        settings.autoDownloadOnClipboard = true
    }

    @objc private func openYuanbaoLoginAction() {
        sessionManager.openLoginWindow { [weak self] in
            Task { await self?.sessionManager.refreshStatus() }
        }
    }

    @objc private func refreshYuanbaoAction() {
        Task { await sessionManager.refreshStatus() }
    }

    @objc private func openDownloadDirAction() {
        settings.ensureDownloadDirectoryExists()
        NSWorkspace.shared.open(settings.downloadDirectoryURL)
    }

    @objc private func chooseDownloadDirAction() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择保存目录"
        panel.directoryURL = settings.downloadDirectoryURL
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            settings.downloadDirectoryPath = url.path
        }
    }

    @objc private func selectCodecAction(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let codec = VideoCodecPreference(rawValue: raw) {
            settings.preferredCodec = codec
        }
    }

    @objc private func selectPicModeAction(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = PictureSaveMode(rawValue: raw) {
            settings.pictureSaveMode = mode
        }
    }

    @objc private func toggleNotificationsAction() {
        settings.showNotifications.toggle()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let path = response.notification.request.content.userInfo["savedPath"] as? String {
            let url = URL(fileURLWithPath: path)
            Task { @MainActor in
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        completionHandler()
    }
}
