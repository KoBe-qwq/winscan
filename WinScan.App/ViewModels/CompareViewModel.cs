using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Threading.Tasks;
using System.Windows.Input;
using WinScan.Models;
using WinScan.Services;

namespace WinScan.ViewModels;

/// <summary>一条「字段对比」行：左值 / 右值 / 是否变化。</summary>
public class DiffRow
{
    public string Label { get; set; } = "";
    public string LeftValue { get; set; } = "";
    public string RightValue { get; set; } = "";
    public bool Changed { get; set; }
}

/// <summary>一条「软件差异」行：新增 / 移除 / 版本不同。</summary>
public class SoftwareDiffRow
{
    public string Kind { get; set; } = "";       // 新增 / 移除 / 版本变化
    public string Name { get; set; } = "";
    public string LeftVersion { get; set; } = "";
    public string RightVersion { get; set; } = "";
}

/// <summary>对比页：让用户选两条历史记录，对比硬件 / 软件 / 安全差异。</summary>
public class CompareViewModel : ObservableObject
{
    private readonly HistoryStore _store = new();

    public ObservableCollection<HistoryRecord> AllRecords { get; } = new();
    public ObservableCollection<DiffRow> HardwareDiff { get; } = new();
    public ObservableCollection<DiffRow> SecurityDiff { get; } = new();
    public ObservableCollection<SoftwareDiffRow> SoftwareDiff { get; } = new();

    public CompareViewModel()
    {
        LeftOptionsTitle = "左边（旧）";
        RightOptionsTitle = "右边（新）";

        CompareCommand = new RelayCommand(async _ => await DoCompareAsync().ConfigureAwait(true), _ => LeftRecord != null && RightRecord != null);
    }

    // ===== 绑定 =====
    private HistoryRecord? _leftRecord;
    public HistoryRecord? LeftRecord
    {
        get => _leftRecord;
        set { if (Set(ref _leftRecord, value)) CommandManager.InvalidateRequerySuggested(); }
    }

    private HistoryRecord? _rightRecord;
    public HistoryRecord? RightRecord
    {
        get => _rightRecord;
        set { if (Set(ref _rightRecord, value)) CommandManager.InvalidateRequerySuggested(); }
    }

    public string LeftOptionsTitle { get; }
    public string RightOptionsTitle { get; }

    private string _summaryText = "请选择两条历史记录，然后点「开始对比」";
    public string SummaryText { get => _summaryText; set => Set(ref _summaryText, value); }

    public ICommand CompareCommand { get; }

    /// <summary>由主 VM 在切到对比页时调用：拉取全部历史供选择。</summary>
    public async Task RefreshAsync()
    {
        try
        {
            var list = await _store.SearchAsync(null).ConfigureAwait(true);
            AllRecords.Clear();
            foreach (var r in list) AllRecords.Add(r);

            // 默认选最近两条
            if (AllRecords.Count >= 2)
            {
                LeftRecord = AllRecords[1];  // 较旧
                RightRecord = AllRecords[0]; // 较新
            }
            else if (AllRecords.Count == 1)
            {
                LeftRecord = RightRecord = AllRecords[0];
            }
        }
        catch (Exception ex)
        {
            SummaryText = $"读取历史失败：{ex.Message}";
        }
    }

    private async Task DoCompareAsync()
    {
        if (LeftRecord is null || RightRecord is null) return;
        if (!LeftRecord.DirExists || !RightRecord.DirExists)
        {
            SummaryText = "所选记录的报告目录已不存在，无法对比。";
            return;
        }

        SummaryText = "正在读取报告…";

        var left = await ReportLoader.LoadAsync(LeftRecord.ReportDir).ConfigureAwait(true);
        var right = await ReportLoader.LoadAsync(RightRecord.ReportDir).ConfigureAwait(true);

        if (left is null || right is null)
        {
            SummaryText = "读取 report.json 失败。";
            return;
        }

        // 硬件 diff
        HardwareDiff.Clear();
        AddDiff(HardwareDiff, "操作系统", left.OsText, right.OsText);
        AddDiff(HardwareDiff, "CPU", left.CpuText, right.CpuText);
        AddDiff(HardwareDiff, "内存", left.MemoryText, right.MemoryText);
        AddDiff(HardwareDiff, "GPU", left.GpuText, right.GpuText);
        AddDiff(HardwareDiff, "磁盘", left.DiskText, right.DiskText);

        // 安全 diff
        SecurityDiff.Clear();
        AddDiff(SecurityDiff, "UAC", left.UacText, right.UacText);
        AddDiff(SecurityDiff, "Defender", left.DefenderText, right.DefenderText);

        // 软件 diff
        SoftwareDiff.Clear();
        var leftKeys = new HashSet<string>(left.Software.Keys);
        var rightKeys = new HashSet<string>(right.Software.Keys);

        foreach (var k in rightKeys.Except(leftKeys).OrderBy(x => x))
            SoftwareDiff.Add(new SoftwareDiffRow { Kind = "新增", Name = k, LeftVersion = "—", RightVersion = right.Software[k] });

        foreach (var k in leftKeys.Except(rightKeys).OrderBy(x => x))
            SoftwareDiff.Add(new SoftwareDiffRow { Kind = "移除", Name = k, LeftVersion = left.Software[k], RightVersion = "—" });

        foreach (var k in leftKeys.Intersect(rightKeys).OrderBy(x => x))
        {
            if (!string.Equals(left.Software[k], right.Software[k], StringComparison.OrdinalIgnoreCase))
                SoftwareDiff.Add(new SoftwareDiffRow { Kind = "版本变化", Name = k, LeftVersion = left.Software[k], RightVersion = right.Software[k] });
        }

        var swSummary = $"软件差异：新增 {rightKeys.Except(leftKeys).Count()} 项 · 移除 {leftKeys.Except(rightKeys).Count()} 项 · 版本变化 {leftKeys.Intersect(rightKeys).Count(k => !string.Equals(left.Software[k], right.Software[k], StringComparison.OrdinalIgnoreCase))} 项";
        SummaryText = $"{LeftRecord.Hostname} ({LeftRecord.ScannedAtText})  vs  {RightRecord.Hostname} ({RightRecord.ScannedAtText})   |   {swSummary}";
    }

    private static void AddDiff(ObservableCollection<DiffRow> list, string label, string lv, string rv)
    {
        list.Add(new DiffRow
        {
            Label = label,
            LeftValue = string.IsNullOrEmpty(lv) ? "—" : lv,
            RightValue = string.IsNullOrEmpty(rv) ? "—" : rv,
            Changed = !string.Equals(lv, rv, StringComparison.Ordinal),
        });
    }
}
