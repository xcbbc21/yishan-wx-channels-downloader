import Foundation

public struct SphError: Error, Equatable, Sendable {
    public let title: String
    public let message: String
    public let code: String
    public let needLogin: Bool

    public init(title: String, message: String, code: String = "REQUEST_FAILED", needLogin: Bool = false) {
        self.title = title
        self.message = message
        self.code = code
        self.needLogin = needLogin
    }
}

public enum VideoCodecPreference: String, CaseIterable, Identifiable, Sendable {
    case h264
    case h265

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .h264: return "H.264 推荐（兼容性好）"
        case .h265: return "H.265 高效（体积更小）"
        }
    }
}

public enum PictureSaveMode: String, CaseIterable, Identifiable, Sendable {
    case folder
    case zip

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .folder: return "按文件夹保存"
        case .zip: return "打包为 ZIP"
        }
    }
}

public struct VideoStreamOption: Equatable, Identifiable, Sendable {
    public var id: String { url }
    public let key: String
    public let label: String
    public let url: String

    public init(key: String, label: String, url: String) {
        self.key = key
        self.label = label
        self.url = url
    }
}

public struct FeedPictureItem: Equatable, Identifiable, Sendable {
    public var id: String { url }
    public let url: String
    public let width: Double?
    public let height: Double?

    public init(url: String, width: Double? = nil, height: Double? = nil) {
        self.url = url
        self.width = width
        self.height = height
    }
}

public struct FeedPresentation: Equatable, Sendable {
    public let authorNickname: String
    public let authorAvatarUrl: String
    public let authorAuthIconUrl: String
    public let description: String
    public let createtime: TimeInterval?
    public let likeCountFmt: String
    public let favCountFmt: String
    public let forwardCountFmt: String
    public let commentCountFmt: String
    public let h264Url: String
    public let h265Url: String
    public let fallbackVideoUrl: String
    public let bestVideoUrl: String
    public let videoOptions: [VideoStreamOption]
    public let picInfo: [FeedPictureItem]
    public let coverUrl: String
    public let bgmUrl: String
    public let bgmName: String
    public let rawJSON: String

    public var isVideo: Bool { !bestVideoUrl.isEmpty }
    public var isPicturePost: Bool { !isVideo && !picInfo.isEmpty }

    public func preferredVideoUrl(for preference: VideoCodecPreference) -> String {
        switch preference {
        case .h264:
            if !h264Url.isEmpty { return h264Url }
            if !h265Url.isEmpty { return h265Url }
            return fallbackVideoUrl
        case .h265:
            if !h265Url.isEmpty { return h265Url }
            if !h264Url.isEmpty { return h264Url }
            return fallbackVideoUrl
        }
    }

    public var statsSummary: [String] {
        var list: [String] = []
        if !likeCountFmt.isEmpty { list.append("赞 \(likeCountFmt)") }
        if !favCountFmt.isEmpty { list.append("推荐 \(favCountFmt)") }
        if !forwardCountFmt.isEmpty { list.append("转发 \(forwardCountFmt)") }
        if !commentCountFmt.isEmpty { list.append("评论 \(commentCountFmt)") }
        if !picInfo.isEmpty { list.append("图片 \(picInfo.count)") }
        if !bgmUrl.isEmpty { list.append("含 BGM") }
        return list
    }

    public var displayTitle: String {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return String(trimmed.prefix(80))
        }
        if !authorNickname.isEmpty {
            return "\(authorNickname) 的视频号动态"
        }
        return "微信视频号内容"
    }
}

public enum SphHelpers {
    public static func generateRid(now: Date = Date()) -> String {
        let timestampHex = String(Int64(now.timeIntervalSince1970), radix: 16)
        let chars = Array("0123456789abcdef")
        var randomHex = ""
        randomHex.reserveCapacity(8)
        for _ in 0..<8 {
            randomHex.append(chars[Int.random(in: 0..<16)])
        }
        return "\(timestampHex)-\(randomHex)"
    }

