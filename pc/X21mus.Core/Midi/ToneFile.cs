using System.Globalization;
using System.Text;

namespace X21mus.Core.Midi;

/// <summary>FM の音色の1オペレータ</summary>
public sealed record FmOperator(int Ar, int Dr, int Sr, int Rr, int Sl, int Tl, int Ks, int Mul, int Dt1, int Dt2);

/// <summary>FM の音色。Ops は OP1〜OP4 の順（レジスタは OP1＝+0、OP2＝+$10、OP3＝+$08、OP4＝+$18）</summary>
public sealed record FmTone(int Number, FmOperator[] Ops, int Pan, int Alg, int Fb, int OpMask, int Trps, string Name);

/// <summary>SSG の音色（音量のエンベロープ）。Env・Rel は 0〜15 の並び</summary>
public sealed record SsgTone(int Number, byte[] Env, int Spd, byte[] Rel, string Name);

public sealed class ToneFileException(int line, string message)
    : Exception(line > 0 ? $"{line}行目：{message}" : message)
{
    public int Line { get; } = line;
}

/// <summary>
/// 音色。音色ファイル（.txt。何曲かで使い回せる）に書く。書き方は次のとおり。
/// <code>
/// @1 {           FM の音色（番号 1〜128）
///   AR DR SR RR SL TL KS MUL DT1 DT2   ← OP1〜OP4 の4行
///   PAN ALG FB OP [TRPS]
///   "名前"
/// }
/// @S1 {          SSG の音色
///   ENV SPD REL
///   "名前"
/// }
/// </code>
/// </summary>
public sealed class ToneFile
{
    public Dictionary<int, FmTone> Fm { get; } = [];
    public Dictionary<int, SsgTone> Ssg { get; } = [];

    /// <summary>音色ごとの、文の中の場所（音色を書き換えて保存するとき）。"@1"・"@S1" → 中身の行と、} の行（1 から数える）</summary>
    public Dictionary<string, (int[] Body, int Close)> Places { get; } = [];

    public ToneFile Clone()
    {
        var r = new ToneFile();
        foreach (var (k, v) in Fm) r.Fm[k] = v;
        foreach (var (k, v) in Ssg) r.Ssg[k] = v;
        return r;
    }

    /// <summary>中身が同じか（record の == は配列の中身を比べないので）</summary>
    public static bool Same(FmTone? a, FmTone? b) =>
        a is null || b is null ? a is null && b is null : a with { Ops = b.Ops } == b && a.Ops.SequenceEqual(b.Ops);

    public static bool Same(SsgTone? a, SsgTone? b) =>
        a is null || b is null ? a is null && b is null
            : a with { Env = b.Env, Rel = b.Rel } == b && a.Env.SequenceEqual(b.Env) && a.Rel.SequenceEqual(b.Rel);

    /// <summary>UTF-8 として読めればそのまま、読めなければ Shift-JIS として読む</summary>
    public static string Decode(byte[] d)
    {
        try
        {
            return new UTF8Encoding(false, true).GetString(d).TrimStart('﻿');
        }
        catch (DecoderFallbackException)
        {
            Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
            return Encoding.GetEncoding(932).GetString(d);
        }
    }

    public static readonly (string Name, int Max)[] OpCols =
        [("AR", 31), ("DR", 31), ("SR", 31), ("RR", 15), ("SL", 15), ("TL", 127), ("KS", 3), ("MUL", 15), ("DT1", 7), ("DT2", 3)];

    public static ToneFile Parse(string text)
    {
        var r = new ToneFile();
        var seen = new Dictionary<string, int>();   // "@1"・"@S1" → 見出しの行
        var lines = text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n');
        int i = 0;
        while (i < lines.Length)
        {
            string s = StripComment(lines[i]).Trim();
            int headLine = i + 1;
            i++;
            if (s.Length == 0) continue;
            if (!s.StartsWith('@')) throw new ToneFileException(headLine, $"音色の始まり（@番号 {{）ではありません：{s}");

            // 見出し：@1 { / @S1 {（{ は次の行でもよい）
            string head = s[1..];
            bool hasBrace = head.EndsWith('{');
            if (hasBrace) head = head[..^1].Trim();
            bool ssg = head.StartsWith('S') || head.StartsWith('s');
            if (ssg) head = head[1..];
            if (!int.TryParse(head, NumberStyles.None, CultureInfo.InvariantCulture, out int no) || no is < 1 or > 128)
                throw new ToneFileException(headLine, $"音色の番号は 1〜128 です：{s}");
            if (!hasBrace)
            {
                while (i < lines.Length && StripComment(lines[i]).Trim().Length == 0) i++;
                if (i >= lines.Length || StripComment(lines[i]).Trim() != "{") throw new ToneFileException(headLine, "{ がありません");
                i++;
            }

            // } までの中身の行（空行・注釈だけの行は飛ばす）
            var body = new List<(int Line, string Text)>();
            bool closed = false;
            while (i < lines.Length)
            {
                string t = StripComment(lines[i]).Trim();
                i++;
                if (t.Length == 0) continue;
                if (t == "}")
                {
                    closed = true;
                    break;
                }
                body.Add((i, t));
            }
            if (!closed) throw new ToneFileException(headLine, "} がありません");

            // 同じ番号が2つあればエラー（2つの行番号を出す）
            string key = ssg ? $"@S{no}" : $"@{no}";
            if (seen.TryGetValue(key, out int first)) throw new ToneFileException(headLine, $"{key} が2つあります（{first}行目と{headLine}行目）");
            seen[key] = headLine;
            r.Places[key] = (body.Select(x => x.Line).ToArray(), i);
            if (ssg) r.Ssg[no] = ParseSsg(no, headLine, body);
            else r.Fm[no] = ParseFm(no, headLine, body);
        }
        return r;
    }

