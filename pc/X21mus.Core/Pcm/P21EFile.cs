using System.Globalization;
using System.Text;

namespace X21mus.Core.Pcm;

/// <summary>
/// .P21E（PC の PCM の編集データ。PCM1 と PCM2 を1つのファイルに持つ。INI 形式、UTF-8 BOM なし、CRLF）。
/// 波形は持たず、スロットごとに元 WAV の場所と編集の設定を持つ。
/// <code>
/// [X21PCM]
/// Version=1
/// Rate=0
/// X1Name=Y007
/// MaxCount=16
/// Combo=1
///
/// [PCM1.Slot00]
/// Wav=PCM\kick.wav
/// WavAbs=D:\PCM\kick.wav
/// Name=KICK
/// ...
/// [PCM2.Slot00]
/// ...
/// </code>
/// </summary>
public static class P21EFile
{
    public const int Version = 1;
    static readonly UTF8Encoding Utf8NoBom = new(false);

    public sealed class LoadResult
    {
        public required PcmSet Pcm1 { get; init; }
        public required PcmSet Pcm2 { get; init; }
        /// <summary>X1用のファイル名（書いていなければ空）</summary>
        public required string X1Name { get; init; }
        /// <summary>元 WAV が見つからなかったスロット（PCM2 なら true, スロット番号, 探したパス）。PcmSet では未登録になる</summary>
        public required List<(bool Pcm2, int Slot, string Path)> Missing { get; init; }
    }

    public static void Save(string path, PcmSet pcm1, PcmSet pcm2, string x1Name)
    {
        if (pcm1.IsPcm2 || !pcm2.IsPcm2) throw new ArgumentException("PCM1 と PCM2 が逆です");
        if (pcm1.RateNo != pcm2.RateNo) throw new ArgumentException("PCM1 と PCM2 の周波数が違います");
        string full = Path.GetFullPath(path);
        string dir = Path.GetDirectoryName(full)!;
        var sb = new StringBuilder();
        sb.Append("[X21PCM]\n");
        sb.Append($"Version={Version}\n");
        sb.Append($"Rate={pcm1.RateNo}\n");
        sb.Append($"X1Name={x1Name}\n");
        sb.Append($"MaxCount={pcm1.MaxCount}\n");
        sb.Append($"Combo={pcm2.Combo}\n");
        WriteSlots(sb, "PCM1", pcm1, dir);
        WriteSlots(sb, "PCM2", pcm2, dir);
        File.WriteAllText(full, sb.ToString().Replace("\n", "\r\n"), Utf8NoBom);
    }

    static void WriteSlots(StringBuilder sb, string side, PcmSet set, string dir)
    {
        for (int i = 0; i < set.MaxCount; i++)
        {
            var s = set.Slots[i];
            if (s is null) continue;
            var e = s.Settings;
            sb.Append($"\n[{side}.Slot{i:D2}]\n");
            string? rel = RelativeWavPath(dir, s.WavPath);
            if (rel is not null) sb.Append($"Wav={rel}\n");
            sb.Append($"WavAbs={Path.GetFullPath(s.WavPath)}\n");
            sb.Append($"Name={s.Name}\n");
            if (s.Note is { } note) sb.Append($"Note={note}\n");
            sb.Append($"Channel={e.Channel}\n");
            sb.Append($"Reverse={B(e.Reverse)}\n");
            sb.Append($"Pitch={e.Pitch}\n");
            sb.Append($"Normalize={B(e.Normalize)}\n");
            sb.Append($"Gain={e.Gain.ToString("0.0", CultureInfo.InvariantCulture)}\n");
            sb.Append($"Limiter={B(e.Limiter)}\n");
            sb.Append($"HighBoost={B(e.HighBoost)}\n");
            sb.Append($"Resample={e.Resample}\n");
            sb.Append($"Dither={B(e.Dither)}\n");
        }
    }

    /// <summary>.P21E から見た相対パス。別のドライブなら null（WavAbs だけ書く）</summary>
    public static string? RelativeWavPath(string dir, string wavPath)
    {
        string wav = Path.GetFullPath(wavPath);
        if (!string.Equals(Path.GetPathRoot(dir), Path.GetPathRoot(wav), StringComparison.OrdinalIgnoreCase)) return null;
        return Path.GetRelativePath(dir, wav);
    }

    public static LoadResult Load(string path) => Parse(File.ReadAllText(path, Encoding.UTF8), Path.GetDirectoryName(Path.GetFullPath(path))!, File.Exists);

