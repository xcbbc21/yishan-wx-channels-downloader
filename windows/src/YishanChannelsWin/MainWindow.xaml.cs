using System.Collections.Specialized;
using System.ComponentModel;
using System.Diagnostics;
using System.Windows;
using System.Windows.Input;
using System.Windows.Media;

namespace YishanChannelsWin;

public partial class MainWindow : Window
{
    private readonly AppSettings _settings;
    private readonly YuanbaoSessionManager _sessionManager;
    private readonly DownloadQueueStore _store;
    private ClipboardWatcher? _clipboardWatcher;
    private bool _isInitializingUI;

    public MainWindow(AppSettings settings, YuanbaoSessionManager sessionManager, DownloadQueueStore store)
    {
        InitializeComponent();
        _settings = settings;
        _sessionManager = sessionManager;
        _store = store;

        TaskItemsControl.ItemsSource = _store.Items;
        _store.Items.CollectionChanged += Items_CollectionChanged;
        _settings.PropertyChanged += Settings_PropertyChanged;
        _sessionManager.PropertyChanged += SessionManager_PropertyChanged;

        SourceInitialized += MainWindow_SourceInitialized;
        Loaded += MainWindow_Loaded;
        Closing += MainWindow_Closing;

        SyncAllUI();
    }

    private void MainWindow_SourceInitialized(object? sender, EventArgs e)
    {
        _clipboardWatcher = new ClipboardWatcher(
            () => _settings.ClipboardMonitoringEnabled,
            target => Dispatcher.BeginInvoke(() => _store.HandleIncomingTarget(target, fromClipboard: true)));
        _clipboardWatcher.Attach(this);
    }

    private async void MainWindow_Loaded(object sender, RoutedEventArgs e)
    {
        await _sessionManager.InitializeCookieBridgeAsync(CookieBridgeWebView);
        SyncSessionUI();
    }

    private void MainWindow_Closing(object? sender, CancelEventArgs e)
    {
        if (!App.IsExiting)
        {
            e.Cancel = true;
            Hide();
            return;
        }
        _clipboardWatcher?.Dispose();
        _clipboardWatcher = null;
    }

    public void ShowAndActivate()
    {
        if (!IsVisible) Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        Topmost = true;
        Topmost = false;
        Focus();
    }

    private void Items_CollectionChanged(object? sender, NotifyCollectionChangedEventArgs e)
    {
        var hasItems = _store.Items.Count > 0;
        EmptyStatePanel.Visibility = hasItems ? Visibility.Collapsed : Visibility.Visible;
        ItemsScrollViewer.Visibility = hasItems ? Visibility.Visible : Visibility.Collapsed;
    }

