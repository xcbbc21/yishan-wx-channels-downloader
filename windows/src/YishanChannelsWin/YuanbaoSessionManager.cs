using System.ComponentModel;
using System.IO;
using System.Runtime.CompilerServices;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace YishanChannelsWin;

/// <summary>
/// 管理内置 WebView2 腾讯元宝登录态（不读取第三方浏览器钥匙串，也不将明文 Cookie 落盘）
/// </summary>
public sealed class YuanbaoSessionManager : INotifyPropertyChanged
{
    public const string YuanbaoUrl = "https://yuanbao.tencent.com/";

    public static readonly string UserDataFolder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "YishanWxChannels",
        "WebView2");

    private static readonly HashSet<string> AuthCookieNames = new(StringComparer.Ordinal)
    {
        "hy_token",
        "hy_user",
        "hy_source",
        "p_skey",
        "skey",
    };

    private CoreWebView2Environment? _environment;
    private WebView2? _cookieBridgeWebView;
    private YuanbaoLoginWindow? _loginWindow;
    private bool _isLoggedIn;
    private bool _isInitializing;

    public event PropertyChangedEventHandler? PropertyChanged;

    public bool IsLoggedIn
    {
        get => _isLoggedIn;
        private set
        {
            if (_isLoggedIn == value) return;
            _isLoggedIn = value;
            OnPropertyChanged();
        }
    }

    public bool IsWebView2Available { get; private set; } = true;

    public async Task InitializeCookieBridgeAsync(WebView2 bridgeControl)
    {
        if (_isInitializing) return;
        _isInitializing = true;
        try
        {
            Directory.CreateDirectory(UserDataFolder);
            _environment = await CoreWebView2Environment.CreateAsync(null, UserDataFolder);
            await bridgeControl.EnsureCoreWebView2Async(_environment);
            _cookieBridgeWebView = bridgeControl;
            IsWebView2Available = true;
            await RefreshStatusAsync();
        }
        catch
        {
            IsWebView2Available = false;
        }
        finally
        {
            _isInitializing = false;
        }
    }

    public async Task<CoreWebView2Environment> EnsureEnvironmentAsync()
    {
        if (_environment is not null)
            return _environment;
        Directory.CreateDirectory(UserDataFolder);
        _environment = await CoreWebView2Environment.CreateAsync(null, UserDataFolder);
        return _environment;
    }

    public async Task<bool> RefreshStatusAsync()
    {
        try
        {
            var cookies = await GetRelevantCookiesAsync();
            var loggedIn = cookies.Any(c => AuthCookieNames.Contains(c.Name) && !string.IsNullOrEmpty(c.Value));
            IsLoggedIn = loggedIn;
            return loggedIn;
        }
        catch
        {
            IsLoggedIn = false;
            return false;
        }
    }

    public async Task<string> GetCookieHeaderAsync()
    {
        var cookies = await GetRelevantCookiesAsync();
        var now = DateTime.UtcNow;
        var map = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var cookie in cookies
                     .Where(c => !string.IsNullOrEmpty(c.Value) && (c.Expires == DateTime.MinValue || c.Expires.ToUniversalTime() > now))
                     .OrderBy(c => c.Domain.Length))
        {
            map[cookie.Name] = cookie.Value;
        }
        return string.Join("; ", map.Select(kv => $"{kv.Key}={kv.Value}"));
    }

    private async Task<List<CoreWebView2Cookie>> GetRelevantCookiesAsync()
    {
        var core = _loginWindow?.CoreWebView2Instance ?? _cookieBridgeWebView?.CoreWebView2;
        if (core is null)
            return [];

        var all = await core.CookieManager.GetCookiesAsync(YuanbaoUrl);
        return all.Where(c =>
        {
            var d = c.Domain.ToLowerInvariant();
            return d.Contains("yuanbao.tencent.com") || d == ".tencent.com" || d == "tencent.com";
        }).ToList();
    }

    public void OpenLoginWindow(Action? onLoginDetected = null)
    {
        if (!IsWebView2Available)
        {
            System.Windows.MessageBox.Show(
                "未检测到 Microsoft Edge WebView2 运行时。\n请先从微软官网安装 Edge WebView2 Runtime 后重试。",
                "缺少组件 — 一闪实验室",
                System.Windows.MessageBoxButton.OK,
                System.Windows.MessageBoxImage.Warning);
            return;
        }

        if (_loginWindow is not null && _loginWindow.IsLoaded)
        {
            _loginWindow.Activate();
            if (_loginWindow.WindowState == System.Windows.WindowState.Minimized)
                _loginWindow.WindowState = System.Windows.WindowState.Normal;
            return;
        }

        var win = new YuanbaoLoginWindow(this, () =>
        {
            onLoginDetected?.Invoke();
        });
        win.Closed += (_, _) =>
        {
            _loginWindow = null;
            _ = RefreshStatusAsync();
        };
        _loginWindow = win;
        win.Show();
        win.Activate();
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
