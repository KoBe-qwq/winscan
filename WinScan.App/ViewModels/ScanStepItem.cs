namespace WinScan.ViewModels;

public enum StepStatus { Pending, Running, Ok, Fail }

public class ScanStepItem : ObservableObject
{
    private string _name = "";
    private StepStatus _status = StepStatus.Pending;
    private string _duration = "";
    private string? _message;

    public int Index { get; init; }

    public string Name
    {
        get => _name;
        set => Set(ref _name, value);
    }

    public StepStatus Status
    {
        get => _status;
        set
        {
            if (Set(ref _status, value))
            {
                OnPropertyChanged(nameof(StatusText));
                OnPropertyChanged(nameof(IsRunning));
                OnPropertyChanged(nameof(IsOk));
                OnPropertyChanged(nameof(IsFail));
            }
        }
    }

    public string Duration
    {
        get => _duration;
        set => Set(ref _duration, value);
    }

    public string? Message
    {
        get => _message;
        set => Set(ref _message, value);
    }

    public string StatusText => Status switch
    {
        StepStatus.Running => "采集中",
        StepStatus.Ok => "完成",
        StepStatus.Fail => "失败",
        _ => "等待",
    };

    public bool IsRunning => Status == StepStatus.Running;
    public bool IsOk => Status == StepStatus.Ok;
    public bool IsFail => Status == StepStatus.Fail;
}
