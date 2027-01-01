using System.Globalization;
using System.Text;

namespace X21mus.Core.Midi;

/// <summary>
/// 音色を音色ファイルの文に書く（X21Synth の音色の編集の保存）。
/// 変えた音色の値の行と名前の行だけを書き換え、ほかの行は1バイトも変えない
/// </summary>
public static class ToneText
{
    static readonly int[] OpWidth = [5, 3, 3, 3, 3, 4, 3, 4, 4, 4];     // template\TONES.txt の列の幅

    static string N(int v, int width) => v.ToString(CultureInfo.InvariantCulture).PadLeft(width);

    /// <summary>値の4行、PAN などの行、名前の行</summary>
    public static string[] Lines(FmTone t)
    {
        var r = new string[6];
        for (int k = 0; k < 4; k++)
        {
            var o = t.Ops[k];
            int[] v = [o.Ar, o.Dr, o.Sr, o.Rr, o.Sl, o.Tl, o.Ks, o.Mul, o.Dt1, o.Dt2];
            r[k] = string.Concat(v.Select((x, c) => N(x, OpWidth[c])));
        }
        r[4] = N(t.Pan, 5) + N(t.Alg, 4) + N(t.Fb, 3) + N(t.OpMask, 3) + N(t.Trps, 5);
        r[5] = $"   \"{t.Name}\"";
        return r;
    }

    public static string[] Lines(SsgTone t) =>
    [
        "  " + ToneFile.LevelsText(t.Env).PadRight(16) + N(t.Spd, 4) + "  " + ToneFile.LevelsText(t.Rel),
        $"  \"{t.Name}\"",
    ];

    static string[] Block(FmTone t)
    {
        var l = Lines(t);
        return ["", $"@{t.Number} {{", ";  AR DR SR RR SL  TL KS MUL DT1 DT2", .. l[..4], "; PAN ALG FB OP TRPS", .. l[4..], "}"];
    }

    static string[] Block(SsgTone t) => ["", $"@S{t.Number} {{", "; ENV              SPD  REL", .. Lines(t), "}"];

    /// <summary>名前に使える文字か（" と改行は書けない）</summary>
    public static bool ValidName(string name) => !name.Any(c => c == '"' || char.IsControl(c));

    /// <summary>
    /// 音色を書き換えた音色ファイルの中身を作る。書けない文字があれば EncoderFallbackException。
    /// 書いたあと読み直して、思ったとおりの音色になるか確かめる（ならなければ InvalidDataException）
    /// </summary>
    /// <param name="data">今のファイルの中身</param>
    /// <param name="before">data の音色（Places も使う）</param>
    /// <param name="after">書きたい音色。before にある番号は全部ある</param>
    public static byte[] Rewrite(byte[] data, ToneFile before, ToneFile after)
    {
        var enc = DetectEncoding(data);
        var lines = SplitLines(data);       // 行の終わりも含む
        byte[] nl = data.AsSpan().IndexOf("\r\n"u8) >= 0 || !data.Contains((byte)'\n') ? "\r\n"u8.ToArray() : "\n"u8.ToArray();

        void Put(string key, string[] text)
        {
            var body = before.Places[key].Body;
            for (int k = 0; k < body.Length; k++)
            {
                byte[] raw = lines[body[k] - 1];
                int end = raw.Length;
                while (end > 0 && raw[end - 1] is (byte)'\r' or (byte)'\n') end--;
                string old = enc.GetString(raw, 0, end);
                string code = ToneFile.StripComment(old);
                string tail = code.Length < old.Length ? old[code.TrimEnd().Length..] : "";     // 後ろのコメントは、間の空白ごと残す
                lines[body[k] - 1] = [.. enc.GetBytes(text[k] + tail), .. raw[end..]];
            }
        }

        foreach (var (no, t) in after.Fm)
            if (before.Fm.TryGetValue(no, out var b) && !ToneFile.Same(b, t)) Put($"@{no}", Lines(t));
        foreach (var (no, t) in after.Ssg)
            if (before.Ssg.TryGetValue(no, out var b) && !ToneFile.Same(b, t)) Put($"@S{no}", Lines(t));

        // 増やした音色は、同じ種類のいちばん後ろに書き足す（その種類がなければファイルの終わり）
        void Add(bool ssg, IEnumerable<string[]> blocks)
        {
            var text = blocks.SelectMany(x => x).ToList();
            if (text.Count == 0) return;
            int at = before.Places.Where(p => p.Key.StartsWith("@S", StringComparison.Ordinal) == ssg).Select(p => p.Value.Close).DefaultIfEmpty(0).Max();
            int index = at > 0 ? at - 1 : lines.Count - 1;      // この行の後ろに足す
            byte[] add = text.SelectMany(x => enc.GetBytes(x).Concat(nl)).ToArray();
            if (index < 0) lines.Add(add);
            else lines[index] = [.. lines[index], .. (lines[index].Length > 0 && lines[index][^1] is (byte)'\n' or (byte)'\r' ? [] : nl), .. add];
        }
        Add(false, after.Fm.Where(x => !before.Fm.ContainsKey(x.Key)).OrderBy(x => x.Key).Select(x => Block(x.Value)));
        Add(true, after.Ssg.Where(x => !before.Ssg.ContainsKey(x.Key)).OrderBy(x => x.Key).Select(x => Block(x.Value)));

        byte[] r = lines.SelectMany(x => x).ToArray();
        ToneFile check;
        try { check = ToneFile.Parse(ToneFile.Decode(r)); }
        catch (ToneFileException ex) { throw new InvalidDataException($"書いた中身を読み直せません（{ex.Message}）", ex); }
        bool same = check.Fm.Count == after.Fm.Count && check.Ssg.Count == after.Ssg.Count
            && after.Fm.All(x => ToneFile.Same(check.Fm.GetValueOrDefault(x.Key), x.Value))
            && after.Ssg.All(x => ToneFile.Same(check.Ssg.GetValueOrDefault(x.Key), x.Value));
        if (!same) throw new InvalidDataException("書いた中身を読み直すと、音色が違ってしまいます");
        return r;
    }

    /// <summary>UTF-8 で、半角英数字以外がある（か、BOM がある）ときだけ UTF-8。ほかは Shift-JIS（Shift-JIS だけを読めるエディタでも開けるように）</summary>
    public static Encoding DetectEncoding(byte[] d)
    {
        if (d.Any(x => x >= 0x80))
        {
            try
            {
                new UTF8Encoding(false, true).GetCharCount(d);
                return new UTF8Encoding(false, true);
            }
            catch (DecoderFallbackException)
            {
                // UTF-8 ではない
            }
        }
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        return Encoding.GetEncoding(932, EncoderFallback.ExceptionFallback, DecoderFallback.ReplacementFallback);
    }

    /// <summary>\r\n・\n・\r で行に分ける（行の終わりも含む）。Shift-JIS・UTF-8 の2バイト目以降に \r・\n は出てこない</summary>
    static List<byte[]> SplitLines(byte[] d)
    {
        var r = new List<byte[]>();
        int start = 0;
        for (int i = 0; i < d.Length; i++)
        {
            if (d[i] == '\r' && i + 1 < d.Length && d[i + 1] == '\n') i++;
            else if (d[i] is not ((byte)'\r' or (byte)'\n')) continue;
            r.Add(d[start..(i + 1)]);
            start = i + 1;
        }
        if (start < d.Length) r.Add(d[start..]);
        return r;
    }
}
