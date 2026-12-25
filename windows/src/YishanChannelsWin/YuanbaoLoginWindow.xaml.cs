using System.Windows;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Web.WebView2.Core;

namespace YishanChannelsWin;

public partial class YuanbaoLoginWindow : Window
{
    private readonly YuanbaoSessionManager _sessionManager;
    private readonly Action _onLoginDetected;
    private readonly DispatcherTimer _cookiePollTimer;
    private bool _notifiedLoggedIn;

    public CoreWebView2? CoreWebView2Instance => LoginWebView.CoreWebView2;

    public YuanbaoLoginWindow(YuanbaoSessionManager sessionManager, Action onLoginDetected)
    {
        InitializeComponent();
        _sessionManager = sessionManager;
        _onLoginDetected = onLoginDetected;

        _cookiePollTimer = new DispatcherTimer
        {
            Interval = TimeSpan.FromSeconds(1.5),
        };
        _cookiePollTimer.Tick += async (_, _) => await CheckLoginStateAsync();

        Loaded += YuanbaoLoginWindow_Loaded;
        Closed += (_, _) => _cookiePollTimer.Stop();
    }

    private async void YuanbaoLoginWindow_Loaded(object sender, RoutedEventArgs e)
    {
        try
        {
            var env = await _sessionManager.EnsureEnvironmentAsync();
            await LoginWebView.EnsureCoreWebView2Async(env);

            LoginWebView.CoreWebView2.Settings.AreDefaultContextMenusEnabled = true;
            LoginWebView.CoreWebView2.NewWindowRequested += CoreWebView2_NewWindowRequested;
            LoginWebView.Source = new Uri(YuanbaoSessionManager.YuanbaoUrl);
            _cookiePollTimer.Start();
        }
        catch (Exception ex)
        {
            StatusText.Text = $"WebView2 初始化失败：{ex.Message}";
            StatusText.Foreground = System.Windows.Media.Brushes.OrangeRed;
        }
    }

    private void CoreWebView2_NewWindowRequested(object? sender, CoreWebView2NewWindowRequestedEventArgs e)
    {
        if (!string.IsNullOrEmpty(e.Uri))
        {
            e.Handled = true;
            LoginWebView.CoreWebView2.Navigate(e.Uri);
        }
    }

    private async Task CheckLoginStateAsync()
    {
        var loggedIn = await _sessionManager.RefreshStatusAsync();
        if (loggedIn)
        {
            StatusText.Text = "✓ 已检测到腾讯元宝登录态，可以关闭此窗口返回下载。";
            StatusText.Foreground = new SolidColorBrush(System.Windows.Media.Color.FromRgb(0x07, 0xA8, 0x56));
            if (!_notifiedLoggedIn)
            {
                _notifiedLoggedIn = true;
                _onLoginDetected();
            }
        }
    }

    private void ReloadButton_Click(object sender, RoutedEventArgs e)
    {
        LoginWebView.CoreWebView2?.Reload();
    }
}
