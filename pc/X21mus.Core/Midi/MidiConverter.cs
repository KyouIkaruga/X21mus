namespace X21mus.Core.Midi;

/// <summary>MIDI からの変換のまちがい（打ち込み・ファイル）。Messages に1つずつ</summary>
public sealed class MidiConvertException(IReadOnlyList<string> messages)
    : Exception(string.Join("\n", messages))
{
    public IReadOnlyList<string> Messages { get; } = messages;
}

/// <summary>変換の結果：ティックごとの書き込み（0〜EndTick）とループ・開始位置</summary>
public sealed class MidiConvertResult
{
    /// <summary>添字がティック。ティック EndTick まで</summary>
    public required List<X21Write>[] Ticks { get; init; }
    /// <summary>曲の終わりのティック（ループのある曲はここで戻る）</summary>
    public required int EndTick { get; init; }
    public required int? LoopTick { get; init; }
    public required int? StartTick { get; init; }
    /// <summary>PCM のマスターの音量（CC113。値 ÷ 64 倍）</summary>
    public int PcmMaster { get; init; } = MidiConverter.DefaultPcmMaster;
    public required List<string> Log { get; init; }
}

/// <summary>PCM1 で使っているノート番号1つ：いちばん長く鳴らす長さ（秒）と、そのノートが始まる小節</summary>
public sealed record Pcm1Note(int Note, double Seconds, int Measure);

/// <summary>
/// MIDI ファイルを、ティックごとの音源への書き込みに直す。
/// 書き込みそのものは共通の部品 MidiDriver が作る。ここでは、CC112 の印で OPM1 側・OPM2 側を分け、時刻をティックに丸め、
/// 同じ時刻のノートオフを先に並べ直し、和音を見つけ、CC110・CC111 と曲の終わり（CC114）を決める
/// </summary>
public static class MidiConverter
{
    public const int CcStart = 110, CcLoop = 111;
    /// <summary>曲の終わり。なければ、いちばん後ろの ch のイベントが終わり</summary>
    public const int CcEnd = 114;
    /// <summary>OPM1 側・OPM2 側の印（値 1＝OPM1+SSG、2＝OPM2+PCM）</summary>
    public const int CcPort = 112;
    /// <summary>PCM のマスターの音量（値 ÷ 64 倍。曲に1つ）と、ないときの値</summary>
    public const int CcPcmMaster = 113, DefaultPcmMaster = 32;

