using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;

namespace WinScan.Services;

/// <summary>从 report.json 提取的关键对比/汇总字段（不依赖 collector 内部全部结构）。</summary>
public class ReportSnapshot
{
    public string Hostname { get; set; } = "";
    public DateTime ScannedAt { get; set; }
    public string OsText { get; set; } = "";
    public string CpuText { get; set; } = "";       // "Intel N95 (4C/4T)"
    public string MemoryText { get; set; } = "";    // "15.79 GB"
    public string GpuText { get; set; } = "";       // "Intel UHD Graphics"
    public string DiskText { get; set; } = "";      // "SSD 476.94 GB (健康)"
    public string UacText { get; set; } = "";       // "UAC 已被完全关闭"
    public string DefenderText { get; set; } = "";  // "实时保护开 · 签名 2026-..."
    public int InstalledSoftwareCount { get; set; }
    public Dictionary<string, string> Software { get; set; } = new(); // name -> version
}

/// <summary>只读加载 report.json，抽取 P3 对比/汇总用到的字段。</summary>
public static class ReportLoader
{
    public static async Task<ReportSnapshot?> LoadAsync(string reportDir)
    {
        var path = Path.Combine(reportDir, "report.json");
        if (!File.Exists(path)) return null;

        try
        {
            using var stream = File.OpenRead(path);
            using var doc = await JsonDocument.ParseAsync(stream).ConfigureAwait(false);
            var root = doc.RootElement;

            var snap = new ReportSnapshot();

            // meta
            if (root.TryGetProperty("meta", out var meta))
            {
                snap.Hostname = Str(meta, "hostname");
                var s = Str(meta, "scanTimeLocal");
                if (DateTime.TryParse(s, out var t)) snap.ScannedAt = t;
            }

            // os
            if (root.TryGetProperty("os", out var os))
            {
                var c = Str(os, "caption");
                var v = Str(os, "version");
                snap.OsText = string.IsNullOrEmpty(c) ? v : $"{c} {v}".Trim();
            }

            // cpu 数组
            if (root.TryGetProperty("cpu", out var cpu) && cpu.ValueKind == JsonValueKind.Array)
            {
                var parts = new List<string>();
                foreach (var c in cpu.EnumerateArray())
                {
                    var name = Str(c, "name");
                    var cores = Int(c, "cores");
                    var threads = Int(c, "threads");
                    if (!string.IsNullOrEmpty(name))
                        parts.Add(cores > 0 ? $"{name} ({cores}C/{threads}T)" : name);
                }
                snap.CpuText = string.Join("; ", parts);
            }

            // memory
            if (root.TryGetProperty("memory", out var mem))
            {
                var totalGB = Dbl(mem, "totalGB");
                snap.MemoryText = totalGB > 0 ? $"{totalGB:0.00} GB" : Str(mem, "totalText");
            }

            // gpu 数组
            if (root.TryGetProperty("gpu", out var gpu) && gpu.ValueKind == JsonValueKind.Array)
            {
                var parts = new List<string>();
                foreach (var g in gpu.EnumerateArray())
                {
                    var n = Str(g, "name");
                    if (!string.IsNullOrEmpty(n)) parts.Add(n);
                }
                snap.GpuText = string.Join("; ", parts);
            }

            // storage.physicalDisks
            if (root.TryGetProperty("storage", out var st) &&
                st.TryGetProperty("physicalDisks", out var pd) &&
                pd.ValueKind == JsonValueKind.Array)
            {
                var parts = new List<string>();
                foreach (var d in pd.EnumerateArray())
                {
                    var media = Str(d, "media");
                    var size = Str(d, "sizeText");
                    var health = Str(d, "health");
                    parts.Add($"{media} {size} ({health})");
                }
                snap.DiskText = string.Join("; ", parts);
            }

            // security.uac / defender
            if (root.TryGetProperty("security", out var sec))
            {
                if (sec.TryGetProperty("uac", out var uac))
                    snap.UacText = Str(uac, "levelText");

                if (sec.TryGetProperty("defender", out var def))
                {
                    var rtp = Bool(def, "realTimeProtection") ? "实时保护开" : "实时保护关";
                    var sig = Str(def, "signatureUpdated");
                    snap.DefenderText = string.IsNullOrEmpty(sig) ? rtp : $"{rtp} · 签名 {sig}";
                }
            }

            // software.items
            if (root.TryGetProperty("software", out var sw) &&
                sw.TryGetProperty("items", out var items) &&
                items.ValueKind == JsonValueKind.Array)
            {
                foreach (var it in items.EnumerateArray())
                {
                    var name = Str(it, "name");
                    if (string.IsNullOrEmpty(name)) continue;
                    var ver = Str(it, "version");
                    snap.Software[name] = ver;
                }
                snap.InstalledSoftwareCount = snap.Software.Count;
            }

            return snap;
        }
        catch
        {
            return null;
        }
    }

    private static string Str(JsonElement e, string name)
        => e.TryGetProperty(name, out var v) ? (v.GetString() ?? "") : "";
    private static int Int(JsonElement e, string name)
        => e.TryGetProperty(name, out var v) && v.TryGetInt32(out var i) ? i : 0;
    private static double Dbl(JsonElement e, string name)
        => e.TryGetProperty(name, out var v) && v.TryGetDouble(out var d) ? d : 0;
    private static bool Bool(JsonElement e, string name)
        => e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;
}
