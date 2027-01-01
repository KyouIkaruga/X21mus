using System.Text.Json;
using X21mus.Core.Transfer;

namespace X21MAKER;

/// <summary>PC側ツールの設定（%APPDATA%\X21MAKER\settings.json）</summary>
public sealed class AppSettings
{
    public string? ComPort { get; set; }
    public int Baud { get; set; } = SerialSender.DefaultBaud;

    // ---- 曲データ（MIDI・音色ファイル・X1でのファイル名）----
    public string? MidiPath { get; set; }
    public string? TonePath { get; set; }
    public string X1Name { get; set; } = "";
    /// <summary>MIDI ごとに、前にその MIDI で変換したときの音色ファイルと X1でのファイル名（キーは MIDI の絶対パス）</summary>
    public Dictionary<string, SongMemo> Songs { get; set; } = new(StringComparer.OrdinalIgnoreCase);
    public bool Compress { get; set; }
    /// <summary>[ ファイルを選んで送信 ] で最後に選んだ X21</summary>
    public string? X21Path { get; set; }

    // ---- 窓 ----
    /// <summary>表示の大きさ（%。MainForm.Scales のどれか。最初は 100）</summary>
    public int ScalePercent { get; set; } = 100;
    /// <summary>窓の位置（大きさは倍率で決まるので覚えない）。まだなければ null</summary>
    public int? WindowX { get; set; }
    public int? WindowY { get; set; }

    public sealed class SongMemo
    {
        public string? Tone { get; set; }
        public string X1Name { get; set; } = "";
    }

    static string FilePath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "X21MAKER", "settings.json");

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(FilePath))
            {
                var s = JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(FilePath)) ?? new AppSettings();
                s.Songs = new Dictionary<string, SongMemo>(s.Songs, StringComparer.OrdinalIgnoreCase);
                return s;
            }
        }
        catch (Exception)
        {
            // 壊れていたら初期値で始める
        }
        return new AppSettings();
    }

    public void Save()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
        File.WriteAllText(FilePath, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
    }
}