    public static MidiConvertResult Convert(SmfFile smf, ToneFile tones)
    {
        var log = new List<string>();
        var errors = new List<string>();
        var time = new TimeMap(smf);
        var deviceOf = Devices(smf, time, errors);
        if (errors.Count > 0) throw new MidiConvertException(errors);

        // ---- ループの位置・開始位置（どのトラック・ポート・ch にあってもよい）と、使うイベント ----
        long? loopAt = null, startAt = null, endAt = null, masterAt = null;
        int loopCount = 0, startCount = 0, endCount = 0, masterCount = 0, master = DefaultPcmMaster;
        var used = new List<(long Tick, int Device, SmfEvent E)>();
        var skipped = new HashSet<string>();
        long last = 0;
        foreach (var e in smf.Events)
        {
            if (!e.IsChannel) continue;
            last = Math.Max(last, e.Tick);                  // 曲の終わりは ch のイベントだけで決める（メタイベントは数えない）
            if (e.Kind == 0xB0 && e.D1 == CcLoop) { loopCount++; loopAt ??= e.Tick; continue; }
            if (e.Kind == 0xB0 && e.D1 == CcStart) { startCount++; startAt ??= e.Tick; continue; }
            if (e.Kind == 0xB0 && e.D1 == CcEnd) { endCount++; endAt ??= e.Tick; continue; }
            if (e.Kind == 0xB0 && e.D1 == CcPort) continue;
            if (e.Kind == 0xB0 && e.D1 == CcPcmMaster)
            {
                masterCount++;
                if (masterAt is null || e.Tick < masterAt) { masterAt = e.Tick; master = e.D2; }
                continue;
            }
            int dev = deviceOf(e);
            if (!Mapped(dev, e.Channel))
            {
                string where = $"{Side(dev)}の ch{e.Channel + 1}";
                if (skipped.Add(where)) log.Add($"{where} のイベントは使いません");
                continue;
            }
            used.Add((e.Tick, dev, e));
        }
        if (loopCount > 1) log.Add($"CC111（ループの位置）が {loopCount} 個あります。いちばん前の {time.Measure(loopAt!.Value)}小節目を使います");
        if (startCount > 1) log.Add($"CC110（開始位置）が {startCount} 個あります。いちばん前の {time.Measure(startAt!.Value)}小節目を使います");
        if (endCount > 1) log.Add($"CC114（曲の終わり）が {endCount} 個あります。いちばん前の {time.Measure(endAt!.Value)}小節目を使います");
        if (masterCount > 1) log.Add($"CC113（PCM のマスターの音量）が {masterCount} 個あります。いちばん前の {time.Measure(masterAt!.Value)}小節目の {master} を使います");

        // ---- 曲の終わり（CC114 があればその位置。なければ、いちばん後ろの ch のイベント） ----
        int endTick = time.X1Tick(endAt ?? last);
        if (endAt is { } ea)
        {
            if (endTick == 0) errors.Add("CC114（曲の終わり）が曲の頭にあります");
            used = CutAt(used, ea, endTick, time, log);
        }

        // ---- 和音（同じデバイス・ch で、同じ時刻に2つ以上の音が始まる） ----
        foreach (var g in used.Where(u => u.E.IsNoteOn).GroupBy(u => (u.Tick, u.Device, u.E.Channel)))
        {
            // PCM2（OPM2 側の ch10）は同時に2つまで
            if (g.Key.Device == 1 && g.Key.Channel == 9 ? g.Count() > 2 : g.Count() > 1)
                errors.Add($"{Where(g.Key.Device, g.Key.Channel)}の {time.Measure(g.Key.Tick)}小節目：同じ時刻に {g.Count()} つの音が始まっています（和音は使えません）");
        }

        // ---- 同じ時刻はノートオフを先に（使う側の決まり） ----
        var ordered = used
            .Select((u, i) => (u, i))
            .OrderBy(x => x.u.Tick).ThenBy(x => x.u.E.IsNoteOff ? 0 : 1).ThenBy(x => x.i)
            .Select(x => x.u).ToList();

        int? loopTick = loopAt is { } la ? time.X1Tick(la) : null;
        int? startTick = startAt is { } sa ? time.X1Tick(sa) : null;
        if (loopTick >= endTick)
        {
            errors.Add($"CC111（ループの位置、{time.Measure(loopAt!.Value)}小節目）が曲の終わりか、その後ろにあります");
            loopTick = null;
        }
        if (endAt is not null && startTick >= endTick)
            errors.Add($"CC110（開始位置、{time.Measure(startAt!.Value)}小節目）が曲の終わり（CC114）か、その後ろにあります");

        // ---- 共通の部品で書き込みを作る ----
        var driver = new MidiDriver(tones);
        var ticks = new List<X21Write>[endTick + 1];
        var de = new List<MidiError>();
        int k = 0;
        for (int t = 0; t <= endTick; t++)
        {
            long firstMidi = -1;
            while (k < ordered.Count && time.X1Tick(ordered[k].Tick) == t)
            {
                var (mt, dev, e) = ordered[k++];
                if (firstMidi < 0) firstMidi = mt;
                driver.Receive(dev, e.Status, e.D1, e.D2);
            }
            ticks[t] = [];
            de.Clear();
            driver.Tick(ticks[t], de);
            foreach (var x in de)
                errors.Add($"{Where(x.Device, x.Channel)}の {time.Measure(firstMidi < 0 ? 0 : firstMidi)}小節目：{x.Message}");
        }

        if (errors.Count > 0) throw new MidiConvertException(errors);
        return new MidiConvertResult
        {
            Ticks = ticks,
            EndTick = endTick,
            LoopTick = loopTick,
            StartTick = startTick,
            PcmMaster = master,
            Log = log,
        };
    }

