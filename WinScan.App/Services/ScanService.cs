using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using WinScan.Models;

namespace WinScan.Services;

public class ScanOptions
{
    public string Mode { get; set; } = "Full";
    public bool Redact { get; set; }
    public string OutDir { get; set; } = "";
}

public class ScanResult
{
    public string? ReportDir { get; set; }
    public bool Ok { get; set; }
    public int Errors { get; set; }
    public int Warnings { get; set; }
    public double Sec { get; set; }
}

/// <summary>
/// 以子进程方式驱动 collector.ps1，解析其机器可读输出并通过 IProgress 回传 UI。
/// 经验：全链路 await，取消用 CancellationToken 自然终止进程，UI 更新走 IProgress（由 Progress 自动封送到 UI 线程）。
/// </summary>
public class ScanService
{
    public async Task<ScanResult?> RunAsync(ScanOptions options, IProgress<ScanEvent> progress, CancellationToken ct)
    {
        var collector = AppPaths.CollectorPath;
        if (!File.Exists(collector))
        {
            progress.Report(new ScanEventFatal($"找不到采集引擎：{collector}"));
            return null;
        }

        var sb = new StringBuilder();
        // 关键：先把控制台切到 UTF-8，否则中文 Windows 下 PowerShell 默认用 GBK(936) 输出，
        // 我们按 UTF-8 解码会得到方块乱码。
        sb.Append("-NoProfile -ExecutionPolicy Bypass ");
        sb.Append("-Command \"[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; ");
        sb.Append("& '").Append(collector).Append("' -MachineReadable -NoPause -Mode ").Append(options.Mode);
        if (options.Redact) sb.Append(" -Redact");
        if (!string.IsNullOrWhiteSpace(options.OutDir))
        {
            try { Directory.CreateDirectory(options.OutDir); } catch { /* ignore */ }
            sb.Append(" -OutDir '").Append(options.OutDir).Append("'");
        }
        sb.Append('"');

        var psi = new ProcessStartInfo
        {
            FileName = AppPaths.PowerShellExe,
            Arguments = sb.ToString(),
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };

        using var process = new Process { StartInfo = psi, EnableRaisingEvents = true };
        var tcs = new TaskCompletionSource<ScanResult?>(TaskCreationOptions.RunContinuationsAsynchronously);
        ScanResult? result = null;

        process.OutputDataReceived += (s, e) =>
        {
            if (e.Data is null) return;
            var ev = ScanEventParser.Parse(e.Data);
            progress.Report(ev);

            if (ev is ScanEventDone d)
                result = new ScanResult { ReportDir = d.Dir, Ok = d.Ok, Errors = d.Errors, Warnings = d.Warnings, Sec = d.Sec };
            else if (ev is ScanEventFatal)
                result ??= new ScanResult { Ok = false, Errors = 1 };
        };

        process.ErrorDataReceived += (s, e) =>
        {
            if (!string.IsNullOrEmpty(e.Data))
                progress.Report(new ScanEventLog(e.Data, "error"));
        };

        process.Exited += (s, e) =>
        {
            try { tcs.TrySetResult(result); } catch { /* ignore */ }
        };

        using var reg = ct.Register(() =>
        {
            try
            {
                if (!process.HasExited) process.Kill(entireProcessTree: true);
            }
            catch { /* ignore */ }
        });

        if (!process.Start())
        {
            progress.Report(new ScanEventFatal("无法启动 PowerShell 进程。"));
            return null;
        }
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();

        // 等待进程退出（Exited → tcs 完成）；取消令牌会杀掉进程从而触发退出
        try { await tcs.Task.ConfigureAwait(false); }
        catch { /* ignore */ }

        if (ct.IsCancellationRequested)
            progress.Report(new ScanEventLog("已停止采集。", "warn"));

        return result;
    }
}
