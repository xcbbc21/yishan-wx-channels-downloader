import AppKit
import Foundation
import SphCore

/// 轻量监听 macOS 剪贴板 changeCount，严格仅提取微信视频号分享链接
@MainActor
final class ClipboardWatcher {
    private var timer: Timer?
    private var lastChangeCount: Int
    private var lastDetectedCanonicalUrl: String?
    private var lastDetectedAt: Date = .distantPast
    private let onTargetDetected: (ShareTarget) -> Void

    /// 重复链接防抖时间（秒）
    var dedupeInterval: TimeInterval = 5.0

    init(onTargetDetected: @escaping (ShareTarget) -> Void) {
        self.lastChangeCount = NSPasteboard.general.changeCount
        self.onTargetDetected = onTargetDetected
    }

    func start() {
        stop()
        // 启动时先记录当前剪贴板 changeCount，避免误触发已有内容
        lastChangeCount = NSPasteboard.general.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkPasteboard()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func readCurrentTarget() -> ShareTarget? {
        guard let text = NSPasteboard.general.string(forType: .string) else { return nil }
        return ShareTarget.extract(from: text)
    }

    /// 标记某个 URL 为已处理，防止用户点“复制直链”之类操作后再次触发（直链本身也不会命中 ShareTarget）
    func markHandled(_ target: ShareTarget) {
        lastDetectedCanonicalUrl = target.canonicalUrl
        lastDetectedAt = Date()
    }

    private func checkPasteboard() {
        let pb = NSPasteboard.general
        let currentCount = pb.changeCount
        guard currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        guard let text = pb.string(forType: .string), !text.isEmpty else { return }
        guard let target = ShareTarget.extract(from: text) else { return }

        let now = Date()
        if lastDetectedCanonicalUrl == target.canonicalUrl,
           now.timeIntervalSince(lastDetectedAt) < dedupeInterval {
            return
        }
        lastDetectedCanonicalUrl = target.canonicalUrl
        lastDetectedAt = now
        onTargetDetected(target)
    }
}
