namespace CherryHud.Services;

/// <summary>
/// Notification gateway (ADR-002 D3). Implementations must never throw:
/// permission denied = silent degradation (G3).
/// </summary>
public interface INotifier
{
    /// <summary>Fire-and-forget: never called from AlertEngine.Evaluate, never blocks.</summary>
    void Notify(AlertRaisedEventArgs e);
    void Notify(AlertClearedEventArgs e);
}
