using System.Collections.ObjectModel;
using System.Diagnostics;
using System.IO;
using SphCore;

namespace YishanChannelsWin;

public sealed class DownloadQueueStore : IDisposable
{
    private readonly SphApiClient _apiClient = new();
    private readonly MediaDownloader _downloader = new();

    public AppSettings Settings { get; }
    public YuanbaoSessionManager SessionManager { get; }
    public ObservableCollection<DownloadTaskItem> Items { get; } = [];

    public Action? OnRequestShowWindow { get; set; }
    public Action<string, string, string?>? OnNotify { get; set; }

    public DownloadQueueStore(AppSettings settings, YuanbaoSessionManager sessionManager)
    {
        Settings = settings;
        SessionManager = sessionManager;
    }

    public void HandleIncomingTarget(ShareTarget target, bool fromClipboard)
    {
        var shouldAutoDownload = fromClipboard && Settings.AutoDownloadOnClipboard;

        var existing = Items.FirstOrDefault(i => i.Target.CanonicalUrl == target.CanonicalUrl);
        if (existing is not null)
        {
            if (existing.Status == DownloadItemStatus.Parsing)
            {
                if (!shouldAutoDownload) OnRequestShowWindow?.Invoke();
                return;
            }
            if (existing.Status == DownloadItemStatus.Ready)
            {
                MoveToTop(existing);
                if (shouldAutoDownload) StartPrimaryDownload(existing);
                else OnRequestShowWindow?.Invoke();
                return;
            }
        }

        var item = new DownloadTaskItem(target);
        Items.Insert(0, item);

        if (!shouldAutoDownload)
        {
            OnRequestShowWindow?.Invoke();
        }

        _ = ParseAsync(item, shouldAutoDownload);
    }

    public void SubmitManualInput(string? rawInput)
    {
        var trimmed = rawInput?.Trim();
        if (string.IsNullOrEmpty(trimmed)) return;

        var target = ShareTarget.Extract(trimmed);
        if (target is null)
        {
            var dummy = new ShareTarget(ShareTargetMode.Share, "invalid", trimmed, "", "", trimmed);
            var item = new DownloadTaskItem(dummy)
            {
                Status = DownloadItemStatus.Failed,
                ErrorTitle = "未识别到视频号链接",
                ErrorMessage = "仅支持微信视频号分享链接（如 https://weixin.qq.com/sph/xxx）或 finder-preview 预览链接。",
                NeedLogin = false,
            };
            Items.Insert(0, item);
            OnRequestShowWindow?.Invoke();
            return;
        }

        HandleIncomingTarget(target, fromClipboard: false);
    }

    public void RetryParse(DownloadTaskItem item)
    {
        item.CancelActiveTask();
        item.Status = DownloadItemStatus.Parsing;
        _ = ParseAsync(item, autoDownloadAfterParse: false);
    }

    private void MoveToTop(DownloadTaskItem item)
    {
        Items.Remove(item);
        Items.Insert(0, item);
    }

    private async Task ParseAsync(DownloadTaskItem item, bool autoDownloadAfterParse)
    {
        item.CancelActiveTask();
        var cts = new CancellationTokenSource();
        item.ActiveCts = cts;

        try
        {
            var cookie = await SessionManager.GetCookieHeaderAsync();
            var presentation = await _apiClient.FetchProfileAsync(item.Target, cookie, cts.Token);
            if (cts.IsCancellationRequested) return;

            item.Presentation = presentation;
            item.SelectedVideoUrl = presentation.GetPreferredVideoUrl(Settings.PreferredCodec);
            item.Status = DownloadItemStatus.Ready;
            await SessionManager.RefreshStatusAsync();

            if (autoDownloadAfterParse)
            {
                StartPrimaryDownload(item);
            }
        }
        catch (OperationCanceledException)
        {
            // 已取消
        }
        catch (SphException ex)
        {
            item.ErrorTitle = ex.Title;
            item.ErrorMessage = ex.Message;
            item.NeedLogin = ex.NeedLogin;
            item.Status = DownloadItemStatus.Failed;
            if (autoDownloadAfterParse) OnRequestShowWindow?.Invoke();
        }
        catch (Exception ex)
        {
            item.ErrorTitle = "解析失败";
            item.ErrorMessage = ex.Message;
            item.NeedLogin = false;
            item.Status = DownloadItemStatus.Failed;
            if (autoDownloadAfterParse) OnRequestShowWindow?.Invoke();
        }
    }

