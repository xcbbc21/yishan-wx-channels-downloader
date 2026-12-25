import AppKit
import Foundation
import SphCore
import UserNotifications

enum DownloadItemState: Equatable {
    case parsing
    case ready(FeedPresentation)
    case downloading(progress: Double, downloadedBytes: Int64, totalBytes: Int64, label: String)
    case completed(savedURL: URL, isDirectory: Bool)
    case failed(title: String, message: String, needLogin: Bool)
}

@MainActor
final class DownloadTaskItem: ObservableObject, Identifiable {
    let id = UUID()
    let target: ShareTarget
    let createdAt = Date()

    @Published var state: DownloadItemState = .parsing
    @Published var selectedVideoUrl: String = ""
    @Published var isPlayingInline: Bool = false

    var activeDownloadTask: Task<Void, Never>?

    init(target: ShareTarget) {
        self.target = target
    }

    var presentation: FeedPresentation? {
        if case let .ready(p) = state { return p }
        return lastPresentation
    }

    var lastPresentation: FeedPresentation?

    var titleText: String {
        if let p = lastPresentation {
            return p.displayTitle
        }
        return target.shortLabel
    }
}

@MainActor
final class DownloadQueueStore: ObservableObject {
    @Published var items: [DownloadTaskItem] = []

    let settings: AppSettings
    let sessionManager: YuanbaoSessionManager
    private let apiClient = SphApiClient()
    private let downloader = MediaDownloader()

    var onRequestShowWindow: (() -> Void)?

    private static var canUseNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    init(settings: AppSettings, sessionManager: YuanbaoSessionManager) {
        self.settings = settings
        self.sessionManager = sessionManager
    }

    func handleIncomingTarget(_ target: ShareTarget, fromClipboard: Bool) {
        let shouldAutoDownload = fromClipboard && settings.autoDownloadOnClipboard

        // 若已有相同 URL 正在解析或处于待下载预览状态，直接复用置顶
        if let existing = items.first(where: { $0.target.canonicalUrl == target.canonicalUrl }) {
            if case .parsing = existing.state {
                if !shouldAutoDownload { onRequestShowWindow?() }
                return
            }
            if case .ready = existing.state {
                moveItemToTop(existing)
                if shouldAutoDownload {
                    startPrimaryDownload(for: existing)
                } else {
                    onRequestShowWindow?()
                }
                return
            }
        }

        let item = DownloadTaskItem(target: target)
        items.insert(item, at: 0)

        if !shouldAutoDownload {
            // 默认模式：弹出预览卡片窗口等待手动点下载
            onRequestShowWindow?()
        }

        parse(item: item, autoDownloadAfterParse: shouldAutoDownload)
    }

