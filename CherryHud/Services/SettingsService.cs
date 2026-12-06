using System;

namespace CherryHud.Services;

public interface ISettingsService
{
    AppSettings Current { get; }
    void Save();
    event EventHandler<AppSettings>? SettingsChanged;
}

/// <summary>
/// Facade retro-compatible au-dessus de ConfigStore (F8).
/// Le vrai travail (migrations, atomicite, degradation) vit dans ConfigStore.
/// </summary>
public class SettingsService : ISettingsService
{
    private readonly ConfigStore _store;

    public AppSettings Current => _store.Current;

    public event EventHandler<AppSettings>? SettingsChanged;

    public SettingsService() : this(new ConfigStore())
    {
    }

    /// <summary>Constructeur testable (repertoire injecte via ConfigStore).</summary>
    public SettingsService(ConfigStore store)
    {
        _store = store;
        _store.ConfigChanged += (_, s) => SettingsChanged?.Invoke(this, s);
    }

    public void Save()
    {
        _store.Save();
    }
}
