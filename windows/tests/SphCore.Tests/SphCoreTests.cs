using System.IO.Compression;
using System.Text;
using SphCore;
using Xunit;

namespace SphCore.Tests;

public class SphCoreTests
{
    [Fact]
    public void ShareTarget_ExtractsPlainSphUrl()
    {
        var target = ShareTarget.Extract("https://weixin.qq.com/sph/AbCd123_-x");
        Assert.NotNull(target);
        Assert.Equal(ShareTargetMode.Share, target!.Mode);
        Assert.Equal("AbCd123_-x", target.Id);
        Assert.Equal("https://weixin.qq.com/sph/AbCd123_-x", target.CanonicalUrl);
    }

    [Fact]
    public void ShareTarget_ExtractsFromWeChatCopyText()
    {
        var text = "看看这个超赞的视频《一闪》\nhttps://weixin.qq.com/sph/Xyz98765 复制打开微信";
        var target = ShareTarget.Extract(text);
        Assert.NotNull(target);
        Assert.Equal("https://weixin.qq.com/sph/Xyz98765", target!.CanonicalUrl);
    }

    [Fact]
    public void ShareTarget_NormalizesPreviewSphLink()
    {
        var target = ShareTarget.Extract("https://channels.weixin.qq.com/finder-preview/pages/sph?id=Hello123&foo=bar");
        Assert.NotNull(target);
        Assert.Equal("https://weixin.qq.com/sph/Hello123", target!.CanonicalUrl);
    }

    [Fact]
    public void ShareTarget_ExtractsDirectPreviewFeedLink()
    {
        var url = "https://channels.weixin.qq.com/finder-preview/pages/feed?token=tok_abc&eid=export_999";
        var target = ShareTarget.Extract(url);
        Assert.NotNull(target);
        Assert.Equal(ShareTargetMode.DirectPreview, target!.Mode);
        Assert.Equal("tok_abc", target.GeneralToken);
        Assert.Equal("export_999", target.ExportId);
    }

    [Theory]
    [InlineData("https://www.bilibili.com/video/BV1xx411c7mD")]
    [InlineData("https://www.youtube.com/watch?v=dQw4w9WgXcQ")]
    [InlineData("https://github.com/xcbbc21/yishan-wx-channels-downloader")]
    [InlineData("这是一段普通剪贴板文字")]
    [InlineData("")]
    public void ShareTarget_StrictlyIgnoresNonWeChatContent(string input)
    {
        Assert.Null(ShareTarget.Extract(input));
    }

    [Fact]
    public void GenerateRid_MatchesExpectedFormat()
    {
        var rid = SphHelpers.GenerateRid(DateTimeOffset.FromUnixTimeSeconds(1700000000));
        Assert.Matches(@"^[0-9a-f]+-[0-9a-f]{8}$", rid);
    }

    [Fact]
    public void HtmlDecoding_AndPlainTextWork()
    {
        Assert.Equal("a & b <c> A", SphHelpers.DecodeHtmlEntities("a &amp; b &lt;c&gt; &#x41;"));
        Assert.Equal("视频已删除 请查看 帮助", SphHelpers.PlainTextFromHtml("<p>视频已删除<br/>请查看&nbsp;帮助</p>"));
    }

    [Fact]
    public void ParseFeedInfoResponse_Video()
    {
        const string json = """
        {
          "errCode": 0,
          "data": {
            "authorInfo": { "nickname": "一闪实验室", "headImgUrl": "https://example.com/a.jpg" },
            "feedInfo": {
              "description": "测试视频描述",
              "coverUrl": "https://example.com/cover.jpg",
              "h264VideoInfo": { "videoUrl": "https://example.com/h264.mp4" },
              "h265VideoInfo": { "videoUrl": "https://example.com/h265.mp4" },
              "likeCountFmt": "1.2万"
            }
          }
        }
        """;

        var pres = SphHelpers.ParseFeedInfoResponse(json);
        Assert.True(pres.IsVideo);
        Assert.Equal("一闪实验室", pres.AuthorNickname);
        Assert.Equal("https://example.com/h264.mp4", pres.BestVideoUrl);
        Assert.Equal("https://example.com/h265.mp4", pres.GetPreferredVideoUrl(VideoCodecPreference.H265));
        Assert.Equal(2, pres.VideoOptions.Count);
    }

