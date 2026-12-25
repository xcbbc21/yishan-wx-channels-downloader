import Foundation

/// 微信视频号分享链接解析客户端（复用腾讯元宝与微信预览接口）
public final class SphApiClient: @unchecked Sendable {
    public static let parseURL = URL(string: "https://yuanbao.tencent.com/api/weixin/get_parse_result")!
    public static let feedInfoBaseURL = "https://channels.weixin.qq.com/finder-preview/api/feed/get_feed_info"

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 30
            self.session = URLSession(configuration: config)
        }
    }

    public func fetchProfile(target: ShareTarget, cookieHeader: String) async throws -> FeedPresentation {
        let exportId: String
        let generalToken: String

        switch target {
        case let .directPreview(token, eid, _):
            generalToken = token
            exportId = eid
        case let .share(_, shareUrl, _):
            let parsed = try await parseShareUrl(shareUrl: shareUrl, cookieHeader: cookieHeader)
            exportId = parsed.exportId
            generalToken = parsed.generalToken
        }

        return try await getFeedInfo(exportId: exportId, generalToken: generalToken)
    }

    public func parseShareUrl(shareUrl: String, cookieHeader: String) async throws -> (exportId: String, generalToken: String) {
        var request = URLRequest(url: Self.parseURL)
        request.httpMethod = "POST"

        let headers: [String: String] = [
            "accept": "application/json, text/plain, */*",
            "accept-language": "zh-CN,zh;q=0.9,en;q=0.8",
            "content-type": "application/json",
            "origin": "https://yuanbao.tencent.com",
            "referer": "https://yuanbao.tencent.com/chat/naQivTmsDa/cf4d0079-ed1b-4c55-a3f3-2ca1379727d1",
            "user-agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36",
            "sec-ch-ua": "\"Chromium\";v=\"148\", \"Google Chrome\";v=\"148\", \"Not/A)Brand\";v=\"99\"",
            "sec-ch-ua-mobile": "?0",
            "sec-ch-ua-platform": "\"macOS\"",
            "sec-fetch-dest": "empty",
            "sec-fetch-mode": "cors",
            "sec-fetch-site": "same-origin",
            "t-userid": "b9575f6b0a8c4a55a08096904a5ef20a",
            "x-agentid": "naQivTmsDa/cf4d0079-ed1b-4c55-a3f3-2ca1379727d1",
            "x-commit-tag": "72282a0d",
            "x-device-id": "1921b001708100d7fa31002b9646bd0cc15a3e2e1f",
            "x-hy106": "",
            "x-hy92": "e963067ffa31002b9646bd0c03000008b1951a",
            "x-hy93": "1921b001708100d7fa31002b9646bd0cc15a3e2e1f",
            "x-id": "b9575f6b0a8c4a55a08096904a5ef20a",
            "x-instance-id": "5",
            "x-language": "zh-CN",
            "x-os_version": "Mac OS(10.15.7)-Blink",
            "x-platform": "mac",
            "x-requested-with": "XMLHttpRequest",
            "x-source": "web",
            "x-web-third-source": "main",
            "x-webdriver": "0",
            "x-webversion": "2.69.0",
            "x-ybuitest": "0",
        ]
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        let trimmedCookie = cookieHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCookie.isEmpty {
            request.setValue(trimmedCookie, forHTTPHeaderField: "cookie")
        }

        let bodyObj: [String: Any] = [
            "type": "video_channel_url",
            "url": shareUrl,
            "scene": 1,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: bodyObj)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SphError(title: "网络请求失败", message: "无法连接腾讯元宝解析接口：\(error.localizedDescription)", code: "NETWORK_ERROR")
        }

        guard let httpResp = response as? HTTPURLResponse else {
            throw SphError(title: "元宝接口异常", message: "未收到有效的 HTTP 响应。", code: "YUANBAO_INVALID_RESP")
        }

        if httpResp.statusCode == 401 || httpResp.statusCode == 403 {
            throw SphError(
                title: "需要登录腾讯元宝",
                message: "腾讯元宝返回 HTTP \(httpResp.statusCode)，请点击「登录元宝」后重试。",
                code: "YUANBAO_AUTH_REQUIRED",
                needLogin: true
            )
        }

        guard (200...299).contains(httpResp.statusCode) else {
            throw SphError(
                title: "元宝接口异常",
                message: "腾讯元宝解析接口返回 HTTP \(httpResp.statusCode)。",
                code: "YUANBAO_HTTP_ERROR"
            )
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SphError(
                title: "解析响应异常",
                message: "腾讯元宝返回了无法解析的响应内容，请确认已登录腾讯元宝。",
                code: "YUANBAO_INVALID_JSON",
                needLogin: true
            )
        }

        let dataObj = json["data"] as? [String: Any]
        let wxExportId = (dataObj?["wx_export_id"] as? String) ?? ""
        let playableUrl = (dataObj?["playable_url"] as? String) ?? ""

        guard !wxExportId.isEmpty, !playableUrl.isEmpty else {
            let codeText = json["code"].map { "code=\($0)" } ?? ""
            let msgText = (json["msg"] as? String) ?? ""
            let detail = [codeText, msgText].filter { !$0.isEmpty }.joined(separator: " ")
            let suffix = detail.isEmpty ? "" : "（\(detail)）"
            throw SphError(
                title: trimmedCookie.isEmpty ? "需要登录腾讯元宝" : "未获取到视频凭证",
                message: trimmedCookie.isEmpty
                    ? "尚未登录腾讯元宝\(suffix)，请点击「登录元宝」完成扫码登录后重试。"
                    : "元宝未返回有效的视频凭证\(suffix)，可能是登录已过期或该链接暂不支持。",
                code: "YUANBAO_NO_PLAYABLE_URL",
                needLogin: true
            )
        }

        let preview = SphHelpers.extractPreviewParams(playableUrl: playableUrl)
        guard !preview.generalToken.isEmpty, !preview.exportId.isEmpty else {
            throw SphError(
                title: "解析结果不完整",
                message: "元宝返回的预览地址缺少 token 或 eid 参数，暂无法继续获取视频信息。",
                code: "MISSING_PREVIEW_PARAMS"
            )
        }

        return (exportId: preview.exportId, generalToken: preview.generalToken)
    }

    public func getFeedInfo(exportId: String, generalToken: String) async throws -> FeedPresentation {
        let rid = SphHelpers.generateRid()
        let urlString = "\(Self.feedInfoBaseURL)?_rid=\(rid)&_pageUrl=https:%2F%2Fchannels.weixin.qq.com%2Ffinder-preview%2Fpages%2Ffeed"
        guard let url = URL(string: urlString) else {
            throw SphError(title: "内部错误", message: "无法构建预览接口 URL。", code: "BAD_URL")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        let encodedToken = generalToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? generalToken
        let encodedEid = exportId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? exportId
        let referer = "https://channels.weixin.qq.com/finder-preview/pages/feed?entry_card_type=48&comment_scene=39&appid=0&token=\(encodedToken)&entry_scene=0&eid=\(encodedEid)"

        let headers: [String: String] = [
            "Accept": "application/json, text/plain, */*",
            "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
            "Connection": "keep-alive",
            "Content-Type": "application/json",
            "Origin": "https://channels.weixin.qq.com",
            "Referer": referer,
            "Sec-Fetch-Dest": "empty",
            "Sec-Fetch-Mode": "cors",
            "Sec-Fetch-Site": "same-origin",
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.0.0 Safari/537.36",
            "sec-ch-ua": "\"Chromium\";v=\"148\", \"Google Chrome\";v=\"148\", \"Not/A)Brand\";v=\"99\"",
            "sec-ch-ua-mobile": "?0",
            "sec-ch-ua-platform": "\"macOS\"",
        ]
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }

        let payload: [String: Any] = [
            "baseReq": ["generalToken": generalToken],
            "exportId": exportId,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SphError(title: "网络请求失败", message: "无法连接微信视频号预览接口：\(error.localizedDescription)", code: "NETWORK_ERROR")
        }

        guard let httpResp = response as? HTTPURLResponse, (200...299).contains(httpResp.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw SphError(title: "视频号接口异常", message: "微信视频号预览接口返回 HTTP \(status)。", code: "FEED_INFO_HTTP_ERROR")
        }

        return try SphHelpers.parseFeedInfoResponse(data)
    }
}
