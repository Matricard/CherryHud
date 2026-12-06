using System;
using System.Threading.Tasks;

namespace CherryHud.Services;

/// <summary>
/// Async gateway around an INotifier: decouples AlertEngine from the notifier,
/// swallows every exception (permission denied, notifier crash) so a failing
/// notification can never break the monitoring loop (G3).
/// </summary>
public sealed class AlertNotifier
{
    private readonly INotifier _inner;

    public AlertNotifier(INotifier inner)
    {
        _inner = inner ?? throw new ArgumentNullException(nameof(inner));
    }

    /// <summary>Fire-and-forget with silent degradation.</summary>
    public void Notify(AlertRaisedEventArgs e)
    {
        Task.Run(() =>
        {
            try { _inner.Notify(e); }
            catch { /* silent degradation: G3 */ }
        });
    }

    public void Notify(AlertClearedEventArgs e)
    {
        Task.Run(() =>
        {
            try { _inner.Notify(e); }
            catch { /* silent degradation: G3 */ }
        });
    }
}
