using System;
using System.Collections.ObjectModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;
using Microsoft.Win32;
using WinScan.Models;
using WinScan.Services;

namespace WinScan.ViewModels;

public class MainViewModel : ObservableObject
{
    private readonly ScanService _scan = new();
    private CancellationTokenSource? _cts;
    private readonly DispatcherTimer _timer;
    private DateTime _scanStart;

    public ObservableCollection<ScanStepItem> Steps { get; } = new();
    public ObservableCollection<string> Logs { get; } = new();

    public MainViewModel()
    {
        OutputDir = AppPaths.DefaultReportDir;
        _timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        _timer.Tick += (s, e) => ElapsedText = (DateTime.Now - _scanStart).ToString(@"mm\:ss");

        StartScanCommand = new RelayCommand(_ => StartScan(), _ => !IsScanning);
        StopScanCommand = new RelayCommand(_ => StopScan(), _ => IsScanning);
        BrowseOutputCommand = new RelayCommand(_ => BrowseOutput());
        OpenReportCommand = new RelayCommand(_ => OpenReport(), _ => HasReport);
        OpenFolderCommand = new RelayCommand(_ => OpenFolder(), _ => HasReport);
        OpenConfigCommand = new RelayCommand(_ => OpenConfig());
    }

    // ===== 绑定属性 =====
    private bool _isScanning;
    public bool IsScanning
    {
        get => _isScanning;
        set
        {
            if (Set(ref _isScanning, value))
            {
                OnPropertyChanged(nameof(CanStart));
                OnPropertyChanged(nameof(CanStop));
                CommandManager.InvalidateRequerySuggested();
            }
        }
    }
    public bool CanStart => !IsScanning;
    public bool CanStop => IsScanning;

    private string _mode = "Full";
    public string Mode
    {
        get => _mode;
        set
        {
            if (Set(ref _mode, value))
            {
                OnPropertyChanged(nameof(IsFullMode));
                OnPropertyChanged(nameof(IsFastMode));
            }
        }
    }
    public bool IsFullMode
    {
        get => Mode == "Full";
        set { if (value) Mode = "Full"; }
    }
    public bool IsFastMode
    {
        get => Mode == "Fast";
        set { if (value) Mode = "Fast"; }
    }

    private bool _redact;
    public bool Redact { get => _redact; set => Set(ref _redact, value); }

    private string _outputDir = "";
    public string OutputDir { get => _outputDir; set => Set(ref _outputDir, value); }

    private string _statusText = "就绪";
    public string StatusText { get => _statusText; set => Set(ref _statusText, value); }

    private string _elapsedText = "00:00";
    public string ElapsedText { get => _elapsedText; set => Set(ref _elapsedText, value); }

    private int _stepCount;
    public int StepCount { get => _stepCount; set => Set(ref _stepCount, value); }

    private string? _reportDir;
    public string? ReportDir
    {
        get => _reportDir;
        set
        {
            if (Set(ref _reportDir, value))
            {
                OnPropertyChanged(nameof(HasReport));
                CommandManager.InvalidateRequerySuggested();
            }
        }
    }
    public bool HasReport => !string.IsNullOrEmpty(_reportDir) && Directory.Exists(_reportDir);

    // ===== 命令 =====
    public RelayCommand StartScanCommand { get; }
    public RelayCommand StopScanCommand { get; }
    public RelayCommand BrowseOutputCommand { get; }
    public RelayCommand OpenReportCommand { get; }
    public RelayCommand OpenFolderCommand { get; }
    public RelayCommand OpenConfigCommand { get; }

    // ===== 实现 =====
    private void AddLog(string text)
    {
        Logs.Add(text);
        if (Logs.Count > 600) Logs.RemoveAt(0);
    }