    /// <summary>
    /// 曲の終わり（CC114）から後ろのイベントを外し、外した数を ch ごとにログに出す。終わりで鳴っている音には、そこにノートオフを足す。
    /// ノートオフは、外しても数えない（鳴っている音を止めるだけなので）
    /// </summary>
    static List<(long Tick, int Device, SmfEvent E)> CutAt(List<(long Tick, int Device, SmfEvent E)> used, long endAt, int endTick, TimeMap time, List<string> log)
    {
        var kept = new List<(long Tick, int Device, SmfEvent E)>();
        var cut = new SortedDictionary<(int Device, int Ch), int>();
        var on = new Dictionary<(int Device, int Ch, int Note), SmfEvent>();
        foreach (var u in used.OrderBy(u => u.Tick).ThenBy(u => u.E.IsNoteOff ? 0 : 1))
        {
            var key = (u.Device, u.E.Channel, (int)u.E.D1);
            if (u.E.IsNoteOff)
            {
                if (u.Tick > endAt) continue;
                on.Remove(key);
            }
            else if (time.X1Tick(u.Tick) >= endTick)
            {
                var ch = (u.Device, u.E.Channel);
                cut[ch] = cut.GetValueOrDefault(ch) + 1;
                continue;
            }
            else if (u.E.IsNoteOn) on[key] = u.E;
            kept.Add(u);
        }
        foreach (var ((dev, ch, note), e) in on)
            kept.Add((endAt, dev, e with { Tick = endAt, Status = (byte)(0x80 | ch), D2 = 0 }));
        foreach (var ((dev, ch), n) in cut)
            log.Add($"{Where(dev, ch)}：曲の終わり（CC114、{time.Measure(endAt)}小節目）から後ろの {n} 個のイベントは使いません");
        return kept;
    }

    /// <summary>
    /// PCM1 のトラックで使っているノート番号を、低い順に返す。長さは、そのノートのノートオフか、
    /// 次の PCM1 の音が始まるまで（PCM1 は1音だけなので、次の音で止まる）。曲の終わり（CC114）から後ろは見ない。まちがいは Convert と同じく MidiConvertException
    /// </summary>
    public static List<Pcm1Note> Pcm1Notes(SmfFile smf)
    {
        var errors = new List<string>();
        var time = new TimeMap(smf);
        var deviceOf = Devices(smf, time, errors);
        if (errors.Count > 0) throw new MidiConvertException(errors);
        // deviceOf は、印だけのトラックのイベントには使えない（Devices の Needs）ので、ノートに絞ってから見る
        long? endAt = smf.Events.Where(e => e.IsChannel && e.Kind == 0xB0 && e.D1 == CcEnd).Select(e => (long?)e.Tick).Min();
        long last = endAt ?? smf.Events.Where(e => e.IsChannel).Select(e => e.Tick).DefaultIfEmpty(0).Max();
        var notes = smf.Events.Where(e => (e.IsNoteOn ? e.Tick < last : e.IsNoteOff && e.Tick <= last) && e.Channel == 8 && deviceOf(e) == 1)
            .OrderBy(e => e.Tick).ThenBy(e => e.IsNoteOff ? 0 : 1).ToList();
        var best = new SortedDictionary<int, Pcm1Note>();
        SmfEvent? on = null;
        void End(long tick)
        {
            if (on is null) return;
            double sec = time.Seconds(tick) - time.Seconds(on.Tick);
            if (!best.TryGetValue(on.D1, out var b) || sec > b.Seconds) best[on.D1] = new Pcm1Note(on.D1, sec, time.Measure(on.Tick));
            on = null;
        }
        foreach (var e in notes)
        {
            if (e.IsNoteOn) { End(e.Tick); on = e; }
            else if (on?.D1 == e.D1) End(e.Tick);
        }
        End(last);
        return [.. best.Values];
    }

