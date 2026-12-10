using System;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;
using WinScan.Services;

namespace WinScan.ViewModels;

/// <summary>
/// 设置页视图模型。
/// 约束：配置仍由用户手改 config.json（不做可视化编辑器）；这里只展示路径、数据位置与清理入口。
/// </summary>
public class SettingsViewModel : ObservableObject
{
    private readonly HistoryStore _store = new();

    public SettingsViewModel()
    {
        OpenConfigCommand = new RelayCommand(_ => OpenConfig());
        OpenDataFolderCommand = new RelayCommand(_ => OpenDataFolder());
        OpenReportDirCommand = new RelayCommand(_ => OpenReportDir());
        RefreshCommand = new RelayCommand(async _ => await RefreshAsync().ConfigureAwait(true));
    }

    // ===== 绑定属性（只读展示） =====
    private string _appVersion = "v1.1.0";
    public string AppVersion { get => _appVersion; set => Set(ref _appVersion, value); }

    private string _configPath = "";
    public string ConfigPath { get => _configPath; set => Set(ref _configPath, value); }

    private string _collectorPath = "";
    public string CollectorPath { get => _collectorPath; set => Set(ref _collectorPath, value); }

    private string _reportDir = "";
    public string ReportDir { get => _reportDir; set => Set(ref _reportDir, value); }

    private string _dbPath = "";
    public string DbPath { get => _dbPath; set => Set(ref _dbPath, value); }

    private string _dbDir = "";
    public string DbDir { get => _dbDir; set => Set(ref _dbDir, value); }

    private int _recordCount;
    public int RecordCount { get => _recordCount; set => Set(ref _recordCount, value); }

    // ===== 命令 =====
    public ICommand OpenConfigCommand { get; }
    public ICommand OpenDataFolderCommand { get; }
    public ICommand OpenReportDirCommand { get; }
    public ICommand RefreshCommand { get; }

    /// <summary>由主 VM 切到设置页时调用。</summary>
    public async Task RefreshAsync()
    {
        AppVersion = $"v{System.Reflection.Assembly.GetExecutingAssembly().GetName().Version?.ToString() ?? "1.1.0"}";
        ConfigPath = AppPaths.ConfigPath;
        CollectorPath = AppPaths.CollectorPath;
        ReportDir = AppPaths.DefaultReportDir;
        DbDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "WinScan");
        DbPath = Path.Combine(DbDir, "winscan.db");
        try { _recordCount = await _store.CountAsync().ConfigureAwait(true); }
        catch { /* ignore */ }
        OnPropertyChanged(nameof(RecordCount));
    }

    private void OpenConfig()
    {
        try { Process.Start(new ProcessStartInfo(AppPaths.ConfigPath) { UseShellExecute = true }); }
        catch (Exception ex) { MessageBox.Show(ex.Message, "打开失败", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }

    private void OpenDataFolder()
    {
        try
        {
            Directory.CreateDirectory(DbDir);
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{DbDir}\"") { UseShellExecute = false });
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "打开失败", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }

    private void OpenReportDir()
    {
        try
        {
            Directory.CreateDirectory(ReportDir);
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{ReportDir}\"") { UseShellExecute = false });
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "打开失败", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }
}
