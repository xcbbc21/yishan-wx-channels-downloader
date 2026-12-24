import {
  extractShareTarget,
  generateRid,
  feedInfoResponseError,
  extractPreviewParams,
  createPresentation,
  FeedInfoUnavailableError,
} from "./lib/sph-api.js";

const YUANBAO_URL = "https://yuanbao.tencent.com/";
const PARSE_URL = "https://yuanbao.tencent.com/api/weixin/get_parse_result";
const FEED_INFO_URL = "https://channels.weixin.qq.com/finder-preview/api/feed/get_feed_info";
const DYNAMIC_REFERER_RULE_ID = 1001;
const HISTORY_STORAGE_KEY = "wx_sph_history";
const PENDING_INPUT_KEY = "wx_sph_pending_input";
const MAX_HISTORY_ITEMS = 15;
const CONTEXT_MENU_ID = "wx_sph_parse_link";

// 仅保留非浏览器禁改请求头；Origin / Referer 由 rules.json 和动态规则注入，
// Cookie 由 credentials: "include" 自动携带，无需手动读取或泄露。
const PARSE_HEADERS = {
  accept: "application/json, text/plain, */*",
  "accept-language": "zh-CN,zh;q=0.9,en;q=0.8",
  "content-type": "application/json",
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
};

const FEED_INFO_HEADERS = {
  Accept: "application/json, text/plain, */*",
  "Accept-Language": "zh-CN,zh;q=0.9,en;q=0.8",
  "Content-Type": "application/json",
};

const AUTH_COOKIE_NAMES = new Set([
  "hy_token",
  "hy_user",
  "hy_source",
  "p_skey",
  "skey",
]);

class ExtensionError extends Error {
  constructor(message, options = {}) {
    super(message);
    this.name = "ExtensionError";
    this.code = options.code || "REQUEST_FAILED";
    this.title = options.title || "解析失败";
    this.needLogin = Boolean(options.needLogin);
    this.details = options.details || null;
  }
}

async function checkYuanbaoSession() {
  try {
    const cookies = await chrome.cookies.getAll({ url: YUANBAO_URL });
    const hasAuthToken = cookies.some(
      (cookie) => AUTH_COOKIE_NAMES.has(cookie.name) && Boolean(cookie.value)
    );
    return {
      loggedIn: hasAuthToken,
      cookieCount: cookies.length,
      hasAuthToken,
    };
  } catch (err) {
    return {
      loggedIn: false,
      cookieCount: 0,
      hasAuthToken: false,
      error: err && err.message ? err.message : String(err),
    };
  }
}

async function updateFeedInfoRefererRule(exportId, generalToken) {
  const referer =
    `https://channels.weixin.qq.com/finder-preview/pages/feed` +
    `?entry_card_type=48&comment_scene=39&appid=0` +
    `&token=${encodeURIComponent(generalToken)}` +
    `&entry_scene=0&eid=${encodeURIComponent(exportId)}`;

  await chrome.declarativeNetRequest.updateDynamicRules({
    removeRuleIds: [DYNAMIC_REFERER_RULE_ID],
    addRules: [
      {
        id: DYNAMIC_REFERER_RULE_ID,
        priority: 2,
        action: {
          type: "modifyHeaders",
          requestHeaders: [
            {
              header: "Origin",
              operation: "set",
              value: "https://channels.weixin.qq.com",
            },
            {
              header: "Referer",
              operation: "set",
              value: referer,
            },
          ],
        },
        condition: {
          urlFilter: "||channels.weixin.qq.com/finder-preview/api/feed/get_feed_info",
          resourceTypes: ["xmlhttprequest"],
        },
      },
    ],
  });
}