    private void Settings_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        Dispatcher.BeginInvoke(SyncAllUI);
    }

    private void SessionManager_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        Dispatcher.BeginInvoke(SyncSessionUI);
    }

    private void SyncAllUI()
    {
        _isInitializingUI = true;
        MonitorCheckBox.IsChecked = _settings.ClipboardMonitoringEnabled;
        _isInitializingUI = false;

        if (_settings.ClipboardMonitoringEnabled)
        {
            ListenDot.Fill = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x14, 0xA5, 0x9F));
            ListenStatusText.Text = "剪贴板监听中";
            ListenStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x14, 0xA5, 0x9F));
        }
        else
        {
            ListenDot.Fill = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x9C, 0xA3, 0xAF));
            ListenStatusText.Text = "监听已暂停";
            ListenStatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x6B, 0x72, 0x80));
        }

        if (_settings.AutoDownloadOnClipboard)
        {
            ModeIconText.Text = "⚡";
            ModeLabelText.Text = "当前：捕捉后自动下载";
        }
        else
        {
            ModeIconText.Text = "👁";
            ModeLabelText.Text = "当前：弹出预览，手动下载";
        }

        DownloadDirText.Text = $"保存到：{_settings.DownloadDirectory}";
        SyncSessionUI();
    }

    private void SyncSessionUI()
    {
        if (_sessionManager.IsLoggedIn)
        {
            SessionDot.Fill = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x07, 0xA8, 0x56));
            SessionText.Text = "已连接元宝";
            SessionButton.Background = new SolidColorBrush(System.Windows.Media.Color.FromArgb(0x20, 0x07, 0xC1, 0x60));
            SessionButton.BorderBrush = new SolidColorBrush(System.Windows.Media.Color.FromArgb(0x55, 0x07, 0xC1, 0x60));
            EmptyLoginButton.Visibility = Visibility.Collapsed;
        }
        else
        {
            SessionDot.Fill = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0xF5, 0x93, 0x2E));
            SessionText.Text = "登录元宝";
            SessionButton.Background = new SolidColorBrush(System.Windows.Media.Color.FromArgb(0x22, 0xF5, 0x93, 0x2E));
            SessionButton.BorderBrush = new SolidColorBrush(System.Windows.Media.Color.FromArgb(0x55, 0xF5, 0x93, 0x2E));
            EmptyLoginButton.Visibility = Visibility.Visible;
        }
    }

    private void SessionButton_Click(object sender, RoutedEventArgs e)
    {
        _sessionManager.OpenLoginWindow(() => Dispatcher.BeginInvoke(SyncSessionUI));
    }

    private void ModeToggleButton_Click(object sender, RoutedEventArgs e)
    {
        _settings.AutoDownloadOnClipboard = !_settings.AutoDownloadOnClipboard;
    }

    private void MonitorCheckBox_Changed(object sender, RoutedEventArgs e)
    {
        if (_isInitializingUI) return;
        _settings.ClipboardMonitoringEnabled = MonitorCheckBox.IsChecked == true;
    }

    private void ParseButton_Click(object sender, RoutedEventArgs e)
    {
        SubmitInput();
    }

    private void InputTextBox_KeyDown(object sender, System.Windows.Input.KeyEventArgs e)
    {
        if (e.Key == Key.Enter)
        {
            e.Handled = true;
            SubmitInput();
        }
    }

    private void SubmitInput()
    {
        var text = InputTextBox.Text;
        InputTextBox.Clear();
        _store.SubmitManualInput(text);
    }

    private void ParseClipboardButton_Click(object sender, RoutedEventArgs e)
    {
        var text = ClipboardWatcher.TryReadCurrentText();
        if (!string.IsNullOrWhiteSpace(text))
            _store.SubmitManualInput(text);
    }

    private void Window_DragOver(object sender, System.Windows.DragEventArgs e)
    {
        e.Effects = e.Data.GetDataPresent(System.Windows.DataFormats.UnicodeText) || e.Data.GetDataPresent(System.Windows.DataFormats.Text)
            ? System.Windows.DragDropEffects.Copy
            : System.Windows.DragDropEffects.None;
        e.Handled = true;
    }

    private void Window_Drop(object sender, System.Windows.DragEventArgs e)
    {
        var text = e.Data.GetDataPresent(System.Windows.DataFormats.UnicodeText)
            ? e.Data.GetData(System.Windows.DataFormats.UnicodeText) as string
            : e.Data.GetData(System.Windows.DataFormats.Text) as string;
        if (!string.IsNullOrWhiteSpace(text))
            _store.SubmitManualInput(text);
    }

    private void OpenDownloadDirButton_Click(object sender, RoutedEventArgs e)
    {
        _settings.EnsureDownloadDirectoryExists();
        try
        {
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{_settings.DownloadDirectory}\"") { UseShellExecute = true });
        }
        catch { /* ignore */ }
    }

    private void ClearCompletedButton_Click(object sender, RoutedEventArgs e)
    {
        _store.ClearCompleted();
    }

    private static DownloadTaskItem? GetItem(object sender) =>
        (sender as FrameworkElement)?.DataContext as DownloadTaskItem;

    private void RemoveItemButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is { } item) _store.Remove(item);
    }

    private void DownloadPrimaryButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is { } item) _store.StartPrimaryDownload(item);
    }

    private void TogglePlayButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is { } item) item.IsPlayingInline = !item.IsPlayingInline;
    }

    private void DownloadCoverButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is { } item) _store.DownloadCover(item);
    }

    private void DownloadBgmButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is { } item) _store.DownloadBgm(item);
    }

    private void CopyVideoUrlButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is not { } item) return;
        var url = !string.IsNullOrEmpty(item.SelectedVideoUrl) ? item.SelectedVideoUrl : (item.Presentation?.BestVideoUrl ?? string.Empty);
        if (!string.IsNullOrEmpty(url))
        {
            System.Windows.Clipboard.SetText(url);
        }
    }

    private void CancelDownloadButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is { } item) _store.CancelDownload(item);
    }

    private void RevealButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is { } item) DownloadQueueStore.RevealInExplorer(item.SavedPath);
    }

    private void RedownloadButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is { } item) _store.Redownload(item);
    }

    private void RetryButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is { } item) _store.RetryParse(item);
    }

    private void LoginAndRetryButton_Click(object sender, RoutedEventArgs e)
    {
        if (GetItem(sender) is not { } item) return;
        _sessionManager.OpenLoginWindow(() => Dispatcher.BeginInvoke(() => _store.RetryParse(item)));
    }
}