    /// <summary>読む。項目が欠けていたら初期値。WAV は相対パスを先に探し、なければ絶対パスを探す</summary>
    public static LoadResult Parse(string text, string dir, Func<string, bool> fileExists)
    {
        var sections = ParseIni(text);
        if (!sections.TryGetValue("X21PCM", out var head)) throw new InvalidDataException("P21E のファイルではありません");
        int rate = Int(head, "Rate", 0);
        var pcm1 = new PcmSet(rate, Int(head, "MaxCount", 16));
        var pcm2 = PcmSet.Pcm2(rate, Int(head, "Combo", 1));
        var missing = new List<(bool, int, string)>();

        foreach (var (name, kv) in sections)
        {
            if (name.Equals("X21PCM", StringComparison.OrdinalIgnoreCase)) continue;
            bool is2 = name.StartsWith("PCM2.Slot", StringComparison.OrdinalIgnoreCase);
            if (!is2 && !name.StartsWith("PCM1.Slot", StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException($"P21E の節の名前がおかしいです：[{name}]");
            var set = is2 ? pcm2 : pcm1;
            if (!int.TryParse(name.AsSpan(9), NumberStyles.None, CultureInfo.InvariantCulture, out int slot) || slot >= set.MaxCount)
                throw new InvalidDataException($"P21E のスロット番号がおかしいです：[{name}]");

            string? rel = kv.GetValueOrDefault("Wav");
            string? abs = kv.GetValueOrDefault("WavAbs");
            string? found = null;
            if (!string.IsNullOrEmpty(rel) && fileExists(Path.GetFullPath(Path.Combine(dir, rel)))) found = Path.GetFullPath(Path.Combine(dir, rel));
            else if (!string.IsNullOrEmpty(abs) && fileExists(abs)) found = abs;
            if (found is null)
            {
                missing.Add((is2, slot, !string.IsNullOrEmpty(rel) ? Path.GetFullPath(Path.Combine(dir, rel)) : abs ?? ""));
                continue;
            }

            var d = new PcmEditSettings();
            set.Slots[slot] = new PcmSlot
            {
                Name = kv.GetValueOrDefault("Name") is { Length: > 0 } nm ? nm : PcmSet.NameFromFile(found, slot),
                WavPath = found,
                Note = kv.TryGetValue("Note", out var nt) && int.TryParse(nt, NumberStyles.None, CultureInfo.InvariantCulture, out int nv) && nv <= 127 ? nv : null,
                Settings = new PcmEditSettings
                {
                    Channel = Enum(kv, "Channel", d.Channel),
                    Reverse = Bool(kv, "Reverse", d.Reverse),
                    Pitch = Int(kv, "Pitch", d.Pitch),
                    Normalize = Bool(kv, "Normalize", d.Normalize),
                    Gain = Dbl(kv, "Gain", d.Gain),
                    Limiter = Bool(kv, "Limiter", d.Limiter),
                    HighBoost = Bool(kv, "HighBoost", d.HighBoost),
                    Resample = Enum(kv, "Resample", d.Resample),
                    Dither = Bool(kv, "Dither", d.Dither),
                },
            };
        }
        return new LoadResult { Pcm1 = pcm1, Pcm2 = pcm2, X1Name = head.GetValueOrDefault("X1Name") ?? "", Missing = missing };
    }

    static Dictionary<string, Dictionary<string, string>> ParseIni(string text)
    {
        var r = new Dictionary<string, Dictionary<string, string>>(StringComparer.OrdinalIgnoreCase);
        Dictionary<string, string>? cur = null;
        foreach (string raw in text.Split('\n'))
        {
            string line = raw.Trim().TrimStart('\uFEFF');
            if (line.Length == 0 || line[0] == ';') continue;
            if (line[0] == '[' && line[^1] == ']')
            {
                cur = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                r[line[1..^1].Trim()] = cur;
                continue;
            }
            int eq = line.IndexOf('=');
            if (cur is null || eq <= 0) continue;
            cur[line[..eq].Trim()] = line[(eq + 1)..].Trim();
        }
        return r;
    }

    static string B(bool v) => v ? "1" : "0";

    static int Int(Dictionary<string, string> kv, string key, int def) =>
        kv.TryGetValue(key, out var v) && int.TryParse(v, NumberStyles.Integer, CultureInfo.InvariantCulture, out int r) ? r : def;

    static double Dbl(Dictionary<string, string> kv, string key, double def) =>
        kv.TryGetValue(key, out var v) && double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out double r) ? r : def;

    static bool Bool(Dictionary<string, string> kv, string key, bool def) =>
        kv.TryGetValue(key, out var v) ? v == "1" : def;

    static T Enum<T>(Dictionary<string, string> kv, string key, T def) where T : struct, System.Enum =>
        kv.TryGetValue(key, out var v) && System.Enum.TryParse<T>(v, true, out var r) ? r : def;
}