async function parseShareUrl(shareUrl) {
  const payload = JSON.stringify({
    type: "video_channel_url",
    url: shareUrl,
    scene: 1,
  });

  let resp;
  try {
    resp = await fetch(PARSE_URL, {
      method: "POST",
      credentials: "include",
      headers: PARSE_HEADERS,
      body: payload,
    });
  } catch (err) {
    throw new ExtensionError(
      `无法连接腾讯元宝解析接口：${err && err.message ? err.message : "网络错误"}`,
      { title: "网络请求失败", code: "NETWORK_ERROR" }
    );
  }

  if (resp.status === 401 || resp.status === 403) {
    throw new ExtensionError(
      `腾讯元宝返回 HTTP ${resp.status}，请先登录腾讯元宝网页版后再重试。`,
      { title: "需要登录腾讯元宝", code: "YUANBAO_AUTH_REQUIRED", needLogin: true }
    );
  }

  if (!resp.ok) {
    throw new ExtensionError(`腾讯元宝解析接口返回 HTTP ${resp.status}`, {
      title: "元宝接口异常",
      code: "YUANBAO_HTTP_ERROR",
    });
  }

  let result;
  try {
    result = await resp.json();
  } catch (_) {
    throw new ExtensionError("腾讯元宝返回了无法解析的响应内容，请确认已登录腾讯元宝。", {
      title: "解析响应异常",
      code: "YUANBAO_INVALID_JSON",
      needLogin: true,
    });
  }

  const data = result && result.data;
  if (!data || !data.wx_export_id || !data.playable_url) {
    const codeText = result && result.code !== undefined ? `code=${result.code}` : "";
    const msgText = result && result.msg ? String(result.msg) : "";
    const detailText = [codeText, msgText].filter(Boolean).join(" ");
    const session = await checkYuanbaoSession();
    throw new ExtensionError(
      !session.loggedIn
        ? `尚未检测到腾讯元宝登录态${detailText ? `（${detailText}）` : ""}，请先打开并登录腾讯元宝网页版后重试。`
        : `元宝未返回有效的视频凭证${detailText ? `（${detailText}）` : ""}，可能是登录已过期或该链接暂不支持。`,
      {
        title: session.loggedIn ? "未获取到视频凭证" : "需要登录腾讯元宝",
        code: session.loggedIn ? "YUANBAO_NO_PLAYABLE_URL" : "YUANBAO_AUTH_REQUIRED",
        needLogin: true,
      }
    );
  }

  return data;
}

async function getFeedInfo(exportId, generalToken) {
  await updateFeedInfoRefererRule(exportId, generalToken);

  const rid = generateRid();
  const apiUrl =
    `${FEED_INFO_URL}?_rid=${rid}` +
    `&_pageUrl=https:%2F%2Fchannels.weixin.qq.com%2Ffinder-preview%2Fpages%2Ffeed`;
  const payload = JSON.stringify({
    baseReq: { generalToken },
    exportId,
  });

  let resp;
  try {
    resp = await fetch(apiUrl, {
      method: "POST",
      credentials: "omit",
      headers: FEED_INFO_HEADERS,
      body: payload,
    });
  } catch (err) {
    throw new ExtensionError(
      `无法连接微信视频号预览接口：${err && err.message ? err.message : "网络错误"}`,
      { title: "网络请求失败", code: "NETWORK_ERROR" }
    );
  }

  if (!resp.ok) {
    throw new ExtensionError(`微信视频号预览接口返回 HTTP ${resp.status}`, {
      title: "视频号接口异常",
      code: "FEED_INFO_HTTP_ERROR",
    });
  }

  let result;
  try {
    result = await resp.json();
  } catch (_) {
    throw new ExtensionError("微信视频号预览接口返回了无法解析的数据。", {
      title: "解析响应异常",
      code: "FEED_INFO_INVALID_JSON",
    });
  }

  const responseError = feedInfoResponseError(result);
  if (responseError) {
    if (responseError instanceof FeedInfoUnavailableError) {
      throw new ExtensionError(responseError.detail.content || responseError.message, {
        title: responseError.detail.title || "视频无法播放",
        code: responseError.code,
        details: responseError.detail,
      });
    }
    throw new ExtensionError(responseError.message, {
      title: "获取视频信息失败",
      code: "FEED_INFO_ERROR",
    });
  }

  return result;
}

async function saveHistoryEntry(target, feed) {
  try {
    const presentation = createPresentation(feed);
    const entryUrl = target.mode === "share" ? target.shareUrl : target.originalUrl;
    const desc = (presentation.feedInfo && presentation.feedInfo.description) || "";
    const author = (presentation.authorInfo && presentation.authorInfo.nickname) || "";
    const mediaType = presentation.bestVideoUrl
      ? "video"
      : presentation.picInfo.length > 0
      ? "picture"
      : "unknown";

    const stored = await chrome.storage.local.get([HISTORY_STORAGE_KEY]);
    const list = Array.isArray(stored[HISTORY_STORAGE_KEY]) ? stored[HISTORY_STORAGE_KEY] : [];
    const deduped = list.filter((item) => item && item.url !== entryUrl);
    const next = [
      {
        url: entryUrl,
        title: desc ? desc.slice(0, 80) : author || entryUrl,
        author,
        coverUrl: presentation.coverUrl || "",
        mediaType,
        parsedAt: Date.now(),
      },
      ...deduped,
    ].slice(0, MAX_HISTORY_ITEMS);

    await chrome.storage.local.set({ [HISTORY_STORAGE_KEY]: next });
  } catch (_) {
    // 历史记录失败不影响主流程
  }
}

