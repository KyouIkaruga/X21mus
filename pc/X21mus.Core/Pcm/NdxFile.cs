using System.Globalization;
using System.Text;

namespace X21mus.Core.Pcm;

/// <summary>
/// NDX（変換済みの PCMセット。PC と X1 の両方で読み書きする）。PCM2 の .N2X も同じ並びで、
/// 位置6 がスロットの数、位置7 が種類（2）、先頭部分の後ろに置き場所の表（スロットごとに始まりと容量。KB）が入る。
/// 形式の版2から、印は X21P で、スロットごとのチェックサムの後ろにスロットごとのノート番号（1バイト）が入る。
/// 形式の版3で、スロットごとの名前（8バイト）をなくした（X1 側の PCM の名前はなくし、PC 側の名前は .P21E だけに持つ）
/// </summary>
public sealed class NdxFile
{
    public const int Version = 3;
    public const string Magic = "X21P";
    public const int HeaderSize = 16;
    const int EntrySize = 6;

    public const int KindPcm1 = 1;
    public const int KindPcm2 = 2;

    public required int RateNo { get; init; }
    /// <summary>スロットの数（PCM1 は最大個数）</summary>
    public required int MaxCount { get; init; }
    /// <summary>1：PCM1（.N1X）、2：PCM2（.N2X）</summary>
    public int Kind { get; init; } = KindPcm1;
    /// <summary>PCM2 のスロットごとの容量と始まり（KB。GRAM の通しの番地）。PCM1 は null</summary>
    public int[]? SizesKb { get; init; }
    public int[]? StartsKb { get; init; }
    /// <summary>スロットごとの波形（未登録は null）</summary>
    public required byte[]?[] Waves { get; init; }
    /// <summary>スロットごとの鳴らすノート番号（0〜127。初めは「36 ＋ スロット番号」）</summary>
    public required int[] Notes { get; init; }

    /// <summary>ノート番号を変えていないスロットの値</summary>
    public static int DefaultNote(int slot) => Math.Min(127, 36 + slot);

    static int[] DefaultNotes(int n) => Enumerable.Range(0, n).Select(DefaultNote).ToArray();

    public static NdxFile Empty(int rateNo, int maxCount)
    {
        PcmFormat.CheckRateNo(rateNo);
        PcmFormat.CheckMaxCount(maxCount);
        return new NdxFile
        {
            RateNo = rateNo,
            MaxCount = maxCount,
            Waves = new byte[]?[maxCount],
            Notes = DefaultNotes(maxCount),
        };
    }

    /// <summary>PCM2 の空のセット（kb：スロットごとの容量。置き場所は PcmFormat.Pcm2Starts で決める）</summary>
    public static NdxFile EmptyPcm2(int rateNo, int[] kb)
    {
        PcmFormat.CheckRateNo(rateNo);
        return new NdxFile
        {
            RateNo = rateNo,
            MaxCount = kb.Length,
            Kind = KindPcm2,
            SizesKb = kb,
            StartsKb = PcmFormat.Pcm2Starts(kb),
            Waves = new byte[]?[kb.Length],
            Notes = DefaultNotes(kb.Length),
        };
    }

    public bool IsPcm2 => Kind == KindPcm2;

    /// <summary>スロットの大きさ（バイト）</summary>
    public int SlotSize(int slot) => IsPcm2 ? SizesKb![slot] * 1024 : PcmFormat.SlotSize(MaxCount);

    /// <summary>スロットの始まり（PCM1 は EMM の中、PCM2 は GRAM の通しの番地。バイト）</summary>
    public int SlotStart(int slot) => IsPcm2 ? StartsKb![slot] * 1024 : slot * PcmFormat.SlotSize(MaxCount);

    /// <summary>置き場所の表の長さ（PCM2 だけ。スロットの数 × 2）</summary>
    int PlaceSize => IsPcm2 ? MaxCount * 2 : 0;

