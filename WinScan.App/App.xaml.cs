using System;
using System.IO;
using System.Windows;
using System.Windows.Threading;
using WinScan.Services;

namespace WinScan;

public partial class App : Application
{
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        // 全局兜底：未处理异常写日志 + 弹窗，避免静默崩溃
        DispatcherUnhandledException += (s, args) =>
        {
            try
            {
                var log = Path.Combine(AppPaths.BaseDir, "error.log");
                File.AppendAllText(log, $"[{DateTime.Now:o}] {args.Exception}\n\n");
            }
            catch { /* ignore */ }
            MessageBox.Show(args.Exception.ToString(), "WinScan 发生错误", MessageBoxButton.OK, MessageBoxImage.Error);
            args.Handled = true;
        };
    }
}
