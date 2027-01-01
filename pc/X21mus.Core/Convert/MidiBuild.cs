using X21mus.Core.Midi;
using X21mus.Core.Pcm;
using X21mus.Core.Transfer;

namespace X21mus.Core.Convert;

/// <summary>
/// MIDI ファイルと音色ファイルから曲データ .X21 を作って保存する。
/// .X21 は MIDI と同じフォルダに「X1でのファイル名.X21」（大文字）で書く
/// </summary>
public static class MidiBuild
{
    public sealed class Result
    {
        public required X21Result X21 { get; init; }
        public required string X21Path { get; init; }
        public required List<string> Log { get; init; }
        /// <summary>X1 へ送るデータ（送るデータの並び。種類1＝曲データ）</summary>
        public byte[] Packet => X21Packet.Build(X21Packet.TypeSong, X21.File);
    }

    /// <summary>変換して .X21 を保存する。打ち込みやファイルのまちがいは MidiConvertException（1つずつのメッセージ）</summary>
    public static Result Build(string midiPath, string tonePath, string x1Name, bool compress)
    {
        var (x21, x21Path) = Convert(midiPath, tonePath, x1Name, compress);
        File.WriteAllBytes(x21Path, x21.File);
        return new Result { X21 = x21, X21Path = x21Path, Log = x21.Warnings };
    }

    /// <summary>変換だけして、保存はしない（保存する場所も返す）。変換に PCM は使わない（曲と PCM の紐づけはない）</summary>
    public static (X21Result X21, string X21Path) Convert(string midiPath, string tonePath, string x1Name, bool compress)
    {
        if (!P21File.IsValidX1Name(x1Name)) throw new MidiConvertException([$"X1でのファイル名は半角英数字と記号 {P21File.X1NameSymbols} の8文字までです：{x1Name}"]);
        SmfFile smf = Read(midiPath, "MIDI", SmfFile.Load);
        ToneFile tones;
        try { tones = ToneFile.Parse(ToneFile.Decode(File.ReadAllBytes(Exists(tonePath, "音色")))); }
        catch (ToneFileException ex) { throw new MidiConvertException([$"{Path.GetFileName(tonePath)} の {ex.Message}"]); }
        var song = MidiConverter.Convert(smf, tones);
        var x21 = X21Builder.Build(song, x1Name, compress);
        return (x21, Path.Combine(Path.GetDirectoryName(Path.GetFullPath(midiPath))!, x1Name.ToUpperInvariant() + ".X21"));
    }

    static string Exists(string path, string what) =>
        File.Exists(path) ? path : throw new MidiConvertException([$"{what} のファイルが見つかりません：{path}"]);

    static T Read<T>(string path, string what, Func<string, T> load)
    {
        try { return load(Exists(path, what)); }
        catch (InvalidDataException ex) { throw new MidiConvertException([$"{Path.GetFileName(path)}：{ex.Message}"]); }
    }

    /// <summary>変換の結果の要約（ログ欄用）</summary>
    public static string Summary(X21Result x)
    {
        double sec = x.TotalTicks * MidiDriver.TickSeconds;
        var sb = new System.Text.StringBuilder();
        sb.Append($"曲データ {x.File.Length:N0} バイト");
        if ((x.File[5] & 1) != 0) sb.Append($"（展開後 {x.StreamLength:N0}）");
        sb.Append($"、{(int)sec / 60:00}:{(int)sec % 60:00}");
        sb.Append(x.LoopTick is null ? "（ループなし）" : $"（ループ {x.LoopTick.Value * MidiDriver.TickSeconds:0.0}秒から）");
        if (x.StartTick is not null) sb.Append($"、開始位置 {x.StartTick.Value * MidiDriver.TickSeconds:0.0}秒");
        return sb.ToString();
    }
}
