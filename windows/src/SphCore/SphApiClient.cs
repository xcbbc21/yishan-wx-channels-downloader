using System.Net;
using System.Text;
using System.Text.Json;

namespace SphCore;

/// <summary>
/// 微信视频号分享链接解析客户端（复用腾讯元宝与微信预览接口）
/// </summary>
public sealed class SphApiClient : IDisposable
{
    public const string ParseUrl = "https://yuanbao.tencent.com/api/weixin/get_parse_result";
    public const string FeedInfoBaseUrl = "https://channels.weixin.qq.com/finder-preview/api/feed/get_feed_info";

    private readonly HttpClient _http;
    private readonly bool _ownsClient;

    public SphApiClient(HttpClient? httpClient = null)
    {
        if (httpClient is not null)
        {
            _http = httpClient;
            _ownsClient = false;
        }
        else
        {
            var handler = new HttpClientHandler
            {
                UseCookies = false,
                AutomaticDecompression = DecompressionMethods.All,
            };
            _http = new HttpClient(handler)
            {
                Timeout = TimeSpan.FromSeconds(25),
            };
            _ownsClient = true;
        }
    }

    public async Task<FeedPresentation> FetchProfileAsync(
        ShareTarget target,
        string cookieHeader,
        CancellationToken cancellationToken = default)
    {
        string exportId;
        string generalToken;

        if (target.Mode == ShareTargetMode.DirectPreview)
        {
            exportId = target.ExportId;
            generalToken = target.GeneralToken;
        }
        else
        {
            (exportId, generalToken) = await ParseShareUrlAsync(target.ShareUrl, cookieHeader, cancellationToken)
                .ConfigureAwait(false);
        }

        return await GetFeedInfoAsync(exportId, generalToken, cancellationToken).ConfigureAwait(false);
    }

