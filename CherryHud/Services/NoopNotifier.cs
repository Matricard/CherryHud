namespace CherryHud.Services;

/// <summary>
/// Default notifier: alerts stay internal (events only), no OS notification.
/// Used until the macOS UserNotifications notifier is wired (F3 UI step)
/// and in all unit tests.
/// </summary>
public sealed class NoopNotifier : INotifier
{
    public static readonly NoopNotifier Instance = new();

    private NoopNotifier() { }

    public void Notify(AlertRaisedEventArgs e) { /* no-op by design */ }
    public void Notify(AlertClearedEventArgs e) { /* no-op by design */ }
}
