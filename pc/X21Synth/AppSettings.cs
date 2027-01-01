using System.Text.Json;

namespace X21Synth;

/// <summary>X21Synth の設定（%APPDATA%\X21Synth\settings.json）</summary>
public sealed class AppSettings
{
    /// <summary>1つ目・2つ目のデバイスに選んだ MIDI 入力の名前（なしは null）</summary>
    public string? Input1 { get; set; }
    public string? Input2 { get; set; }
    /// <summary>最後に開いた音色ファイル（.txt）と PCM（.P21）</summary>
    public string? TonePath { get; set; }
    public string? PcmPath { get; set; }
    /// <summary>音量（%）。OPM1・OPM2・SSG・PCM の順</summary>
    public int[] Volume { get; set; } = [100, 100, 100, 100];

    static string FilePath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "X21Synth", "settings.json");

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(FilePath))
                return JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(FilePath)) ?? new AppSettings();
        }
        catch (Exception)
        {
            // 壊れていたら初期値で始める
        }
        return new AppSettings();
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch (Exception)
        {
            // 残せなくても動きは変わらない
        }
    }
}