    public async Task<(string ExportId, string GeneralToken)> ParseShareUrlAsync(
        string shareUrl,
        string cookieHeader,
        CancellationToken cancellationToken = default)
    {
        var payloadJson = JsonSerializer.Serialize(new
        {
            type = "video_channel_url",
            url = shareUrl,
            scene = 1,
        });

        using var request = new HttpRequestMessage(HttpMethod.Post, ParseUrl)
        {
            Content = new StringContent(payloadJson, Encoding.UTF8, "application/json"),
        };

        request.Headers.TryAddWithoutValidation("accept", "application/json, text/plain, */*");
        request.Headers.TryAddWithoutValidation("accept-language", "zh-CN,zh;q=0.9,en;q=0.8");
        request.Headers.TryAddWithoutValidation("origin", "https://yuanbao.tencent.com");
        request.Headers.TryAddWithoutValidation("referer", "https://yuanbao.tencent.com/chat/naQivTmsDa/cf4d0079-ed1b-4c55-a3f3-2ca1379727d1");
        request.Headers.TryAddWithoutValidation("user-agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36 Edg/134.0.0.0");
        request.Headers.TryAddWithoutValidation("sec-ch-ua", "\"Chromium\";v=\"134\", \"Microsoft Edge\";v=\"134\", \"Not/A)Brand\";v=\"99\"");
        request.Headers.TryAddWithoutValidation("sec-ch-ua-mobile", "?0");
        request.Headers.TryAddWithoutValidation("sec-ch-ua-platform", "\"Windows\"");
        request.Headers.TryAddWithoutValidation("sec-fetch-dest", "empty");
        request.Headers.TryAddWithoutValidation("sec-fetch-mode", "cors");
        request.Headers.TryAddWithoutValidation("sec-fetch-site", "same-origin");
        request.Headers.TryAddWithoutValidation("t-userid", "b9575f6b0a8c4a55a08096904a5ef20a");
        request.Headers.TryAddWithoutValidation("x-agentid", "naQivTmsDa/cf4d0079-ed1b-4c55-a3f3-2ca1379727d1");
        request.Headers.TryAddWithoutValidation("x-commit-tag", "72282a0d");
        request.Headers.TryAddWithoutValidation("x-device-id", "1921b001708100d7fa31002b9646bd0cc15a3e2e1f");
        request.Headers.TryAddWithoutValidation("x-hy106", "");
        request.Headers.TryAddWithoutValidation("x-hy92", "e963067ffa31002b9646bd0c03000008b1951a");
        request.Headers.TryAddWithoutValidation("x-hy93", "1921b001708100d7fa31002b9646bd0cc15a3e2e1f");
        request.Headers.TryAddWithoutValidation("x-id", "b9575f6b0a8c4a55a08096904a5ef20a");
        request.Headers.TryAddWithoutValidation("x-instance-id", "5");
        request.Headers.TryAddWithoutValidation("x-language", "zh-CN");
        request.Headers.TryAddWithoutValidation("x-os_version", "Windows(10.0)-Blink");
        request.Headers.TryAddWithoutValidation("x-platform", "windows");
        request.Headers.TryAddWithoutValidation("x-requested-with", "XMLHttpRequest");
        request.Headers.TryAddWithoutValidation("x-source", "web");
        request.Headers.TryAddWithoutValidation("x-web-third-source", "main");
        request.Headers.TryAddWithoutValidation("x-webdriver", "0");
        request.Headers.TryAddWithoutValidation("x-webversion", "2.69.0");
        request.Headers.TryAddWithoutValidation("x-ybuitest", "0");

        var trimmedCookie = cookieHeader?.Trim() ?? string.Empty;
        if (!string.IsNullOrEmpty(trimmedCookie))
        {
            request.Headers.TryAddWithoutValidation("cookie", trimmedCookie);
        }

        HttpResponseMessage response;
        try
        {
            response = await _http.SendAsync(request, cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            throw new SphException("网络请求失败", $"无法连接腾讯元宝解析接口：{ex.Message}", "NETWORK_ERROR");
        }

        using (response)
        {
            var status = (int)response.StatusCode;
            if (status is 401 or 403)
            {
                throw new SphException(
                    "需要登录腾讯元宝",
                    $"腾讯元宝返回 HTTP {status}，请点击「登录元宝」后重试。",
                    "YUANBAO_AUTH_REQUIRED",
                    needLogin: true);
            }

            if (!response.IsSuccessStatusCode)
            {
                throw new SphException("元宝接口异常", $"腾讯元宝解析接口返回 HTTP {status}。", "YUANBAO_HTTP_ERROR");
            }

            var body = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
            JsonDocument doc;
            try
            {
                doc = JsonDocument.Parse(body);
            }
            catch (JsonException)
            {
                throw new SphException(
                    "解析响应异常",
                    "腾讯元宝返回了无法解析的响应内容，请确认已登录腾讯元宝。",
                    "YUANBAO_INVALID_JSON",
                    needLogin: true);
            }

            using (doc)
            {
                var root = doc.RootElement;
                string wxExportId = string.Empty;
                string playableUrl = string.Empty;

                if (root.TryGetProperty("data", out var dataEl) && dataEl.ValueKind == JsonValueKind.Object)
                {
                    if (dataEl.TryGetProperty("wx_export_id", out var eidEl) && eidEl.ValueKind == JsonValueKind.String)
                        wxExportId = eidEl.GetString() ?? string.Empty;
                    if (dataEl.TryGetProperty("playable_url", out var urlEl) && urlEl.ValueKind == JsonValueKind.String)
                        playableUrl = urlEl.GetString() ?? string.Empty;
                }

                if (string.IsNullOrEmpty(wxExportId) || string.IsNullOrEmpty(playableUrl))
                {
                    var codePart = root.TryGetProperty("code", out var cEl) ? $"code={cEl}" : string.Empty;
                    var msgPart = root.TryGetProperty("msg", out var mEl) && mEl.ValueKind == JsonValueKind.String
                        ? mEl.GetString() ?? string.Empty
                        : string.Empty;
                    var detail = string.Join(' ', new[] { codePart, msgPart }.Where(s => !string.IsNullOrEmpty(s)));
                    var suffix = string.IsNullOrEmpty(detail) ? string.Empty : $"（{detail}）";

                    throw new SphException(
                        string.IsNullOrEmpty(trimmedCookie) ? "需要登录腾讯元宝" : "未获取到视频凭证",
                        string.IsNullOrEmpty(trimmedCookie)
                            ? $"尚未登录腾讯元宝{suffix}，请点击「登录元宝」完成扫码登录后重试。"
                            : $"元宝未返回有效的视频凭证{suffix}，可能是登录已过期或该链接暂不支持。",
                        "YUANBAO_NO_PLAYABLE_URL",
                        needLogin: true);
                }

                var (generalToken, exportId) = SphHelpers.ExtractPreviewParams(playableUrl);
                if (string.IsNullOrEmpty(generalToken) || string.IsNullOrEmpty(exportId))
                {
                    throw new SphException(
                        "解析结果不完整",
                        "元宝返回的预览地址缺少 token 或 eid 参数，暂无法继续获取视频信息。",
                        "MISSING_PREVIEW_PARAMS");
                }

                return (exportId, generalToken);
            }
        }
    }

    public async Task<FeedPresentation> GetFeedInfoAsync(
        string exportId,
        string generalToken,
        CancellationToken cancellationToken = default)
    {
        var rid = SphHelpers.GenerateRid();
        var apiUrl = $"{FeedInfoBaseUrl}?_rid={rid}&_pageUrl=https:%2F%2Fchannels.weixin.qq.com%2Ffinder-preview%2Fpages%2Ffeed";
        var referer = $"https://channels.weixin.qq.com/finder-preview/pages/feed" +
                      $"?entry_card_type=48&comment_scene=39&appid=0" +
                      $"&token={Uri.EscapeDataString(generalToken)}" +
                      $"&entry_scene=0&eid={Uri.EscapeDataString(exportId)}";

        var payloadJson = JsonSerializer.Serialize(new
        {
            baseReq = new { generalToken },
            exportId,
        });

        using var request = new HttpRequestMessage(HttpMethod.Post, apiUrl)
        {
            Content = new StringContent(payloadJson, Encoding.UTF8, "application/json"),
        };

        request.Headers.TryAddWithoutValidation("Accept", "application/json, text/plain, */*");
        request.Headers.TryAddWithoutValidation("Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8");
        request.Headers.TryAddWithoutValidation("Origin", "https://channels.weixin.qq.com");
        request.Headers.TryAddWithoutValidation("Referer", referer);
        request.Headers.TryAddWithoutValidation("Sec-Fetch-Dest", "empty");
        request.Headers.TryAddWithoutValidation("Sec-Fetch-Mode", "cors");
        request.Headers.TryAddWithoutValidation("Sec-Fetch-Site", "same-origin");
        request.Headers.TryAddWithoutValidation("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36 Edg/134.0.0.0");
        request.Headers.TryAddWithoutValidation("sec-ch-ua", "\"Chromium\";v=\"134\", \"Microsoft Edge\";v=\"134\", \"Not/A)Brand\";v=\"99\"");
        request.Headers.TryAddWithoutValidation("sec-ch-ua-mobile", "?0");
        request.Headers.TryAddWithoutValidation("sec-ch-ua-platform", "\"Windows\"");

        HttpResponseMessage response;
        try
        {
            response = await _http.SendAsync(request, cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            throw new SphException("网络请求失败", $"无法连接微信视频号预览接口：{ex.Message}", "NETWORK_ERROR");
        }

        using (response)
        {
            if (!response.IsSuccessStatusCode)
            {
                throw new SphException(
                    "视频号接口异常",
                    $"微信视频号预览接口返回 HTTP {(int)response.StatusCode}。",
                    "FEED_INFO_HTTP_ERROR");
            }

            var body = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
            return SphHelpers.ParseFeedInfoResponse(body);
        }
    }

    public void Dispose()
    {
        if (_ownsClient)
            _http.Dispose();
    }
}