    public static func decodeHtmlEntities(_ value: String) -> String {
        let named: [String: String] = [
            "amp": "&",
            "apos": "'",
            "gt": ">",
            "lt": "<",
            "nbsp": " ",
            "quot": "\"",
        ]
        guard let regex = try? NSRegularExpression(pattern: #"&(#x[0-9a-f]+|#\d+|[a-z]+);"#, options: [.caseInsensitive]) else {
            return value
        }
        let ns = value as NSString
        let matches = regex.matches(in: value, options: [], range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty { return value }

        var result = value
        for match in matches.reversed() {
            let entity = ns.substring(with: match.range(at: 1)).lowercased()
            var replacement: String?
            if entity.hasPrefix("#x"), let cp = UInt32(entity.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(cp) {
                replacement = String(scalar)
            } else if entity.hasPrefix("#"), let cp = UInt32(entity.dropFirst(1), radix: 10), let scalar = Unicode.Scalar(cp) {
                replacement = String(scalar)
            } else if let mapped = named[entity] {
                replacement = mapped
            }
            if let replacement, let swiftRange = Range(match.range, in: result) {
                result.replaceSubrange(swiftRange, with: replacement)
            }
        }
        return result
    }

    public static func plainTextFromHtml(_ value: String) -> String {
        let withBreaks = value.replacingOccurrences(
            of: #"<br\s*/?>"#,
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        let stripped = withBreaks.replacingOccurrences(
            of: #"<[^>]*>"#,
            with: "",
            options: .regularExpression
        )
        let decoded = decodeHtmlEntities(stripped)
        return decoded
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public static func extractPreviewParams(playableUrl: String) -> (generalToken: String, exportId: String) {
        guard let comps = URLComponents(string: playableUrl) else {
            return ("", "")
        }
        let token = comps.queryItems?.first(where: { $0.name == "token" })?.value ?? ""
        let eid = comps.queryItems?.first(where: { $0.name == "eid" })?.value ?? ""
        return (token, eid)
    }

    public static func parseFeedInfoResponse(_ data: Data) throws -> FeedPresentation {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SphError(title: "解析响应异常", message: "微信视频号预览接口返回了无法解析的数据。", code: "FEED_INFO_INVALID_JSON")
        }

        let errCode = (root["errCode"] as? NSNumber)?.intValue ?? 0
        if errCode != 0 {
            let msg = plainTextFromHtml((root["errMsg"] as? String) ?? "")
            let fullMsg = msg.isEmpty ? "errCode \(errCode)" : "errCode \(errCode): \(msg)"
            throw SphError(title: "获取视频信息失败", message: fullMsg, code: "FEED_INFO_ERROR")
        }

        let payloadData: [String: Any] = {
            if let d = root["data"] as? [String: Any] {
                if d["feedInfo"] != nil || d["errMsg"] != nil { return d }
                if let nested = d["data"] as? [String: Any] { return nested }
                return d
            }
            return root
        }()

        if let errDict = payloadData["errMsg"] as? [String: Any] {
            let errType = (errDict["type"] as? NSNumber)?.intValue ?? 0
            let title = plainTextFromHtml((errDict["title"] as? String) ?? "")
            let content = plainTextFromHtml((errDict["content"] as? String) ?? "")
            if errType != 0 || !title.isEmpty || !content.isEmpty {
                throw SphError(
                    title: title.isEmpty ? "视频无法播放" : title,
                    message: content.isEmpty ? "该视频号动态暂无法获取播放地址。" : content,
                    code: "FEED_INFO_UNAVAILABLE"
                )
            }
        }

        let feedInfo = payloadData["feedInfo"] as? [String: Any] ?? [:]
        let authorInfo = payloadData["authorInfo"] as? [String: Any] ?? [:]

        let h264Dict = feedInfo["h264VideoInfo"] as? [String: Any]
        let h265Dict = feedInfo["h265VideoInfo"] as? [String: Any]
        let h264Url = ((h264Dict?["videoUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let h265Url = ((h265Dict?["videoUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackVideoUrl = ((feedInfo["videoUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        var videoOptions: [VideoStreamOption] = []
        var seenUrls = Set<String>()
        func addOption(key: String, label: String, url: String) {
            guard !url.isEmpty, !seenUrls.contains(url) else { return }
            seenUrls.insert(url)
            videoOptions.append(VideoStreamOption(key: key, label: label, url: url))
        }
        addOption(key: "h264", label: VideoCodecPreference.h264.displayName, url: h264Url)
        addOption(key: "h265", label: VideoCodecPreference.h265.displayName, url: h265Url)
        addOption(key: "default", label: "默认流", url: fallbackVideoUrl)

        let bestVideoUrl = !h264Url.isEmpty ? h264Url : (!h265Url.isEmpty ? h265Url : fallbackVideoUrl)

        var picItems: [FeedPictureItem] = []
        if let rawPics = feedInfo["picInfo"] as? [[String: Any]] {
            for item in rawPics {
                let u = ((item["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !u.isEmpty else { continue }
                let w = (item["width"] as? NSNumber)?.doubleValue
                let h = (item["height"] as? NSNumber)?.doubleValue
                picItems.append(FeedPictureItem(url: u, width: w, height: h))
            }
        }

        let rawCover = ((feedInfo["coverUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let coverUrl = !rawCover.isEmpty ? rawCover : (picItems.first?.url ?? "")

        let bgmInfo = feedInfo["bgmInfo"] as? [String: Any] ?? [:]
        let rawBgmUrl = ((bgmInfo["bgmUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawStreamUrl = ((bgmInfo["mediaStreamingUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let bgmUrl = !rawBgmUrl.isEmpty ? rawBgmUrl : rawStreamUrl
        let bgmName = ((bgmInfo["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let createtime: TimeInterval? = {
            if let num = feedInfo["createtime"] as? NSNumber {
                return num.doubleValue
            }
            if let str = feedInfo["createtime"] as? String, let val = Double(str) {
                return val
            }
            return nil
        }()

        let rawJSON: String = {
            if let pretty = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: pretty, encoding: .utf8) {
                return text
            }
            return String(data: data, encoding: .utf8) ?? "{}"
        }()

        return FeedPresentation(
            authorNickname: ((authorInfo["nickname"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            authorAvatarUrl: ((authorInfo["headImgUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            authorAuthIconUrl: ((authorInfo["authIconUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            description: ((feedInfo["description"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            createtime: createtime,
            likeCountFmt: (feedInfo["likeCountFmt"] as? String) ?? "",
            favCountFmt: (feedInfo["favCountFmt"] as? String) ?? "",
            forwardCountFmt: (feedInfo["forwardCountFmt"] as? String) ?? "",
            commentCountFmt: (feedInfo["commentCountFmt"] as? String) ?? "",
            h264Url: h264Url,
            h265Url: h265Url,
            fallbackVideoUrl: fallbackVideoUrl,
            bestVideoUrl: bestVideoUrl,
            videoOptions: videoOptions,
            picInfo: picItems,
            coverUrl: coverUrl,
            bgmUrl: bgmUrl,
            bgmName: bgmName,
            rawJSON: rawJSON
        )
    }

    public static func sanitizeNameComponent(_ name: String) -> String {
        let illegal = CharacterSet(charactersIn: "\\/:*?\"<>|\u{0000}\u{0001}\u{0002}\u{0003}\u{0004}\u{0005}\u{0006}\u{0007}\u{0008}\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{000E}\u{000F}\u{0010}\u{0011}\u{0012}\u{0013}\u{0014}\u{0015}\u{0016}\u{0017}\u{0018}\u{0019}\u{001A}\u{001B}\u{001C}\u{001D}\u{001E}\u{001F}")
        let replaced = name.unicodeScalars.map { illegal.contains($0) ? "_" : String($0) }.joined()
        let collapsed = replaced
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func sanitizeFilename(description: String, createtime: TimeInterval?, extension ext: String = "mp4") -> String {
        let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let suffix = cleanExt.isEmpty ? "" : ".\(cleanExt)"

        var base = ""
        if !description.isEmpty {
            base = String(sanitizeNameComponent(description).prefix(120))
        }
        if base.isEmpty, let ct = createtime, ct > 0 {
            let date = Date(timeIntervalSince1970: ct)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd_HHmmss"
            base = formatter.string(from: date)
        }
        if base.isEmpty {
            base = "channels_media"
        }
        return base + suffix
    }

    public static func ensureFileExtension(name: String, url: String, contentType: String) -> String {
        let clean = sanitizeNameComponent(name)
        let finalName = clean.isEmpty ? "file" : clean
        if finalName.range(of: #"\.[a-zA-Z0-9]{2,5}$"#, options: .regularExpression) != nil {
            return finalName
        }
        let mime = contentType.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        let mimeMap: [String: String] = [
            "image/jpeg": ".jpg",
            "image/png": ".png",
            "image/webp": ".webp",
            "image/gif": ".gif",
            "audio/mpeg": ".mp3",
            "audio/mp4": ".m4a",
            "audio/aac": ".aac",
            "video/mp4": ".mp4",
            "application/json": ".json",
        ]
        if let mapped = mimeMap[mime] {
            return finalName + mapped
        }
        if let parsed = URL(string: url) {
            let urlExt = parsed.pathExtension.lowercased()
            if !urlExt.isEmpty, urlExt.count <= 5 {
                return "\(finalName).\(urlExt)"
            }
        }
        return finalName + ".bin"
    }
}