async function handleFetchVideoProfile(rawInput) {
  const target = extractShareTarget(rawInput);
  if (!target) {
    throw new ExtensionError(
      "未识别到视频号分享链接。请粘贴包含 https://weixin.qq.com/sph/xxx 或 finder-preview 预览链接的文本。",
      { title: "链接格式不支持", code: "INVALID_URL" }
    );
  }

  let generalToken = "";
  let exportId = "";
  let parseMeta = null;

  if (target.mode === "direct_preview") {
    generalToken = target.generalToken;
    exportId = target.exportId;
  } else {
    const parseData = await parseShareUrl(target.shareUrl);
    const previewParams = extractPreviewParams(parseData.playable_url);
    generalToken = previewParams.generalToken;
    exportId = previewParams.exportId;
    parseMeta = {
      wxExportId: parseData.wx_export_id || "",
      author: parseData.author || "",
      desc: parseData.desc || "",
      coverUrl: parseData.cover_url || "",
    };

    if (!generalToken || !exportId) {
      throw new ExtensionError("元宝返回的预览地址缺少 token 或 eid 参数，暂无法继续获取视频信息。", {
        title: "解析结果不完整",
        code: "MISSING_PREVIEW_PARAMS",
      });
    }
  }

  const feed = await getFeedInfo(exportId, generalToken);
  await saveHistoryEntry(target, feed);

  return {
    ok: true,
    feed,
    target,
    parseMeta,
  };
}

async function handleDownloadUrl({ url, filename, saveAs }) {
  const targetUrl = String(url || "").trim();
  if (!targetUrl || !/^https?:\/\//i.test(targetUrl)) {
    throw new ExtensionError("无效的下载链接", { title: "下载失败", code: "INVALID_DOWNLOAD_URL" });
  }
  const downloadOptions = {
    url: targetUrl,
    conflictAction: "uniquify",
    saveAs: Boolean(saveAs),
  };
  if (filename) {
    // 防止路径穿越或非法前缀
    const safeName = String(filename)
      .replace(/[\\/:*?"<>|\u0000-\u001f]/g, "_")
      .replace(/^\.+/g, "")
      .trim();
    if (safeName) {
      downloadOptions.filename = safeName;
    }
  }
  const downloadId = await chrome.downloads.download(downloadOptions);
  return { ok: true, downloadId };
}

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (!message || typeof message.type !== "string") {
    return false;
  }

  (async () => {
    try {
      if (message.type === "CHECK_SESSION") {
        const session = await checkYuanbaoSession();
        sendResponse({ ok: true, session });
        return;
      }

      if (message.type === "FETCH_VIDEO_PROFILE") {
        const result = await handleFetchVideoProfile(message.input);
        sendResponse(result);
        return;
      }

      if (message.type === "DOWNLOAD_URL") {
        const result = await handleDownloadUrl(message);
        sendResponse(result);
        return;
      }

      sendResponse({ ok: false, error: { title: "未知操作", message: message.type } });
    } catch (err) {
      sendResponse({
        ok: false,
        error: {
          title: (err && err.title) || "操作失败",
          message: (err && err.message) || "发生未知错误",
          code: (err && err.code) || "UNKNOWN_ERROR",
          needLogin: Boolean(err && err.needLogin),
          details: (err && err.details) || null,
        },
      });
    }
  })();

  return true;
});

async function savePendingInput(text) {
  const value = String(text || "").trim();
  if (!value) return;
  try {
    if (chrome.storage && chrome.storage.session) {
      await chrome.storage.session.set({ [PENDING_INPUT_KEY]: value });
      return;
    }
  } catch (_) {
    // fallback to local
  }
  await chrome.storage.local.set({ [PENDING_INPUT_KEY]: value });
}

chrome.runtime.onInstalled.addListener(() => {
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({
      id: CONTEXT_MENU_ID,
      title: "一闪｜解析此视频号链接",
      contexts: ["link", "selection"],
    });
  });
});

chrome.contextMenus.onClicked.addListener(async (info) => {
  if (info.menuItemId !== CONTEXT_MENU_ID) return;
  const candidate = info.linkUrl || info.selectionText || "";
  if (!candidate) return;
  await savePendingInput(candidate);
  await chrome.tabs.create({
    url: chrome.runtime.getURL("popup.html?mode=tab&auto=1"),
  });
});
