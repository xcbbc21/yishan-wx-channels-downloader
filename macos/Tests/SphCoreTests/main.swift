import Foundation
import SphCore

var passed = 0
var failed = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    if !condition() {
        fputs("FAIL (line \(line)): \(message)\n", stderr)
        failed += 1
    }
}

func runTest(_ name: String, _ block: () throws -> Void) {
    let beforeFail = failed
    do {
        try block()
    } catch {
        fputs("FAIL (\(name)): unexpected error \(error)\n", stderr)
        failed += 1
    }
    if failed == beforeFail {
        passed += 1
        print("PASS: \(name)")
    }
}

runTest("shareTargetExtractsPlainSphURL") {
    let target = ShareTarget.extract(from: "https://weixin.qq.com/sph/AbCd123_-x")
    expect(
        target == .share(
            id: "AbCd123_-x",
            shareUrl: "https://weixin.qq.com/sph/AbCd123_-x",
            originalUrl: "https://weixin.qq.com/sph/AbCd123_-x"
        ),
        "should match plain sph URL"
    )
}

runTest("shareTargetExtractsFromWeChatCopyText") {
    let text = "看看这个超赞的视频《一闪》\nhttps://weixin.qq.com/sph/Xyz98765 复制打开微信"
    let target = ShareTarget.extract(from: text)
    expect(target?.canonicalUrl == "https://weixin.qq.com/sph/Xyz98765", "should extract from WeChat copy text")
}

runTest("shareTargetNormalizesPreviewSphLink") {
    let target = ShareTarget.extract(from: "https://channels.weixin.qq.com/finder-preview/pages/sph?id=Hello123&foo=bar")
    expect(target?.canonicalUrl == "https://weixin.qq.com/sph/Hello123", "should normalize preview sph link")
}

runTest("shareTargetExtractsDirectPreviewFeedLink") {
    let url = "https://channels.weixin.qq.com/finder-preview/pages/feed?token=tok_abc&eid=export_999"
    let target = ShareTarget.extract(from: url)
    expect(
        target == .directPreview(generalToken: "tok_abc", exportId: "export_999", originalUrl: url),
        "should extract direct preview feed link"
    )
}

runTest("shareTargetStrictlyIgnoresNonWeChatLinks") {
    expect(ShareTarget.extract(from: "https://www.bilibili.com/video/BV1xx411c7mD") == nil, "should ignore bilibili")
    expect(ShareTarget.extract(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ") == nil, "should ignore youtube")
    expect(ShareTarget.extract(from: "https://github.com/xcbbc21/yishan-wx-channels-downloader") == nil, "should ignore github")
    expect(ShareTarget.extract(from: "这是一段普通剪贴板文字") == nil, "should ignore plain text")
    expect(ShareTarget.extract(from: "") == nil, "should ignore empty string")
}

runTest("generateRidFormat") {
    let rid = SphHelpers.generateRid(now: Date(timeIntervalSince1970: 1700000000))
    expect(rid.range(of: #"^[0-9a-f]+-[0-9a-f]{8}$"#, options: .regularExpression) != nil, "rid format invalid: \(rid)")
}

runTest("htmlDecodingAndPlainText") {
    expect(SphHelpers.decodeHtmlEntities("a &amp; b &lt;c&gt; &#x41;") == "a & b <c> A", "entity decode mismatch")
    expect(SphHelpers.plainTextFromHtml("<p>视频已删除<br/>请查看&nbsp;帮助</p>") == "视频已删除 请查看 帮助", "plainText mismatch")
}

runTest("parseFeedInfoVideoResponse") {
    let json = """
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
    """.data(using: .utf8)!
    let pres = try SphHelpers.parseFeedInfoResponse(json)
    expect(pres.isVideo, "expected video")
    expect(pres.authorNickname == "一闪实验室", "nickname mismatch")
    expect(pres.bestVideoUrl == "https://example.com/h264.mp4", "h264 should be preferred")
    expect(pres.preferredVideoUrl(for: .h265) == "https://example.com/h265.mp4", "h265 preference mismatch")
    expect(pres.videoOptions.count == 2, "expected 2 stream options")
}

runTest("parseFeedInfoPictureAndBGM") {
    let json = """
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
    """.data(using: .utf8)!
    let pres = try SphHelpers.parseFeedInfoResponse(json)
    expect(pres.isPicturePost, "expected picture post")
    expect(pres.picInfo.count == 2, "expected 2 pics")
    expect(pres.coverUrl == "https://example.com/1.jpg", "cover should fallback to first pic")
    expect(pres.bgmUrl == "https://example.com/bgm.mp3", "bgm url mismatch")
}

runTest("parseFeedInfoErrors") {
    let errCodeJSON = #"{"errCode": -100, "errMsg": "<b>参数错误</b>"}"#.data(using: .utf8)!
    var caughtErrCode = false
    do {
        _ = try SphHelpers.parseFeedInfoResponse(errCodeJSON)
    } catch let sphErr as SphError {
        caughtErrCode = sphErr.message.contains("errCode -100")
    }
    expect(caughtErrCode, "should throw SphError on non-zero errCode")

    let unavailJSON = #"{"errCode": 0, "data": {"errMsg": {"type": 1, "title": "无法播放", "content": "已设为私密"}}}"#.data(using: .utf8)!
    var caughtUnavail = false
    do {
        _ = try SphHelpers.parseFeedInfoResponse(unavailJSON)
    } catch let sphErr as SphError {
        caughtUnavail = (sphErr.title == "无法播放" && sphErr.message == "已设为私密")
    }
    expect(caughtUnavail, "should throw SphError on data.errMsg")
}

runTest("sanitizeFilename") {
    expect(
        SphHelpers.sanitizeFilename(description: "a/b\\c:d*e?f\"g<h>i|j", createtime: nil, extension: "mp4")
            == "a_b_c_d_e_f_g_h_i_j.mp4",
        "illegal chars should be replaced"
    )
    expect(
        SphHelpers.sanitizeFilename(description: "..hidden..", createtime: nil, extension: ".jpg")
            == "hidden.jpg",
        "leading/trailing dots should be trimmed"
    )
    let fallback = SphHelpers.sanitizeFilename(description: "", createtime: 1700000000, extension: "zip")
    expect(fallback.range(of: #"^\d{8}_\d{6}\.zip$"#, options: .regularExpression) != nil, "date fallback invalid: \(fallback)")
}

runTest("storeZipBuilderCRC32AndHeader") {
    let vec = Data("123456789".utf8)
    expect(StoreZipBuilder.crc32(vec) == 0xCBF43926, "CRC32 vector mismatch")

    let zip = StoreZipBuilder.buildZip(entries: [
        .init(name: "info.json", data: Data(#"{"ok":true}"#.utf8)),
        .init(name: "中文文件.txt", data: Data("一闪实验室".utf8)),
    ])
    expect(zip.count > 22, "zip too short")
    expect(Array(zip.prefix(4)) == [0x50, 0x4B, 0x03, 0x04], "zip magic header mismatch")
}

print("\nSwift tests: \(passed) passed, \(failed) failed.")
if failed > 0 {
    exit(1)
}