    public void StartPrimaryDownload(DownloadTaskItem item)
    {
        var p = item.Presentation;
        if (p is null)
        {
            RetryParse(item);
            return;
        }

        item.IsPlayingInline = false;
        Settings.EnsureDownloadDirectoryExists();

        if (p.IsVideo)
        {
            var url = !string.IsNullOrEmpty(item.SelectedVideoUrl)
                ? item.SelectedVideoUrl
                : p.GetPreferredVideoUrl(Settings.PreferredCodec);
            var filename = SphHelpers.SanitizeFilename(p.Description, p.CreateTime, "mp4");
            _ = DownloadSingleFileAsync(item, url, filename, "正在下载视频");
        }
        else if (p.IsPicturePost)
        {
            _ = DownloadPicturePostAsync(item, p);
        }
        else if (!string.IsNullOrEmpty(p.CoverUrl))
        {
            var filename = SphHelpers.SanitizeFilename(p.Description, p.CreateTime, "jpg");
            _ = DownloadSingleFileAsync(item, p.CoverUrl, filename, "正在下载封面");
        }
        else
        {
            item.ErrorTitle = "无可下载媒体";
            item.ErrorMessage = "未在解析结果中找到视频或图片链接。";
            item.NeedLogin = false;
            item.Status = DownloadItemStatus.Failed;
        }
    }

    private async Task DownloadSingleFileAsync(DownloadTaskItem item, string url, string filename, string label)
    {
        item.CancelActiveTask();
        var cts = new CancellationTokenSource();
        item.ActiveCts = cts;
        item.Progress = 0;
        item.ProgressText = $"{label} · 准备中...";
        item.Status = DownloadItemStatus.Downloading;

        try
        {
            var saved = await _downloader.DownloadFileAsync(
                url,
                Settings.DownloadDirectory,
                filename,
                (progress, done, total) =>
                {
                    System.Windows.Application.Current?.Dispatcher.BeginInvoke(() =>
                    {
                        item.Progress = progress * 100.0;
                        item.ProgressText = FormatProgress(label, progress, done, total);
                    });
                },
                cts.Token);

            item.SavedPath = saved;
            item.IsDirectoryResult = false;
            item.Status = DownloadItemStatus.Completed;
            Notify("下载完成", Path.GetFileName(saved), saved);
        }
        catch (OperationCanceledException)
        {
            if (item.Presentation is not null)
                item.Status = DownloadItemStatus.Ready;
        }
        catch (SphException ex)
        {
            item.ErrorTitle = ex.Title;
            item.ErrorMessage = ex.Message;
            item.NeedLogin = ex.NeedLogin;
            item.Status = DownloadItemStatus.Failed;
        }
        catch (Exception ex)
        {
            item.ErrorTitle = "下载失败";
            item.ErrorMessage = ex.Message;
            item.NeedLogin = false;
            item.Status = DownloadItemStatus.Failed;
        }
    }

    private async Task DownloadPicturePostAsync(DownloadTaskItem item, FeedPresentation p)
    {
        item.CancelActiveTask();
        var cts = new CancellationTokenSource();
        item.ActiveCts = cts;
        var mode = Settings.PictureSaveMode;
        var label = mode == PictureSaveMode.Zip ? "正在打包图集 ZIP" : "正在保存图集";
        item.Progress = 0;
        item.ProgressText = $"{label} · 准备中...";
        item.Status = DownloadItemStatus.Downloading;

        try
        {
            var saved = await _downloader.DownloadPicturePostAsync(
                p,
                Settings.DownloadDirectory,
                mode,
                (progress, done, total) =>
                {
                    System.Windows.Application.Current?.Dispatcher.BeginInvoke(() =>
                    {
                        item.Progress = progress * 100.0;
                        item.ProgressText = FormatProgress(label, progress, done, total);
                    });
                },
                cts.Token);

            item.SavedPath = saved;
            item.IsDirectoryResult = mode == PictureSaveMode.Folder;
            item.Status = DownloadItemStatus.Completed;
            Notify("图集下载完成", Path.GetFileName(saved), saved);
        }
        catch (OperationCanceledException)
        {
            item.Status = DownloadItemStatus.Ready;
        }
        catch (SphException ex)
        {
            item.ErrorTitle = ex.Title;
            item.ErrorMessage = ex.Message;
            item.NeedLogin = ex.NeedLogin;
            item.Status = DownloadItemStatus.Failed;
        }
        catch (Exception ex)
        {
            item.ErrorTitle = "图集下载失败";
            item.ErrorMessage = ex.Message;
            item.NeedLogin = false;
            item.Status = DownloadItemStatus.Failed;
        }
    }

