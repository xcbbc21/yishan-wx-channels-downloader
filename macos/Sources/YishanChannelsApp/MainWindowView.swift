import AppKit
import AVKit
import SphCore
import SwiftUI
import UniformTypeIdentifiers

// 一闪实验室翠鸟主题配色
private extension Color {
    static let yishanDeepTeal = Color(red: 0x13 / 255.0, green: 0x32 / 255.0, blue: 0x39 / 255.0)
    static let yishanCyan = Color(red: 0x14 / 255.0, green: 0xA5 / 255.0, blue: 0x9F / 255.0)
    static let yishanBrightCyan = Color(red: 0x45 / 255.0, green: 0xE6 / 255.0, blue: 0xDC / 255.0)
    static let yishanAmber = Color(red: 0xF5 / 255.0, green: 0x93 / 255.0, blue: 0x2E / 255.0)
}

struct MainWindowView: View {
    @ObservedObject var store: DownloadQueueStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var sessionManager: YuanbaoSessionManager

    @State private var inputText: String = ""
    @State private var isDropTargeted: Bool = false

    private var brandImage: NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon_256", withExtension: "png") {
            return NSImage(contentsOf: url)
        }
        return NSApp.applicationIconImage
    }

    var body: some View {
        VStack(spacing: 0) {
            headerView
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

            Divider()

            statusAndModeStrip
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))

            Divider()

            inputBar
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

            Divider()

            Group {
                if store.items.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(store.items) { item in
                                DownloadItemCard(
                                    item: item,
                                    store: store,
                                    settings: settings,
                                    sessionManager: sessionManager
                                )
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            footerBar
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isDropTargeted ? Color.yishanCyan : Color.clear, lineWidth: 3)
                .padding(4)
                .allowsHitTesting(false)
        )
        .onDrop(of: [.url, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    private var headerView: some View {
        HStack(spacing: 12) {
            if let img = brandImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("一闪｜微信视频号下载助手")
                    .font(.system(size: 16, weight: .semibold))
                HStack(spacing: 6) {
                    Text("一闪实验室 · 仅识别微信视频号")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Circle()
                        .fill(settings.clipboardMonitoringEnabled ? Color.yishanCyan : Color.secondary.opacity(0.4))
                        .frame(width: 6, height: 6)
                    Text(settings.clipboardMonitoringEnabled ? "剪贴板监听中" : "监听已暂停")
                        .font(.system(size: 11))
                        .foregroundColor(settings.clipboardMonitoringEnabled ? .yishanCyan : .secondary)
                }
            }

            Spacer()

            Button {
                sessionManager.openLoginWindow {
                    Task { await sessionManager.refreshStatus() }
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(sessionManager.isLoggedIn ? Color.green : Color.yishanAmber)
                        .frame(width: 7, height: 7)
                    Text(sessionManager.isLoggedIn ? "已连接元宝" : "登录元宝")
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(sessionManager.isLoggedIn ? Color.green.opacity(0.12) : Color.yishanAmber.opacity(0.14))
                )
            }
            .buttonStyle(.plain)
            .help(sessionManager.isLoggedIn ? "已检测到腾讯元宝登录态，点击可打开管理窗口" : "点击打开内置腾讯元宝登录窗口")
        }
    }

    private var statusAndModeStrip: some View {
        HStack(spacing: 10) {
            // 可直接点击切换双模式
            Button {
                settings.autoDownloadOnClipboard.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: settings.autoDownloadOnClipboard ? "bolt.circle.fill" : "eye.circle.fill")
                        .foregroundColor(settings.autoDownloadOnClipboard ? .yishanAmber : .yishanCyan)
                    Text(settings.autoDownloadOnClipboard ? "当前：捕捉后自动下载" : "当前：弹出预览，手动下载")
                        .font(.system(size: 12, weight: .medium))
                    Text("点击切换")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
            }
            .buttonStyle(.plain)

            Spacer()

            Toggle(isOn: $settings.clipboardMonitoringEnabled) {
                Text("监听剪贴板")
                    .font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField("粘贴微信视频号分享链接或整段文案，或直接拖入链接...", text: $inputText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5))
                .onSubmit { submitInput() }

            Button("解析") {
                submitInput()
            }
            .buttonStyle(.borderedProminent)
            .tint(.yishanCyan)
            .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            if let img = brandImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 68, height: 68)
                    .opacity(0.92)
            }

            VStack(spacing: 6) {
                Text("复制任意微信视频号分享链接即可自动捕捉")
                    .font(.system(size: 14, weight: .medium))
                Text("仅识别微信视频号（weixin.qq.com/sph/… 或预览链接），平时复制文字、图片或其他网址完全不会打扰你。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 360)
            }

            HStack(spacing: 10) {
                if !sessionManager.isLoggedIn {
                    Button("先登录腾讯元宝") {
                        sessionManager.openLoginWindow()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.yishanAmber)
                }

                Button("立即解析当前剪贴板") {
                    if let pbText = NSPasteboard.general.string(forType: .string) {
                        store.submitManualInput(pbText)
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Button {
                settings.ensureDownloadDirectoryExists()
                NSWorkspace.shared.open(settings.downloadDirectoryURL)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                    Text("保存到：\(abbreviatedPath(settings.downloadDirectoryPath))")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("点击打开下载目录")

            Spacer()

            if store.items.contains(where: { if case .completed = $0.state { return true }; return false }) {
                Button("清除已完成") {
                    store.clearCompleted()
                }
                .font(.system(size: 11))
                .buttonStyle(.plain)
                .foregroundColor(.yishanCyan)
            }
        }
    }

    private func submitInput() {
        let text = inputText
        inputText = ""
        store.submitManualInput(text)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                handled = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url {
                        Task { @MainActor in
                            store.submitManualInput(url.absoluteString)
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { data, _ in
                    let text: String? = {
                        if let s = data as? String { return s }
                        if let d = data as? Data { return String(data: d, encoding: .utf8) }
                        return nil
                    }()
                    if let text {
                        Task { @MainActor in
                            store.submitManualInput(text)
                        }
                    }
                }
            }
        }
        return handled
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

private struct DownloadItemCard: View {
    @ObservedObject var item: DownloadTaskItem
    @ObservedObject var store: DownloadQueueStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var sessionManager: YuanbaoSessionManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch item.state {
            case .parsing:
                parsingView
            case let .ready(presentation):
                readyPreviewView(presentation)
            case let .downloading(progress, done, total, label):
                downloadingView(progress: progress, done: done, total: total, label: label)
            case let .completed(savedURL, isDirectory):
                completedView(savedURL: savedURL, isDirectory: isDirectory)
            case let .failed(title, message, needLogin):
                failedView(title: title, message: message, needLogin: needLogin)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var parsingView: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                Text("正在解析微信视频号链接...")
                    .font(.system(size: 13, weight: .medium))
                Text(item.target.canonicalUrl)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button {
                store.remove(item: item)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private func readyPreviewView(_ p: FeedPresentation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                // 左侧封面 / 内嵌播放器切换
                previewThumbnail(p)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if let avatarURL = URL(string: p.authorAvatarUrl), !p.authorAvatarUrl.isEmpty {
                            AsyncImage(url: avatarURL) { img in
                                img.resizable().aspectRatio(contentMode: .fill)
                            } placeholder: {
                                Circle().fill(Color.secondary.opacity(0.2))
                            }
                            .frame(width: 22, height: 22)
                            .clipShape(Circle())
                        }
                        Text(p.authorNickname.isEmpty ? "视频号作者" : p.authorNickname)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)

                        Spacer()

                        Button {
                            store.remove(item: item)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary.opacity(0.6))
                        }
                        .buttonStyle(.plain)
                        .help("关闭此预览卡片")
                    }

                    if !p.description.isEmpty {
                        Text(p.description)
                            .font(.system(size: 12))
                            .foregroundColor(.primary.opacity(0.9))
                            .lineLimit(3)
                    }

                    if !p.statsSummary.isEmpty {
                        Text(p.statsSummary.joined(separator: " · "))
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    if p.videoOptions.count > 1 {
                        Picker("编码", selection: $item.selectedVideoUrl) {
                            ForEach(p.videoOptions) { opt in
                                Text(opt.label).tag(opt.url)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(maxWidth: 210)
                    }
                }
            }

            if item.isPlayingInline, p.isVideo, let videoURL = URL(string: item.selectedVideoUrl.isEmpty ? p.bestVideoUrl : item.selectedVideoUrl) {
                InlineVideoPlayer(url: videoURL)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            // 操作按钮栏
            HStack(spacing: 8) {
                Button {
                    store.startPrimaryDownload(for: item)
                } label: {
                    Label(
                        p.isVideo ? "下载视频 (MP4)" : (p.isPicturePost ? "下载图集（\(p.picInfo.count) 张）" : "下载封面"),
                        systemImage: "arrow.down.circle.fill"
                    )
                    .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
                .tint(.yishanCyan)

                if p.isVideo {
                    Button(item.isPlayingInline ? "收起预览" : "播放预览") {
                        item.isPlayingInline.toggle()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                if !p.coverUrl.isEmpty {
                    Button("封面") {
                        store.downloadCover(for: item)
                    }
                    .buttonStyle(.bordered)
                }

                if !p.bgmUrl.isEmpty {
                    Button("BGM") {
                        store.downloadBGM(for: item)
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                if p.isVideo {
                    Button {
                        let url = item.selectedVideoUrl.isEmpty ? p.bestVideoUrl : item.selectedVideoUrl
                        store.copyToPasteboard(url)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .help("复制视频直链")
                }
            }
        }
    }

    @ViewBuilder
    private func previewThumbnail(_ p: FeedPresentation) -> some View {
        ZStack {
            if let coverURL = URL(string: p.coverUrl), !p.coverUrl.isEmpty {
                AsyncImage(url: coverURL) { img in
                    img.resizable().aspectRatio(contentMode: .fill)
                } placeholder: {
                    Color.yishanDeepTeal.opacity(0.25)
                }
            } else {
                Color.yishanDeepTeal.opacity(0.25)
                Image(systemName: p.isPicturePost ? "photo.on.rectangle" : "video")
                    .foregroundColor(.secondary)
            }

            if p.isVideo {
                Image(systemName: item.isPlayingInline ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 26))
                    .foregroundColor(.white.opacity(0.92))
                    .shadow(radius: 4)
            } else if p.isPicturePost {
                VStack {
                    Spacer()
                    Text("\(p.picInfo.count) 图")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .padding(4)
                }
            }
        }
        .frame(width: 96, height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture {
            if p.isVideo {
                item.isPlayingInline.toggle()
            }
        }
    }

    private func downloadingView(progress: Double, done: Int64, total: Int64, label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.titleText)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Spacer()
                Button("取消") {
                    store.cancelDownload(for: item)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }

            ProgressView(value: progress > 0 ? progress : 0, total: 1.0)
                .progressViewStyle(.linear)
                .tint(.yishanCyan)

            HStack {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Spacer()
                Text(formatProgressBytes(progress: progress, done: done, total: total))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(.secondary)
            }
        }
    }

    private func completedView(savedURL: URL, isDirectory: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundColor(.green)

            VStack(alignment: .leading, spacing: 2) {
                Text(savedURL.lastPathComponent)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(isDirectory ? "图集文件夹已保存" : "已下载到本地")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button("在 Finder 显示") {
                store.revealInFinder(savedURL)
            }
            .buttonStyle(.borderedProminent)
            .tint(.yishanCyan)
            .controlSize(.small)

            Button {
                store.redownload(item: item)
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("重新下载")
        }
    }

    private func failedView(title: String, message: String, needLogin: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.yishanAmber)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    store.remove(item: item)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }

            Text(message)
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                if needLogin {
                    Button("登录腾讯元宝") {
                        sessionManager.openLoginWindow {
                            store.retryParse(item: item)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.yishanAmber)
                    .controlSize(.small)
                }

                Button("重试") {
                    store.retryParse(item: item)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func formatProgressBytes(progress: Double, done: Int64, total: Int64) -> String {
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        if total > 0 {
            let pct = Int((progress * 100).rounded())
            return "\(pct)% · \(fmt.string(fromByteCount: done)) / \(fmt.string(fromByteCount: total))"
        }
        return done > 0 ? fmt.string(fromByteCount: done) : "准备中..."
    }
}

private struct InlineVideoPlayer: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        let player = AVPlayer(url: url)
        view.player = player
        player.play()
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if let current = (nsView.player?.currentItem?.asset as? AVURLAsset)?.url, current == url {
            return
        }
        nsView.player?.pause()
        let player = AVPlayer(url: url)
        nsView.player = player
        player.play()
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}
