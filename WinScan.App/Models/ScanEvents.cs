using System;
using System.Collections.Generic;
using System.Text.Json;

namespace WinScan.Models;

/// <summary>collector.ps1 在 -MachineReadable 模式下输出的单行 JSON 事件。</summary>
public abstract record ScanEvent(string Type);

public record ScanEventStart(string Mode, string OutDir, bool IsAdmin, string Hostname) : ScanEvent("start");
public record ScanEventSection(string Name) : ScanEvent("section");
public record ScanEventStep(int Index, string Name, string Status, double? Sec, string? Message) : ScanEvent("step");
public record ScanEventLog(string Text, string Color) : ScanEvent("log");
public record ScanEventReport(string Dir, IReadOnlyList<string> Files) : ScanEvent("report");
public record ScanEventDone(bool Ok, int Errors, int Warnings, double Sec, string Dir) : ScanEvent("done");
public record ScanEventFatal(string Message) : ScanEvent("fatal");
public record ScanEventUnknown(string Raw) : ScanEvent("unknown");

/// <summary>把 collector.ps1 输出的每行文本解析为类型化事件。</summary>
public static class ScanEventParser
{
    public static ScanEvent Parse(string? line)
    {
        if (string.IsNullOrWhiteSpace(line)) return new ScanEventUnknown(line ?? "");
        var s = line.Trim();
        if (!s.StartsWith('{')) return new ScanEventUnknown(s);

        try
        {
            using var doc = JsonDocument.Parse(s);
            var root = doc.RootElement;
            if (!root.TryGetProperty("type", out var t)) return new ScanEventUnknown(s);
            var type = t.GetString() ?? "unknown";

            switch (type)
            {
                case "start":
                    return new ScanEventStart(Str(root, "mode"), Str(root, "outDir"), Bool(root, "isAdmin"), Str(root, "hostname"));
                case "section":
                    return new ScanEventSection(Str(root, "name"));
                case "step":
                    return new ScanEventStep(Int(root, "index"), Str(root, "name"), Str(root, "status"), Dbl(root, "sec"), StrOrNull(root, "message"));
                case "log":
                    return new ScanEventLog(Str(root, "text"), Str(root, "color"));
                case "report":
                    var files = new List<string>();
                    if (root.TryGetProperty("files", out var f) && f.ValueKind == JsonValueKind.Array)
                        foreach (var x in f.EnumerateArray()) files.Add(x.GetString() ?? "");
                    return new ScanEventReport(Str(root, "dir"), files);
                case "done":
                    return new ScanEventDone(Bool(root, "ok"), Int(root, "errors"), Int(root, "warnings"), Dbl(root, "sec") ?? 0, Str(root, "dir"));
                case "fatal":
                    return new ScanEventFatal(Str(root, "message"));
                default:
                    return new ScanEventUnknown(s);
            }
        }
        catch
        {
            return new ScanEventUnknown(s);
        }
    }

    private static string Str(JsonElement e, string name) => e.TryGetProperty(name, out var v) ? (v.GetString() ?? "") : "";
    private static string? StrOrNull(JsonElement e, string name)
        => e.TryGetProperty(name, out var v) && v.ValueKind != JsonValueKind.Null ? v.GetString() : null;
    private static bool Bool(JsonElement e, string name) => e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;
    private static int Int(JsonElement e, string name) => e.TryGetProperty(name, out var v) && v.TryGetInt32(out var i) ? i : 0;
    private static double? Dbl(JsonElement e, string name) => e.TryGetProperty(name, out var v) && v.TryGetDouble(out var d) ? d : null;
}