    public byte[] ToBytes()
    {
        int n = MaxCount;
        int waveTotal = Waves.Sum(w => w?.Length ?? 0);
        var d = new byte[HeaderSize + PlaceSize + n * (EntrySize + 2 + 1) + waveTotal];
        System.Text.Encoding.ASCII.GetBytes(Magic).CopyTo(d, 0);
        d[4] = Version;
        d[5] = (byte)RateNo;
        d[6] = (byte)n;
        d[7] = (byte)Kind;
        for (int i = 0; i < PlaceSize / 2; i++)
        {
            d[HeaderSize + i * 2] = (byte)StartsKb![i];
            d[HeaderSize + i * 2 + 1] = (byte)SizesKb![i];
        }

        int table = HeaderSize + PlaceSize, crcs = table + n * EntrySize, notes = crcs + n * 2, waves = notes + n;
        int wp = waves;
        for (int i = 0; i < n; i++)
        {
            var w = Waves[i];
            if (w is not null && w.Length > SlotSize(i)) throw new InvalidDataException($"PCM {i:D2} がスロットに収まりません");
            Put3(d, table + i * EntrySize, SlotStart(i));
            Put3(d, table + i * EntrySize + 3, w?.Length ?? 0);
            ushort c = w is null || w.Length == 0 ? (ushort)0 : Crc16.Compute(w);
            d[crcs + i * 2] = (byte)c;
            d[crcs + i * 2 + 1] = (byte)(c >> 8);
            if (Notes[i] is < 0 or > 127) throw new InvalidDataException($"@{i:D2} のノート番号がおかしいです（{Notes[i]}）");
            d[notes + i] = (byte)Notes[i];
            if (w is not null)
            {
                w.CopyTo(d, wp);
                wp += w.Length;
            }
        }
        ushort crc = Crc16.Compute(d.AsSpan(HeaderSize));
        d[8] = (byte)crc;
        d[9] = (byte)(crc >> 8);
        return d;
    }

    public static NdxFile Parse(byte[] d)
    {
        if (d.Length < HeaderSize || Encoding.ASCII.GetString(d, 0, 4) != Magic) throw new InvalidDataException("N1X・N2X のファイルではありません");
        if (d[4] != Version) throw new InvalidDataException($"対応していない版です（{d[4]}）");
        int rate = d[5], n = d[6], kind = d[7];
        PcmFormat.CheckRateNo(rate);
        if ((d[8] | (d[9] << 8)) != Crc16.Compute(d.AsSpan(HeaderSize))) throw new InvalidDataException("ファイルのチェックサムが合いません");
        NdxFile r;
        if (kind == KindPcm1)
        {
            PcmFormat.CheckMaxCount(n);
            r = Empty(rate, n);
        }
        else if (kind == KindPcm2)
        {
            if (n < 1 || n > PcmFormat.Pcm2MaxSlots || d.Length < HeaderSize + n * 2) throw new InvalidDataException("N2X のスロットの数がおかしいです");
            var kb = Enumerable.Range(0, n).Select(i => (int)d[HeaderSize + i * 2 + 1]).ToArray();
            var starts = Enumerable.Range(0, n).Select(i => (int)d[HeaderSize + i * 2]).ToArray();
            if (!PcmFormat.FitsGramBanks(kb) || !starts.SequenceEqual(PcmFormat.Pcm2Starts(kb))) throw new InvalidDataException("N2X の置き場所の表がおかしいです");
            r = EmptyPcm2(rate, kb);
        }
        else throw new InvalidDataException($"種類がおかしいです（{kind}）");

        int table = HeaderSize + r.PlaceSize, crcs = table + n * EntrySize, notes = crcs + n * 2, wp = notes + n;
        if (wp > d.Length) throw new InvalidDataException("長さがおかしいです");
        for (int i = 0; i < n; i++)
        {
            int len = Get3(d, table + i * EntrySize + 3);
            r.Notes[i] = d[notes + i];
            if (r.Notes[i] > 127) throw new InvalidDataException($"@{i:D2} のノート番号がおかしいです（{r.Notes[i]}）");
            if (len == 0) continue;
            if (wp + len > d.Length) throw new InvalidDataException("長さがおかしいです");
            var w = d.AsSpan(wp, len).ToArray();
            if ((d[crcs + i * 2] | (d[crcs + i * 2 + 1] << 8)) != Crc16.Compute(w))
                throw new InvalidDataException($"@{i:D2} のチェックサムが合いません");
            r.Waves[i] = w;
            wp += len;
        }
        return r;
    }

    static void Put3(byte[] d, int p, int v)
    {
        d[p] = (byte)v;
        d[p + 1] = (byte)(v >> 8);
        d[p + 2] = (byte)(v >> 16);
    }

    static int Get3(byte[] d, int p) => d[p] | (d[p + 1] << 8) | (d[p + 2] << 16);
}
