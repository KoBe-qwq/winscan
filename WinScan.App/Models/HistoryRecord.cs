using System;

namespace WinScan.Models;

/// <summary>一次成功（或带错误完成）的扫描记录，持久化到 SQLite。</summary>
public class HistoryRecord
{
    public long Id { get; set; }
    /// <summary>扫描开始时间（本地时区，显示用）。</summary>
    public DateTime ScannedAt { get; set; }
    /// <summary>主机名（来自 start 事件）。</summary>
    public string Hostname { get; set; } = "";
    /// <summary>采集模式：Full / Fast。</summary>
    public string Mode { get; set; } = "";
    /// <summary>运行时是否管理员。</summary>
    public bool IsAdmin { get; set; }
    /// <summary>是否脱敏输出。</summary>
    public bool Redact { get; set; }
    /// <summary>报告输出目录（绝对路径）。</summary>
    public string ReportDir { get; set; } = "";
    /// <summary>耗时（秒）。</summary>
    public double Sec { get; set; }
    public int Errors { get; set; }
    public int Warnings { get; set; }
    /// <summary>整体是否成功。</summary>
    public bool Ok { get; set; }

    // ===== 仅用于 UI 显示（不落库） =====
    /// <summary>报告目录是否仍存在（用户可能已移动/删除）。</summary>
    public bool DirExists { get; set; }

    /// <summary>列表展示用的时间文本。</summary>
    public string ScannedAtText => ScannedAt.ToString("yyyy-MM-dd HH:mm");

    /// <summary>权限显示文本（XAML 无法直接把 bool 切成中文）。</summary>
    public string AdminText => IsAdmin ? "管理员" : "普通权限";

    /// <summary>状态显示文本。</summary>
    public string OkText => Ok ? "成功" : "异常";

    /// <summary>下拉框展示用的一行摘要。</summary>
    public string SummaryWithTime => $"{ScannedAtText} · {Hostname} · {Mode} · {AdminText}";

    /// <summary>搜索/对比用的简短摘要。</summary>
    public string Summary => $"{Hostname} · {Mode} · {AdminText} · {(Redact ? "脱敏" : "原始")}";
}
