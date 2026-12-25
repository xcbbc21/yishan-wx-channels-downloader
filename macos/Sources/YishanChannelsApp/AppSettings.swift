import Foundation
import SphCore

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let clipboardMonitoring = "yishan.wx.clipboardMonitoringEnabled"
        static let autoDownload = "yishan.wx.autoDownloadOnClipboard"
        static let preferredCodec = "yishan.wx.preferredCodec"
        static let pictureSaveMode = "yishan.wx.pictureSaveMode"
        static let downloadDir = "yishan.wx.downloadDirectoryPath"
        static let showNotifications = "yishan.wx.showNotifications"
    }

    private let defaults: UserDefaults

    @Published var clipboardMonitoringEnabled: Bool {
        didSet { defaults.set(clipboardMonitoringEnabled, forKey: Keys.clipboardMonitoring) }
    }

    /// false = 默认弹出预览卡片等待手动点击下载；true = 捕捉到链接后自动直接下载
    @Published var autoDownloadOnClipboard: Bool {
        didSet { defaults.set(autoDownloadOnClipboard, forKey: Keys.autoDownload) }
    }

    @Published var preferredCodec: VideoCodecPreference {
        didSet { defaults.set(preferredCodec.rawValue, forKey: Keys.preferredCodec) }
    }

    @Published var pictureSaveMode: PictureSaveMode {
        didSet { defaults.set(pictureSaveMode.rawValue, forKey: Keys.pictureSaveMode) }
    }

    @Published var downloadDirectoryPath: String {
        didSet { defaults.set(downloadDirectoryPath, forKey: Keys.downloadDir) }
    }

    @Published var showNotifications: Bool {
        didSet { defaults.set(showNotifications, forKey: Keys.showNotifications) }
    }

    var downloadDirectoryURL: URL {
        URL(fileURLWithPath: (downloadDirectoryPath as NSString).expandingTildeInPath, isDirectory: true)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if defaults.object(forKey: Keys.clipboardMonitoring) != nil {
            self.clipboardMonitoringEnabled = defaults.bool(forKey: Keys.clipboardMonitoring)
        } else {
            self.clipboardMonitoringEnabled = true
        }

        if defaults.object(forKey: Keys.autoDownload) != nil {
            self.autoDownloadOnClipboard = defaults.bool(forKey: Keys.autoDownload)
        } else {
            self.autoDownloadOnClipboard = false
        }

        if let rawCodec = defaults.string(forKey: Keys.preferredCodec),
           let codec = VideoCodecPreference(rawValue: rawCodec) {
            self.preferredCodec = codec
        } else {
            self.preferredCodec = .h264
        }

        if let rawPic = defaults.string(forKey: Keys.pictureSaveMode),
           let mode = PictureSaveMode(rawValue: rawPic) {
            self.pictureSaveMode = mode
        } else {
            self.pictureSaveMode = .folder
        }

        let defaultDownloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?
            .appendingPathComponent("一闪视频号", isDirectory: true).path
            ?? (NSHomeDirectory() + "/Downloads/一闪视频号")
        self.downloadDirectoryPath = defaults.string(forKey: Keys.downloadDir) ?? defaultDownloads

        if defaults.object(forKey: Keys.showNotifications) != nil {
            self.showNotifications = defaults.bool(forKey: Keys.showNotifications)
        } else {
            self.showNotifications = true
        }
    }

    func ensureDownloadDirectoryExists() {
        try? FileManager.default.createDirectory(at: downloadDirectoryURL, withIntermediateDirectories: true)
    }
}