    static FmTone ParseFm(int no, int headLine, List<(int Line, string Text)> body)
    {
        if (body.Count != 6) throw new ToneFileException(headLine, $"@{no} の行の数が違います（オペレータ4行、PAN ALG FB OP TRPS の1行、名前の1行）");
        var ops = new FmOperator[4];
        for (int k = 0; k < 4; k++)
        {
            var (ln, t) = body[k];
            int[] v = Numbers(ln, t, 10, 10);
            for (int c = 0; c < 10; c++) Check(ln, OpCols[c].Name, v[c], 0, OpCols[c].Max);
            ops[k] = new FmOperator(v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9]);
        }
        var (pl, pt) = body[4];
        int[] p = Numbers(pl, pt, 4, 5);
        Check(pl, "PAN", p[0], 0, 3);
        Check(pl, "ALG", p[1], 0, 7);
        Check(pl, "FB", p[2], 0, 7);
        Check(pl, "OP", p[3], 0, 15);
        int trps = p.Length > 4 ? p[4] : 0;
        Check(pl, "TRPS", trps, -64, 63);
        return new FmTone(no, ops, p[0], p[1], p[2], p[3], trps, Name(body[5]));
    }

    static SsgTone ParseSsg(int no, int headLine, List<(int Line, string Text)> body)
    {
        if (body.Count != 2) throw new ToneFileException(headLine, $"@S{no} の行の数が違います（ENV SPD REL の1行、名前の1行）");
        var (ln, t) = body[0];
        var w = t.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (w.Length != 3) throw new ToneFileException(ln, $"列の数が違います（ENV SPD REL の3つ）：{t}");
        byte[] env = Levels(ln, "ENV", w[0]);
        if (!int.TryParse(w[1], NumberStyles.None, CultureInfo.InvariantCulture, out int spd)) throw new ToneFileException(ln, $"SPD が数ではありません：{w[1]}");
        Check(ln, "SPD", spd, 1, 255);
        byte[] rel = Levels(ln, "REL", w[2]);
        return new SsgTone(no, env, spd, rel, Name(body[1]));
    }

    static byte[] Levels(int ln, string col, string s)
    {
        return ParseLevels(s) ?? throw new ToneFileException(ln, $"{col} は 0〜F を並べます：{s}");
    }

    /// <summary>ENV・REL の文（0〜F の並び）を値にする。空か、ほかの文字があれば null</summary>
    public static byte[]? ParseLevels(string s)
    {
        var r = new byte[s.Length];
        for (int k = 0; k < s.Length; k++)
        {
            int v = HexValue(s[k]);
            if (v < 0) return null;
            r[k] = (byte)v;
        }
        return r.Length > 0 ? r : null;
    }

    public static string LevelsText(byte[] v) => string.Concat(v.Select(x => x.ToString("X1")));

    static int HexValue(char c) => c switch
    {
        >= '0' and <= '9' => c - '0',
        >= 'A' and <= 'F' => c - 'A' + 10,
        >= 'a' and <= 'f' => c - 'a' + 10,
        _ => -1,
    };

    static string Name((int Line, string Text) l)
    {
        var (ln, t) = l;
        if (t.Length < 2 || t[0] != '"' || t[^1] != '"') throw new ToneFileException(ln, $"名前は \"名前\" の形で書きます：{t}");
        return t[1..^1];
    }

    static int[] Numbers(int ln, string t, int min, int max)
    {
        var w = t.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        if (w.Length < min || w.Length > max)
            throw new ToneFileException(ln, min == max ? $"列の数が違います（{min}個）：{t}" : $"列の数が違います（{min}〜{max}個）：{t}");
        var r = new int[w.Length];
        for (int k = 0; k < w.Length; k++)
        {
            if (!int.TryParse(w[k], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out r[k]))
                throw new ToneFileException(ln, $"数ではありません：{w[k]}");
        }
        return r;
    }

    static void Check(int ln, string col, int v, int min, int max)
    {
        if (v < min || v > max) throw new ToneFileException(ln, $"{col} は {min}〜{max} です（{v}）");
    }

    /// <summary>; から行の終わりを消す（"名前" の中の ; は残す）</summary>
    internal static string StripComment(string s)
    {
        bool q = false;
        for (int k = 0; k < s.Length; k++)
        {
            if (s[k] == '"') q = !q;
            else if (s[k] == ';' && !q) return s[..k];
        }
        return s;
    }
}
