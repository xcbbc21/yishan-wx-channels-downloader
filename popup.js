import {
  extractShareTarget,
  createPresentation,
  sanitizeFilename,
  extractFeedZipFiles,
  ensureFileExtension,
} from "./lib/sph-api.js";
import { buildZip } from "./lib/zip.js";

const YUANBAO_HOME_URL = "https://yuanbao.tencent.com/";
const HISTORY_STORAGE_KEY = "wx_sph_history";
const PENDING_INPUT_KEY = "wx_sph_pending_input";

const urlParams = new URLSearchParams(window.location.search);
const isTabMode = urlParams.get("mode") === "tab";
const shouldAutoParsePending = urlParams.get("auto") === "1";

if (isTabMode) {
  document.body.classList.add("mode-tab");
}

const els = {
  openTabBtn: document.getElementById("openTabBtn"),
  sessionDot: document.getElementById("sessionDot"),
  sessionText: document.getElementById("sessionText"),
  refreshSessionBtn: document.getElementById("refreshSessionBtn"),
  loginBtn: document.getElementById("loginBtn"),
  clipboardBanner: document.getElementById("clipboardBanner"),
  clipboardPreview: document.getElementById("clipboardPreview"),
  useClipboardBtn: document.getElementById("useClipboardBtn"),
  urlInput: document.getElementById("urlInput"),
  pasteParseBtn: document.getElementById("pasteParseBtn"),
  clearInputBtn: document.getElementById("clearInputBtn"),
  fetchBtn: document.getElementById("fetchBtn"),
  statusBar: document.getElementById("statusBar"),
  errorCard: document.getElementById("errorCard"),
  errorTitle: document.getElementById("errorTitle"),
  errorContent: document.getElementById("errorContent"),
  errorActions: document.getElementById("errorActions"),
  errorLoginBtn: document.getElementById("errorLoginBtn"),
  resultSection: document.getElementById("resultSection"),
  historyDetails: document.getElementById("historyDetails"),
  historyCount: document.getElementById("historyCount"),
  historyList: document.getElementById("historyList"),
  clearHistoryBtn: document.getElementById("clearHistoryBtn"),
};

const state = {
  busy: false,
  clipboardCandidate: "",
  currentFeed: null,
  currentPresentation: null,
  selectedVideoUrl: "",
};

function sendMessage(payload) {
  return new Promise((resolve, reject) => {
    chrome.runtime.sendMessage(payload, (response) => {
      if (chrome.runtime.lastError) {
        reject(new Error(chrome.runtime.lastError.message));
        return;
      }
      resolve(response);
    });
  });
}

function setBusy(busy) {
  state.busy = busy;
  els.fetchBtn.disabled = busy;
  els.pasteParseBtn.disabled = busy;
  els.useClipboardBtn.disabled = busy;
}

function showStatus(message, type = "") {
  if (!message) {
    els.statusBar.hidden = true;
    els.statusBar.textContent = "";
    els.statusBar.className = "status-bar";
    return;
  }
  els.statusBar.textContent = message;
  els.statusBar.className = type ? `status-bar ${type}` : "status-bar";
  els.statusBar.hidden = false;
}

function clearError() {
  els.errorCard.hidden = true;
  els.errorTitle.textContent = "";
  els.errorContent.textContent = "";
  els.errorActions.hidden = true;
}

function showError(error) {
  const title = (error && error.title) || "操作失败";
  const message = (error && error.message) || "发生未知错误";
  els.errorTitle.textContent = title;
  els.errorContent.textContent = message;
  els.errorActions.hidden = !(error && error.needLogin);
  els.errorCard.hidden = false;
}

function openYuanbaoLogin() {
  chrome.tabs.create({ url: YUANBAO_HOME_URL });
}

