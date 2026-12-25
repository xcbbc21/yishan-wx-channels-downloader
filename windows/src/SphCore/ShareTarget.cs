using System.Text.RegularExpressions;

namespace SphCore;

public enum ShareTargetMode
{
    Share,
    DirectPreview,
}

/// <summary>
/// 微信视频号分享目标（严格仅匹配微信视频号域名，避免剪贴板误触发）
/// </summary>
public sealed record ShareTarget(
    ShareTargetMode Mode,
    string Id,
    string ShareUrl,
    string GeneralToken,
    string ExportId,
    string OriginalUrl)
{
    public string CanonicalUrl => Mode == ShareTargetMode.Share ? ShareUrl : OriginalUrl;

    public string ShortLabel => Mode == ShareTargetMode.Share
        ? $"sph/{Id}"
        : $"preview/{(ExportId.Length > 12 ? ExportId[..12] : ExportId)}";

    private static readonly Regex SphShareRegex = new(
        @"https?://weixin\.qq\.com/sph/([A-Za-z0-9_-]+)",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    private static readonly Regex FinderPreviewSphRegex = new(
        @"https?://channels\.weixin\.qq\.com/finder-preview/pages/sph[^\s""'<>)]*",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    private static readonly Regex FinderPreviewFeedRegex = new(
        @"https?://channels\.weixin\.qq\.com/finder-preview/pages/feed[^\s""'<>)]*",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    /// <summary>
    /// 从纯链接或整段微信分享文案中提取微信视频号目标；非微信视频号内容一律返回 null。
    /// </summary>
    public static ShareTarget? Extract(string? rawInput)
    {
        var text = rawInput?.Trim();
        if (string.IsNullOrEmpty(text))
            return null;

        // 1) 标准短链 https://weixin.qq.com/sph/<id>
        var sphMatch = SphShareRegex.Match(text);
        if (sphMatch.Success)
        {
            var id = sphMatch.Groups[1].Value;
            if (!string.IsNullOrEmpty(id))
            {
                return new ShareTarget(
                    Mode: ShareTargetMode.Share,
                    Id: id,
                    ShareUrl: $"https://weixin.qq.com/sph/{id}",
                    GeneralToken: string.Empty,
                    ExportId: string.Empty,
                    OriginalUrl: sphMatch.Value);
            }
        }

        // 2) https://channels.weixin.qq.com/finder-preview/pages/sph?id=<id>
        var previewSphMatch = FinderPreviewSphRegex.Match(text);
        if (previewSphMatch.Success && Uri.TryCreate(previewSphMatch.Value, UriKind.Absolute, out var previewSphUri))
        {
            var id = ParseQueryParam(previewSphUri.Query, "id")?.Trim();
            if (!string.IsNullOrEmpty(id))
            {
                return new ShareTarget(
                    Mode: ShareTargetMode.Share,
                    Id: id,
                    ShareUrl: $"https://weixin.qq.com/sph/{id}",
                    GeneralToken: string.Empty,
                    ExportId: string.Empty,
                    OriginalUrl: previewSphMatch.Value);
            }
        }

        // 3) 已包含 token 和 eid 的预览页链接
        var previewFeedMatch = FinderPreviewFeedRegex.Match(text);
        if (previewFeedMatch.Success && Uri.TryCreate(previewFeedMatch.Value, UriKind.Absolute, out var previewFeedUri))
        {
            var token = ParseQueryParam(previewFeedUri.Query, "token")?.Trim();
            var eid = ParseQueryParam(previewFeedUri.Query, "eid")?.Trim();
            if (!string.IsNullOrEmpty(token) && !string.IsNullOrEmpty(eid))
            {
                return new ShareTarget(
                    Mode: ShareTargetMode.DirectPreview,
                    Id: string.Empty,
                    ShareUrl: string.Empty,
                    GeneralToken: token,
                    ExportId: eid,
                    OriginalUrl: previewFeedMatch.Value);
            }
        }

        return null;
    }

    internal static string? ParseQueryParam(string query, string key)
    {
        if (string.IsNullOrEmpty(query))
            return null;
        var trimmed = query.StartsWith('?') ? query[1..] : query;
        foreach (var pair in trimmed.Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var idx = pair.IndexOf('=');
            if (idx <= 0) continue;
            var k = Uri.UnescapeDataString(pair[..idx]);
            if (string.Equals(k, key, StringComparison.Ordinal))
            {
                return Uri.UnescapeDataString(pair[(idx + 1)..].Replace('+', ' '));
            }
        }
        return null;
    }
}
