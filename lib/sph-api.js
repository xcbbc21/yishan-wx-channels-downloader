/**
 * 微信视频号分享链接解析与数据整理核心纯函数模块
 * 逻辑移植自 ltaoo/wx_channels_download (internal/workers/sph/worker.js & pkg/scraper/wxchannels/yuanbao.go)
 */

const SPH_SHARE_URL_RE = /https?:\/\/weixin\.qq\.com\/sph\/([A-Za-z0-9_-]+)/i;
const FINDER_PREVIEW_SPH_RE = /https?:\/\/channels\.weixin\.qq\.com\/finder-preview\/pages\/sph[^\s"'<>)]*/i;
const FINDER_PREVIEW_FEED_RE = /https?:\/\/channels\.weixin\.qq\.com\/finder-preview\/pages\/feed[^\s"'<>)]*/i;

/**
 * 从用户输入（可能是整段微信分享文案或纯链接）中提取支持的视频号目标。
 * @param {string} rawInput
 * @returns {
 *   | { mode: "share", shareUrl: string, id: string, originalUrl: string }
 *   | { mode: "direct_preview", generalToken: string, exportId: string, originalUrl: string }
 *   | null
 * }
 */
export function extractShareTarget(rawInput) {
  const text = String(rawInput || "").trim();
  if (!text) return null;

  // 1) 标准短链接 https://weixin.qq.com/sph/<id>
  const sphMatch = text.match(SPH_SHARE_URL_RE);
  if (sphMatch && sphMatch[1]) {
    const id = sphMatch[1];
    return {
      mode: "share",
      id,
      shareUrl: `https://weixin.qq.com/sph/${id}`,
      originalUrl: sphMatch[0],
    };
  }

  // 2) finder-preview/pages/sph?id=<id>
  const previewSphMatch = text.match(FINDER_PREVIEW_SPH_RE);
  if (previewSphMatch) {
    try {
      const parsed = new URL(previewSphMatch[0]);
      const id = (parsed.searchParams.get("id") || "").trim();
      if (id) {
        return {
          mode: "share",
          id,
          shareUrl: `https://weixin.qq.com/sph/${id}`,
          originalUrl: previewSphMatch[0],
        };
      }
    } catch (_) {
      // ignore invalid URL
    }
  }

  // 3) 已包含 token 和 eid 的预览页链接，可直接跳过元宝步骤
  const previewFeedMatch = text.match(FINDER_PREVIEW_FEED_RE);
  if (previewFeedMatch) {
    try {
      const parsed = new URL(previewFeedMatch[0]);
      const generalToken = (parsed.searchParams.get("token") || "").trim();
      const exportId = (parsed.searchParams.get("eid") || "").trim();
      if (generalToken && exportId) {
        return {
          mode: "direct_preview",
          generalToken,
          exportId,
          originalUrl: previewFeedMatch[0],
        };
      }
    } catch (_) {
      // ignore invalid URL
    }
  }

  return null;
}

/**
 * 生成 get_feed_info 请求所需的 _rid 参数
 * @returns {string}
 */
export function generateRid() {
  const timestampHex = Math.floor(Date.now() / 1000).toString(16);
  let randomHex = "";
  const chars = "0123456789abcdef";
  for (let i = 0; i < 8; i += 1) {
    randomHex += chars[Math.floor(Math.random() * 16)];
  }
  return `${timestampHex}-${randomHex}`;
}

export function decodeHtmlEntities(value) {
  const namedEntities = {
    amp: "&",
    apos: "'",
    gt: ">",
    lt: "<",
    nbsp: " ",
    quot: '"',
  };
  return String(value || "").replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (match, entity) => {
    const normalized = entity.toLowerCase();
    let codePoint = null;
    if (normalized.startsWith("#x")) {
      codePoint = Number.parseInt(normalized.slice(2), 16);
    } else if (normalized.startsWith("#")) {
      codePoint = Number.parseInt(normalized.slice(1), 10);
    }
    if (codePoint !== null) {
      return codePoint >= 0 && codePoint <= 0x10ffff
        ? String.fromCodePoint(codePoint)
        : match;
    }
    return namedEntities[normalized] || match;
  });
}

export function plainTextFromHtml(value) {
  const withoutTags = String(value || "")
    .replace(/<br\s*\/?>/gi, " ")
    .replace(/<[^>]*>/g, "");
  return decodeHtmlEntities(withoutTags).replace(/\s+/g, " ").trim();
}

export class FeedInfoUnavailableError extends Error {
  constructor(detail) {
    const title = plainTextFromHtml(detail && detail.title) || "视频无法播放";
    const content = plainTextFromHtml(detail && detail.content);
    super(content ? `${title}: ${content}` : title);
    this.name = "FeedInfoUnavailableError";
    this.code = "FEED_INFO_UNAVAILABLE";
    this.status = 422;
    this.detail = {
      type: Number(detail && detail.type) || 0,
      title,
      content,
    };
  }
}

export function feedInfoResponseError(result) {
  if (!result || typeof result !== "object") {
    return new Error("getFeedInfo: 无效的响应数据");
  }

  const errCode = Number(result.errCode) || 0;
  if (errCode !== 0) {
    const message = plainTextFromHtml(result.errMsg);
    return new Error(
      message
        ? `getFeedInfo: errCode ${errCode}: ${message}`
        : `getFeedInfo: errCode ${errCode}`
    );
  }

  const detail = result.data && result.data.errMsg;
  if (!detail || typeof detail !== "object") {
    return null;
  }
  const hasError =
    Number(detail.type) !== 0 ||
    plainTextFromHtml(detail.title) !== "" ||
    plainTextFromHtml(detail.content) !== "";
  return hasError ? new FeedInfoUnavailableError(detail) : null;
}

/**
 * 从元宝返回的 playable_url 中解析 token 和 eid
 * @param {string} playableUrl
 * @returns {{ generalToken: string, exportId: string }}
 */
export function extractPreviewParams(playableUrl) {
  let generalToken = "";
  let exportId = "";
  try {
    const parsed = new URL(String(playableUrl || ""));
    generalToken = parsed.searchParams.get("token") || "";
    exportId = parsed.searchParams.get("eid") || "";
  } catch (_) {
    // ignore parse error
  }
  return { generalToken, exportId };
}

export function sharedFeedData(feed) {
  if (feed && feed.data && feed.data.feedInfo) return feed.data;
  if (feed && feed.data && feed.data.data && feed.data.data.feedInfo) return feed.data.data;
  if (feed && feed.feedInfo) return feed;
  return {};
}

/**
 * 将原始 get_feed_info 响应转化为 UI 易用的展示模型
 * @param {object} feed
 */
export function createPresentation(feed) {
  const data = sharedFeedData(feed);
  const feedInfo = data && data.feedInfo ? data.feedInfo : null;
  const authorInfo = data && data.authorInfo ? data.authorInfo : null;
  if (!feedInfo) {
    return {
      feedInfo: null,
      authorInfo: null,
      h264Url: "",
      h265Url: "",
      fallbackVideoUrl: "",
      bestVideoUrl: "",
      videoOptions: [],
      picInfo: [],
      coverUrl: "",
      bgmUrl: "",
      bgmName: "",
    };
  }

  const h264Url = String((feedInfo.h264VideoInfo && feedInfo.h264VideoInfo.videoUrl) || "").trim();
  const h265Url = String((feedInfo.h265VideoInfo && feedInfo.h265VideoInfo.videoUrl) || "").trim();
  const fallbackVideoUrl = String(feedInfo.videoUrl || "").trim();

  const videoOptions = [];
  const seenUrls = new Set();
  const addOption = (key, label, url) => {
    if (!url || seenUrls.has(url)) return;
    seenUrls.add(url);
    videoOptions.push({ key, label, url });
  };
  addOption("h264", "H.264 推荐（兼容性好）", h264Url);
  addOption("h265", "H.265 高效（体积更小）", h265Url);
  addOption("default", "默认流", fallbackVideoUrl);

  const bestVideoUrl = h264Url || h265Url || fallbackVideoUrl || "";
  const picInfo = Array.isArray(feedInfo.picInfo)
    ? feedInfo.picInfo.filter((item) => item && typeof item.url === "string" && item.url.trim())
    : [];
  const coverUrl = String(feedInfo.coverUrl || (picInfo[0] && picInfo[0].url) || "").trim();
  const bgmInfo = feedInfo.bgmInfo || {};
  const bgmUrl = String(bgmInfo.bgmUrl || bgmInfo.mediaStreamingUrl || "").trim();
  const bgmName = String(bgmInfo.name || "").trim();

  return {
    feedInfo,
    authorInfo,
    h264Url,
    h265Url,
    fallbackVideoUrl,
    bestVideoUrl,
    videoOptions,
    picInfo,
    coverUrl,
    bgmUrl,
    bgmName,
  };
}

export function sanitizeZipEntryName(name) {
  return String(name || "")
    .replace(/[\\/:*?"<>|\u0000-\u001f]/g, "_")
    .replace(/\s+/g, " ")
    .replace(/\.+$/g, "")
    .trim();
}

/**
 * 生成安全的下载文件名（不含路径分隔符、相对路径及控制字符）
 * @param {string} description
 * @param {number|string} createtime
 * @param {string} extension 如 "mp4" / "jpg" / "zip" / "mp3"
 * @returns {string}
 */
export function sanitizeFilename(description, createtime, extension = "mp4") {
  const cleanExt = String(extension || "mp4").replace(/^\.+/, "").toLowerCase() || "bin";
  const suffix = "." + cleanExt;

  let base = "";
  if (description) {
    base = sanitizeZipEntryName(description).slice(0, 160);
    // Avoid reserved Windows names or leading dots
    base = base.replace(/^\.+/, "").trim();
  }
  if (!base && createtime) {
    const date = new Date(Number(createtime) * 1000);
    if (!Number.isNaN(date.getTime())) {
      const pad = (value) => String(value).padStart(2, "0");
      base = `${date.getFullYear()}${pad(date.getMonth() + 1)}${pad(date.getDate())}_${pad(date.getHours())}${pad(date.getMinutes())}${pad(date.getSeconds())}`;
    }
  }
  if (!base) {
    base = "channels_media";
  }
  return base + suffix;
}

export function extensionFromContentType(contentType) {
  const value = String(contentType || "").split(";")[0].trim().toLowerCase();
  const map = {
    "image/jpeg": ".jpg",
    "image/png": ".png",
    "image/webp": ".webp",
    "image/gif": ".gif",
    "audio/mpeg": ".mp3",
    "audio/mp4": ".m4a",
    "audio/aac": ".aac",
    "video/mp4": ".mp4",
    "application/json": ".json",
  };
  return map[value] || "";
}

export function extensionFromURL(rawURL) {
  try {
    const ext = new URL(rawURL).pathname.match(/\.[a-z0-9]{2,5}$/i);
    return ext ? ext[0].toLowerCase() : "";
  } catch (_) {
    return "";
  }
}

export function ensureFileExtension(name, url, contentType) {
  const cleanName = sanitizeZipEntryName(name) || "file";
  if (/\.[a-z0-9]{2,5}$/i.test(cleanName)) {
    return cleanName;
  }
  const ext = extensionFromContentType(contentType) || extensionFromURL(url) || ".bin";
  return cleanName + ext;
}

/**
 * 提取图集 ZIP 打包所需的图片与 BGM 文件列表
 * @param {object} feed
 * @returns {Array<{ url: string, name: string, kind: "image"|"bgm" }>}
 */
export function extractFeedZipFiles(feed) {
  const data = sharedFeedData(feed);
  const feedInfo = data && data.feedInfo ? data.feedInfo : {};
  const files = [];

  const picInfo = Array.isArray(feedInfo.picInfo) ? feedInfo.picInfo : [];
  picInfo.forEach((pic) => {
    const url = pic && typeof pic.url === "string" ? pic.url.trim() : "";
    if (!url) return;
    const index = files.filter((item) => item.kind === "image").length + 1;
    files.push({
      url,
      name: `${String(index).padStart(2, "0")}.jpg`,
      kind: "image",
    });
  });

  const bgmInfo = feedInfo.bgmInfo || {};
  const bgmUrl = String(bgmInfo.bgmUrl || bgmInfo.mediaStreamingUrl || "").trim();
  if (bgmUrl) {
    const bgmName = sanitizeZipEntryName(bgmInfo.name || "bgm").replace(/\.[a-z0-9]{2,5}$/i, "");
    files.push({
      url: bgmUrl,
      name: (bgmName || "bgm") + ".mp3",
      kind: "bgm",
    });
  }

  return files;
}