async function refreshSessionStatus() {
  els.sessionDot.className = "status-dot";
  els.sessionText.textContent = "正在检测腾讯元宝登录状态...";
  try {
    const resp = await sendMessage({ type: "CHECK_SESSION" });
    const session = resp && resp.session;
    if (session && session.loggedIn) {
      els.sessionDot.className = "status-dot ok";
      els.sessionText.textContent = "已连接腾讯元宝（自动复用登录态）";
      els.loginBtn.textContent = "打开元宝";
    } else {
      els.sessionDot.className = "status-dot warn";
      els.sessionText.textContent = "未检测到腾讯元宝登录态，请先登录";
      els.loginBtn.textContent = "去登录元宝";
    }
  } catch (_) {
    els.sessionDot.className = "status-dot warn";
    els.sessionText.textContent = "无法检测腾讯元宝登录状态";
  }
}

async function loadHistory() {
  try {
    const stored = await chrome.storage.local.get([HISTORY_STORAGE_KEY]);
    const items = Array.isArray(stored[HISTORY_STORAGE_KEY]) ? stored[HISTORY_STORAGE_KEY] : [];
    renderHistory(items);
  } catch (_) {
    renderHistory([]);
  }
}

function formatTime(ts) {
  if (!ts) return "";
  const d = new Date(Number(ts));
  if (Number.isNaN(d.getTime())) return "";
  const pad = (n) => String(n).padStart(2, "0");
  return `${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function renderHistory(items) {
  els.historyCount.textContent = String(items.length);
  els.historyList.innerHTML = "";

  if (items.length === 0) {
    const empty = document.createElement("div");
    empty.className = "history-empty";
    empty.textContent = "暂无解析记录";
    els.historyList.appendChild(empty);
    return;
  }

  for (const item of items) {
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "history-item";

    if (item.coverUrl) {
      const img = document.createElement("img");
      img.className = "history-thumb";
      img.src = item.coverUrl;
      img.alt = "";
      img.addEventListener("error", () => {
        img.style.visibility = "hidden";
      });
      btn.appendChild(img);
    }

    const meta = document.createElement("div");
    meta.className = "history-meta";

    const title = document.createElement("div");
    title.className = "history-title";
    title.textContent = item.title || item.url;
    meta.appendChild(title);

    const sub = document.createElement("div");
    sub.className = "history-sub";
    const typeLabel =
      item.mediaType === "video" ? "视频" : item.mediaType === "picture" ? "图集" : "未知";
    sub.textContent = [typeLabel, item.author, formatTime(item.parsedAt)].filter(Boolean).join(" · ");
    meta.appendChild(sub);

    btn.appendChild(meta);
    btn.addEventListener("click", () => {
      els.urlInput.value = item.url;
      els.clipboardBanner.hidden = true;
      fetchProfile(item.url);
    });

    els.historyList.appendChild(btn);
  }
}

async function fetchProfile(rawInput) {
  const input = String(rawInput !== undefined ? rawInput : els.urlInput.value).trim();
  if (state.busy) return;
  if (!input) {
    showError({
      title: "请输入分享链接",
      message: "请粘贴包含 https://weixin.qq.com/sph/xxx 的分享链接或整段微信文案。",
    });
    return;
  }

  setBusy(true);
  clearError();
  els.resultSection.hidden = true;
  els.resultSection.innerHTML = "";
  showStatus("正在解析视频号链接...");

  try {
    const resp = await sendMessage({ type: "FETCH_VIDEO_PROFILE", input });
    if (!resp || !resp.ok) {
      showStatus("");
      showError((resp && resp.error) || { title: "解析失败", message: "未收到有效响应" });
      return;
    }

    const presentation = createPresentation(resp.feed);
    state.currentFeed = resp.feed;
    state.currentPresentation = presentation;
    state.selectedVideoUrl = presentation.bestVideoUrl;

    showStatus("");
    renderResult(resp.feed, presentation);
    await Promise.all([loadHistory(), refreshSessionStatus()]);
  } catch (err) {
    showStatus("");
    showError({
      title: "解析失败",
      message: err && err.message ? err.message : "请求后台服务失败",
    });
  } finally {
    setBusy(false);
  }
}

async function triggerUrlDownload(url, filename) {
  if (!url) return;
  clearError();
  showStatus("已提交到 Chrome 下载管理器...", "success");
  try {
    const resp = await sendMessage({
      type: "DOWNLOAD_URL",
      url,
      filename,
      saveAs: false,
    });
    if (!resp || !resp.ok) {
      showStatus("");
      showError((resp && resp.error) || { title: "下载失败", message: "无法创建下载任务" });
      return;
    }
    showStatus(`已开始下载：${filename}`, "success");
  } catch (err) {
    showStatus("");
    showError({
      title: "下载失败",
      message: err && err.message ? err.message : "调用下载接口失败",
    });
  }
}

async function downloadFeedZip(feed, presentation) {
  if (state.busy) return;
  const files = extractFeedZipFiles(feed);
  if (files.length === 0) {
    showError({ title: "无可下载内容", message: "该动态中未包含图片或 BGM 下载地址。" });
    return;
  }

  setBusy(true);
  clearError();
  const entries = [
    {
      name: "info.json",
      data: new TextEncoder().encode(JSON.stringify(feed, null, 2)),
    },
  ];

  try {
    for (let i = 0; i < files.length; i += 1) {
      const file = files[i];
      showStatus(`正在打包图集 (${i + 1}/${files.length})：${file.name}...`);
      const response = await fetch(file.url);
      if (!response.ok) {
        throw new Error(`${file.name} 下载失败 (HTTP ${response.status})`);
      }
      const contentType = response.headers.get("Content-Type") || "";
      const data = new Uint8Array(await response.arrayBuffer());
      entries.push({
        name: ensureFileExtension(file.name, file.url, contentType),
        data,
      });
    }

    const zipBytes = buildZip(entries);
    const feedInfo = presentation.feedInfo || {};
    const filename = sanitizeFilename(feedInfo.description, feedInfo.createtime, "zip");
    const blob = new Blob([zipBytes], { type: "application/zip" });
    const blobUrl = URL.createObjectURL(blob);

    await chrome.downloads.download({
      url: blobUrl,
      filename,
      conflictAction: "uniquify",
    });

    setTimeout(() => URL.revokeObjectURL(blobUrl), 60000);
    showStatus(`图集 ZIP 已开始下载：${filename}`, "success");
  } catch (err) {
    showStatus("");
    showError({
      title: "图集打包下载失败",
      message: err && err.message ? err.message : "下载图片资源时出错",
    });
  } finally {
    setBusy(false);
  }
}

async function copyText(text, successMsg) {
  try {
    await navigator.clipboard.writeText(text);
    showStatus(successMsg, "success");
  } catch (_) {
    const area = document.createElement("textarea");
    area.value = text;
    area.style.cssText = "position:fixed;top:-9999px;left:-9999px;";
    document.body.appendChild(area);
    area.select();
    document.execCommand("copy");
    area.remove();
    showStatus(successMsg, "success");
  }
}

function renderResult(feed, presentation) {
  const { feedInfo, authorInfo, videoOptions, picInfo, coverUrl, bgmUrl, bgmName } = presentation;
  els.resultSection.innerHTML = "";

  const header = document.createElement("div");
  header.className = "result-header";
  const headerTitle = document.createElement("span");
  headerTitle.textContent = state.selectedVideoUrl
    ? "解析结果 · 视频"
    : picInfo.length > 0
    ? `解析结果 · 图集（${picInfo.length} 张）`
    : "解析结果";
  header.appendChild(headerTitle);
  els.resultSection.appendChild(header);

  const body = document.createElement("div");
  body.className = "result-body";

  if (feedInfo) {
    const layout = document.createElement("div");
    layout.className = "media-layout";

    // Preview column
    const preview = document.createElement("div");
    preview.className = "media-preview";
    let videoEl = null;

    if (state.selectedVideoUrl) {
      videoEl = document.createElement("video");
      videoEl.src = state.selectedVideoUrl;
      if (coverUrl) videoEl.poster = coverUrl;
      videoEl.controls = true;
      videoEl.preload = "metadata";
      preview.appendChild(videoEl);
    } else if (picInfo.length > 0) {
      const grid = document.createElement("div");
      grid.className = "picture-grid";
      picInfo.forEach((pic, index) => {
        const link = document.createElement("a");
        link.href = pic.url;
        link.target = "_blank";
        link.rel = "noreferrer";
        link.title = `查看原图 ${index + 1}`;
        const img = document.createElement("img");
        img.src = pic.url;
        img.alt = `图片 ${index + 1}`;
        img.loading = "lazy";
        link.appendChild(img);
        grid.appendChild(link);
      });
      preview.appendChild(grid);
    } else if (coverUrl) {
      const cover = document.createElement("img");
      cover.className = "cover-preview";
      cover.src = coverUrl;
      cover.alt = "封面";
      preview.appendChild(cover);
    }
    layout.appendChild(preview);

    // Meta & actions column
    const meta = document.createElement("div");
    meta.className = "media-meta";

    if (authorInfo) {
      const authorRow = document.createElement("div");
      authorRow.className = "author-row";
      if (authorInfo.headImgUrl) {
        const avatar = document.createElement("img");
        avatar.className = "author-avatar";
        avatar.src = authorInfo.headImgUrl;
        avatar.alt = "";
        avatar.addEventListener("error", () => {
          avatar.style.display = "none";
        });
        authorRow.appendChild(avatar);
      }
      const name = document.createElement("span");
      name.className = "author-name";
      name.textContent = authorInfo.nickname || "未知作者";
      authorRow.appendChild(name);

      if (authorInfo.authIconUrl) {
        const badge = document.createElement("img");
        badge.className = "author-badge";
        badge.src = authorInfo.authIconUrl;
        badge.alt = "";
        badge.addEventListener("error", () => {
          badge.style.display = "none";
        });
        authorRow.appendChild(badge);
      }
      meta.appendChild(authorRow);
    }

    if (feedInfo.description) {
      const desc = document.createElement("div");
      desc.className = "media-desc";
      desc.textContent = feedInfo.description;
      meta.appendChild(desc);
    }

    const statsItems = [];
    if (feedInfo.likeCountFmt) statsItems.push(`赞 ${feedInfo.likeCountFmt}`);
    if (feedInfo.favCountFmt) statsItems.push(`推荐 ${feedInfo.favCountFmt}`);
    if (feedInfo.forwardCountFmt) statsItems.push(`转发 ${feedInfo.forwardCountFmt}`);
    if (feedInfo.commentCountFmt) statsItems.push(`评论 ${feedInfo.commentCountFmt}`);
    if (picInfo.length > 0) statsItems.push(`图片 ${picInfo.length}`);
    if (bgmUrl) statsItems.push("含 BGM");

    if (statsItems.length > 0) {
      const statsRow = document.createElement("div");
      statsRow.className = "stats-row";
      statsItems.forEach((text) => {
        const span = document.createElement("span");
        span.textContent = text;
        statsRow.appendChild(span);
      });
      meta.appendChild(statsRow);
    }

    // Stream selector when multiple streams exist
    if (videoOptions.length > 1) {
      const selectorWrap = document.createElement("div");
      selectorWrap.className = "stream-selector";
      const label = document.createElement("label");
      label.textContent = "视频编码：";
      label.htmlFor = "streamSelect";
      const select = document.createElement("select");
      select.id = "streamSelect";
      videoOptions.forEach((opt) => {
        const optionEl = document.createElement("option");
        optionEl.value = opt.url;
        optionEl.textContent = opt.label;
        if (opt.url === state.selectedVideoUrl) {
          optionEl.selected = true;
        }
        select.appendChild(optionEl);
      });
      select.addEventListener("change", () => {
        state.selectedVideoUrl = select.value;
        if (videoEl) {
          videoEl.src = state.selectedVideoUrl;
        }
      });
      selectorWrap.appendChild(label);
      selectorWrap.appendChild(select);
      meta.appendChild(selectorWrap);
    }

    // Download buttons
    const actions = document.createElement("div");
    actions.className = "download-actions";

    if (state.selectedVideoUrl) {
      const dlVideoBtn = document.createElement("button");
      dlVideoBtn.type = "button";
      dlVideoBtn.className = "btn primary sm";
      dlVideoBtn.textContent = "下载视频 (MP4)";
      dlVideoBtn.addEventListener("click", () => {
        const filename = sanitizeFilename(feedInfo.description, feedInfo.createtime, "mp4");
        triggerUrlDownload(state.selectedVideoUrl, filename);
      });
      actions.appendChild(dlVideoBtn);

      const copyVideoBtn = document.createElement("button");
      copyVideoBtn.type = "button";
      copyVideoBtn.className = "btn secondary sm";
      copyVideoBtn.textContent = "复制视频直链";
      copyVideoBtn.addEventListener("click", () => {
        copyText(state.selectedVideoUrl, "已复制视频直链");
      });
      actions.appendChild(copyVideoBtn);
    } else if (picInfo.length > 0) {
      const dlZipBtn = document.createElement("button");
      dlZipBtn.type = "button";
      dlZipBtn.className = "btn primary sm";
      dlZipBtn.textContent = `打包下载图集 ZIP（${picInfo.length} 张）`;
      dlZipBtn.addEventListener("click", () => downloadFeedZip(feed, presentation));
      actions.appendChild(dlZipBtn);
    }

    if (coverUrl) {
      const dlCoverBtn = document.createElement("button");
      dlCoverBtn.type = "button";
      dlCoverBtn.className = "btn secondary sm";
      dlCoverBtn.textContent = "下载封面";
      dlCoverBtn.addEventListener("click", () => {
        const filename = sanitizeFilename(feedInfo.description, feedInfo.createtime, "jpg");
        triggerUrlDownload(coverUrl, filename);
      });
      actions.appendChild(dlCoverBtn);
    }

    if (bgmUrl) {
      const dlBgmBtn = document.createElement("button");
      dlBgmBtn.type = "button";
      dlBgmBtn.className = "btn secondary sm";
      dlBgmBtn.textContent = "下载 BGM";
      dlBgmBtn.addEventListener("click", () => {
        const filename = sanitizeFilename(bgmName || feedInfo.description || "bgm", feedInfo.createtime, "mp3");
        triggerUrlDownload(bgmUrl, filename);
      });
      actions.appendChild(dlBgmBtn);
    }

    meta.appendChild(actions);

    if (bgmUrl && bgmName) {
      const bgmNote = document.createElement("div");
      bgmNote.className = "bgm-note";
      bgmNote.textContent = `背景音乐：${bgmName}`;
      meta.appendChild(bgmNote);
    }

    layout.appendChild(meta);
    body.appendChild(layout);
  }

  els.resultSection.appendChild(body);

  // Collapsible raw JSON inspector
  const details = document.createElement("details");
  details.className = "raw-json-details";
  const summary = document.createElement("summary");
  summary.textContent = "查看原始响应 JSON";
  const pre = document.createElement("pre");
  pre.textContent = JSON.stringify(feed, null, 2);
  details.appendChild(summary);
  details.appendChild(pre);
  els.resultSection.appendChild(details);

  els.resultSection.hidden = false;
}

async function readPendingInput() {
  try {
    if (chrome.storage && chrome.storage.session) {
      const res = await chrome.storage.session.get([PENDING_INPUT_KEY]);
      if (res && res[PENDING_INPUT_KEY]) {
        await chrome.storage.session.remove([PENDING_INPUT_KEY]);
        return res[PENDING_INPUT_KEY];
      }
    }
  } catch (_) {
    // ignore
  }
  try {
    const res = await chrome.storage.local.get([PENDING_INPUT_KEY]);
    if (res && res[PENDING_INPUT_KEY]) {
      await chrome.storage.local.remove([PENDING_INPUT_KEY]);
      return res[PENDING_INPUT_KEY];
    }
  } catch (_) {
    // ignore
  }
  return "";
}

async function detectInitialInput() {
  // 1) 右键菜单传入的待解析链接
  if (shouldAutoParsePending) {
    const pending = await readPendingInput();
    if (pending) {
      els.urlInput.value = pending;
      await fetchProfile(pending);
      return;
    }
  }

  // 2) 当前激活标签页若本身就是视频号链接，自动填入输入框
  if (!isTabMode) {
    try {
      const [activeTab] = await chrome.tabs.query({ active: true, currentWindow: true });
      if (activeTab && activeTab.url && extractShareTarget(activeTab.url)) {
        els.urlInput.value = activeTab.url;
        return;
      }
    } catch (_) {
      // ignore
    }
  }

  // 3) 检测剪贴板中是否包含视频号分享链接（不强制覆盖，仅显示一键解析条）
  try {
    const clipText = await navigator.clipboard.readText();
    const target = extractShareTarget(clipText);
    if (target) {
      state.clipboardCandidate = target.mode === "share" ? target.shareUrl : target.originalUrl;
      els.clipboardPreview.textContent = state.clipboardCandidate;
      els.clipboardBanner.hidden = false;
    }
  } catch (_) {
    // 浏览器未授权或剪贴板非文本时静默忽略
  }
}

// Event bindings
els.openTabBtn.addEventListener("click", () => {
  chrome.tabs.create({ url: chrome.runtime.getURL("popup.html?mode=tab") });
});

els.refreshSessionBtn.addEventListener("click", () => {
  refreshSessionStatus();
});

els.loginBtn.addEventListener("click", openYuanbaoLogin);
els.errorLoginBtn.addEventListener("click", openYuanbaoLogin);

els.useClipboardBtn.addEventListener("click", () => {
  if (!state.clipboardCandidate) return;
  els.urlInput.value = state.clipboardCandidate;
  els.clipboardBanner.hidden = true;
  fetchProfile(state.clipboardCandidate);
});

els.pasteParseBtn.addEventListener("click", async () => {
  try {
    const text = await navigator.clipboard.readText();
    if (!text || !text.trim()) {
      showError({ title: "剪贴板为空", message: "请先在微信中复制视频号分享链接后再试。" });
      return;
    }
    els.urlInput.value = text.trim();
    els.clipboardBanner.hidden = true;
    await fetchProfile(text.trim());
  } catch (_) {
    showError({
      title: "无法读取剪贴板",
      message: "请直接按 Ctrl/Cmd + V 粘贴到输入框后点击「解析」。",
    });
  }
});

els.clearInputBtn.addEventListener("click", () => {
  els.urlInput.value = "";
  clearError();
  showStatus("");
  els.urlInput.focus();
});

els.fetchBtn.addEventListener("click", () => {
  els.clipboardBanner.hidden = true;
  fetchProfile(els.urlInput.value);
});

els.urlInput.addEventListener("keydown", (event) => {
  if (event.key === "Enter" && (event.metaKey || event.ctrlKey || !event.shiftKey)) {
    event.preventDefault();
    els.clipboardBanner.hidden = true;
    fetchProfile(els.urlInput.value);
  }
});

els.clearHistoryBtn.addEventListener("click", async (event) => {
  event.preventDefault();
  event.stopPropagation();
  await chrome.storage.local.remove([HISTORY_STORAGE_KEY]);
  renderHistory([]);
});

// Initialize
refreshSessionStatus();
loadHistory();
detectInitialInput();
