using System.ComponentModel;
using System.IO;
using System.Runtime.CompilerServices;
using System.Text.Json;
using SphCore;

namespace YishanChannelsWin;

public sealed class AppSettings : INotifyPropertyChanged
{
    private static readonly string SettingsPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "YishanWxChannels",
        "settings.json");

    private bool _clipboardMonitoringEnabled = true;
    private bool _autoDownloadOnClipboard = false; // 默认弹出预览卡片，手动点下载
    private VideoCodecPreference _preferredCodec = VideoCodecPreference.H264;
    private PictureSaveMode _pictureSaveMode = PictureSaveMode.Folder;
    private string _downloadDirectory = GetDefaultDownloadDirectory();
    private bool _showNotifications = true;

    public event PropertyChangedEventHandler? PropertyChanged;

    public bool ClipboardMonitoringEnabled
    {
        get => _clipboardMonitoringEnabled;
        set { if (SetField(ref _clipboardMonitoringEnabled, value)) Save(); }
    }

    public bool AutoDownloadOnClipboard
    {
        get => _autoDownloadOnClipboard;
        set { if (SetField(ref _autoDownloadOnClipboard, value)) Save(); }
    }

    public VideoCodecPreference PreferredCodec
    {
        get => _preferredCodec;
        set { if (SetField(ref _preferredCodec, value)) Save(); }
    }

    public PictureSaveMode PictureSaveMode
    {
        get => _pictureSaveMode;
        set { if (SetField(ref _pictureSaveMode, value)) Save(); }
    }

    public string DownloadDirectory
    {
        get => _downloadDirectory;
        set { if (SetField(ref _downloadDirectory, value)) Save(); }
    }

    public bool ShowNotifications
    {
        get => _showNotifications;
        set { if (SetField(ref _showNotifications, value)) Save(); }
    }

    public void EnsureDownloadDirectoryExists()
    {
        Directory.CreateDirectory(DownloadDirectory);
    }

    public static string GetDefaultDownloadDirectory()
    {
        var userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        return Path.Combine(userProfile, "Downloads", "一闪视频号");
    }

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(SettingsPath))
            {
                var json = File.ReadAllText(SettingsPath);
                var dto = JsonSerializer.Deserialize<SettingsDto>(json);
                if (dto is not null)
                {
                    return new AppSettings
                    {
                        _clipboardMonitoringEnabled = dto.ClipboardMonitoringEnabled,
                        _autoDownloadOnClipboard = dto.AutoDownloadOnClipboard,
                        _preferredCodec = Enum.TryParse<VideoCodecPreference>(dto.PreferredCodec, true, out var c)
                            ? c
                            : VideoCodecPreference.H264,
                        _pictureSaveMode = Enum.TryParse<PictureSaveMode>(dto.PictureSaveMode, true, out var p)
                            ? p
                            : PictureSaveMode.Folder,
                        _downloadDirectory = string.IsNullOrWhiteSpace(dto.DownloadDirectory)
                            ? GetDefaultDownloadDirectory()
                            : dto.DownloadDirectory,
                        _showNotifications = dto.ShowNotifications,
                    };
                }
            }
        }
        catch
        {
            // 使用默认设置
        }
        return new AppSettings();
    }

    private void Save()
    {
        try
        {
            var dir = Path.GetDirectoryName(SettingsPath);
            if (!string.IsNullOrEmpty(dir))
                Directory.CreateDirectory(dir);

            var dto = new SettingsDto
            {
                ClipboardMonitoringEnabled = _clipboardMonitoringEnabled,
                AutoDownloadOnClipboard = _autoDownloadOnClipboard,
                PreferredCodec = _preferredCodec.ToString(),
                PictureSaveMode = _pictureSaveMode.ToString(),
                DownloadDirectory = _downloadDirectory,
                ShowNotifications = _showNotifications,
            };
            File.WriteAllText(SettingsPath, JsonSerializer.Serialize(dto, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch
        {
            // 忽略保存失败
        }
    }

    private bool SetField<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value))
            return false;
        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
        return true;
    }

    private sealed class SettingsDto
    {
        public bool ClipboardMonitoringEnabled { get; set; } = true;
        public bool AutoDownloadOnClipboard { get; set; } = false;
        public string PreferredCodec { get; set; } = nameof(SphCore.VideoCodecPreference.H264);
        public string PictureSaveMode { get; set; } = nameof(SphCore.PictureSaveMode.Folder);
        public string DownloadDirectory { get; set; } = string.Empty;
        public bool ShowNotifications { get; set; } = true;
    }
}