    [Fact]
    public void ParseFeedInfoResponse_PictureAndBgm()
    {
        const string json = """
        {
          "errCode": 0,
          "data": {
            "feedInfo": {
              "description": "图文测试",
              "picInfo": [
                { "url": "https://example.com/1.jpg", "width": 1080, "height": 1440 },
                { "url": "https://example.com/2.jpg", "width": 1080, "height": 1440 }
              ],
              "bgmInfo": { "name": "轻音乐", "bgmUrl": "https://example.com/bgm.mp3" }
            }
          }
        }
        """;

        var pres = SphHelpers.ParseFeedInfoResponse(json);
        Assert.True(pres.IsPicturePost);
        Assert.Equal(2, pres.PicInfo.Count);
        Assert.Equal("https://example.com/1.jpg", pres.CoverUrl);
        Assert.Equal("https://example.com/bgm.mp3", pres.BgmUrl);
    }

    [Fact]
    public void ParseFeedInfoResponse_ThrowsOnErrors()
    {
        var ex1 = Assert.Throws<SphException>(() =>
            SphHelpers.ParseFeedInfoResponse("""{"errCode": -100, "errMsg": "<b>参数错误</b>"}"""));
        Assert.Contains("errCode -100", ex1.Message);

        var ex2 = Assert.Throws<SphException>(() =>
            SphHelpers.ParseFeedInfoResponse("""{"errCode": 0, "data": {"errMsg": {"type": 1, "title": "无法播放", "content": "已设为私密"}}}"""));
        Assert.Equal("无法播放", ex2.Title);
        Assert.Equal("已设为私密", ex2.Message);
    }

    [Fact]
    public void SanitizeFilename_AndEnsureExtension()
    {
        Assert.Equal("a_b_c_d_e_f_g_h_i_j.mp4", SphHelpers.SanitizeFilename("a/b\\c:d*e?f\"g<h>i|j", null, "mp4"));
        Assert.Equal("hidden.jpg", SphHelpers.SanitizeFilename("..hidden..", null, ".jpg"));
        Assert.Matches(@"^\d{8}_\d{6}\.zip$", SphHelpers.SanitizeFilename("", 1700000000, "zip"));
        Assert.Equal("01.webp", SphHelpers.EnsureFileExtension("01", "https://x.com/img", "image/webp"));
    }

    [Fact]
    public void UniqueFilePath_AppendsCounterOnCollision()
    {
        var dir = Path.Combine(Path.GetTempPath(), $"yishan-sph-test-{Guid.NewGuid():N}");
        Directory.CreateDirectory(dir);
        try
        {
            var first = Path.Combine(dir, "video.mp4");
            File.WriteAllText(first, "a");
            var next = MediaDownloader.UniqueFilePath(dir, "video.mp4");
            Assert.Equal(Path.Combine(dir, "video (1).mp4"), next);
        }
        finally
        {
            Directory.Delete(dir, true);
        }
    }

    [Fact]
    public void Utf8ZipArchive_PreservesChineseNames()
    {
        var ms = new MemoryStream();
        using (var archive = new ZipArchive(ms, ZipArchiveMode.Create, true, Encoding.UTF8))
        {
            var e = archive.CreateEntry("中文测试.txt", CompressionLevel.NoCompression);
            using var s = e.Open();
            s.Write(Encoding.UTF8.GetBytes("一闪实验室"));
        }

        ms.Position = 0;
        using var read = new ZipArchive(ms, ZipArchiveMode.Read, false, Encoding.UTF8);
        var entry = Assert.Single(read.Entries);
        Assert.Equal("中文测试.txt", entry.FullName);
        using var sr = new StreamReader(entry.Open(), Encoding.UTF8);
        Assert.Equal("一闪实验室", sr.ReadToEnd());
    }
}
