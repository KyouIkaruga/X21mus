using X21mus.Core.Midi;

namespace X21mus.Core.Pcm;

/// <summary>
/// 基音の WAV 1つと MIDI から、PCM1 で使う音階のスロットを作る。
/// できるのは普通のスロット（同じ WAV で、音程変更とノート番号だけが違う）なので、.P21E・.P21 の形も X1 も変わらない
/// </summary>
public static class ScaleMaker
{
    /// <summary>音が足りないノート：使う長さ（MIDI でいちばん長いノート）と、鳴る長さ（秒）。TooBig はスロットに入らないため、違えば波形が短いため</summary>
    public sealed record Shortage(Pcm1Note Use, double Playable, bool TooBig);

    public sealed class Plan
    {
        /// <summary>使っている音階（低い順）</summary>
        public required List<Pcm1Note> Notes { get; init; }
        public required int BaseNote { get; init; }
        /// <summary>音階が全部入る、いちばん少ない最大個数（1つの音をいちばん長く取れる）</summary>
        public required int MaxCount { get; init; }
        public required List<Shortage> Short { get; init; }
        /// <summary>基音から離れすぎていて作れない音階。1つでもあれば Apply できない</summary>
        public required List<Pcm1Note> OutOfRange { get; init; }
        public int PitchOf(Pcm1Note n) => n.Note - BaseNote;
        public bool Ok => Notes.Count > 0 && OutOfRange.Count == 0;
    }

    /// <summary>長さの差がこれより小さければ、足りないとしない（秒。2ティック分）</summary>
    const double Tolerance = 0.01;

    /// <param name="wavLength">基音の WAV のサンプル数</param>
    public static Plan Make(List<Pcm1Note> uses, int baseNote, int wavLength, int wavRate, int rateNo)
    {
        var notes = uses.OrderBy(n => n.Note).ToList();
        var far = notes.Where(n => n.Note - baseNote is < PcmEditSettings.PitchMin or > PcmEditSettings.PitchMax).ToList();
        // 使える音階は最大で PitchMax − PitchMin ＋ 1 ＝ 49 個なので、far がなければ必ず 64 までに入る
        int max = PcmFormat.MaxCounts.Where(m => m >= notes.Count).DefaultIfEmpty(PcmFormat.MaxCounts[^1]).Min();
        double slotSec = (PcmFormat.SlotSize(max) - PcmFormat.SilenceSamples(rateNo)) / PcmFormat.Rate(rateNo);
        var shorts = new List<Shortage>();
        foreach (var n in notes.Except(far))
        {
            double wave = (double)wavLength / wavRate / Math.Pow(2, (n.Note - baseNote) / 12.0);
            double play = Math.Min(wave, slotSec);
            if (n.Seconds > play + Tolerance) shorts.Add(new Shortage(n, play, wave > slotSec));
        }
        return new Plan { Notes = notes, BaseNote = baseNote, MaxCount = max, Short = shorts, OutOfRange = far };
    }

    /// <summary>計画どおりの PCM1 のセットを作る。settings は基音の編集の設定（音程変更だけ置き換える）</summary>
    public static PcmSet Build(Plan plan, string wavPath, int rateNo, PcmEditSettings settings)
    {
        if (!plan.Ok) throw new InvalidOperationException("音階を作れません");
        var set = new PcmSet(rateNo, plan.MaxCount);
        for (int i = 0; i < plan.Notes.Count; i++)
        {
            int n = plan.Notes[i].Note;
            set.Slots[i] = new PcmSlot
            {
                Name = SlotName(wavPath, n),
                WavPath = wavPath,
                Note = n == NdxFile.DefaultNote(i) ? null : n,
                Settings = settings with { Pitch = plan.PitchOf(plan.Notes[i]) },
            };
        }
        return set;
    }

    /// <summary>
    /// 前に作った音階なら、その基音（WAV・高さ・設定）を返す。登録した全部のスロットが同じ WAV で、
    /// ノート番号と音程変更の差も、ほかの設定も同じとき。違えば null（MIDI を直して作り直すときの初めの値に使う）
    /// </summary>
    public static (string WavPath, int BaseNote, PcmEditSettings Settings)? BaseOf(PcmSet set)
    {
        var all = Enumerable.Range(0, set.MaxCount).Where(i => set.Slots[i] is not null)
            .Select(i => (Wav: set.Slots[i]!.WavPath, Base: set.NoteOf(i) - set.Slots[i]!.Settings.Pitch, Settings: set.Slots[i]!.Settings with { Pitch = 0 }))
            .Distinct().ToList();
        return all.Count == 1 && all[0].Base is >= 0 and <= 127 ? all[0] : null;
    }

    static readonly string[] Names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"];

    /// <summary>ノート番号の名前（69 が A4）</summary>
    public static string NoteName(int n) => Names[n % 12] + (n / 12 - 1);

    /// <summary>スロットの名前：`BASS C2`（ファイル名は、音の名前が入るところまで）</summary>
    static string SlotName(string wavPath, int note)
    {
        string tail = " " + NoteName(note), head = PcmSet.NameFromFile(wavPath, 0);
        while (PcmSet.WidthOf(head) + tail.Length > PcmSet.NameWidth) head = head[..^1];
        return head.TrimEnd() + tail;
    }
}
