# 一闪｜微信视频号下载助手

基于 [ltaoo/wx_channels_download](https://github.com/ltaoo/wx_channels_download) 的分享链接解析链路改造成的**纯本地、零后端、免代理、免根证书** Chrome/Edge（Manifest V3）浏览器插件。

无需安装 Go 程序、无需管理员权限、无需配置 Cloudflare Worker 或手动抓取 Cookie。

---

## 安装方法

### 方式一：下载 Release 安装包（推荐）

1. 前往 [Releases 页面](https://github.com/xcbbc21/yishan-wx-channels-downloader/releases) 下载最新版 `yishan-wx-channels-downloader-v1.0.0.zip` 并解压到本地目录。
2. 打开 Chrome（或 Edge）浏览器，地址栏访问：
   - Chrome：`chrome://extensions/`
   - Edge：`edge://extensions/`
3. 打开右上角的 **「开发者模式」**。
4. 点击 **「加载已解压的扩展程序」**，选择刚刚解压出来的文件夹。
5. 建议将「一闪｜微信视频号下载助手」图标固定到浏览器工具栏，方便随时打开。

### 方式二：克隆源码加载

```bash
git clone https://github.com/xcbbc21/yishan-wx-channels-downloader.git
```

然后在 `chrome://extensions/`（或 `edge://extensions/`）中开启 **「开发者模式」** → **「加载已解压的扩展程序」**，选择克隆下来的仓库目录即可。

---

## 首次使用

1. 点击插件图标，若顶部状态条显示「未检测到腾讯元宝登录态」，点击 **「去登录元宝」** 打开 [腾讯元宝网页版](https://yuanbao.tencent.com/) 并登录一次。
2. 回到插件点击「刷新」，状态变为绿色 **「已连接腾讯元宝（自动复用登录态）」** 即可开始使用。
   - 插件仅通过浏览器原生 `credentials: "include"` 自动携带登录态请求解析接口，不会读取、上传或保存你的明文 Cookie。

---

## 使用步骤

1. 在手机微信或电脑微信中打开目标视频号动态，点击「转发 / 分享」→ **「复制链接」**。
2. 点击工具栏中的 **「一闪｜微信视频号下载助手」**：
   - 若剪贴板里已有视频号链接，顶部会自动出现 **「检测到剪贴板中的视频号链接 → 立即解析」** 快捷条；
   - 也可以点击 **「粘贴并解析」**，或直接把微信复制的整段带标题文案粘贴到输入框后按回车。
   - 在网页中遇到视频号链接或选中链接文本时，也可右键选择 **「一闪｜解析此视频号链接」** 自动在新标签页打开并解析。
3. 解析完成后：
   - **视频动态**：支持页内预览播放、切换 H.264 / H.265 流、一键调用 Chrome 原生下载器保存 MP4、下载封面或复制视频直链；
   - **图文动态**：支持预览全部图片，一键打包下载为 ZIP（含图片、可选 BGM 及 `info.json`），也可单独下载 BGM 或封面。
4. 插件会自动在本地记录最近 15 条解析历史，点击即可重新查看（可随时「清空历史」）。

### 支持的链接格式

- `https://weixin.qq.com/sph/xxxxxxxx`（标准分享短链，支持混在整段分享文案中）
- `https://channels.weixin.qq.com/finder-preview/pages/sph?id=xxxxxxxx`
- `https://channels.weixin.qq.com/finder-preview/pages/feed?...token=...&eid=...`（已带预览参数时可直接跳过元宝接口）

---

## 权限说明

- `cookies`：仅用于检查 `yuanbao.tencent.com` 是否存在登录态以给出提示（不读取并输出明文 Cookie 值）。
- `declarativeNetRequestWithHostAccess`：仅为解析 API 请求补齐浏览器限制手动设置的 `Origin` / `Referer` 请求头。
- `downloads`：调用 Chrome 原生下载管理器下载视频、封面、BGM 和图集 ZIP。
- `storage`：在本地保存最近 15 条解析历史和右键菜单传入的临时链接。
- `contextMenus`：提供右键菜单「一闪｜解析此视频号链接」。
- `clipboardRead`：用于打开弹窗时自动识别剪贴板链接及「粘贴并解析」按钮。

---

## 已知限制与免责声明

- 本插件仅支持通过分享链接解析单条视频或图集，不支持原版 Go 客户端代理模式的「微信客户端内边刷边下」「主页批量下载」「直播流录制」等功能。
- 依赖腾讯元宝与微信视频号预览接口，**仅限个人学习、自用与合法备份**，请勿大量高频请求或对外分发服务，并遵守平台规则与版权法规。
- 如接口返回异常，请先确认 [腾讯元宝网页版](https://yuanbao.tencent.com/) 登录是否过期；若微信或元宝调整接口协议，插件需同步更新规则。

---

## 致谢与协议

- 解析思路与协议逻辑源自开源项目 [ltaoo/wx_channels_download](https://github.com/ltaoo/wx_channels_download)。
- 本项目沿用上游 **MIT License + Commons Clause License Condition v1.0**（详见 [LICENSE](./LICENSE)），仅供开源学习与非商业个人使用，禁止出售。
