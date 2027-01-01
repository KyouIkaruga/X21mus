using System.Text;

namespace X21mus.Core.Pcm;

/// <summary>
/// .P21（X1 用の PCM。PCM1 と PCM2 を1つのファイルに持つ）。
/// 先頭16バイト：`P21F`、形式の版（1）、周波数の番号、PCM1 の部分の長さ（3）、PCM2 の部分の長さ（3）、予備（5）。
/// 続けて PCM1 の部分（.N1X と同じ形）、PCM2 の部分（.N2X と同じ形）。使わない側は長さ 0 で、部分を置かない。
/// X1 は部分ごとに、前の .N1X・.N2X と同じ処理で読む
/// </summary>
public static class P21File
{
    public const string Magic = "P21F";
    public const byte Version = 1;
    public const int HeaderSize = 16;

    public sealed record Contents(int RateNo, NdxFile? Pcm1, NdxFile? Pcm2);

    /// <summary>作る。登録したスロットがない側は置かない（どちらもなければエラー）。周波数は両方で同じこと</summary>
    public static byte[] Build(NdxFile? pcm1, NdxFile? pcm2)
    {
        if (pcm1 is not null && pcm1.Waves.All(w => w is null)) pcm1 = null;
        if (pcm2 is not null && pcm2.Waves.All(w => w is null)) pcm2 = null;
        if (pcm1 is null && pcm2 is null) throw new InvalidDataException("音が1つも登録されていません");
        if (pcm1 is not null && pcm2 is not null && pcm1.RateNo != pcm2.RateNo) throw new InvalidDataException("PCM1 と PCM2 の周波数が違います");
        if (pcm1 is { IsPcm2: true } || pcm2 is { IsPcm2: false }) throw new ArgumentException("PCM1 と PCM2 が逆です");
        byte[] a = pcm1?.ToBytes() ?? [], b = pcm2?.ToBytes() ?? [];
        var d = new byte[HeaderSize + a.Length + b.Length];
        Encoding.ASCII.GetBytes(Magic).CopyTo(d, 0);
        d[4] = Version;
        d[5] = (byte)(pcm1 ?? pcm2)!.RateNo;
        Put3(d, 6, a.Length);
        Put3(d, 9, b.Length);
        a.CopyTo(d, HeaderSize);
        b.CopyTo(d, HeaderSize + a.Length);
        return d;
    }

    public static Contents Parse(byte[] d)
    {
        if (d.Length < HeaderSize || Encoding.ASCII.GetString(d, 0, 4) != Magic) throw new InvalidDataException("P21 のファイルではありません");
        if (d[4] != Version) throw new InvalidDataException($"対応していない版です（{d[4]}）");
        int rate = d[5], la = Get3(d, 6), lb = Get3(d, 9);
        PcmFormat.CheckRateNo(rate);
        if (HeaderSize + la + lb != d.Length) throw new InvalidDataException("長さがおかしいです");
        NdxFile? Part(int at, int len, int kind)
        {
            if (len == 0) return null;
            var n = NdxFile.Parse(d[at..(at + len)]);
            if (n.Kind != kind || n.RateNo != rate) throw new InvalidDataException("中身がおかしいです");
            return n;
        }
        return new Contents(rate, Part(HeaderSize, la, NdxFile.KindPcm1), Part(HeaderSize + la, lb, NdxFile.KindPcm2));
    }

    /// <summary>X1 でのファイル名（拡張子なし）として使えるか（半角英数字1〜8文字）</summary>
    public static bool IsValidX1Name(string? name) =>
        name is { Length: >= 1 and <= 8 } && name.All(c => char.IsAsciiLetterOrDigit(c) || X1NameSymbols.Contains(c));

    /// <summary>
    /// X1でのファイル名に使える記号。MS-DOS（X1 の HDD は FAT）で使えるもの。`$` は、X1 のプログラムが
    /// 文字列の終わりの印に使う（選曲画面の DEL の確かめで名前が切れる）ので外す
    /// </summary>
    public const string X1NameSymbols = "!#%&'()-@^_`{}~";

    static void Put3(byte[] d, int p, int v)
    {
        d[p] = (byte)v;
        d[p + 1] = (byte)(v >> 8);
        d[p + 2] = (byte)(v >> 16);
    }

    static int Get3(byte[] d, int p) => d[p] | (d[p + 1] << 8) | (d[p + 2] << 16);
}
