using System;

namespace CherryHud.Services;

/// <summary>
/// Pure temperature-threshold alert engine (F3). Consumes measurements,
/// emits raise/clear events. No macOS API access: fully testable in CI.
/// Thread-safe: Evaluate may be called from the measurement thread (ADR-002 D3).
/// </summary>
public interface IAlertEngine
{
    /// <summary>
    /// Evaluates one measurement against the rules for <paramref name="metricId"/>.
    /// Cheap by design (comparison + timestamp update, no I/O): &lt; 5 ms per tick.
    /// </summary>
    /// <param name="metricId">Metric identifier, e.g. "cpu", "gpu".</param>
    /// <param name="value">Measured value (Celsius for temperature metrics).</param>
    /// <param name="isAvailable">false = sensor unavailable: rule silently inactive, state reset.</param>
    void Evaluate(string metricId, double value, bool isAvailable);

    event EventHandler<AlertRaisedEventArgs>? AlertRaised;
    event EventHandler<AlertClearedEventArgs>? AlertCleared;
}

/// <summary>
/// Persisted alert rule (F3). Lives inside AppSettings (ADR-002 D4) and is
/// versioned by ConfigStore migrations (F8).
/// </summary>
public sealed record AlertRule(
    string MetricId,        // e.g. "cpu", "gpu"
    double ThresholdC,      // raise threshold, e.g. 90
    double HysteresisC,     // e.g. 3.0 -> raise at 90, clear at 87
    TimeSpan Cooldown);     // minimum delay between two notifications of the same rule

/// <summary>Payload raised when a threshold is crossed upward.</summary>
public sealed class AlertRaisedEventArgs : EventArgs
{
    public required string MetricId { get; init; }
    public required double ThresholdC { get; init; }
    public required double Value { get; init; }
    public required DateTimeOffset Timestamp { get; init; }
}

/// <summary>Payload raised when the value falls back under threshold - hysteresis.</summary>
public sealed class AlertClearedEventArgs : EventArgs
{
    public required string MetricId { get; init; }
    public required double ThresholdC { get; init; }
    public required double Value { get; init; }
    public required DateTimeOffset Timestamp { get; init; }
}
