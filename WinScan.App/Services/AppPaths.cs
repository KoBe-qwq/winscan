using System;
using System.IO;

namespace WinScan.Services;

/// <summary>
/// 应用运行时的权威路径来源。
/// 经验：运行/启动路径必须来自可执行文件的真实目录（AppContext.BaseDirectory），
/// 不能用当前工作目录猜测，否则从不同位置启动会失败。
/// </summary>
public static class AppPaths
{
    public static string BaseDir => AppContext.BaseDirectory;

    public static string CollectorPath => Path.Combine(BaseDir, "collector.ps1");
    public static string ConfigPath => Path.Combine(BaseDir, "config.json");

    /// <summary>默认报告输出目录：用户本地应用数据下的 WinScan\Reports（可写、不污染安装目录）。</summary>
    public static string DefaultReportDir
    {
        get
        {
            var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "WinScan", "Reports");
            try { Directory.CreateDirectory(dir); } catch { /* ignore */ }
            return dir;
        }
    }

    /// <summary>优先使用 64 位 powershell.exe，避免 32 位进程漏读 64 位软件清单。</summary>
    public static string PowerShellExe
    {
        get
        {
            if (Environment.Is64BitOperatingSystem && !Environment.Is64BitProcess)
            {
                var sysNative = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                    "SysNative", "WindowsPowerShell", "v1.0", "powershell.exe");
                if (File.Exists(sysNative)) return sysNative;
            }
            var sys = Environment.GetFolderPath(Environment.SpecialFolder.System);
            var full = Path.Combine(sys, "WindowsPowerShell", "v1.0", "powershell.exe");
            return File.Exists(full) ? full : "powershell.exe";
        }
    }
}
