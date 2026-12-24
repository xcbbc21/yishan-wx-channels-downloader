import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  extractShareTarget,
  generateRid,
  decodeHtmlEntities,
  plainTextFromHtml,
  feedInfoResponseError,
  FeedInfoUnavailableError,
  extractPreviewParams,
  createPresentation,
  sanitizeFilename,
  ensureFileExtension,
  extractFeedZipFiles,
} from "../lib/sph-api.js";
import { crc32, buildZip } from "../lib/zip.js";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
  console.log(`PASS: ${name}`);
}

// 1. extractShareTarget
test("extractShareTarget handles plain sph share URL", () => {
  const res = extractShareTarget("https://weixin.qq.com/sph/AbCd123_-x");
  assert.deepEqual(res, {
    mode: "share",
    id: "AbCd123_-x",
    shareUrl: "https://weixin.qq.com/sph/AbCd123_-x",
    originalUrl: "https://weixin.qq.com/sph/AbCd123_-x",
  });
});

test("extractShareTarget extracts URL from messy WeChat share copy text", () => {
  const text = "快来看看这个精彩视频！《测试标题》\nhttps://weixin.qq.com/sph/Xyz98765 复制打开微信";
  const res = extractShareTarget(text);
  assert.equal(res.mode, "share");
  assert.equal(res.id, "Xyz98765");
  assert.equal(res.shareUrl, "https://weixin.qq.com/sph/Xyz98765");
});

test("extractShareTarget normalizes finder-preview/pages/sph link", () => {
  const res = extractShareTarget("https://channels.weixin.qq.com/finder-preview/pages/sph?id=Hello123&foo=bar");
  assert.equal(res.mode, "share");
  assert.equal(res.id, "Hello123");
  assert.equal(res.shareUrl, "https://weixin.qq.com/sph/Hello123");
});

test("extractShareTarget supports direct preview feed link", () => {
  const url = "https://channels.weixin.qq.com/finder-preview/pages/feed?token=tok_abc&eid=export_999";
  const res = extractShareTarget(url);
  assert.deepEqual(res, {
    mode: "direct_preview",
    generalToken: "tok_abc",
    exportId: "export_999",
    originalUrl: url,
  });
});

test("extractShareTarget returns null for unsupported input", () => {
  assert.equal(extractShareTarget("https://example.com/video/123"), null);
  assert.equal(extractShareTarget(""), null);
});

// 2. generateRid & HTML utils
test("generateRid matches <hex>-<8hex> format", () => {
  const rid = generateRid();
  assert.match(rid, /^[0-9a-f]+-[0-9a-f]{8}$/);
});

test("decodeHtmlEntities and plainTextFromHtml clean tags and entities", () => {
  assert.equal(decodeHtmlEntities("a &amp; b &lt;c&gt; &#x41;"), "a & b <c> A");
  assert.equal(plainTextFromHtml("<p>视频已删除<br/>请查看&nbsp;帮助</p>"), "视频已删除 请查看 帮助");
});

// 3. feedInfoResponseError
test("feedInfoResponseError returns null on valid response", () => {
  assert.equal(feedInfoResponseError({ errCode: 0, data: { feedInfo: {} } }), null);
});

test("feedInfoResponseError returns Error on non-zero errCode", () => {
  const err = feedInfoResponseError({ errCode: -100, errMsg: "<b>参数错误</b>" });
  assert.ok(err instanceof Error);
  assert.match(err.message, /errCode -100: 参数错误/);
});

test("feedInfoResponseError returns FeedInfoUnavailableError on data.errMsg", () => {
  const err = feedInfoResponseError({
    errCode: 0,
    data: { errMsg: { type: 1, title: "无法播放", content: "作者已设为私密" } },
  });
  assert.ok(err instanceof FeedInfoUnavailableError);
  assert.equal(err.detail.title, "无法播放");
  assert.equal(err.detail.content, "作者已设为私密");
});

// 4. extractPreviewParams
test("extractPreviewParams parses token and eid", () => {
  const params = extractPreviewParams(
    "https://channels.weixin.qq.com/finder-preview/pages/feed?entry_card_type=48&token=t123&eid=e456"
  );
  assert.deepEqual(params, { generalToken: "t123", exportId: "e456" });
});

// 5. createPresentation
test("createPresentation builds video options with H264 priority", () => {
  const pres = createPresentation({
    data: {
      authorInfo: { nickname: "测试作者", headImgUrl: "https://example.com/a.jpg" },
      feedInfo: {
        description: "视频描述",
        coverUrl: "https://example.com/cover.jpg",
        h264VideoInfo: { videoUrl: "https://example.com/h264.mp4" },
        h265VideoInfo: { videoUrl: "https://example.com/h265.mp4" },
        videoUrl: "https://example.com/h264.mp4",
      },
    },
  });
  assert.equal(pres.bestVideoUrl, "https://example.com/h264.mp4");
  assert.equal(pres.videoOptions.length, 2);
  assert.equal(pres.videoOptions[0].key, "h264");
  assert.equal(pres.videoOptions[1].key, "h265");
});

