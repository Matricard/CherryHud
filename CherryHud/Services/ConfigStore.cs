using System;
using System.Collections.Generic;
using System.IO;
using System.Text.Json;

namespace CherryHud.Services;

/// <summary>Version du schema de configuration. Incrementer + ajouter un Migrations[x] a chaque changement de structure.</summary>
public static class ConfigSchema
{
    /// <summary>Derniere version du schema. Doit rester == nombre de migrations - 1.</summary>
    public const int CurrentVersion = 2;

    /// <summary>Migrations incrementales : Migrations[i] transforme la version (i+1) en (i+2).</summary>
    private static readonly Action<AppSettings>[] Migrations =
    {
        // v1 -> v2 : SchemaVersion introduit. Les fichiers v1 n'ont pas le champ
        // (absent = v1 implicite) ; MetricOrder peut contenir des ids obsoletes -> sanitize.
        settings =>
        {
            settings.MetricOrder = settings.GetSanitizedMetricOrder();
            settings.SchemaVersion = 2;
        }
    };

    /// <summary>
    /// Applique les migrations depuis la version lue jusqu'a CurrentVersion.
    /// schemaVersionLue : version reelle du fichier source (0 = champ absent = v1 implicite).
    /// Indispensable car la propriete SchemaVersion de l'objet a deja sa valeur par defaut (CurrentVersion)
    /// quand la colonne est absente du JSON.
    /// </summary>
    public static bool Migrate(AppSettings settings, int schemaVersionLue)
    {
        settings.SchemaVersion = schemaVersionLue < 1 ? 1 : schemaVersionLue;

        bool migrated = false;
        while (settings.SchemaVersion < CurrentVersion)
        {
            Migrations[settings.SchemaVersion - 1](settings);
            migrated = true;
        }
        return migrated;
    }
}

/// <summary>Store de configuration : chargement avec migrations, degradation gracieuse, sauvegarde atomique.</summary>
public interface IConfigStore
{
    AppSettings Current { get; }
    /// <summary>Retourne false en cas d'echec d'ecriture (jamais d'exception).</summary>
    bool Save();
    event EventHandler<AppSettings>? ConfigChanged;
}

public class ConfigStore : IConfigStore
{
    internal const string SettingsFileName = "settings.json";
    internal const string BackupFileName = SettingsFileName + ".bak";

    private static readonly string DefaultDirectory = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
        "CherryHud");

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true
    };

    private readonly string _directory;
    private readonly string _settingsPath;
    private readonly string _backupPath;

    public AppSettings Current { get; private set; }

    public event EventHandler<AppSettings>? ConfigChanged;

    /// <summary>Constructeur prod : ~/Library/Application Support/CherryHud.</summary>
    public ConfigStore() : this(DefaultDirectory)
    {
    }

    /// <summary>Constructeur testable : injecte un repertoire.</summary>
    public ConfigStore(string directory)
    {
        _directory = directory;
        _settingsPath = Path.Combine(directory, SettingsFileName);
        _backupPath = Path.Combine(directory, BackupFileName);
        Current = Load();
    }

    private AppSettings Load()
    {
        var (loaded, versionLue) = TryLoadFromFile(_settingsPath);
        if (loaded != null)
        {
            ConfigSchema.Migrate(loaded, versionLue);
            return loaded;
        }

        var (backup, versionBackup) = TryLoadFromFile(_backupPath);
        if (backup != null)
        {
            ConfigSchema.Migrate(backup, versionBackup);
            return backup;
        }

        return CreateDefaults();
    }

    /// <summary>Retourne (settings, version de schema lue) ; (null, 0) si absent/illisible/corrompu.</summary>
    private static (AppSettings? Settings, int VersionLue) TryLoadFromFile(string path)
    {
        try
        {
            if (!File.Exists(path))
            {
                return (null, 0);
            }
            string json = File.ReadAllText(path);
            var settings = JsonSerializer.Deserialize<AppSettings>(json, JsonOptions);
            if (settings == null)
            {
                return (null, 0);
            }
            // Lit la version AVANT que la propriete par defaut ne masque l'absence :
            // on relit le JSON brut pour savoir si la colonne existait.
            using var doc = JsonDocument.Parse(json);
            int versionLue = doc.RootElement.TryGetProperty("SchemaVersion", out var v) && v.TryGetInt32(out var vi) ? vi : 0;
            return (settings, versionLue);
        }
        catch
        {
            return (null, 0);
        }
    }

    private static AppSettings CreateDefaults()
    {
        var defaultSettings = new AppSettings();
        if (!FpsService.IsLaptop())
        {
            defaultSettings.ShowBattery = false;
        }
        return defaultSettings;
    }

    public bool Save()
    {
        try
        {
            if (!Directory.Exists(_directory))
            {
                Directory.CreateDirectory(_directory);
            }

            Current.SchemaVersion = ConfigSchema.CurrentVersion;
            string json = JsonSerializer.Serialize(Current, JsonOptions);

            if (File.Exists(_settingsPath))
            {
                try
                {
                    File.Copy(_settingsPath, _backupPath, overwrite: true);
                }
                catch
                {
                    // Backup impossible -> le save prime.
                }
            }

            string tmpPath = _settingsPath + ".tmp";
            File.WriteAllText(tmpPath, json);
            File.Move(tmpPath, _settingsPath, overwrite: true);

            ConfigChanged?.Invoke(this, Current);
            return true;
        }
        catch
        {
            return false;
        }
    }
}
