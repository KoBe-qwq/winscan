using System.ComponentModel;
using System.Windows;
using System.Windows.Media.Animation;
using WinScan.ViewModels;

namespace WinScan;

public partial class MainWindow : Window
{
    private MainViewModel VM => (MainViewModel)DataContext;

    public MainWindow()
    {
        InitializeComponent();
        DataContext = new MainViewModel();
        VM.PropertyChanged += OnVmChanged;
    }

    private void OnVmChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(MainViewModel.IsScanning))
        {
            // 采集进行时，让 logo 上的扫描线往复扫动；停止时停掉
            if (FindResource("SweepStoryboard") is Storyboard sb)
            {
                if (VM.IsScanning) sb.Begin(this, true);
                else sb.Stop(this);
            }
        }
    }
}