    /// <summary>表にあるデバイス・ch か</summary>
    static bool Mapped(int dev, int ch) => dev == 0 ? ch <= 10 : ch <= 9;

    static string Where(int dev, int ch)
    {
        string name = dev == 0
            ? (ch < 8 ? $"FM{ch + 1:00}" : $"SSG{ch - 7}")
            : (ch < 8 ? $"FM{ch + 9:00}" : $"PCM{ch - 7}");
        return $"{Side(dev)}の ch{ch + 1}（{name}）";
    }

    static string Side(int dev) => dev == 0 ? "OPM1+SSG 側" : "OPM2+PCM 側";

    /// <summary>
    /// トラックのイベントを OPM1 側（0）・OPM2 側（1）に分ける（CC112 の印）。
    /// ポート番号（FF 21）があれば、そのポートの ch1 の印で決める。なければ、そのトラックの印で決める。
    /// 印がない・値が 1・2 以外・同じ所に 1 と 2 の両方・2つのポートが同じ値は、どれもエラー（推測しない）。
    /// CC110・CC111・CC114 と CC112 だけのトラック、テンポだけのトラックには印は要らない
    /// </summary>
    static Func<SmfEvent, int> Devices(SmfFile smf, TimeMap time, List<string> errors)
    {
        static bool IsMark(SmfEvent e) => e.IsChannel && e.Kind == 0xB0 && e.D1 == CcPort;
        static bool Needs(SmfEvent e) => e.IsChannel && !(e.Kind == 0xB0 && e.D1 is CcPort or CcStart or CcLoop or CcEnd or CcPcmMaster);
        var names = new Dictionary<int, string>();
        foreach (var e in smf.Events)
            if (e.IsMeta && e.Meta == 0x03 && e.Data is { Length: > 0 } d && !names.ContainsKey(e.Track))
                names[e.Track] = ToneFile.Decode(d).Trim();
        string TrackText(int t) => $"{t + 1}本目のトラック" + (names.TryGetValue(t, out var n) && n.Length > 0 ? $"（{n}）" : "");
        static string PortText(int p) => $"ポート {(char)('A' + p)}（{p}）";

        var portMarks = new Dictionary<int, List<(int V, long Tick)>>();
        var trackMarks = new Dictionary<int, List<(int V, long Tick)>>();
        foreach (var e in smf.Events.Where(IsMark))
        {
            if (e.Port is { } p) { if (e.Channel == 0) Add(portMarks, p, e); }
            else Add(trackMarks, e.Track, e);
        }
        static void Add(Dictionary<int, List<(int, long)>> d, int key, SmfEvent e)
        {
            if (!d.TryGetValue(key, out var l)) d[key] = l = [];
            l.Add((e.D2, e.Tick));
        }

        int? Decide(string where, List<(int V, long Tick)> marks)
        {
            foreach (var (v, t) in marks.Where(m => m.V is not (1 or 2)))
                errors.Add($"{where}の {time.Measure(t)}小節目：CC112 の値は 1（OPM1+SSG）か 2（OPM2+PCM）にしてください（{v}）");
            var ok = marks.Where(m => m.V is 1 or 2).ToList();
            if (ok.Select(m => m.V).Distinct().Count() > 1)
            {
                errors.Add($"{where}に CC112 の 1 と 2 の両方があります（{time.Measure(ok.First(m => m.V == 1).Tick)}小節目と {time.Measure(ok.First(m => m.V == 2).Tick)}小節目）");
                return null;
            }
            return ok.Count > 0 ? ok[0].V - 1 : null;
        }

        var ports = new Dictionary<int, int>();
        foreach (int p in smf.Events.Where(Needs).Where(e => e.Port is not null).Select(e => e.Port!.Value).Distinct().Order())
        {
            if (!portMarks.TryGetValue(p, out var marks))
            {
                errors.Add($"{PortText(p)} の ch1 に CC112 を入れてください（1：OPM1+SSG、2：OPM2+PCM）");
                continue;
            }
            if (Decide($"{PortText(p)} の ch1 ", marks) is { } dev) ports[p] = dev;
        }
        foreach (var g in ports.GroupBy(kv => kv.Value).Where(g => g.Count() > 1))
            errors.Add($"{string.Join("と", g.Select(kv => PortText(kv.Key)))}の CC112 が同じ値（{g.Key + 1}）です");

        var tracks = new Dictionary<int, int>();
        foreach (int t in smf.Events.Where(Needs).Where(e => e.Port is null).Select(e => e.Track).Distinct().Order())
        {
            if (!trackMarks.TryGetValue(t, out var marks))
            {
                errors.Add($"{TrackText(t)}：ポートの番号も CC112 もありません（トラックの頭に CC112 を入れてください。1：OPM1+SSG、2：OPM2+PCM）");
                continue;
            }
            if (Decide($"{TrackText(t)}", marks) is { } dev) tracks[t] = dev;
        }
        return e => e.Port is { } p ? ports[p] : tracks[e.Track];
    }

