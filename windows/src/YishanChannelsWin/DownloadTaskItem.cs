using System.ComponentModel;
using System.IO;
using System.Runtime.CompilerServices;
using System.Windows;
using SphCore;

namespace YishanChannelsWin;

public enum DownloadItemStatus
{
    Parsing,
    Ready,
    Downloading,
    Completed,
    Failed,
}

public sealed class DownloadTaskItem : INotifyPropertyChanged
{
    private DownloadItemStatus _status = DownloadItemStatus.Parsing;
    private FeedPresentation? _presentation;
    private string _selectedVideoUrl = string.Empty;
    private bool _isPlayingInline;
    private double _progress;
    private string _progressText = "准备中...";
    private string _savedPath = string.Empty;
    private bool _isDirectoryResult;
    private string _errorTitle = string.Empty;
    private string _errorMessage = string.Empty;
    private bool _needLogin;

    public Guid Id { get; } = Guid.NewGuid();
    public ShareTarget Target { get; }
    public CancellationTokenSource? ActiveCts { get; set; }

    public event PropertyChangedEventHandler? PropertyChanged;

    public DownloadTaskItem(ShareTarget target)
    {
        Target = target;
    }

    public DownloadItemStatus Status
    {
        get => _status;
        set
        {
            if (_status == value) return;
            _status = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(ParsingVisibility));
            OnPropertyChanged(nameof(ReadyVisibility));
            OnPropertyChanged(nameof(DownloadingVisibility));
            OnPropertyChanged(nameof(CompletedVisibility));
            OnPropertyChanged(nameof(FailedVisibility));
        }
    }

    public FeedPresentation? Presentation
    {
        get => _presentation;
        set
        {
            _presentation = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(TitleText));
            OnPropertyChanged(nameof(AuthorDisplay));
            OnPropertyChanged(nameof(DescriptionDisplay));
            OnPropertyChanged(nameof(StatsDisplay));
            OnPropertyChanged(nameof(CoverUrl));
            OnPropertyChanged(nameof(HasCover));
            OnPropertyChanged(nameof(HasBgm));
            OnPropertyChanged(nameof(IsVideo));
            OnPropertyChanged(nameof(HasMultipleStreams));
            OnPropertyChanged(nameof(PrimaryDownloadText));
            OnPropertyChanged(nameof(PictureBadgeVisibility));
            OnPropertyChanged(nameof(VideoPlayBadgeVisibility));
            OnPropertyChanged(nameof(StreamPickerVisibility));
            OnPropertyChanged(nameof(CoverButtonVisibility));
            OnPropertyChanged(nameof(BgmButtonVisibility));
            OnPropertyChanged(nameof(CopyUrlButtonVisibility));
            OnPropertyChanged(nameof(PlayButtonVisibility));
        }
    }

    public string SelectedVideoUrl
    {
        get => _selectedVideoUrl;
        set { if (_selectedVideoUrl != value) { _selectedVideoUrl = value; OnPropertyChanged(); } }
    }

    public bool IsPlayingInline
    {
        get => _isPlayingInline;
        set
        {
            if (_isPlayingInline == value) return;
            _isPlayingInline = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(InlinePlayerVisibility));
            OnPropertyChanged(nameof(PlayToggleText));
        }
    }

    public double Progress
    {
        get => _progress;
        set { _progress = value; OnPropertyChanged(); }
    }

    public string ProgressText
    {
        get => _progressText;
        set { _progressText = value; OnPropertyChanged(); }
    }

    public string SavedPath
    {
        get => _savedPath;
        set
        {
            _savedPath = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(SavedFileName));
        }
    }

    public bool IsDirectoryResult
    {
        get => _isDirectoryResult;
        set
        {
            _isDirectoryResult = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(CompletedSubtitle));
        }
    }

    public string ErrorTitle
    {
        get => _errorTitle;
        set { _errorTitle = value; OnPropertyChanged(); }
    }

    public string ErrorMessage
    {
        get => _errorMessage;
        set { _errorMessage = value; OnPropertyChanged(); }
    }

    public bool NeedLogin
    {
        get => _needLogin;
        set
        {
            _needLogin = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(LoginButtonVisibility));
        }
    }

    public string TitleText => _presentation?.DisplayTitle ?? Target.ShortLabel;
    public string AuthorDisplay => string.IsNullOrEmpty(_presentation?.AuthorNickname) ? "视频号作者" : _presentation!.AuthorNickname;
    public string DescriptionDisplay => _presentation?.Description ?? string.Empty;
    public string StatsDisplay => _presentation is null ? string.Empty : string.Join(" · ", _presentation.StatsSummary);
    public string CoverUrl => _presentation?.CoverUrl ?? string.Empty;
    public bool HasCover => !string.IsNullOrEmpty(CoverUrl);
    public bool HasBgm => !string.IsNullOrEmpty(_presentation?.BgmUrl);
    public bool IsVideo => _presentation?.IsVideo ?? false;
    public bool HasMultipleStreams => (_presentation?.VideoOptions.Count ?? 0) > 1;
    public string SavedFileName => string.IsNullOrEmpty(_savedPath) ? string.Empty : Path.GetFileName(_savedPath);
    public string CompletedSubtitle => _isDirectoryResult ? "图集文件夹已保存" : "已下载到本地";
    public string PlayToggleText => _isPlayingInline ? "收起预览" : "播放预览";

    public string PrimaryDownloadText
    {
        get
        {
            if (_presentation is null) return "下载";
            if (_presentation.IsVideo) return "下载视频 (MP4)";
            if (_presentation.IsPicturePost) return $"下载图集（{_presentation.PicInfo.Count} 张）";
            return "下载封面";
        }
    }

    public Visibility ParsingVisibility => _status == DownloadItemStatus.Parsing ? Visibility.Visible : Visibility.Collapsed;
    public Visibility ReadyVisibility => _status == DownloadItemStatus.Ready ? Visibility.Visible : Visibility.Collapsed;
    public Visibility DownloadingVisibility => _status == DownloadItemStatus.Downloading ? Visibility.Visible : Visibility.Collapsed;
    public Visibility CompletedVisibility => _status == DownloadItemStatus.Completed ? Visibility.Visible : Visibility.Collapsed;
    public Visibility FailedVisibility => _status == DownloadItemStatus.Failed ? Visibility.Visible : Visibility.Collapsed;
    public Visibility LoginButtonVisibility => _needLogin ? Visibility.Visible : Visibility.Collapsed;
    public Visibility InlinePlayerVisibility => (_isPlayingInline && IsVideo) ? Visibility.Visible : Visibility.Collapsed;
    public Visibility PictureBadgeVisibility => (_presentation?.IsPicturePost ?? false) ? Visibility.Visible : Visibility.Collapsed;
    public Visibility VideoPlayBadgeVisibility => IsVideo ? Visibility.Visible : Visibility.Collapsed;
    public Visibility StreamPickerVisibility => HasMultipleStreams ? Visibility.Visible : Visibility.Collapsed;
    public Visibility CoverButtonVisibility => HasCover ? Visibility.Visible : Visibility.Collapsed;
    public Visibility BgmButtonVisibility => HasBgm ? Visibility.Visible : Visibility.Collapsed;
    public Visibility CopyUrlButtonVisibility => IsVideo ? Visibility.Visible : Visibility.Collapsed;
    public Visibility PlayButtonVisibility => IsVideo ? Visibility.Visible : Visibility.Collapsed;
    public string PictureBadgeText => _presentation is null ? string.Empty : $"{_presentation.PicInfo.Count} 图";

    public void CancelActiveTask()
    {
        try
        {
            ActiveCts?.Cancel();
            ActiveCts?.Dispose();
        }
        catch { /* ignore */ }
        ActiveCts = null;
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
