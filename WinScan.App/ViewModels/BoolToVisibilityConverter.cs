using System;
using System.Globalization;
using System.Windows;
using System.Windows.Data;

namespace WinScan.ViewModels;

/// <summary>true → Visible，false → Collapsed。用于页面切换的显隐。</summary>
public class BoolToVisibilityConverter : IValueConverter
{
    public static readonly BoolToVisibilityConverter Instance = new();

    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
        => value is bool b && b ? Visibility.Visible : Visibility.Collapsed;

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture)
        => Binding.DoNothing;
}