test("createPresentation handles picture feed with BGM", () => {
  const feed = {
    data: {
      feedInfo: {
        description: "图文标题",
        picInfo: [{ url: "https://example.com/1.jpg" }, { url: "https://example.com/2.jpg" }],
        bgmInfo: { name: "轻音乐/测试:1", bgmUrl: "https://example.com/bgm.mp3" },
      },
    },
  };
  const pres = createPresentation(feed);
  assert.equal(pres.bestVideoUrl, "");
  assert.equal(pres.coverUrl, "https://example.com/1.jpg");
  assert.equal(pres.picInfo.length, 2);
  assert.equal(pres.bgmUrl, "https://example.com/bgm.mp3");

  const zipFiles = extractFeedZipFiles(feed);
  assert.equal(zipFiles.length, 3);
  assert.equal(zipFiles[0].name, "01.jpg");
  assert.equal(zipFiles[1].name, "02.jpg");
  assert.equal(zipFiles[2].name, "轻音乐_测试_1.mp3");
});

// 6. sanitizeFilename & ensureFileExtension
test("sanitizeFilename strips illegal path chars and falls back cleanly", () => {
  assert.equal(sanitizeFilename('a/b\\c:d*e?f"g<h>i|j', 0, "mp4"), "a_b_c_d_e_f_g_h_i_j.mp4");
  assert.equal(sanitizeFilename("..hidden..", 0, ".jpg"), "hidden.jpg");
  assert.match(sanitizeFilename("", 1700000000, "zip"), /^\d{8}_\d{6}\.zip$/);
  assert.equal(ensureFileExtension("01", "https://x.com/img", "image/webp"), "01.webp");
});

// 7. crc32 & buildZip (and dump sample ZIP for Python zipfile verification)
test("crc32 matches standard vector and buildZip creates valid archive", () => {
  const vec = new TextEncoder().encode("123456789");
  assert.equal(crc32(vec), 0xcbf43926);

  const zipBytes = buildZip([
    { name: "info.json", data: new TextEncoder().encode('{"ok":true}') },
    { name: "中文文件.txt", data: new TextEncoder().encode("你好，视频号") },
  ]);
  assert.ok(zipBytes.length > 0);
  // Write temp zip for cross-check with Python's zipfile module
  const tmpZip = path.join(__dirname, "_test_output.zip");
  fs.writeFileSync(tmpZip, zipBytes);
});

// 8. Static validation of manifest.json, rules.json, and CSP compliance in popup.html
test("manifest.json is valid MV3 with required files and permissions", () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(rootDir, "manifest.json"), "utf8"));
  assert.equal(manifest.manifest_version, 3);
  assert.equal(manifest.background.type, "module");
  assert.ok(fs.existsSync(path.join(rootDir, manifest.background.service_worker)));
  assert.ok(fs.existsSync(path.join(rootDir, manifest.action.default_popup)));
  for (const iconPath of Object.values(manifest.icons)) {
    assert.ok(fs.existsSync(path.join(rootDir, iconPath)), `missing icon ${iconPath}`);
  }
  assert.ok(manifest.permissions.includes("declarativeNetRequestWithHostAccess"));
  assert.ok(manifest.permissions.includes("downloads"));
  assert.ok(manifest.permissions.includes("cookies"));
  assert.ok(!manifest.host_permissions.includes("<all_urls>"));
});

test("rules.json modifies Origin and Referer for both API endpoints", () => {
  const rules = JSON.parse(fs.readFileSync(path.join(rootDir, "rules.json"), "utf8"));
  assert.equal(rules.length, 2);
  const filters = rules.map((r) => r.condition.urlFilter);
  assert.ok(filters.some((f) => f.includes("yuanbao.tencent.com/api/weixin/get_parse_result")));
  assert.ok(filters.some((f) => f.includes("channels.weixin.qq.com/finder-preview/api/feed/get_feed_info")));
});

test("popup.html contains no inline scripts or inline event handlers", () => {
  const html = fs.readFileSync(path.join(rootDir, "popup.html"), "utf8");
  assert.ok(!/\son[a-z]+\s*=/i.test(html), "inline event handler found in popup.html");
  const scriptTags = [...html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)];
  assert.equal(scriptTags.length, 1);
  assert.match(scriptTags[0][1], /src="popup\.js"/);
  assert.equal(scriptTags[0][2].trim(), "");
});

console.log(`\nAll ${passed} tests passed.`);
