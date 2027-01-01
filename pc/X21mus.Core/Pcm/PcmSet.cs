namespace X21mus.Core.Pcm;

/// <summary>PCMセットの1スロット（元 WAV と編集内容。波形は持たない）</summary>
public sealed record PcmSlot
{
    /// <summary>名前（半角英数字記号、最大8文字）</summary>
    public required string Name { get; init; }
    /// <summary>元 WAV の絶対パス</summary>
    public required string WavPath { get; init; }
    public PcmEditSettings Settings { get; init; } = new();
    /// <summary>鳴らすノート番号（0〜127）。null なら「36 ＋ スロット番号」</summary>
    public int? Note { get; init; }
}

/// <summary>
/// PCMセット（NDP の中身）。スロット番号＝音色番号、0 から数える。
/// PCM1（EMM）は全部のスロットが同じ大きさ（1MB ÷ 最大個数）。PCM2（GRAM）は組合せでスロットごとに大きさが違う
/// </summary>
public sealed class PcmSet
{
    public int RateNo { get; }
    /// <summary>スロットの数（PCM1 は最大個数、PCM2 は組合せのスロットの数）</summary>
    public int MaxCount => Slots.Length;
    public PcmSlot?[] Slots { get; }
    /// <summary>スロットごとの大きさ（バイト）</summary>
    public int[] SlotSizes { get; }
    /// <summary>PCM2 の組合せ（1～11）。PCM1 なら 0</summary>
    public int Combo { get; }
    public bool IsPcm2 => Combo > 0;

    /// <summary>PCM1 のセット</summary>
    public PcmSet(int rateNo, int maxCount)
    {
        PcmFormat.CheckRateNo(rateNo);
        PcmFormat.CheckMaxCount(maxCount);
        RateNo = rateNo;
        Slots = new PcmSlot?[maxCount];
        SlotSizes = Enumerable.Repeat(PcmFormat.SlotSize(maxCount), maxCount).ToArray();
    }

    PcmSet(int rateNo, int combo, int[] sizes)
    {
        RateNo = rateNo;
        Combo = combo;
        SlotSizes = sizes;
        Slots = new PcmSlot?[sizes.Length];
    }

    /// <summary>PCM2 のセット</summary>
    public static PcmSet Pcm2(int rateNo, int combo)
    {
        PcmFormat.CheckRateNo(rateNo);
        return new PcmSet(rateNo, combo, PcmFormat.Pcm2SlotSizes(combo));
    }

    /// <summary>同じ種類（PCM1／PCM2）で、周波数と最大個数（PCM2 は組合せ）を変えた空のセット</summary>
    public PcmSet Remake(int rateNo, int size) => IsPcm2 ? Pcm2(rateNo, size) : new PcmSet(rateNo, size);

    /// <summary>最大個数（PCM1）か組合せ（PCM2）</summary>
    public int Size => IsPcm2 ? Combo : MaxCount;

    /// <summary>PCM1 の1スロットの大きさ（全部同じ）</summary>
    public int SlotSize => SlotSizes[0];

    public int SlotSizeOf(int slot) => SlotSizes[slot];

    /// <summary>
    /// 名前の幅の上限（半角1・全角2で数える。全角8文字・半角16文字。X1 側の PCM の名前はなくしたので、
    /// PC 側の名前は日本語も使える。前は半角英数字記号8文字まで）
    /// </summary>
    public const int NameWidth = 16;

    /// <summary>名前の幅（半角の英数字記号と半角カナは1、ほかは2）</summary>
    public static int WidthOf(string s) => s.Sum(c => c is >= ' ' and <= '~' or >= '\uFF61' and <= '\uFF9F' ? 1 : 2);

    /// <summary>ファイル名から名前を作る：幅 NameWidth に収まるところまで（制御文字は除く）。空なら PCMnn</summary>
    public static string NameFromFile(string path, int slot)
    {
        var sb = new System.Text.StringBuilder();
        int w = 0;
        foreach (char c in Path.GetFileNameWithoutExtension(path))
        {
            if (char.IsControl(c)) continue;
            int cw = WidthOf(c.ToString());
            if (w + cw > NameWidth) break;
            sb.Append(c);
            w += cw;
        }
        string s = sb.ToString().Trim();
        return s.Length > 0 ? s : $"PCM{slot:D2}";
    }

    /// <summary>名前として正しいか（空白だけでなく、制御文字がなく、幅 NameWidth まで）</summary>
    public static bool IsValidName(string name) =>
        name.Trim().Length > 0 && !name.Any(char.IsControl) && WidthOf(name) <= NameWidth;

    /// <summary>登録しているスロットのノート番号（変えていなければ「36 ＋ スロット番号」）</summary>
    public int NoteOf(int slot) => Slots[slot]?.Note ?? NdxFile.DefaultNote(slot);

    /// <summary>
    /// 登録しているスロットのうち、ノート番号が同じものの組（なければ空）。X1 はノート番号でスロットを探すので、
    /// 出力と送信のときにエラーにする
    /// </summary>
    public List<(int Note, int[] Slots)> SameNotes() =>
        Enumerable.Range(0, MaxCount).Where(i => Slots[i] is not null)
            .GroupBy(NoteOf).Where(g => g.Count() > 1).Select(g => (g.Key, g.ToArray())).ToList();

    /// <summary>元 WAV から変換する（WAV がなければ FileNotFoundException）</summary>
    public PcmConvertResult Convert(int slot)
    {
        var s = Slots[slot] ?? throw new InvalidOperationException($"PCM {slot:D2} は未登録です");
        return PcmConverter.Convert(WavFile.Load(s.WavPath), s.Settings, RateNo, SlotSizeOf(slot));
    }
}
