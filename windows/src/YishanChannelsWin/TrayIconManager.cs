using System.Diagnostics;
using System.Drawing;
using System.Windows.Forms;
using SphCore;

namespace YishanChannelsWin;

public sealed class TrayIconManager : IDisposable
{
    private readonly NotifyIcon _notifyIcon;
    private readonly ContextMenuStrip _menu;
    private readonly AppSettings _settings;
    private readonly YuanbaoSessionManager _sessionManager;
    private readonly DownloadQueueStore _store;
    private readonly Action _showWindow;
    private readonly Action _exitApp;
    private string? _lastNotifiedPath;

    public TrayIconManager(
        AppSettings settings,
        YuanbaoSessionManager sessionManager,
        DownloadQueueStore store,
        Action showWindow,
        Action exitApp)
    {
        _settings = settings;
        _sessionManager = sessionManager;
        _store = store;
        _showWindow = showWindow;
        _exitApp = exitApp;

        _menu = new ContextMenuStrip();
        _menu.Opening += (_, _) => RebuildMenu();

        _notifyIcon = new NotifyIcon
        {
            Text = "一闪｜微信视频号下载助手",
            Icon = LoadEmbeddedIcon(),
            ContextMenuStrip = _menu,
            Visible = true,
        };
        _notifyIcon.DoubleClick += (_, _) => _showWindow();
        _notifyIcon.BalloonTipClicked += (_, _) =>
        {
            if (!string.IsNullOrEmpty(_lastNotifiedPath))
                DownloadQueueStore.RevealInExplorer(_lastNotifiedPath);
        };
    }

    private static Icon LoadEmbeddedIcon()
    {
        try
        {
            var info = System.Windows.Application.GetResourceStream(new Uri("pack://application:,,,/Assets/AppIcon.ico"));
            if (info?.Stream is not null)
            {
                using var stream = info.Stream;
                return new Icon(stream);
            }
        }
        catch { /* fallback */ }
        return SystemIcons.Application;
    }

    public void ShowBalloon(string title, string message, string? savedPath)
    {
        _lastNotifiedPath = savedPath;
        _notifyIcon.ShowBalloonTip(3500, title, message, ToolTipIcon.Info);
    }

    private void RebuildMenu()
    {
        _menu.Items.Clear();

        var header = new ToolStripMenuItem("一闪｜微信视频号下载助手") { Enabled = false };
        _menu.Items.Add(header);

        var statusText = _sessionManager.IsLoggedIn ? "● 已连接腾讯元宝" : "● 未登录腾讯元宝（需登录一次）";
        _menu.Items.Add(new ToolStripMenuItem(statusText) { Enabled = false });
        _menu.Items.Add(new ToolStripSeparator());

        _menu.Items.Add("打开预览与下载窗口", null, (_, _) => _showWindow());
        _menu.Items.Add("立即解析当前剪贴板", null, (_, _) =>
        {
            var text = ClipboardWatcher.TryReadCurrentText();
            if (!string.IsNullOrWhiteSpace(text))
                _store.SubmitManualInput(text);
            else
                _showWindow();
        });

        _menu.Items.Add(new ToolStripSeparator());

        var monitorItem = new ToolStripMenuItem("监听剪贴板（仅微信视频号）")
        {
            Checked = _settings.ClipboardMonitoringEnabled,
        };
        monitorItem.Click += (_, _) => _settings.ClipboardMonitoringEnabled = !_settings.ClipboardMonitoringEnabled;
        _menu.Items.Add(monitorItem);

        var previewMode = new ToolStripMenuItem("默认：弹出预览卡片，手动点下载")
        {
            Checked = !_settings.AutoDownloadOnClipboard,
        };
        previewMode.Click += (_, _) => _settings.AutoDownloadOnClipboard = false;
        _menu.Items.Add(previewMode);

        var autoMode = new ToolStripMenuItem("自动模式：捕捉到链接后自动下载")
        {
            Checked = _settings.AutoDownloadOnClipboard,
        };
        autoMode.Click += (_, _) => _settings.AutoDownloadOnClipboard = true;
        _menu.Items.Add(autoMode);

        _menu.Items.Add(new ToolStripSeparator());

        _menu.Items.Add(_sessionManager.IsLoggedIn ? "管理腾讯元宝登录..." : "登录腾讯元宝...", null, (_, _) =>
        {
            _sessionManager.OpenLoginWindow();
        });
        _menu.Items.Add("刷新元宝登录态", null, (_, _) => _ = _sessionManager.RefreshStatusAsync());

        _menu.Items.Add(new ToolStripSeparator());

        _menu.Items.Add("打开下载文件夹", null, (_, _) =>
        {
            _settings.EnsureDownloadDirectoryExists();
            try
            {
                Process.Start(new ProcessStartInfo("explorer.exe", $"\"{_settings.DownloadDirectory}\"") { UseShellExecute = true });
            }
            catch { /* ignore */ }
        });
        _menu.Items.Add("更改下载文件夹...", null, (_, _) =>
        {
            using var dialog = new FolderBrowserDialog
            {
                Description = "选择视频号默认保存目录",
                SelectedPath = _settings.DownloadDirectory,
                ShowNewFolderButton = true,
            };
            if (dialog.ShowDialog() == DialogResult.OK && !string.IsNullOrWhiteSpace(dialog.SelectedPath))
            {
                _settings.DownloadDirectory = dialog.SelectedPath;
            }
        });

        var codecMenu = new ToolStripMenuItem("视频编码偏好");
        var h264Item = new ToolStripMenuItem("H.264 推荐（兼容性好）") { Checked = _settings.PreferredCodec == VideoCodecPreference.H264 };
        h264Item.Click += (_, _) => _settings.PreferredCodec = VideoCodecPreference.H264;
        var h265Item = new ToolStripMenuItem("H.265 高效（体积更小）") { Checked = _settings.PreferredCodec == VideoCodecPreference.H265 };
        h265Item.Click += (_, _) => _settings.PreferredCodec = VideoCodecPreference.H265;
        codecMenu.DropDownItems.Add(h264Item);
        codecMenu.DropDownItems.Add(h265Item);
        _menu.Items.Add(codecMenu);

        var picMenu = new ToolStripMenuItem("图集保存方式");
        var folderItem = new ToolStripMenuItem("按文件夹保存") { Checked = _settings.PictureSaveMode == PictureSaveMode.Folder };
        folderItem.Click += (_, _) => _settings.PictureSaveMode = PictureSaveMode.Folder;
        var zipItem = new ToolStripMenuItem("打包为 ZIP") { Checked = _settings.PictureSaveMode == PictureSaveMode.Zip };
        zipItem.Click += (_, _) => _settings.PictureSaveMode = PictureSaveMode.Zip;
        picMenu.DropDownItems.Add(folderItem);
        picMenu.DropDownItems.Add(zipItem);
        _menu.Items.Add(picMenu);

        var notifyItem = new ToolStripMenuItem("下载完成系统通知")
        {
            Checked = _settings.ShowNotifications,
        };
        notifyItem.Click += (_, _) => _settings.ShowNotifications = !_settings.ShowNotifications;
        _menu.Items.Add(notifyItem);

        _menu.Items.Add(new ToolStripSeparator());
        _menu.Items.Add("退出 一闪｜微信视频号下载助手", null, (_, _) => _exitApp());
    }

    public void Dispose()
    {
        _notifyIcon.Visible = false;
        _notifyIcon.Dispose();
        _menu.Dispose();
    }
}