    func submitManualInput(_ rawInput: String) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let target = ShareTarget.extract(from: trimmed) else {
            let dummy = ShareTarget.share(id: "invalid", shareUrl: trimmed, originalUrl: trimmed)
            let item = DownloadTaskItem(target: dummy)
            item.state = .failed(
                title: "未识别到视频号链接",
                message: "仅支持微信视频号分享链接（如 https://weixin.qq.com/sph/xxx）或 finder-preview 预览链接。",
                needLogin: false
            )
            items.insert(item, at: 0)
            onRequestShowWindow?()
            return
        }
        handleIncomingTarget(target, fromClipboard: false)
    }

    func retryParse(item: DownloadTaskItem) {
        item.activeDownloadTask?.cancel()
        item.state = .parsing
        parse(item: item, autoDownloadAfterParse: false)
    }

    private func moveItemToTop(_ item: DownloadTaskItem) {
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
    }

    private func parse(item: DownloadTaskItem, autoDownloadAfterParse: Bool) {
        item.activeDownloadTask?.cancel()
        item.activeDownloadTask = Task { [weak self] in
            guard let self else { return }
            let cookie = await self.sessionManager.cookieHeaderForYuanbao()
            do {
                let presentation = try await self.apiClient.fetchProfile(target: item.target, cookieHeader: cookie)
                guard !Task.isCancelled else { return }
                item.lastPresentation = presentation
                item.selectedVideoUrl = presentation.preferredVideoUrl(for: self.settings.preferredCodec)
                item.state = .ready(presentation)
                await self.sessionManager.refreshStatus()

                if autoDownloadAfterParse {
                    self.startPrimaryDownload(for: item)
                }
            } catch let sphErr as SphError {
                guard !Task.isCancelled else { return }
                item.state = .failed(title: sphErr.title, message: sphErr.message, needLogin: sphErr.needLogin)
                if autoDownloadAfterParse {
                    self.onRequestShowWindow?()
                }
            } catch {
                guard !Task.isCancelled else { return }
                item.state = .failed(title: "解析失败", message: error.localizedDescription, needLogin: false)
                if autoDownloadAfterParse {
                    self.onRequestShowWindow?()
                }
            }
        }
    }

    func startPrimaryDownload(for item: DownloadTaskItem) {
        guard let presentation = item.lastPresentation else {
            retryParse(item: item)
            return
        }
        item.isPlayingInline = false
        settings.ensureDownloadDirectoryExists()

        if presentation.isVideo {
            let videoUrlString = !item.selectedVideoUrl.isEmpty
                ? item.selectedVideoUrl
                : presentation.preferredVideoUrl(for: settings.preferredCodec)
            guard let remoteURL = URL(string: videoUrlString) else {
                item.state = .failed(title: "下载失败", message: "视频直链无效。", needLogin: false)
                return
            }
            let filename = SphHelpers.sanitizeFilename(
                description: presentation.description,
                createtime: presentation.createtime,
                extension: "mp4"
            )
            startSingleFileDownload(item: item, url: remoteURL, filename: filename, label: "正在下载视频")
        } else if presentation.isPicturePost {
            item.activeDownloadTask?.cancel()
            item.state = .downloading(progress: 0, downloadedBytes: 0, totalBytes: 0, label: "正在下载图集")
            let dir = settings.downloadDirectoryURL
            let mode = settings.pictureSaveMode

            item.activeDownloadTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let savedURL = try await self.downloader.downloadPicturePost(
                        presentation: presentation,
                        toDirectory: dir,
                        mode: mode
                    ) { progress, done, total in
                        Task { @MainActor in
                            item.state = .downloading(
                                progress: progress,
                                downloadedBytes: done,
                                totalBytes: total,
                                label: mode == .zip ? "正在打包图集 ZIP" : "正在保存图集"
                            )
                        }
                    }
                    guard !Task.isCancelled else { return }
                    let isDir = mode == .folder
                    item.state = .completed(savedURL: savedURL, isDirectory: isDir)
                    self.postCompletionNotification(title: "图集下载完成", body: savedURL.lastPathComponent, savedURL: savedURL)
                } catch is CancellationError {
                    item.state = .ready(presentation)
                } catch let sphErr as SphError {
                    item.state = .failed(title: sphErr.title, message: sphErr.message, needLogin: sphErr.needLogin)
                } catch {
                    item.state = .failed(title: "图集下载失败", message: error.localizedDescription, needLogin: false)
                }
            }
        } else if !presentation.coverUrl.isEmpty, let coverURL = URL(string: presentation.coverUrl) {
            let filename = SphHelpers.sanitizeFilename(
                description: presentation.description,
                createtime: presentation.createtime,
                extension: "jpg"
            )
            startSingleFileDownload(item: item, url: coverURL, filename: filename, label: "正在下载封面")
        } else {
            item.state = .failed(title: "无可下载媒体", message: "未在解析结果中找到视频或图片链接。", needLogin: false)
        }
    }

    func downloadCover(for item: DownloadTaskItem) {
        guard let presentation = item.lastPresentation,
              !presentation.coverUrl.isEmpty,
              let url = URL(string: presentation.coverUrl) else { return }
        settings.ensureDownloadDirectoryExists()
        let filename = SphHelpers.sanitizeFilename(
            description: presentation.description,
            createtime: presentation.createtime,
            extension: "jpg"
        )
        startAuxiliaryDownload(url: url, filename: filename, notifyTitle: "封面已保存")
    }

    func downloadBGM(for item: DownloadTaskItem) {
        guard let presentation = item.lastPresentation,
              !presentation.bgmUrl.isEmpty,
              let url = URL(string: presentation.bgmUrl) else { return }
        settings.ensureDownloadDirectoryExists()
        let filename = SphHelpers.sanitizeFilename(
            description: presentation.bgmName.isEmpty ? presentation.description : presentation.bgmName,
            createtime: presentation.createtime,
            extension: "mp3"
        )
        startAuxiliaryDownload(url: url, filename: filename, notifyTitle: "BGM 已保存")
    }

    private func startSingleFileDownload(item: DownloadTaskItem, url: URL, filename: String, label: String) {
        item.activeDownloadTask?.cancel()
        item.state = .downloading(progress: 0, downloadedBytes: 0, totalBytes: 0, label: label)
        let dir = settings.downloadDirectoryURL

        item.activeDownloadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let savedURL = try await self.downloader.downloadFile(
                    from: url,
                    toDirectory: dir,
                    filename: filename
                ) { progress, done, total in
                    Task { @MainActor in
                        item.state = .downloading(
                            progress: progress,
                            downloadedBytes: done,
                            totalBytes: total,
                            label: label
                        )
                    }
                }
                guard !Task.isCancelled else { return }
                item.state = .completed(savedURL: savedURL, isDirectory: false)
                self.postCompletionNotification(title: "下载完成", body: savedURL.lastPathComponent, savedURL: savedURL)
            } catch is CancellationError {
                if let p = item.lastPresentation {
                    item.state = .ready(p)
                }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                if let p = item.lastPresentation {
                    item.state = .ready(p)
                }
            } catch let sphErr as SphError {
                item.state = .failed(title: sphErr.title, message: sphErr.message, needLogin: sphErr.needLogin)
            } catch {
                item.state = .failed(title: "下载失败", message: error.localizedDescription, needLogin: false)
            }
        }
    }

    private func startAuxiliaryDownload(url: URL, filename: String, notifyTitle: String) {
        let dir = settings.downloadDirectoryURL
        Task { [weak self] in
            guard let self else { return }
            do {
                let savedURL = try await self.downloader.downloadFile(
                    from: url,
                    toDirectory: dir,
                    filename: filename
                ) { _, _, _ in }
                self.postCompletionNotification(title: notifyTitle, body: savedURL.lastPathComponent, savedURL: savedURL)
            } catch {
                self.postCompletionNotification(title: "辅助文件下载失败", body: error.localizedDescription, savedURL: nil)
            }
        }
    }

    func cancelDownload(for item: DownloadTaskItem) {
        item.activeDownloadTask?.cancel()
        item.activeDownloadTask = nil
        if let p = item.lastPresentation {
            item.state = .ready(p)
        } else {
            remove(item: item)
        }
    }

    func redownload(item: DownloadTaskItem) {
        if let p = item.lastPresentation {
            item.state = .ready(p)
            startPrimaryDownload(for: item)
        } else {
            retryParse(item: item)
        }
    }

    func remove(item: DownloadTaskItem) {
        item.activeDownloadTask?.cancel()
        items.removeAll { $0.id == item.id }
    }

    func clearCompleted() {
        items.removeAll { item in
            if case .completed = item.state { return true }
            return false
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    func requestNotificationPermissionIfNeeded() {
        guard Self.canUseNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postCompletionNotification(title: String, body: String, savedURL: URL?) {
        guard settings.showNotifications, Self.canUseNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let savedURL {
            content.userInfo = ["savedPath": savedURL.path]
        }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { _ in }
    }
}
