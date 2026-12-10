using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Threading.Tasks;
using WinScan.Models;
using WinScan.Services;

namespace WinScan.ViewModels;

/// <summary>一台主机的汇总行（每台机器取「最近一次有效扫描」）。</summary>
public class HostSummaryRow
{
    public string Hostname { get; set; } = "";
    public DateTime LastScan { get; set; }
    public string LastScanText => LastScan.ToString("yyyy-MM-dd HH:mm");
    public string OsText { get; set; } = "";
    public string CpuText { get; set; } = "";
    public string MemoryText { get; set; } = "";
    public string DiskText { get; set; } = "";
    public int SoftwareCount { get; set; }
    public int RecordCount { get; set; }
}

/// <summary>跨设备汇总页：按主机分组，每台只展示最近一次扫描的关键硬件。</summary>
public class SummaryViewModel : ObservableObject
{
    private readonly HistoryStore _store = new();

    public ObservableCollection<HostSummaryRow> Hosts { get; } = new();

    public SummaryViewModel() { }

    private string _statusText = "正在读取…";
    public string StatusText { get => _statusText; set => Set(ref _statusText, value); }

    /// <summary>由主 VM 切到汇总页时调用。</summary>
    public async Task RefreshAsync()
    {
        try
        {
            var list = await _store.SearchAsync(null).ConfigureAwait(true);

            // 按主机名分组，组内取最新一条
            var groups = list.GroupBy(r => r.Hostname, StringComparer.OrdinalIgnoreCase);
            Hosts.Clear();

            foreach (var g in groups)
            {
                var ordered = g.OrderByDescending(r => r.ScannedAt).ToList();
                var latest = ordered.FirstOrDefault(r => r.DirExists);
                if (latest is null) continue;

                var snap = await ReportLoader.LoadAsync(latest.ReportDir).ConfigureAwait(true);
                if (snap is null) continue;

                Hosts.Add(new HostSummaryRow
                {
                    Hostname = snap.Hostname,
                    LastScan = snap.ScannedAt == default ? latest.ScannedAt : snap.ScannedAt,
                    OsText = snap.OsText,
                    CpuText = snap.CpuText,
                    MemoryText = snap.MemoryText,
                    DiskText = snap.DiskText,
                    SoftwareCount = snap.InstalledSoftwareCount,
                    RecordCount = ordered.Count,
                });
            }

            StatusText = Hosts.Count == 0
                ? "没有可汇总的主机（先跑一次采集）"
                : $"共 {Hosts.Count} 台主机 · 基于最近一次有效扫描";
        }
        catch (Exception ex)
        {
            StatusText = $"汇总失败：{ex.Message}";
        }
    }
}
