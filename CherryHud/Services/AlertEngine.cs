using System;
using System.Collections.Generic;
using System.Linq;

namespace CherryHud.Services;

/// <summary>
/// Pure alert engine implementing hysteresis + cooldown (ADR-002 D1/D2/D3).
///
/// State machine per rule: Calm -> Triggered -> (cooldown window) -> re-raise allowed.
/// - Raise when value >= ThresholdC.
/// - Clear when value <= ThresholdC - HysteresisC (never oscillates on the edge).
/// - Cooldown: no second AlertRaised for the same rule inside the cooldown window,
///   even if the threshold stays exceeded.
///
/// Thread-safety: a single short lock guards the state (comparison + timestamp,
/// no I/O, &lt; 5 ms/tick). Events are raised OUTSIDE the lock so a slow subscriber
/// never blocks the measurement thread.
/// </summary>
public sealed class AlertEngine : IAlertEngine
{
    private readonly object _lock = new();
    private readonly TimeProvider _clock;
    private readonly List<AlertRule> _rules;

    // Per-rule runtime state (keyed by metric id).
    private readonly Dictionary<string, RuleState> _states = new(StringComparer.Ordinal);

    private enum Phase { Calm, Triggered }

    private sealed class RuleState
    {
        public Phase Phase = Phase.Calm;
        public DateTimeOffset? LastRaisedAt;
    }

    public event EventHandler<AlertRaisedEventArgs>? AlertRaised;
    public event EventHandler<AlertClearedEventArgs>? AlertCleared;

    /// <param name="rules">Initial rules (snapshot; use SetRules to replace at runtime).</param>
    /// <param name="clock">Injected clock (BCL TimeProvider). Tests use a fake provider.</param>
    public AlertEngine(IEnumerable<AlertRule> rules, TimeProvider clock)
    {
        _clock = clock ?? throw new ArgumentNullException(nameof(clock));
        _rules = Sanitize(rules ?? Enumerable.Empty<AlertRule>());
    }

    /// <summary>
    /// Replaces the active rule set (called when settings change).
    /// Rules for removed metrics get their state reset.
    /// </summary>
    public void SetRules(IEnumerable<AlertRule> rules)
    {
        var sanitized = Sanitize(rules ?? Enumerable.Empty<AlertRule>());
        List<AlertRaisedEventArgs> raised = new();
        List<AlertClearedEventArgs> cleared = new();

        lock (_lock)
        {
            _rules.Clear();
            _rules.AddRange(sanitized);

            // Drop state for rules that no longer exist.
            var liveIds = new HashSet<string>(sanitized.Select(r => r.MetricId), StringComparer.Ordinal);
            foreach (var stale in _states.Keys.Where(id => !liveIds.Contains(id)).ToList())
            {
                _states.Remove(stale);
            }
        }
        // Events are intentionally not emitted on rule replacement (silent reconfiguration).
    }

    /// <summary>Filters invalid rules (empty id, non-positive hysteresis, negative cooldown).</summary>
    private static List<AlertRule> Sanitize(IEnumerable<AlertRule> rules)
    {
        var result = new List<AlertRule>();
        foreach (var rule in rules)
        {
            if (string.IsNullOrWhiteSpace(rule.MetricId)) continue;
            if (rule.HysteresisC < 0) continue;
            if (rule.Cooldown < TimeSpan.Zero) continue;
            if (double.IsNaN(rule.ThresholdC)) continue;
            result.Add(rule);
        }
        return result;
    }

    public void Evaluate(string metricId, double value, bool isAvailable)
    {
        if (string.IsNullOrEmpty(metricId)) return;
        if (double.IsNaN(value)) return;

        AlertRaisedEventArgs? raised = null;
        AlertClearedEventArgs? cleared = null;

        lock (_lock)
        {
            // Snapshot of rules for this metric (usually 0 or 1 rule).
            AlertRule? rule = null;
            foreach (var candidate in _rules)
            {
                if (string.Equals(candidate.MetricId, metricId, StringComparison.Ordinal))
                {
                    rule = candidate;
                    break;
                }
            }
            if (rule is null) return; // unknown metric: silently ignored

            if (!_states.TryGetValue(metricId, out var state))
            {
                state = new RuleState();
                _states[metricId] = state;
            }

            // Sensor unavailable (G3): silently inactive + state reset, never throws.
            if (!isAvailable)
            {
                if (state.Phase == Phase.Triggered)
                {
                    cleared = new AlertClearedEventArgs
                    {
                        MetricId = metricId,
                        ThresholdC = rule.ThresholdC,
                        Value = value,
                        Timestamp = _clock.GetUtcNow()
                    };
                }
                state.Phase = Phase.Calm;
                state.LastRaisedAt = null;
            }
            else if (state.Phase == Phase.Calm)
            {
                // Raise at threshold (inclusive).
                if (value >= rule.ThresholdC)
                {
                    state.Phase = Phase.Triggered;
                    state.LastRaisedAt = _clock.GetUtcNow();
                    raised = new AlertRaisedEventArgs
                    {
                        MetricId = metricId,
                        ThresholdC = rule.ThresholdC,
                        Value = value,
                        Timestamp = state.LastRaisedAt.Value
                    };
                }
            }
            else // Triggered
            {
                // Clear under threshold - hysteresis (inclusive).
                if (value <= rule.ThresholdC - rule.HysteresisC)
                {
                    state.Phase = Phase.Calm;
                    state.LastRaisedAt = null;
                    cleared = new AlertClearedEventArgs
                    {
                        MetricId = metricId,
                        ThresholdC = rule.ThresholdC,
                        Value = value,
                        Timestamp = _clock.GetUtcNow()
                    };
                }
                else if (value >= rule.ThresholdC)
                {
                    // Still above threshold: re-raise only if the cooldown has expired.
                    if (state.LastRaisedAt is null ||
                        _clock.GetUtcNow() - state.LastRaisedAt.Value >= rule.Cooldown)
                    {
                        state.LastRaisedAt = _clock.GetUtcNow();
                        raised = new AlertRaisedEventArgs
                        {
                            MetricId = metricId,
                            ThresholdC = rule.ThresholdC,
                            Value = value,
                            Timestamp = state.LastRaisedAt.Value
                        };
                    }
                }
            }
        }

        // Events OUTSIDE the lock (ADR-002 D3): a slow subscriber must not
        // block the measurement thread.
        if (raised is not null) AlertRaised?.Invoke(this, raised);
        if (cleared is not null) AlertCleared?.Invoke(this, cleared);
    }
}
