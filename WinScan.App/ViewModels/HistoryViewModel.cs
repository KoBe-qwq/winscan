using System;
using System.Collections.ObjectModel;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Input;
using WinScan.Models;
using WinScan.Services;

namespace WinScan.ViewModels;

/// <summary>历史记录页视图模型：列表 / 搜索 / 打开报告 / 打开目录 / 删除。</summary>
public class HistoryViewModel : ObservableObject
{
    private readonly HistoryStore _store = new();

    public ObservableCollection<HistoryRecord> Records { get; } = new();

    public HistoryViewModel()
    {
        SearchCommand = new RelayCommand(async _ => await RefreshAsync(SearchText).ConfigureAwait(true));
        OpenReportCommand = new RelayCommand(p => OpenReport(p as HistoryRecord), p => p is HistoryRecord);
        OpenFolderCommand = new RelayCommand(p => OpenFolder(p as HistoryRecord), p => p is HistoryRecord);
        DeleteCommand = new RelayCommand(async p => await DeleteAsync(p as HistoryRecord).ConfigureAwait(true), p => p is HistoryRecord);
        ClearAllCommand = new RelayCommand(async _ => await ClearAllAsync().ConfigureAwait(true));
    }

    // ===== 绑定属性 =====
    private string _searchText = "";
    public string SearchText
    {
        get => _searchText;
        set
        {
            if (Set(ref _searchText, value))
                CommandManager.InvalidateRequerySuggested();
        }
    }

    private string _statusText = "";
    public string StatusText { get => _statusText; set => Set(ref _statusText, value); }

    private bool _isEmpty;
    public bool IsEmpty { get => _isEmpty; set => Set(ref _isEmpty, value); }

    // ===== 命令 =====
    public ICommand SearchCommand { get; }
    public ICommand OpenReportCommand { get; }
    public ICommand OpenFolderCommand { get; }
    public ICommand DeleteCommand { get; }
    public ICommand ClearAllCommand { get; }

    /// <summary>由主 VM 在应用启动/切到历史页时调用。</summary>
    public async Task RefreshAsync(string? keyword = null)
    {
        try
        {
            var list = await _store.SearchAsync(keyword ?? SearchText).ConfigureAwait(true);
            Records.Clear();
            foreach (var r in list) Records.Add(r);
            IsEmpty = Records.Count == 0;
            StatusText = IsEmpty
                ? (string.IsNullOrWhiteSpace(SearchText) ? "暂无历史记录" : "没有匹配的记录")
                : $"共 {Records.Count} 条";
        }
        catch (Exception ex)
        {
            StatusText = $"读取历史失败：{ex.Message}";
        }
    }

    private void OpenReport(HistoryRecord? rec)
    {
        if (rec is null || !rec.DirExists)
        {
            if (rec is not null) MessageBox.Show("该报告目录已不存在，可能被移动或删除。", "WinScan", MessageBoxButton.OK, MessageBoxImage.Information);
            return;
        }
        var html = Path.Combine(rec.ReportDir, "report.html");
        try
        {
            if (File.Exists(html))
                Process.Start(new ProcessStartInfo(html) { UseShellExecute = true });
            else
                OpenFolder(rec);
        }
        catch (Exception ex) { MessageBox.Show(ex.Message, "打开失败", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }

    private void OpenFolder(HistoryRecord? rec)
    {
        if (rec is null || !Directory.Exists(rec.ReportDir))
        {
            if (rec is not null) MessageBox.Show("该报告目录已不存在，可能被移动或删除。", "WinScan", MessageBoxButton.OK, MessageBoxImage.Information);
            return;
        }
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"\"{rec.ReportDir}\"") { UseShellExecute = false }); }
        catch (Exception ex) { MessageBox.Show(ex.Message, "打开失败", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }

    private async Task DeleteAsync(HistoryRecord? rec)
    {
        if (rec is null) return;
        var ok = MessageBox.Show(
            $"删除该历史记录？（不会删除报告文件）\n\n{rec.Summary}\n{rec.ScannedAtText}",
            "确认删除", MessageBoxButton.YesNo, MessageBoxImage.Question);
        if (ok != MessageBoxResult.Yes) return;

        try
        {
            await _store.DeleteAsync(rec.Id).ConfigureAwait(true);
            Records.Remove(rec);
            IsEmpty = Records.Count == 0;
            StatusText = IsEmpty ? "暂无历史记录" : $"共 {Records.Count} 条";
        }
        catch (Exception ex) { MessageBox.Show($"删除失败：{ex.Message}", "WinScan", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }

    private async Task ClearAllAsync()
    {
        var ok = MessageBox.Show(
            "清空全部历史记录？（不会删除任何报告文件）",
            "确认清空", MessageBoxButton.YesNo, MessageBoxImage.Warning);
        if (ok != MessageBoxResult.Yes) return;

        try
        {
            await _store.ClearAsync().ConfigureAwait(true);
            Records.Clear();
            IsEmpty = true;
            StatusText = "暂无历史记录";
        }
        catch (Exception ex) { MessageBox.Show($"清空失败：{ex.Message}", "WinScan", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }
}
