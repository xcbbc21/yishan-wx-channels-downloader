using System.Windows;

namespace YishanChannelsWin;

public partial class App : System.Windows.Application
{
    public static bool IsExiting { get; private set; }

    private Mutex? _singleInstanceMutex;
    private AppSettings? _settings;
    private YuanbaoSessionManager? _sessionManager;
    private DownloadQueueStore? _store;
    private MainWindow? _mainWindow;
    private TrayIconManager? _trayIconManager;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        _singleInstanceMutex = new Mutex(true, "YishanLab.WxChannelsDownloader.SingleInstance", out var createdNew);
        if (!createdNew)
        {
            System.Windows.MessageBox.Show(
                "一闪｜微信视频号下载助手已经在后台运行中，请在系统托盘查看翠鸟图标。",
                "提示 — 一闪实验室",
                MessageBoxButton.OK,
                MessageBoxImage.Information);
            Shutdown();
            return;
        }

        _settings = AppSettings.Load();
        _sessionManager = new YuanbaoSessionManager();
        _store = new DownloadQueueStore(_settings, _sessionManager);

        _mainWindow = new MainWindow(_settings, _sessionManager, _store);
        MainWindow = _mainWindow;

        _store.OnRequestShowWindow = () => Dispatcher.BeginInvoke(() => _mainWindow.ShowAndActivate());
        _trayIconManager = new TrayIconManager(
            _settings,
            _sessionManager,
            _store,
            showWindow: () => Dispatcher.BeginInvoke(() => _mainWindow.ShowAndActivate()),
            exitApp: ExitApplication);

        _store.OnNotify = (title, message, savedPath) =>
            Dispatcher.BeginInvoke(() => _trayIconManager.ShowBalloon(title, message, savedPath));

        _mainWindow.Show();
    }

    private void ExitApplication()
    {
        IsExiting = true;
        _trayIconManager?.Dispose();
        _store?.Dispose();
        _mainWindow?.Close();
        _singleInstanceMutex?.Dispose();
        Shutdown();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _trayIconManager?.Dispose();
        _store?.Dispose();
        _singleInstanceMutex?.Dispose();
        base.OnExit(e);
    }
}
