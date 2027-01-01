namespace X21mus.Core;

/// <summary>PCM の周波数と最大個数</summary>
public static class PcmFormat
{
    /// <summary>周波数の番号 0〜3 → CTC ch0 の定数（4MHz ÷ 16 ÷ 定数）</summary>
    public static readonly int[] CtcConst = [16, 20, 25, 31];

    /// <summary>周波数の番号 0〜3 → 周波数（Hz）</summary>
    public static double Rate(int rateNo) => 4_000_000.0 / 16 / CtcConst[rateNo];

    public static readonly int[] MaxCounts = [8, 16, 32, 64];

    public const int EmmSize = 1024 * 1024;

    /// <summary>1スロットの大きさ（バイト）</summary>
    public static int SlotSize(int maxCount) => EmmSize / maxCount;

    /// <summary>GRAM のバンク1つの大きさ（PCM2。48KB のバンクが2つ）</summary>
    public const int GramBankSize = 48 * 1024;

    /// <summary>PCM2 の組合せ（スロットの容量の並び。KB）。番号は 1 から</summary>
    public static readonly int[][] Pcm2Combos =
    [
        [48, 24, 16, 8],   // バンク0 を 48KB のスロット1つにする（長いシンバルなど）
        [32, 16, 16, 8, 8, 8, 8],
        [32, 16, 16, 16, 16],
        [32, 16, 16, 16, 8, 8],
        [32, 16, 12, 12, 12, 12],
        [32, 16, 12, 12, 8, 8, 8],
        [16, 16, 16, 16, 8, 8, 8, 8],
        [12, 12, 12, 12, 12, 12, 12, 12],
        [16, 16, 12, 12, 12, 12, 8, 8],
        [16, 16, 8, 8, 8, 8, 8, 8, 8, 8],
        [12, 12, 12, 12, 8, 8, 8, 8, 8, 8],
        [8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8, 8],
        // 前の10個がバンク0、後ろの11個がバンク1
        [12, 8, 8, 4, 4, 4, 2, 2, 2, 2, 8, 8, 8, 4, 4, 4, 4, 2, 2, 2, 2],
        // 前の11個がバンク0、後ろの10個がバンク1
        [2, 5, 1, 3, 4, 4, 6, 4, 5, 6, 8, 2, 1, 3, 3, 4, 3, 6, 5, 5, 16],
        // 前の8個がバンク0、後ろの12個がバンク1
        [5, 1, 2, 3, 3, 4, 6, 24, 1, 2, 3, 3, 3, 3, 3, 3, 4, 4, 6, 13],
        // 前の13個がバンク0、後ろの3個がバンク1
        [5, 5, 2, 4, 3, 4, 3, 3, 3, 5, 4, 6, 1, 5, 6, 37],
        // 前の6個がバンク0、後ろの8個がバンク1
        [12, 12, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6],
    ];

    /// <summary>PCM2 のスロットの数の最大（X1 の X_P2SLOTS と同じ）</summary>
    public const int Pcm2MaxSlots = 24;

    /// <summary>PCM2 の組合せ（1～）のスロットの容量（バイト）</summary>
    /// <summary>容量の並び（KB）から組合せの番号（1〜）。どれでもなければエラー</summary>
    public static int Pcm2ComboOf(int[] kb)
    {
        for (int i = 0; i < Pcm2Combos.Length; i++)
            if (Pcm2Combos[i].SequenceEqual(kb)) return i + 1;
        throw new InvalidDataException("PCM2 の組合せがおかしいです");
    }

    public static int[] Pcm2SlotSizes(int combo)
    {
        CheckPcm2Combo(combo);
        return Pcm2Combos[combo - 1].Select(k => k * 1024).ToArray();
    }

    /// <summary>
    /// PCM2 のスロットの置き場所（GRAM の通しの番地。KB。0～47 がバンク0、48～95 がバンク1）。
    /// バンク0 に入れる組（合わせて 48KB）を @ の小さいものを優先して選び、残りをバンク1 に入れる。どちらも @ の小さい順に並べる
    /// </summary>
    public static int[] Pcm2Starts(int[] kb)
    {
        int bank = GramBankSize / 1024;
        var in0 = new bool[kb.Length];
        bool Pick(int i, int sum)
        {
            if (sum == bank) return true;
            if (i == kb.Length) return false;
            if (sum + kb[i] <= bank)
            {
                in0[i] = true;
                if (Pick(i + 1, sum + kb[i])) return true;
                in0[i] = false;
            }
            return Pick(i + 1, sum);
        }
        if (kb.Sum() != 2 * bank || !Pick(0, 0)) throw new ArgumentException($"PCM2 の組合せ {string.Join(",", kb)} は GRAM に分けて入りません");
        var r = new int[kb.Length];
        int a0 = 0, a1 = bank;
        for (int i = 0; i < kb.Length; i++)
            if (in0[i]) { r[i] = a0; a0 += kb[i]; }
            else { r[i] = a1; a1 += kb[i]; }
        return r;
    }

    public static void CheckPcm2Combo(int combo)
    {
        if (combo < 1 || combo > Pcm2Combos.Length)
            throw new ArgumentOutOfRangeException(nameof(combo), $"PCM2 の組合せは 1～{Pcm2Combos.Length} です");
    }

    /// <summary>容量の並び（KB）を、バンクをまたがずに 48KB の組2つに分けられるか（組合せを足したときに確かめる。12.1）</summary>
    public static bool FitsGramBanks(int[] kb)
    {
        int total = kb.Sum();
        if (total != 2 * GramBankSize / 1024) return false;
        // 片方のバンクにちょうど 48KB を選べるか（部分和）
        var reach = new bool[49];
        reach[0] = true;
        foreach (int k in kb)
            for (int v = 48; v >= k; v--) if (reach[v - k]) reach[v] = true;
        return reach[48];
    }

    /// <summary>末尾に足す 10ms の無音のサンプル数</summary>
    public static int SilenceSamples(int rateNo) => (int)Math.Ceiling(Rate(rateNo) / 100.0);

    public static void CheckRateNo(int rateNo)
    {
        if (rateNo < 0 || rateNo >= CtcConst.Length)
            throw new ArgumentOutOfRangeException(nameof(rateNo), "周波数の番号は 0〜3 です");
    }

    public static void CheckMaxCount(int maxCount)
    {
        if (Array.IndexOf(MaxCounts, maxCount) < 0)
            throw new ArgumentOutOfRangeException(nameof(maxCount), "最大個数は 8／16／32／64 のどれかです");
    }
}
