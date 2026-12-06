using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using CherryHud.Services;
using Xunit;

namespace CherryHud.Tests;

/// <summary>Deterministic clock for AlertEngine tests (ADR-002 D2). No real waiting.</summary>
public sealed class FakeClock : TimeProvider
{
    public DateTimeOffset Now { get; set; } = new(2026, 1, 1, 0, 0, 0, TimeSpan.Zero);

    public override DateTimeOffset GetUtcNow() => Now;

    public void Advance(TimeSpan delta) => Now = Now.Add(delta);
}

public class AlertEngineTests
{
    // T-F3.1 — Raise at the exact threshold boundary, not below.
    [Fact]
    public void Raise_Fires_At_Exact_Threshold_Not_Below()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", ThresholdC: 90, HysteresisC: 3.0, Cooldown: TimeSpan.FromMinutes(5))
        }, clock);

        int raised = 0;
        engine.AlertRaised += (_, _) => raised++;

        engine.Evaluate("cpu", 89.99, isAvailable: true);
        Assert.Equal(0, raised);                    // sous le seuil : rien

        engine.Evaluate("cpu", 90.0, isAvailable: true);
        Assert.Equal(1, raised);                    // frontière EXACTE : lève (>= inclusif)
    }

    // T-F3.2 — Clear at the exact lower hysteresis boundary, not above.
    [Fact]
    public void Clear_Fires_At_Exact_Hysteresis_Boundary_Not_Above()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, TimeSpan.FromMinutes(5))
        }, clock);

        int cleared = 0;
        engine.AlertCleared += (_, _) => cleared++;

        engine.Evaluate("cpu", 95, isAvailable: true);   // Triggered
        engine.Evaluate("cpu", 87.1, isAvailable: true); // au-dessus de 87.0 : reste déclenché
        Assert.Equal(0, cleared);

        engine.Evaluate("cpu", 87.0, isAvailable: true); // frontière EXACTE : clear (<= inclusif)
        Assert.Equal(1, cleared);
    }

    // T-F3.3 — Dead zone: no oscillation between the two thresholds.
    [Fact]
    public void No_Oscillation_In_Hysteresis_Zone()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("gpu", 90, 3.0, TimeSpan.FromMinutes(5))
        }, clock);

        int raised = 0, cleared = 0;
        engine.AlertRaised += (_, _) => raised++;
        engine.AlertCleared += (_, _) => cleared++;

        engine.Evaluate("gpu", 95, isAvailable: true);  // raise
        Assert.Equal(1, raised);

        foreach (var v in new[] { 89.9, 88.0, 87.1, 89.5, 88.5 })
            engine.Evaluate("gpu", v, isAvailable: true);

        Assert.Equal(1, raised);
        Assert.Equal(0, cleared);
    }

    // T-F3.4 — No re-raise before expiry; allowed at the exact expiry (>=).
    [Fact]
    public void Cooldown_Blocks_ReRaise_Until_Exact_Expiry()
    {
        var clock = new FakeClock();
        var cooldown = TimeSpan.FromMinutes(5);
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, cooldown)
        }, clock);

        int raised = 0;
        engine.AlertRaised += (_, _) => raised++;

        engine.Evaluate("cpu", 95, isAvailable: true);   // raise #1 à t0
        Assert.Equal(1, raised);

        clock.Advance(cooldown - TimeSpan.FromSeconds(1));
        engine.Evaluate("cpu", 96, isAvailable: true);   // dans la fenêtre : silencieux
        Assert.Equal(1, raised);

        clock.Advance(TimeSpan.FromSeconds(1));          // expiry EXACT
        engine.Evaluate("cpu", 96, isAvailable: true);   // >= cooldown : re-raise autorisé
        Assert.Equal(2, raised);
    }

    // T-F3.5 — Cooldown measured from the last EMITTED raise, not Triggered entry.
    [Fact]
    public void Cooldown_Measured_From_Last_Raised_Not_From_Triggered_Entry()
    {
        var clock = new FakeClock();
        var cooldown = TimeSpan.FromMinutes(5);
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, cooldown)
        }, clock);

        int raised = 0;
        engine.AlertRaised += (_, _) => raised++;

        engine.Evaluate("cpu", 95, isAvailable: true);   // raise #1 à t0
        clock.Advance(TimeSpan.FromMinutes(6));
        engine.Evaluate("cpu", 95, isAvailable: true);   // raise #2 à t+6min
        Assert.Equal(2, raised);

        clock.Advance(TimeSpan.FromMinutes(1));
        engine.Evaluate("cpu", 95, isAvailable: true);
        Assert.Equal(2, raised);
    }

    // T-F3.6 — isAvailable=false while Triggered: clear emitted + full reset.
    [Fact]
    public void SensorUnavailable_While_Triggered_Emits_Clear_And_Resets()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, TimeSpan.FromMinutes(5))
        }, clock);

        int raised = 0, cleared = 0;
        engine.AlertRaised += (_, _) => raised++;
        engine.AlertCleared += (_, _) => cleared++;

        engine.Evaluate("cpu", 95, isAvailable: true);   // Triggered
        engine.Evaluate("cpu", 0, isAvailable: false);   // capteur perdu

        Assert.Equal(1, raised);
        Assert.Equal(1, cleared);

        // Reset COMPLET : LastRaisedAt=null aussi -> re-cross immédiat, sans cooldown résiduel.
        engine.Evaluate("cpu", 95, isAvailable: true);
        Assert.Equal(2, raised);
    }

    [Fact]
    public void SensorUnavailable_While_Calm_Emits_Nothing()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, TimeSpan.FromMinutes(5))
        }, clock);

        int raised = 0, cleared = 0;
        engine.AlertRaised += (_, _) => raised++;
        engine.AlertCleared += (_, _) => cleared++;

        engine.Evaluate("cpu", 50, isAvailable: false);  // Calm + indispo : silence total
        Assert.Equal(0, raised);
        Assert.Equal(0, cleared);
    }

    // T-F3.7 — Sanitize: STRICT filter (no append — cf. distinction F8).
    [Theory]
    [InlineData("", 90, 3.0)]
    [InlineData("   ", 90, 3.0)]
    public void Invalid_Rule_With_Bad_Id_Is_Dropped(string metricId, double threshold, double hyst)
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule(metricId, threshold, hyst, TimeSpan.FromMinutes(5))
        }, clock);

        int raised = 0;
        engine.AlertRaised += (_, _) => raised++;

        engine.Evaluate(metricId, 99, isAvailable: true);
        Assert.Equal(0, raised);   // règle filtrée : aucune alerte, jamais d'exception
    }

    [Fact]
    public void Invalid_Rules_Negative_Hysteresis_Cooldown_NaN_Threshold_Are_Dropped()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("bad1", 90, -1.0, TimeSpan.FromMinutes(5)),
            new AlertRule("bad2", 90, 3.0, TimeSpan.FromDays(-1)),
            new AlertRule("bad3", double.NaN, 3.0, TimeSpan.FromMinutes(5)),
            new AlertRule("good", 90, 3.0, TimeSpan.FromMinutes(5))
        }, clock);

        int raised = 0;
        engine.AlertRaised += (_, _) => raised++;

        engine.Evaluate("bad1", 99, isAvailable: true);
        engine.Evaluate("bad2", 99, isAvailable: true);
        engine.Evaluate("bad3", 99, isAvailable: true);
        Assert.Equal(0, raised);

        engine.Evaluate("good", 95, isAvailable: true);
        Assert.Equal(1, raised);
    }

    // T-F3.8 — NaN and empty/unknown metricId: silently ignored, no state created.
    [Fact]
    public void NaN_Value_And_Unknown_Metric_Are_Silently_Ignored()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, TimeSpan.FromMinutes(5))
        }, clock);

        int raised = 0, cleared = 0;
        engine.AlertRaised += (_, _) => raised++;
        engine.AlertCleared += (_, _) => cleared++;

        engine.Evaluate("cpu", double.NaN, isAvailable: true);
        engine.Evaluate("", 99, isAvailable: true);
        engine.Evaluate("metric_inexistee", 99, isAvailable: true);
        Assert.Equal(0, raised);
        Assert.Equal(0, cleared);

        engine.Evaluate("cpu", 95, isAvailable: true);
        Assert.Equal(1, raised);
    }

    // T-F3.9 — SetRules is silent and purges state of removed rules.
    [Fact]
    public void SetRules_Is_Silent_And_Resets_State_Of_Removed_Rules()
    {
        var clock = new FakeClock();
        var cooldown = TimeSpan.FromMinutes(5);
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, cooldown)
        }, clock);

        int raised = 0, cleared = 0;
        engine.AlertRaised += (_, _) => raised++;
        engine.AlertCleared += (_, _) => cleared++;

        engine.Evaluate("cpu", 95, isAvailable: true);   // Triggered
        Assert.Equal(1, raised);

        engine.SetRules(Array.Empty<AlertRule>());      // reconfiguration silencieuse
        Assert.Equal(1, raised);
        Assert.Equal(0, cleared);

        engine.SetRules(new[] { new AlertRule("cpu", 90, 3.0, cooldown) });
        engine.Evaluate("cpu", 95, isAvailable: true);
        Assert.Equal(2, raised);
    }

    // T-F3.10 — N parallel threads: no exception, no duplicate raise.
    [Fact]
    public void Parallel_Evaluate_Is_Thread_Safe_With_No_Duplicate_Raise()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, TimeSpan.FromMinutes(5))
        }, clock);

        int raised = 0;
        engine.AlertRaised += (_, _) => Interlocked.Increment(ref raised);

        var threads = Enumerable.Range(0, 8).Select(_ => new Thread(() =>
        {
            for (int i = 0; i < 500; i++)
                engine.Evaluate("cpu", 95, isAvailable: true);
        })).ToList();

        foreach (var t in threads) t.Start();
        foreach (var t in threads) t.Join();

        // FakeClock figé -> 2e levée toujours bloquée par le cooldown : exactement 1 raise.
        Assert.Equal(1, raised);
    }

    // T-F3.11 — Slow subscriber: Evaluate never blocks (events outside lock, D3).
    [Fact]
    public void Slow_Subscriber_Does_Not_Block_Evaluate()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, TimeSpan.FromMinutes(5))
        }, clock);

        var started = new ManualResetEventSlim(false);
        var release = new ManualResetEventSlim(false);
        engine.AlertRaised += (_, _) => { started.Set(); release.Wait(TimeSpan.FromSeconds(5)); };

        var evaluateTask = Task.Run(() => engine.Evaluate("cpu", 95, isAvailable: true));

        Assert.True(started.Wait(TimeSpan.FromSeconds(2)));
        release.Set();
        Assert.True(evaluateTask.Wait(TimeSpan.FromSeconds(2)));
    }

    // T-F3.12 — Event payload conforms to contract §1.3.
    [Fact]
    public void Raised_EventArgs_Carry_Contract_Fields()
    {
        var clock = new FakeClock();
        var engine = new AlertEngine(new[]
        {
            new AlertRule("cpu", 90, 3.0, TimeSpan.FromMinutes(5))
        }, clock);

        AlertRaisedEventArgs? captured = null;
        engine.AlertRaised += (_, e) => captured = e;

        engine.Evaluate("cpu", 93.5, isAvailable: true);

        Assert.NotNull(captured);
        Assert.Equal("cpu", captured!.MetricId);
        Assert.Equal(90, captured.ThresholdC);
        Assert.Equal(93.5, captured.Value);
        Assert.Equal(clock.Now, captured.Timestamp);   // horloge injectée, pas DateTime.UtcNow
    }

    // T-F3.13 — Crashing notifier: exception swallowed, monitoring intact (G3).
    [Fact]
    public void AlertNotifier_Swallows_Notifier_Crash()
    {
        var signal = new ManualResetEventSlim(false);
        var crashing = new ThrowingNotifier(signal);
        var gateway = new AlertNotifier(crashing);

        var args = new AlertRaisedEventArgs
        {
            MetricId = "cpu", ThresholdC = 90, Value = 95, Timestamp = DateTimeOffset.UtcNow
        };

        gateway.Notify(args);   // ne doit JAMAIS propager l'exception
        Assert.True(signal.Wait(TimeSpan.FromSeconds(2)));
    }

    private sealed class ThrowingNotifier : INotifier
    {
        private readonly ManualResetEventSlim _signal;
        public ThrowingNotifier(ManualResetEventSlim signal) => _signal = signal;
        public void Notify(AlertRaisedEventArgs e) { _signal.Set(); throw new InvalidOperationException("boom"); }
        public void Notify(AlertClearedEventArgs e) { }
    }

    // T-F3.14 — Constructor: null clock throws, null rules tolerated.
    [Fact]
    public void Constructor_Null_Clock_Throws_Null_Rules_Is_Tolerated()
    {
        Assert.Throws<ArgumentNullException>(() =>
            new AlertEngine(Array.Empty<AlertRule>(), null!));

        var engine = new AlertEngine(null!, new FakeClock());
        engine.Evaluate("cpu", 99, isAvailable: true);          // aucune règle -> silence
    }
}
