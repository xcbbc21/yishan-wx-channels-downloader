using System.Runtime.InteropServices;
using System.Windows.Interop;
using SphCore;

namespace YishanChannelsWin;

/// <summary>
/// 基于 Win32 AddClipboardFormatListener 的零轮询剪贴板监听器（严格仅提取微信视频号链接）
/// </summary>
public sealed class ClipboardWatcher : IDisposable
{
    private const int WM_CLIPBOARDUPDATE = 0x031D;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool AddClipboardFormatListener(IntPtr hwnd);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RemoveClipboardFormatListener(IntPtr hwnd);

    private readonly Action<ShareTarget> _onTargetDetected;
    private readonly Func<bool> _isEnabled;
    private HwndSource? _hwndSource;
    private IntPtr _hwnd = IntPtr.Zero;
    private string? _lastCanonicalUrl;
    private DateTime _lastDetectedUtc = DateTime.MinValue;
    private bool _disposed;

    public TimeSpan DedupeInterval { get; set; } = TimeSpan.FromSeconds(5);

    public ClipboardWatcher(Func<bool> isEnabled, Action<ShareTarget> onTargetDetected)
    {
        _isEnabled = isEnabled;
        _onTargetDetected = onTargetDetected;
    }

    public void Attach(System.Windows.Window window)
    {
        var helper = new WindowInteropHelper(window);
        helper.EnsureHandle();
        _hwnd = helper.Handle;
        _hwndSource = HwndSource.FromHwnd(_hwnd);
        _hwndSource?.AddHook(WndProc);
        AddClipboardFormatListener(_hwnd);
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_CLIPBOARDUPDATE && _isEnabled())
        {
            _ = HandleClipboardUpdateAsync();
        }
        return IntPtr.Zero;
    }

    private async Task HandleClipboardUpdateAsync()
    {
        // 微信写入剪贴板时可能会短暂持有锁，延迟并重试读取以避免 CLIPBRD_E_CANT_OPEN
        string? text = null;
        await Task.Delay(60);
        for (int attempt = 0; attempt < 3; attempt++)
        {
            try
            {
                if (System.Windows.Clipboard.ContainsText())
                {
                    text = System.Windows.Clipboard.GetText();
                }
                break;
            }
            catch
            {
                await Task.Delay(50);
            }
        }

        if (string.IsNullOrWhiteSpace(text))
            return;

        var target = ShareTarget.Extract(text);
        if (target is null)
            return;

        var now = DateTime.UtcNow;
        if (_lastCanonicalUrl == target.CanonicalUrl && (now - _lastDetectedUtc) < DedupeInterval)
            return;

        _lastCanonicalUrl = target.CanonicalUrl;
        _lastDetectedUtc = now;
        _onTargetDetected(target);
    }

    public static string? TryReadCurrentText()
    {
        for (int attempt = 0; attempt < 3; attempt++)
        {
            try
            {
                return System.Windows.Clipboard.ContainsText() ? System.Windows.Clipboard.GetText() : null;
            }
            catch
            {
                Thread.Sleep(40);
            }
        }
        return null;
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        if (_hwnd != IntPtr.Zero)
        {
            RemoveClipboardFormatListener(_hwnd);
            _hwnd = IntPtr.Zero;
        }
        _hwndSource?.RemoveHook(WndProc);
        _hwndSource = null;
    }
}
