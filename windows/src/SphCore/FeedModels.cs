using System.Text.Json;
using System.Text.RegularExpressions;

namespace SphCore;

public sealed class SphException : Exception
{
    public string Title { get; }
    public string ErrorCode { get; }
    public bool NeedLogin { get; }

    public SphException(string title, string message, string errorCode = "REQUEST_FAILED", bool needLogin = false)
        : base(message)
    {
        Title = title;
        ErrorCode = errorCode;
        NeedLogin = needLogin;
    }
}

public enum VideoCodecPreference
{
    H264,
    H265,
}

public enum PictureSaveMode
{
    Folder,
    Zip,
}

public sealed record VideoStreamOption(string Key, string Label, string Url);

public sealed record FeedPictureItem(string Url, double? Width = null, double? Height = null);

public sealed class FeedPresentation
{
    public string AuthorNickname { get; init; } = string.Empty;
    public string AuthorAvatarUrl { get; init; } = string.Empty;
    public string AuthorAuthIconUrl { get; init; } = string.Empty;
    public string Description { get; init; } = string.Empty;
    public long? CreateTime { get; init; }
    public string LikeCountFmt { get; init; } = string.Empty;
    public string FavCountFmt { get; init; } = string.Empty;
    public string ForwardCountFmt { get; init; } = string.Empty;
    public string CommentCountFmt { get; init; } = string.Empty;
    public string H264Url { get; init; } = string.Empty;
    public string H265Url { get; init; } = string.Empty;
    public string FallbackVideoUrl { get; init; } = string.Empty;
    public string BestVideoUrl { get; init; } = string.Empty;
    public List<VideoStreamOption> VideoOptions { get; init; } = [];
    public List<FeedPictureItem> PicInfo { get; init; } = [];
    public string CoverUrl { get; init; } = string.Empty;
    public string BgmUrl { get; init; } = string.Empty;
    public string BgmName { get; init; } = string.Empty;
    public string RawJson { get; init; } = "{}";

    public bool IsVideo => !string.IsNullOrEmpty(BestVideoUrl);
    public bool IsPicturePost => !IsVideo && PicInfo.Count > 0;

    public string GetPreferredVideoUrl(VideoCodecPreference preference) => preference switch
    {
        VideoCodecPreference.H265 => FirstNonEmpty(H265Url, H264Url, FallbackVideoUrl),
        _ => FirstNonEmpty(H264Url, H265Url, FallbackVideoUrl),
    };

    public string DisplayTitle
    {
        get
        {
            var trimmed = Description.Trim();
            if (!string.IsNullOrEmpty(trimmed))
                return trimmed.Length > 80 ? trimmed[..80] : trimmed;
            if (!string.IsNullOrEmpty(AuthorNickname))
                return $"{AuthorNickname} 的视频号动态";
            return "微信视频号内容";
        }
    }

    public List<string> StatsSummary
    {
        get
        {
            var list = new List<string>();
            if (!string.IsNullOrEmpty(LikeCountFmt)) list.Add($"赞 {LikeCountFmt}");
            if (!string.IsNullOrEmpty(FavCountFmt)) list.Add($"推荐 {FavCountFmt}");
            if (!string.IsNullOrEmpty(ForwardCountFmt)) list.Add($"转发 {ForwardCountFmt}");
            if (!string.IsNullOrEmpty(CommentCountFmt)) list.Add($"评论 {CommentCountFmt}");
            if (PicInfo.Count > 0) list.Add($"图片 {PicInfo.Count}");
            if (!string.IsNullOrEmpty(BgmUrl)) list.Add("含 BGM");
            return list;
        }
    }

    private static string FirstNonEmpty(params string[] values)
    {
        foreach (var v in values)
        {
            if (!string.IsNullOrEmpty(v)) return v;
        }
        return string.Empty;
    }
}

