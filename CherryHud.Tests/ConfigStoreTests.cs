using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using CherryHud.Services;
using Xunit;

namespace CherryHud.Tests;

/// <summary>Tests F8 — ConfigStore (migrations, degradation gracieuse, Save atomique).</summary>
public sealed class ConfigStoreTests : IDisposable
{
    private readonly string _dir;

    public ConfigStoreTests()
    {
        _dir = Path.Combine(Path.GetTempPath(), "CherryHud.Tests.F8", Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(_dir);
    }

    public void Dispose()
    {
        try { Directory.Delete(_dir, recursive: true); } catch { /* best-effort */ }
    }

    private string SettingsPath => Path.Combine(_dir, "settings.json");
    private string BackupPath => Path.Combine(_dir, "settings.json.bak");
    private string TmpPath => SettingsPath + ".tmp";

    private static void WriteJson(string path, string json) => File.WriteAllText(path, json);

    [Fact]
    public void Load_AucunFichier_RetourneDefaults_SansException()
    {
        var store = new ConfigStore(_dir);

        Assert.NotNull(store.Current);
        // Invariant : meme logique que l'ancien SettingsService.Load (IsLaptop -> ShowBattery).
        Assert.Equal(store.Current.ShowBattery, FpsService.IsLaptop());
    }

    [Fact]
    public void Load_JsonV1SansSchemaVersion_MigreVersV2()
    {
        WriteJson(SettingsPath, """{"MetricOrder": ["cpu", "gpu"]}""");

        var store = new ConfigStore(_dir);

        Assert.Equal(ConfigSchema.CurrentVersion, store.Current.SchemaVersion);
        Assert.True(new[] { "cpu", "gpu" }.All(store.Current.MetricOrder.Contains));
    }

    [Fact]
    public void Load_MetricOrderAvecIdObsolete_SanitizeEtMigre()
    {
        WriteJson(SettingsPath, """{"MetricOrder": ["cpu", "metric_inexistee", "gpu"]}""");

        var store = new ConfigStore(_dir);

        Assert.DoesNotContain("metric_inexistee", store.Current.MetricOrder);
        Assert.Contains("cpu", store.Current.MetricOrder);
        Assert.Equal(ConfigSchema.CurrentVersion, store.Current.SchemaVersion);
    }

    [Fact]
    public void Load_JsonPrincipalCorrompu_RestaurBackup()
    {
        WriteJson(SettingsPath, "{ json === INVALIDE !!!");
        WriteJson(BackupPath, """{"MetricOrder": ["gpu"], "SchemaVersion": 2}""");

        var store = new ConfigStore(_dir);

        Assert.Equal(new[] { "gpu" }, store.Current.MetricOrder);
        Assert.Equal(2, store.Current.SchemaVersion);
    }

    [Fact]
    public void Load_JsonCorrompuSansBackup_RetourneDefaults_SansException()
    {
        WriteJson(SettingsPath, "pas du JSON du tout");

        var store = new ConfigStore(_dir);

        Assert.NotNull(store.Current);
        Assert.Equal(ConfigSchema.CurrentVersion, store.Current.SchemaVersion);
    }

    [Fact]
    public void Load_ProprieteInconnue_IgnorSansErreur()
    {
        WriteJson(SettingsPath, """{"MetricOrder": ["cpu"], "ChampFuturV3": 42}""");

        var store = new ConfigStore(_dir);

        Assert.True(new[] { "cpu" }.All(store.Current.MetricOrder.Contains));
    }

    [Fact]
    public void Save_EcritFichier_StampeVersion_EmetEvenement()
    {
        var store = new ConfigStore(_dir);
        AppSettings? recu = null;
        store.ConfigChanged += (_, s) => recu = s;

        bool ok = store.Save();

        Assert.True(ok);
        Assert.True(File.Exists(SettingsPath));
        Assert.False(File.Exists(TmpPath), "Le tmp doit avoir ete renomme");
        using var doc = JsonDocument.Parse(File.ReadAllText(SettingsPath));
        Assert.Equal(ConfigSchema.CurrentVersion, doc.RootElement.GetProperty("SchemaVersion").GetInt32());
        Assert.Same(store.Current, recu);
    }

    [Fact]
    public void Save_DepuisExistant_BackupContientVersionPrecedente()
    {
        WriteJson(SettingsPath, """{"MetricOrder": ["gpu"], "SchemaVersion": 2}""");
        var store = new ConfigStore(_dir);
        store.Current.MetricOrder = new List<string> { "cpu" };

        store.Save();

        using var bak = JsonDocument.Parse(File.ReadAllText(BackupPath));
        Assert.Equal(new[] { "gpu" }, bak.RootElement.GetProperty("MetricOrder").EnumerateArray()
            .Select(e => e.GetString()).ToArray());
    }

    [Fact]
    public void Save_TmpOrphelin_EcraseAuSaveSuivant()
    {
        WriteJson(TmpPath, "residu d'un save crashé");
        var store = new ConfigStore(_dir);

        bool ok = store.Save();

        Assert.True(ok);
        Assert.False(File.Exists(TmpPath));
        using var doc = JsonDocument.Parse(File.ReadAllText(SettingsPath));
        Assert.Equal(ConfigSchema.CurrentVersion, doc.RootElement.GetProperty("SchemaVersion").GetInt32());
    }

    [Fact]
    public void Save_RepertoireInexistant_CreeLeRepertoire()
    {
        var sousDir = Path.Combine(_dir, "introuvable");
        var store = new ConfigStore(sousDir);

        bool ok = store.Save();

        Assert.True(ok);
        Assert.True(File.Exists(Path.Combine(sousDir, "settings.json")));
    }

    [Fact]
    public void Save_EchecEcriture_RetourneFalse_SansException()
    {
        var bloc = Path.Combine(_dir, "bloque");
        File.WriteAllText(bloc, "pas un repertoire");
        var store = new ConfigStore(Path.Combine(bloc, "sub"));

        bool ok = store.Save();

        Assert.False(ok);
    }

    [Fact]
    public void SettingsService_Facade_RelayeConfigChanged()
    {
        var store = new ConfigStore(_dir);
        var svc = new SettingsService(store);
        AppSettings? recu = null;
        svc.SettingsChanged += (_, s) => recu = s;

        svc.Save();

        Assert.Same(store.Current, recu);
        Assert.Same(store.Current, svc.Current);
    }
}