    public void DownloadCover(DownloadTaskItem item)
    {
        var p = item.Presentation;
        if (p is null || string.IsNullOrEmpty(p.CoverUrl)) return;
        Settings.EnsureDownloadDirectoryExists();
        var filename = SphHelpers.SanitizeFilename(p.Description, p.CreateTime, "jpg");
        _ = DownloadAuxiliaryAsync(p.CoverUrl, filename, "封面已保存");
    }

    public void DownloadBgm(DownloadTaskItem item)
    {
        var p = item.Presentation;
        if (p is null || string.IsNullOrEmpty(p.BgmUrl)) return;
        Settings.EnsureDownloadDirectoryExists();
        var filename = SphHelpers.SanitizeFilename(
            string.IsNullOrEmpty(p.BgmName) ? p.Description : p.BgmName,
            p.CreateTime,
            "mp3");
        _ = DownloadAuxiliaryAsync(p.BgmUrl, filename, "BGM 已保存");
    }

    private async Task DownloadAuxiliaryAsync(string url, string filename, string title)
    {
        try
        {
            var saved = await _downloader.DownloadFileAsync(url, Settings.DownloadDirectory, filename);
            Notify(title, Path.GetFileName(saved), saved);
        }
        catch (Exception ex)
        {
            Notify("辅助文件下载失败", ex.Message, null);
        }
    }

    public void CancelDownload(DownloadTaskItem item)
    {
        item.CancelActiveTask();
        if (item.Presentation is not null)
            item.Status = DownloadItemStatus.Ready;
        else
            Remove(item);
    }

    public void Redownload(DownloadTaskItem item)
    {
        if (item.Presentation is not null)
        {
            item.Status = DownloadItemStatus.Ready;
            StartPrimaryDownload(item);
        }
        else
        {
            RetryParse(item);
        }
    }

    public void Remove(DownloadTaskItem item)
    {
        item.CancelActiveTask();
        Items.Remove(item);
    }

    public void ClearCompleted()
    {
        for (int i = Items.Count - 1; i >= 0; i--)
        {
            if (Items[i].Status == DownloadItemStatus.Completed)
                Items.RemoveAt(i);
        }
    }

    public static void RevealInExplorer(string path)
    {
        if (string.IsNullOrEmpty(path)) return;
        try
        {
            if (File.Exists(path) || Directory.Exists(path))
            {
                Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
            }
        }
        catch { /* ignore */ }
    }

    private void Notify(string title, string message, string? path)
    {
        if (!Settings.ShowNotifications) return;
        OnNotify?.Invoke(title, message, path);
    }

    private static string FormatProgress(string label, double progress, long done, long total)
    {
        if (total > 0)
        {
            var pct = (int)Math.Round(progress * 100);
            return $"{label} · {pct}% · {FormatBytes(done)} / {FormatBytes(total)}";
        }
        return done > 0 ? $"{label} · {FormatBytes(done)}" : $"{label} · 准备中...";
    }

    private static string FormatBytes(long bytes)
    {
        string[] units = ["B", "KB", "MB", "GB"];
        double val = bytes;
        int idx = 0;
        while (val >= 1024 && idx < units.Length - 1)
        {
            val /= 1024;
            idx++;
        }
        return idx == 0 ? $"{val:0} {units[idx]}" : $"{val:0.0} {units[idx]}";
    }

    public void Dispose()
    {
        foreach (var item in Items)
            item.CancelActiveTask();
        _apiClient.Dispose();
        _downloader.Dispose();
    }
}