public static class SphHelpers
{
    private static readonly Regex EntityRegex = new(
        @"&(#x[0-9a-f]+|#\d+|[a-z]+);",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    private static readonly Regex BreakRegex = new(
        @"<br\s*/?>",
        RegexOptions.IgnoreCase | RegexOptions.Compiled);

    private static readonly Regex TagRegex = new(
        @"<[^>]*>",
        RegexOptions.Compiled);

    private static readonly Regex MultiSpaceRegex = new(
        @"\s+",
        RegexOptions.Compiled);

    private static readonly Regex HasExtensionRegex = new(
        @"\.[a-zA-Z0-9]{2,5}$",
        RegexOptions.Compiled);

    private static readonly HashSet<char> IllegalNameChars =
    [
        '\\', '/', ':', '*', '?', '"', '<', '>', '|',
        '\0', '\u0001', '\u0002', '\u0003', '\u0004', '\u0005', '\u0006', '\u0007',
        '\u0008', '\u0009', '\u000A', '\u000B', '\u000C', '\u000D', '\u000E', '\u000F',
        '\u0010', '\u0011', '\u0012', '\u0013', '\u0014', '\u0015', '\u0016', '\u0017',
        '\u0018', '\u0019', '\u001A', '\u001B', '\u001C', '\u001D', '\u001E', '\u001F',
    ];

    public static string GenerateRid(DateTimeOffset? now = null)
    {
        var ts = (now ?? DateTimeOffset.UtcNow).ToUnixTimeSeconds();
        var tsHex = Convert.ToString(ts, 16);
        const string chars = "0123456789abcdef";
        Span<char> rand = stackalloc char[8];
        for (int i = 0; i < 8; i++)
        {
            rand[i] = chars[Random.Shared.Next(16)];
        }
        return $"{tsHex}-{new string(rand)}";
    }

    public static string DecodeHtmlEntities(string? value)
    {
        if (string.IsNullOrEmpty(value))
            return string.Empty;

        return EntityRegex.Replace(value, match =>
        {
            var entity = match.Groups[1].Value.ToLowerInvariant();
            if (entity.StartsWith("#x", StringComparison.Ordinal) &&
                int.TryParse(entity[2..], System.Globalization.NumberStyles.HexNumber, null, out var hexCp) &&
                hexCp is >= 0 and <= 0x10FFFF)
            {
                return char.ConvertFromUtf32(hexCp);
            }
            if (entity.StartsWith('#') &&
                int.TryParse(entity[1..], out var decCp) &&
                decCp is >= 0 and <= 0x10FFFF)
            {
                return char.ConvertFromUtf32(decCp);
            }
            return entity switch
            {
                "amp" => "&",
                "apos" => "'",
                "gt" => ">",
                "lt" => "<",
                "nbsp" => " ",
                "quot" => "\"",
                _ => match.Value,
            };
        });
    }

    public static string PlainTextFromHtml(string? value)
    {
        if (string.IsNullOrEmpty(value))
            return string.Empty;
        var withBreaks = BreakRegex.Replace(value, " ");
        var stripped = TagRegex.Replace(withBreaks, string.Empty);
        var decoded = DecodeHtmlEntities(stripped);
        return MultiSpaceRegex.Replace(decoded, " ").Trim();
    }

    public static (string GeneralToken, string ExportId) ExtractPreviewParams(string? playableUrl)
    {
        if (string.IsNullOrWhiteSpace(playableUrl) || !Uri.TryCreate(playableUrl, UriKind.Absolute, out var uri))
            return (string.Empty, string.Empty);

        var token = ShareTarget.ParseQueryParam(uri.Query, "token") ?? string.Empty;
        var eid = ShareTarget.ParseQueryParam(uri.Query, "eid") ?? string.Empty;
        return (token, eid);
    }

    public static FeedPresentation ParseFeedInfoResponse(string jsonText)
    {
        JsonDocument doc;
        try
        {
            doc = JsonDocument.Parse(jsonText);
        }
        catch (JsonException)
        {
            throw new SphException("解析响应异常", "微信视频号预览接口返回了无法解析的数据。", "FEED_INFO_INVALID_JSON");
        }

        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object)
                throw new SphException("解析响应异常", "微信视频号预览接口返回了无效结构。", "FEED_INFO_INVALID_JSON");

            var errCode = GetInt(root, "errCode");
            if (errCode != 0)
            {
                var msg = PlainTextFromHtml(GetString(root, "errMsg"));
                var fullMsg = string.IsNullOrEmpty(msg) ? $"errCode {errCode}" : $"errCode {errCode}: {msg}";
                throw new SphException("获取视频信息失败", fullMsg, "FEED_INFO_ERROR");
            }

            var dataObj = root;
            if (root.TryGetProperty("data", out var d) && d.ValueKind == JsonValueKind.Object)
            {
                if (d.TryGetProperty("feedInfo", out _) || d.TryGetProperty("errMsg", out _))
                {
                    dataObj = d;
                }
                else if (d.TryGetProperty("data", out var nested) && nested.ValueKind == JsonValueKind.Object)
                {
                    dataObj = nested;
                }
                else
                {
                    dataObj = d;
                }
            }

            if (dataObj.TryGetProperty("errMsg", out var errEl) && errEl.ValueKind == JsonValueKind.Object)
            {
                var errType = GetInt(errEl, "type");
                var title = PlainTextFromHtml(GetString(errEl, "title"));
                var content = PlainTextFromHtml(GetString(errEl, "content"));
                if (errType != 0 || !string.IsNullOrEmpty(title) || !string.IsNullOrEmpty(content))
                {
                    throw new SphException(
                        string.IsNullOrEmpty(title) ? "视频无法播放" : title,
                        string.IsNullOrEmpty(content) ? "该视频号动态暂无法获取播放地址。" : content,
                        "FEED_INFO_UNAVAILABLE");
                }
            }

            var feedInfo = dataObj.TryGetProperty("feedInfo", out var fi) && fi.ValueKind == JsonValueKind.Object
                ? fi
                : default;
            var authorInfo = dataObj.TryGetProperty("authorInfo", out var ai) && ai.ValueKind == JsonValueKind.Object
                ? ai
                : default;

            var h264Url = GetNestedString(feedInfo, "h264VideoInfo", "videoUrl").Trim();
            var h265Url = GetNestedString(feedInfo, "h265VideoInfo", "videoUrl").Trim();
            var fallbackUrl = GetString(feedInfo, "videoUrl").Trim();

            var videoOptions = new List<VideoStreamOption>();
            var seen = new HashSet<string>(StringComparer.Ordinal);
            void AddOption(string key, string label, string url)
            {
                if (string.IsNullOrEmpty(url) || !seen.Add(url)) return;
                videoOptions.Add(new VideoStreamOption(key, label, url));
            }
            AddOption("h264", "H.264 推荐（兼容性好）", h264Url);
            AddOption("h265", "H.265 高效（体积更小）", h265Url);
            AddOption("default", "默认流", fallbackUrl);

            var bestVideoUrl = !string.IsNullOrEmpty(h264Url)
                ? h264Url
                : (!string.IsNullOrEmpty(h265Url) ? h265Url : fallbackUrl);

            var picList = new List<FeedPictureItem>();
            if (feedInfo.ValueKind == JsonValueKind.Object &&
                feedInfo.TryGetProperty("picInfo", out var pics) &&
                pics.ValueKind == JsonValueKind.Array)
            {
                foreach (var pic in pics.EnumerateArray())
                {
                    if (pic.ValueKind != JsonValueKind.Object) continue;
                    var url = GetString(pic, "url").Trim();
                    if (string.IsNullOrEmpty(url)) continue;
                    double? w = pic.TryGetProperty("width", out var wEl) && wEl.TryGetDouble(out var wv) ? wv : null;
                    double? h = pic.TryGetProperty("height", out var hEl) && hEl.TryGetDouble(out var hv) ? hv : null;
                    picList.Add(new FeedPictureItem(url, w, h));
                }
            }

            var rawCover = GetString(feedInfo, "coverUrl").Trim();
            var coverUrl = !string.IsNullOrEmpty(rawCover) ? rawCover : (picList.Count > 0 ? picList[0].Url : string.Empty);

            var bgmUrl = GetNestedString(feedInfo, "bgmInfo", "bgmUrl").Trim();
            if (string.IsNullOrEmpty(bgmUrl))
                bgmUrl = GetNestedString(feedInfo, "bgmInfo", "mediaStreamingUrl").Trim();
            var bgmName = GetNestedString(feedInfo, "bgmInfo", "name").Trim();

            long? createtime = null;
            if (feedInfo.ValueKind == JsonValueKind.Object && feedInfo.TryGetProperty("createtime", out var ctEl))
            {
                if (ctEl.ValueKind == JsonValueKind.Number && ctEl.TryGetInt64(out var ctNum))
                    createtime = ctNum;
                else if (ctEl.ValueKind == JsonValueKind.String && long.TryParse(ctEl.GetString(), out var ctStr))
                    createtime = ctStr;
            }

            var prettyJson = JsonSerializer.Serialize(root, new JsonSerializerOptions
            {
                WriteIndented = true,
                Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
            });

            return new FeedPresentation
            {
                AuthorNickname = GetString(authorInfo, "nickname").Trim(),
                AuthorAvatarUrl = GetString(authorInfo, "headImgUrl").Trim(),
                AuthorAuthIconUrl = GetString(authorInfo, "authIconUrl").Trim(),
                Description = GetString(feedInfo, "description").Trim(),
                CreateTime = createtime,
                LikeCountFmt = GetString(feedInfo, "likeCountFmt"),
                FavCountFmt = GetString(feedInfo, "favCountFmt"),
                ForwardCountFmt = GetString(feedInfo, "forwardCountFmt"),
                CommentCountFmt = GetString(feedInfo, "commentCountFmt"),
                H264Url = h264Url,
                H265Url = h265Url,
                FallbackVideoUrl = fallbackUrl,
                BestVideoUrl = bestVideoUrl,
                VideoOptions = videoOptions,
                PicInfo = picList,
                CoverUrl = coverUrl,
                BgmUrl = bgmUrl,
                BgmName = bgmName,
                RawJson = prettyJson,
            };
        }
    }

    public static string SanitizeNameComponent(string? name)
    {
        if (string.IsNullOrEmpty(name))
            return string.Empty;

        var chars = name.Select(c => IllegalNameChars.Contains(c) ? '_' : c).ToArray();
        var collapsed = MultiSpaceRegex.Replace(new string(chars), " ").Trim();
        return collapsed.Trim('.', ' ');
    }

    public static string SanitizeFilename(string? description, long? createtime, string extension = "mp4")
    {
        var cleanExt = (extension ?? string.Empty).Trim('.', ' ').ToLowerInvariant();
        var suffix = string.IsNullOrEmpty(cleanExt) ? string.Empty : $".{cleanExt}";

        var baseName = string.Empty;
        if (!string.IsNullOrEmpty(description))
        {
            var sanitized = SanitizeNameComponent(description);
            baseName = sanitized.Length > 120 ? sanitized[..120] : sanitized;
        }
        if (string.IsNullOrEmpty(baseName) && createtime is > 0)
        {
            var dt = DateTimeOffset.FromUnixTimeSeconds(createtime.Value).ToLocalTime();
            baseName = dt.ToString("yyyyMMdd_HHmmss");
        }
        if (string.IsNullOrEmpty(baseName))
        {
            baseName = "channels_media";
        }
        return baseName + suffix;
    }

    public static string EnsureFileExtension(string name, string url, string? contentType)
    {
        var clean = SanitizeNameComponent(name);
        if (string.IsNullOrEmpty(clean))
            clean = "file";
        if (HasExtensionRegex.IsMatch(clean))
            return clean;

        var mime = (contentType ?? string.Empty).Split(';')[0].Trim().ToLowerInvariant();
        var ext = mime switch
        {
            "image/jpeg" => ".jpg",
            "image/png" => ".png",
            "image/webp" => ".webp",
            "image/gif" => ".gif",
            "audio/mpeg" => ".mp3",
            "audio/mp4" => ".m4a",
            "audio/aac" => ".aac",
            "video/mp4" => ".mp4",
            "application/json" => ".json",
            _ => string.Empty,
        };
        if (string.IsNullOrEmpty(ext) && Uri.TryCreate(url, UriKind.Absolute, out var uri))
        {
            var candidate = Path.GetExtension(uri.AbsolutePath).ToLowerInvariant();
            if (candidate.Length is >= 2 and <= 6)
                ext = candidate;
        }
        return clean + (string.IsNullOrEmpty(ext) ? ".bin" : ext);
    }

    private static string GetString(JsonElement el, string prop)
    {
        if (el.ValueKind != JsonValueKind.Object || !el.TryGetProperty(prop, out var val))
            return string.Empty;
        return val.ValueKind == JsonValueKind.String ? (val.GetString() ?? string.Empty) : string.Empty;
    }

    private static string GetNestedString(JsonElement el, string parent, string child)
    {
        if (el.ValueKind != JsonValueKind.Object ||
            !el.TryGetProperty(parent, out var p) ||
            p.ValueKind != JsonValueKind.Object)
        {
            return string.Empty;
        }
        return GetString(p, child);
    }

    private static int GetInt(JsonElement el, string prop)
    {
        if (el.ValueKind != JsonValueKind.Object || !el.TryGetProperty(prop, out var val))
            return 0;
        if (val.ValueKind == JsonValueKind.Number && val.TryGetInt32(out var num))
            return num;
        if (val.ValueKind == JsonValueKind.String && int.TryParse(val.GetString(), out var strNum))
            return strNum;
        return 0;
    }
}