    /// <summary>MIDI の時刻 → 秒・X1 のティック・小節（テンポと拍子はどのトラックにあっても使う）</summary>
    sealed class TimeMap
    {
        readonly int div;
        readonly List<(long Tick, int Usec)> tempo = [(0, 500_000)];
        readonly List<(long Tick, int Num, int Den)> sig = [(0, 4, 4)];

        public TimeMap(SmfFile smf)
        {
            div = smf.Division;
            foreach (var e in smf.Events)
            {
                if (!e.IsMeta || e.Data is null) continue;
                if (e.Meta == 0x51 && e.Data.Length >= 3)
                {
                    int us = e.Data[0] << 16 | e.Data[1] << 8 | e.Data[2];
                    if (tempo[^1].Tick == e.Tick) tempo[^1] = (e.Tick, us); else tempo.Add((e.Tick, us));
                }
                else if (e.Meta == 0x58 && e.Data.Length >= 2)
                {
                    var s = (e.Tick, (int)e.Data[0], 1 << e.Data[1]);
                    if (sig[^1].Tick == e.Tick) sig[^1] = s; else sig.Add(s);
                }
            }
        }

        public double Seconds(long tick)
        {
            double sec = 0;
            for (int i = 0; i < tempo.Count; i++)
            {
                long from = tempo[i].Tick, to = i + 1 < tempo.Count ? Math.Min(tempo[i + 1].Tick, tick) : tick;
                if (to <= from) break;
                sec += (to - from) * tempo[i].Usec / 1e6 / div;
            }
            return sec;
        }

        /// <summary>いちばん近いティック</summary>
        public int X1Tick(long tick) => (int)Math.Round(Seconds(tick) / MidiDriver.TickSeconds, MidpointRounding.AwayFromZero);

        /// <summary>小節の番号（1から）</summary>
        public int Measure(long tick)
        {
            int m = 1;
            for (int i = 0; i < sig.Count; i++)
            {
                long from = sig[i].Tick;
                long len = (long)div * 4 * sig[i].Num / sig[i].Den;
                if (len <= 0) len = div * 4;
                long to = i + 1 < sig.Count ? sig[i + 1].Tick : long.MaxValue;
                if (tick < to) return m + (int)((tick - from) / len);
                m += (int)((to - from + len - 1) / len);
            }
            return m;
        }
    }
}