    private async void StartScan()
    {
        if (!File.Exists(AppPaths.CollectorPath))
        {
            MessageBox.Show($"找不到采集引擎 collector.ps1（期望位置：{AppPaths.CollectorPath}）。\n请确认它与 WinScan.exe 在同一目录。",
                "WinScan", MessageBoxButton.OK, MessageBoxImage.Warning);
            return;
        }

        Steps.Clear();
        Logs.Clear();
        ReportDir = null;
        StepCount = 0;
        StatusText = "正在采集…";
        _scanStart = DateTime.Now;
        ElapsedText = "00:00";
        _timer.Start();
        IsScanning = true;

        _cts = new CancellationTokenSource();
        var progress = new Progress<ScanEvent>(OnScanEvent);
        var options = new ScanOptions { Mode = Mode, Redact = Redact, OutDir = OutputDir };

        ScanResult? result = null;
        try
        {
            result = await _scan.RunAsync(options, progress, _cts.Token);
        }
        catch (Exception ex)
        {
            AddLog($"[错误] {ex.Message}");
        }
        finally
        {
            _timer.Stop();
            IsScanning = false;
        }

        if (_cts.IsCancellationRequested)
        {
            StatusText = "已停止";
        }
        else if (result != null)
        {
            if (!string.IsNullOrEmpty(result.ReportDir)) ReportDir = result.ReportDir;
            StatusText = result.Ok
                ? $"采集完成 · 耗时 {result.Sec:0.0}s · 错误 {result.Errors} / 警告 {result.Warnings}"
                : $"采集完成，但存在 {result.Errors} 个错误项";
        }
        else
        {
            StatusText = "采集未能完成";
        }
    }

    private void StopScan()
    {
        _cts?.Cancel();
        StatusText = "正在停止…";
    }

    private void OnScanEvent(ScanEvent ev)
    {
        switch (ev)
        {
            case ScanEventStart s:
                AddLog($"主机 {s.Hostname} · 模式 {s.Mode} · {(s.IsAdmin ? "管理员权限" : "普通权限（部分信息可能缺失）")}");
                AddLog($"输出目录：{s.OutDir}");
                break;

            case ScanEventSection sec:
                AddLog($"── {sec.Name} ──");
                break;

            case ScanEventStep st:
                var item = Steps.FirstOrDefault(x => x.Index == st.Index);
                if (st.Status == "running")
                {
                    if (item is null)
                    {
                        item = new ScanStepItem { Index = st.Index, Name = st.Name, Status = StepStatus.Running };
                        Steps.Add(item);
                    }
                    else
                    {
                        item.Name = st.Name;
                        item.Status = StepStatus.Running;
                    }
                    StepCount = Steps.Count;
                }
                else if (item is not null)
                {
                    item.Status = st.Status == "fail" ? StepStatus.Fail : StepStatus.Ok;
                    if (st.Sec.HasValue) item.Duration = $"{st.Sec:0.00}s";
                    if (!string.IsNullOrEmpty(st.Message))
                    {
                        item.Message = st.Message;
                        AddLog($"  [失败] {item.Name}：{st.Message}");
                    }
                }
                break;

            case ScanEventLog l:
                AddLog(l.Text);
                break;

            case ScanEventReport r:
                if (!string.IsNullOrEmpty(r.Dir)) ReportDir = r.Dir;
                foreach (var f in r.Files)
                    if (!string.IsNullOrEmpty(f)) AddLog($"  [生成] {Path.GetFileName(f)}");
                break;

            case ScanEventDone d:
                AddLog($"完成：{d.Sec:0.0}s · 错误 {d.Errors} / 警告 {d.Warnings}");
                if (!string.IsNullOrEmpty(d.Dir)) ReportDir = d.Dir;
                break;

            case ScanEventFatal f:
                AddLog($"[严重错误] {f.Message}");
                break;
        }
    }

    private void BrowseOutput()
    {
        var dlg = new OpenFolderDialog { Title = "选择报告输出目录" };
        if (Directory.Exists(OutputDir)) dlg.InitialDirectory = OutputDir;
        if (dlg.ShowDialog() == true) OutputDir = dlg.FolderName;
    }

    private void OpenReport()
    {
        if (string.IsNullOrEmpty(ReportDir)) return;
        var html = Path.Combine(ReportDir, "report.html");
        try
        {
            if (File.Exists(html))
                Process.Start(new ProcessStartInfo(html) { UseShellExecute = true });
            else
                OpenFolder();
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "打开失败", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }

    private void OpenFolder()
    {
        if (string.IsNullOrEmpty(ReportDir) || !Directory.Exists(ReportDir)) return;
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"\"{ReportDir}\"") { UseShellExecute = false }); }
        catch (Exception ex) { MessageBox.Show(ex.Message, "打开失败", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }

    private void OpenConfig()
    {
        try { Process.Start(new ProcessStartInfo(AppPaths.ConfigPath) { UseShellExecute = true }); }
        catch (Exception ex) { MessageBox.Show(ex.Message, "打开失败", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }
}
