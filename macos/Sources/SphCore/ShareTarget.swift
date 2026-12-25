import Foundation

/// 微信视频号分享目标（严格仅匹配微信视频号域名，避免误触发）
public enum ShareTarget: Equatable, Sendable {
    case share(id: String, shareUrl: String, originalUrl: String)
    case directPreview(generalToken: String, exportId: String, originalUrl: String)

    public var canonicalUrl: String {
        switch self {
        case let .share(_, shareUrl, _):
            return shareUrl
        case let .directPreview(_, _, originalUrl):
            return originalUrl
        }
    }

    public var shortLabel: String {
        switch self {
        case let .share(id, _, _):
            return "sph/\(id)"
        case let .directPreview(_, exportId, _):
            return "preview/\(exportId.prefix(12))"
        }
    }

    private static let sphShareRegex = try! NSRegularExpression(
        pattern: #"https?://weixin\.qq\.com/sph/([A-Za-z0-9_-]+)"#,
        options: [.caseInsensitive]
    )

    private static let finderPreviewSphRegex = try! NSRegularExpression(
        pattern: #"https?://channels\.weixin\.qq\.com/finder-preview/pages/sph[^\s"'<>)]*"#,
        options: [.caseInsensitive]
    )

    private static let finderPreviewFeedRegex = try! NSRegularExpression(
        pattern: #"https?://channels\.weixin\.qq\.com/finder-preview/pages/feed[^\s"'<>)]*"#,
        options: [.caseInsensitive]
    )

    /// 从任意文本（纯链接或整段微信分享文案）中提取微信视频号目标。
    /// 非微信视频号内容一律返回 nil。
    public static func extract(from rawInput: String) -> ShareTarget? {
        let text = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        // 1) 标准短链 https://weixin.qq.com/sph/<id>
        if let match = sphShareRegex.firstMatch(in: text, options: [], range: fullRange),
           match.numberOfRanges >= 2 {
            let id = nsText.substring(with: match.range(at: 1))
            let original = nsText.substring(with: match.range(at: 0))
            if !id.isEmpty {
                return .share(
                    id: id,
                    shareUrl: "https://weixin.qq.com/sph/\(id)",
                    originalUrl: original
                )
            }
        }

        // 2) https://channels.weixin.qq.com/finder-preview/pages/sph?id=<id>
        if let match = finderPreviewSphRegex.firstMatch(in: text, options: [], range: fullRange) {
            let original = nsText.substring(with: match.range(at: 0))
            if let comps = URLComponents(string: original),
               let id = comps.queryItems?.first(where: { $0.name == "id" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !id.isEmpty {
                return .share(
                    id: id,
                    shareUrl: "https://weixin.qq.com/sph/\(id)",
                    originalUrl: original
                )
            }
        }

        // 3) 已包含 token 和 eid 的预览页链接
        if let match = finderPreviewFeedRegex.firstMatch(in: text, options: [], range: fullRange) {
            let original = nsText.substring(with: match.range(at: 0))
            if let comps = URLComponents(string: original),
               let token = comps.queryItems?.first(where: { $0.name == "token" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               let eid = comps.queryItems?.first(where: { $0.name == "eid" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines),
               !token.isEmpty,
               !eid.isEmpty {
                return .directPreview(
                    generalToken: token,
                    exportId: eid,
                    originalUrl: original
                )
            }
        }

        return nil
    }
}
