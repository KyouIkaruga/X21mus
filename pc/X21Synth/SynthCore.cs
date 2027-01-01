using System.Collections.Concurrent;
using System.Diagnostics;
using X21mus.Core;
using X21mus.Core.Midi;
using X21mus.Core.Pcm;

namespace X21Synth;

/// <summary>
/// ソフトウェア音源の中身。MIDI を受けて、ティック（約 4.992ms）ごとに MidiDriver で書き込みを作り、
/// ymfm の YM2151×2・SSG と、PCM 2ch を鳴らして、出力の周波数のステレオにする。
/// Render は音を出す側のスレッドから、ほかはどのスレッドから呼んでもよい。
/// </summary>
sealed class SynthCore : IDisposable
{
    readonly object sync = new();
    readonly int outRate;
    readonly Opm[] opm = [new Opm(), new Opm()];
    readonly Ssg ssg = new();
    readonly double opmStep, ssgStep, tickSamples;
    readonly ConcurrentQueue<Message> midi = new();

    /// <summary>
    /// 届いた MIDI。Wall が true なら Stamp は届いた時刻（Stopwatch）、false なら音の時刻（出力のサンプルの番号）。
    /// 届いた時刻で鳴らすティックを決める。前は、音をまとめて作る（約 10ms ずつ）頭の
    /// ティックで渡していたので、約 10ms の間に届いた2つの音が同じティックになり、和音でないのに和音で止まった
    /// </summary>
    readonly record struct Message(int Device, int Raw, bool Wall, long Stamp);

    /// <summary>届いた時刻から鳴らすまでの遅れ（秒）。音をまとめて作る間隔（約 10ms）とそのばらつきより長くする</summary>
    public const double Delay = 0.020;

    // 届いた時刻（秒）と音の時刻（秒）の差の見積もり。音を作る処理が呼ばれた時刻は遅れることはあっても早まらないので、
    // いちばん小さい差を使う。時計の進みの違いと、音が途切れて差が大きくなったときに付いていけるよう、少しずつ大きくする
    const double OffsetCreep = 0.010;   // 1秒あたり
    double offset, offsetAt;
    bool offsetKnown;
    long sampleNo;                       // 作ったサンプルの数

    MidiDriver? driver;
    NdxFile? pcm1, pcm2;
    double pcmStep;
    bool muted;

    // 出力の周波数への直し（YM2151 は直線補間、SSG は区間の平均）
    readonly (int L, int R)[] opmPrev = new (int, int)[2], opmCur = new (int, int)[2];

    // YM2151 への書き込みは、1サンプル（64クロック）に1つずつ渡す。本物の YM2151 は書き込みのあと 64クロックの間ビジーで、
    // X1 はビジーが明けるのを待って次を書く（x1\ENGINE.ASM）。まとめて渡すと、同じティックのキーオフとキーオンを
    // ymfm がキーの状態を見る前に両方受けてしまい、キーオンし直さずにつながる
    readonly Queue<(byte Reg, byte Data)>[] opmWrites = [new(), new()];
    double opmPos, ssgPos, tickLeft;

    // PCM（X1 と同じく、次のサンプルまで値を保つ）
    readonly PcmMixer pcmMix = new();
    double pcmPos;

    // 直流を除く（SSG は 0 から上にだけ振れるので。X1 の音声の出口のコンデンサの代わり。仮に 5Hz）
    readonly double dcR;
    double dcInL, dcInR, dcOutL, dcOutR;

    readonly List<X21Write> writes = [];
    readonly List<MidiError> errors = [];
    readonly Dictionary<(int, int), int> noteOns = [];

    /// <summary>和音で全部を黙らせたとき（音を出す側のスレッドから呼ぶ）</summary>
    public event Action<IReadOnlyList<string>>? Muted;

    /// <summary>
    /// 演奏は止めずに知らせること（プログラムチェンジのないまま音が来た・音色にない番号のプログラムチェンジ。その ch だけ
    /// 鳴らない）。音色にない番号はプログラムチェンジが来るたび、プログラムチェンジがない方は音のたびに出るとログが
    /// 埋まるので ch ごとに1回。MIDI が WarnGap 秒途切れたら再生し直したとみなし、また出す（音を出す側のスレッドから呼ぶ）
    /// </summary>
    public event Action<IReadOnlyList<string>>? Warned;
    readonly HashSet<string> warned = [];
    const double WarnGap = 1.0;
    long lastMidi;                       // 最後に MIDI を受けたサンプルの番号

    // 混ぜる大きさ（100% のときの値は仮。X1 と聞き比べて決める）
    const double OpmBase = 0.5 / 32768, SsgBase = 0.5 / 32768, PcmBase = 0.5;

    /// <summary>音量（1.0＝100%）。窓のスライダーで変える。0＝OPM1、1＝OPM2、2＝SSG、3＝PCM</summary>
    public readonly double[] Volume = [1, 1, 1, 1];

    public SynthCore(int outRate)
    {
        this.outRate = outRate;
        opmStep = opm[0].SampleRate(MidiDriver.OpmClock) / outRate;
        ssgStep = Ssg.SampleRate(MidiDriver.SsgClock) / outRate;
        tickSamples = outRate * MidiDriver.TickSeconds;
        dcR = Math.Exp(-2 * Math.PI * 5 / outRate);
    }

    public bool IsMuted { get { lock (sync) return muted; } }

    /// <summary>音色ファイルを入れ替え、最初の状態から鳴らす。tones は写して持つ</summary>
    public void SetTones(ToneFile tones)
    {
        lock (sync)
        {
            driver = new MidiDriver(tones.Clone());
            ResetLocked();
            muted = false;
        }
    }

    /// <summary>.P21 の中身に入れ替える。ch の状態は残し、鳴っている PCM は止める</summary>
    public void SetPcm(NdxFile? n1x, NdxFile? n2x)
    {
        lock (sync)
        {
            pcm1 = n1x;
            pcm2 = n2x;
            var rate = n1x ?? n2x;
            pcmStep = rate is null ? 0 : PcmFormat.Rate(rate.RateNo) / outRate;
            pcmMix.StopAll();
            pcmMix.ClearStats();
        }
    }

    /// <summary>CC113 の目安：割れずに鳴らせる CC113 の最大（まだ PCM が鳴っていなければ null）、今の CC113、今の CC113 で頭が切れたサンプルの数</summary>
    public (int? SafeMax, int Master, long Clipped) PcmStats()
    {
        lock (sync) return (pcmMix.SafeMaster(), pcmMix.Master, pcmMix.Clipped);
    }

    // ---- 音色の編集。鳴っている音にすぐ反映する ----

    /// <summary>tones のその番号の音色を使う（なければ、その番号をなくす）</summary>
    public void SetTone(ToneKey key, ToneFile tones)
    {
        lock (sync)
        {
            if (driver is null) return;
            if (key.IsSsg)
            {
                driver.SetSsgTone(key.No, tones.Ssg.GetValueOrDefault(key.No));
                return;
            }
            var o = new List<X21Write>();
            driver.SetFmTone(key.No, tones.Fm.GetValueOrDefault(key.No), o);
            if (muted) return;      // 音源は最初の状態。[ 再開 ] で書き直す
            foreach (var w in o) Apply(w);
        }
    }

    /// <summary>その音色を使っている ch の名前（FM01・SSG1 など）</summary>
    public List<string> ToneUsers(ToneKey key)
    {
        lock (sync) return driver is null || muted ? [] : driver.Users(key.IsSsg, key.No).Select(x => Channels.Source(x.Device, x.Channel)!).ToList();
    }

    /// <summary>[ 再開 ]：全部の ch を最初の状態に戻し、また鳴らせるようにする</summary>
    public void Resume()
    {
        lock (sync)
        {
            ResetLocked();
            driver?.Reset();
            muted = false;
        }
    }

    void ResetLocked()
    {
        warned.Clear();
        midi.Clear();
        foreach (var o in opm) o.Reset();
        foreach (var q in opmWrites) q.Clear();
        ssg.Reset();
        pcmMix.StopAll();
        pcmMix.SetMaster(MidiConverter.DefaultPcmMaster);   // CC113 も最初の状態に（X1 は CC113 のない曲を 32 で鳴らす）
        pcmMix.ClearStats();
        Array.Clear(opmPrev);
        Array.Clear(opmCur);
    }

    /// <summary>MIDI のメッセージを1つ受け取る（device：0＝1つ目、1＝2つ目。raw は NAudio の形：状態 | データ1≪8 | データ2≪16）</summary>
    public void Receive(int device, int raw) => midi.Enqueue(new(device, raw, true, Stopwatch.GetTimestamp()));

    /// <summary>開発用（--render）：音の時刻（秒）を決めて MIDI を渡す。遅れは足さない</summary>
    public void ReceiveAt(int device, int raw, double seconds) => midi.Enqueue(new(device, raw, false, (long)Math.Round(seconds * outRate)));

    /// <summary>ステレオのサンプルを frames 個作る（-1〜1）</summary>
    public void Render(Span<float> stereo)
    {
        lock (sync)
        {
            UpdateOffset();
            for (int i = 0; i + 1 < stereo.Length; i += 2)
            {
                if (tickLeft <= 0)
                {
                    Tick();
                    tickLeft += tickSamples;
                }
                tickLeft -= 1;
                var (l, r) = Sample();
                stereo[i] = l;
                stereo[i + 1] = r;
                sampleNo++;
            }
        }
    }

    /// <summary>今の時刻と、これから作るサンプルの音の時刻から、2つの時刻の差を見積もり直す</summary>
    void UpdateOffset()
    {
        double now = Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;
        double d = now - sampleNo / (double)outRate;
        if (!offsetKnown || d - offset > Delay)
        {
            offset = d;                 // 初め、または音が途切れて大きくずれた
            offsetKnown = true;
        }
        else
        {
            offset = Math.Min(offset + OffsetCreep * (now - offsetAt), d);
        }
        offsetAt = now;
    }

    /// <summary>メッセージを鳴らすサンプルの番号</summary>
    double TargetSample(Message m) => m.Wall
        ? (m.Stamp / (double)Stopwatch.Frequency - offset + Delay) * outRate
        : m.Stamp;

    // ---- ティック ----

    void Tick()
    {
        if (driver is null || muted)
        {
            midi.Clear();
            return;
        }

        // 鳴らす時刻がこのティックにいちばん近いもの（と、遅れて届いたもの）を、届いた順に渡す。同じ ch に2つ以上の音が始まったら和音
        // （PCM2 は2つまで重ねられるので3つ以上。試し：枝 pcm2-dual。変換ツールと同じ）
        noteOns.Clear();
        var chord = new List<string>();
        double limit = sampleNo + tickSamples / 2;
        while (midi.TryPeek(out var m) && TargetSample(m) < limit)
        {
            midi.TryDequeue(out _);
            int st = m.Raw & 0xFF, d1 = (m.Raw >> 8) & 0x7F, d2 = (m.Raw >> 16) & 0x7F;
            if (st is < 0x80 or >= 0xF0) continue;
            if (sampleNo - lastMidi > WarnGap * outRate) warned.Clear();
            lastMidi = sampleNo;
            int ch = st & 0x0F;
            if ((st & 0xF0) == 0x90 && d2 > 0 && Channels.Name(m.Device, ch) is { } name)
            {
                int n = noteOns.GetValueOrDefault((m.Device, ch)) + 1;
                noteOns[(m.Device, ch)] = n;
                int max = Channels.Source(m.Device, ch) == "PCM2" ? 2 : 1;
                if (n == max + 1) chord.Add($"{name}：和音です（同じティックに{max + 1}つ以上の音が始まりました）");
            }
            if ((st & 0xF0) == 0xB0 && d1 == MidiConverter.CcPcmMaster) pcmMix.SetMaster(d2);   // CC113
            driver.Receive(m.Device, (byte)st, (byte)d1, (byte)d2);
        }

        writes.Clear();
        errors.Clear();
        driver.Tick(writes, errors);

        var news = errors.Select(e => (e.Kind, Text: $"{Channels.Name(e.Device, e.Channel)}：{e.Message}"))
            .Where(x => x.Kind == MidiErrorKind.UnknownProgram || warned.Add(x.Text)).Select(x => x.Text).ToList();
        if (news.Count > 0) Warned?.Invoke(news);

        if (chord.Count > 0)
        {
            muted = true;
            ResetLocked();
            Muted?.Invoke(chord);
            return;
        }

        foreach (var w in writes) Apply(w);
    }

    void Apply(X21Write w)
    {
        switch (w.Code)
        {
            case X21Write.Opm1: opmWrites[0].Enqueue((w.A, w.B)); break;
            case X21Write.Opm2: opmWrites[1].Enqueue((w.A, w.B)); break;
            case X21Write.Ssg: ssg.Write(w.A, w.B); break;
            // PCM の命令の A はノート番号、B は音量の段
            case X21Write.Pcm1Start: pcmMix.Start1(PcmMixer.Slot(pcm1, w.A) is { } s1 ? pcm1!.Waves[s1] : null, w.B); break;
            case X21Write.Pcm1Stop: pcmMix.Stop1(); break;
            case X21Write.Pcm2Start: pcmMix.Start2(pcm2, 0, w.A, w.B); break;
            case X21Write.Pcm2Stop: pcmMix.Stop2(0); break;
            case X21Write.Pcm2BStart: pcmMix.Start2(pcm2, 1, w.A, w.B); break;
            case X21Write.Pcm2BStop: pcmMix.Stop2(1); break;
        }
    }

    // ---- 1サンプル ----

    (float L, float R) Sample()
    {
        // YM2151（62.5kHz）
        opmPos += opmStep;
        while (opmPos >= 1)
        {
            opmPos -= 1;
            for (int k = 0; k < 2; k++)
            {
                opmPrev[k] = opmCur[k];
                if (opmWrites[k].TryDequeue(out var wr)) opm[k].Write(wr.Reg, wr.Data);
                opmCur[k] = opm[k].Next();
            }
        }
        double fl = 0, fr = 0;
        for (int k = 0; k < 2; k++)
        {
            double g = OpmBase * Volume[k];
            fl += (opmPrev[k].L + (opmCur[k].L - opmPrev[k].L) * opmPos) * g;
            fr += (opmPrev[k].R + (opmCur[k].R - opmPrev[k].R) * opmPos) * g;
        }

        // SSG（250kHz）：この出力サンプルの区間の平均
        ssgPos += ssgStep;
        int n = (int)ssgPos;
        ssgPos -= n;
        double s = ssg.Average(n);

        // PCM：X1 と同じ混ぜ方（音量の段の表に通して足し、あふれたら切る）
        pcmPos += pcmStep;
        int adv = (int)pcmPos;
        pcmPos -= adv;
        int mix = pcmMix.Value;
        pcmMix.Advance(adv);
        double p = (mix - 128) / 128.0;

        double sp = s * SsgBase * Volume[2] + p * PcmBase * Volume[3];
        double l = fl + sp;
        double r = fr + sp;
        dcOutL = l - dcInL + dcR * dcOutL;
        dcOutR = r - dcInR + dcR * dcOutR;
        dcInL = l;
        dcInR = r;
        l = dcOutL;
        r = dcOutR;
        return ((float)Math.Clamp(l, -1, 1), (float)Math.Clamp(r, -1, 1));
    }

    public void Dispose()
    {
        foreach (var o in opm) o.Dispose();
        ssg.Dispose();
    }
}

/// <summary>
/// PCM を X1 と同じく鳴らす（x1\PCMX.ASM の割込み、x1\ENGINE.ASM の ENG_PCM2ON・ENG_P2STOPA）。
/// 1ch目（PCM1）と 2ch目の A・B。2ch目の声（0＝$85、1＝$96）は、A が空いていれば A に、A が鳴っていれば B に入れる。
/// B は A と同じ GRAM のバンクのスロットだけ（違えば鳴らさない）。A が先に終わったら B を A に移す。
/// 音ごとに波形の値を音量の段の表（段の音量 × マスターの音量。符号付き）に通し、B・A・1ch目の順に足して、1つ足すたびに
/// −128〜127 に収め（あふれたら切る）、最後に $80 を足す。鳴っている音がなければ $80。表は X1 と同じ整数の計算で作る
/// </summary>
sealed class PcmMixer
{
    /// <summary>段ごとの音量 × 4096（10 ^ (−段 ÷ 20)）。x1\PCM.ASM の PCM_RATIO と同じ</summary>
    static readonly int[] Ratio = Enumerable.Range(0, MidiDriver.PcmStages).Select(s => (int)Math.Round(4096 * Math.Pow(10, -s / 20.0))).ToArray();
    const int BankKb = 48;

    int master = MidiConverter.DefaultPcmMaster;
    sbyte[][] tables = Tables(MidiConverter.DefaultPcmMaster);
    int[] fs = Fs(MidiConverter.DefaultPcmMaster);    // 段ごとの f（表の値の増え方）。表が収まらずに切った値を見つけるため

    static int[] Fs(int master) => Ratio.Select(r => r * master >> 10).ToArray();

    // CC113 の目安。PCM のサンプルが変わるたびに1回数える（出力のサンプルごとではない）
    bool fresh = true;                      // 今のサンプルをまだ数えていない
    double sMax;                            // マスターの音量を掛ける前の合計 |S| のいちばん大きい値
    (int X, int Stage)[] atMax = [];        // そのときの音（B・A・1ch目の順に、波形の値と段）
    long clipped;                           // 今の CC113 で頭が切れたサンプルの数

    public int Master => master;
    public long Clipped => clipped;

    sealed class Voice
    {
        public byte[]? Wave;
        public int Pos, Stage, Id = -1, Bank;
    }
    readonly Voice v1 = new(), a = new(), b = new();

    // 止めた音を中央へ戻す分（x1\PCMX.ASM の PX_R）。音を途中で止めるとき、その音の次の値を表に通して足し
    // （あふれたら切る）、混ぜた値に最後に足して、PCM のサンプルごとに1ずつ 0 へ近づける。波形の終わりまで鳴って止まったときは足さない
    int rel;

    void Release(Voice v)
    {
        if (v.Wave is not { } w) return;
        int x = v.Pos < w.Length ? w[v.Pos] : 0x80;
        rel = Math.Clamp(rel + tables[v.Stage][x], -128, 127);
    }

    /// <summary>マスターの音量（CC113。値 ÷ 64 倍）</summary>
    public void SetMaster(int m)
    {
        if (m == master) return;
        master = m;
        tables = Tables(m);
        fs = Fs(m);
    }

    /// <summary>数えた値を 0 に戻す</summary>
    public void ClearStats()
    {
        (sMax, atMax, clipped, fresh) = (0, [], 0, true);
    }

    /// <summary>
    /// 割れずに鳴らせる CC113 の最大（1〜127。まだ鳴っていなければ null）。|S| がいちばん大きかった瞬間の音を、
    /// X1 と同じ表の値で混ぜ直し、頭が切れない最大を選ぶ（目安の floor(127 × 64 ÷ Smax) から、表の丸めの分を上下に探す。
    /// 表の f は切り捨てなので、小さい段では目安より何段も上まで切れないことがある）
    /// </summary>
    public int? SafeMaster()
    {
        if (sMax <= 0) return null;
        int m = (int)Math.Clamp(Math.Floor(127 * 64 / sMax), 1, 127);
        while (m > 1 && Clips(atMax, m)) m--;
        while (m < 127 && !Clips(atMax, m + 1)) m++;
        return m;
    }

    /// <summary>その音を、マスターの音量 m で X1 と同じく混ぜると頭が切れるか（表に収まらない値も、足してあふれるのも）</summary>
    static bool Clips((int X, int Stage)[] vs, int m)
    {
        int sum = 0;
        for (int i = 0; i < vs.Length; i++)
        {
            int t = RawValue(vs[i].X, Ratio[vs[i].Stage] * m >> 10);
            if (t is < -128 or > 127) return true;
            if (i > 0 && sum + t is < -128 or > 127) return true;
            sum += t;
        }
        return false;
    }

    /// <summary>表の1つの値を、−128〜127 に収める前の形で（PCM_TBLINIT の足し引きを1回で計算したもの）</summary>
    static int RawValue(int x, int f) => (x >= 0x80 ? 0x80 + (x - 0x80) * f : 0x80 - (0x80 - x) * f) >> 8;

    /// <summary>x1\PCM.ASM の PCM_TBLINIT と同じ計算</summary>
    public static sbyte[][] Tables(int master) => Ratio.Select(r =>
    {
        int f = r * master >> 10;
        var t = new sbyte[256];
        static sbyte Clamp(int y) => (sbyte)Math.Clamp(y >> 8, -128, 127);
        int y = 0x80;
        for (int x = 0x80; x <= 0xFF; x++) { t[x] = Clamp(y); y += f; }
        y = 0x80;
        for (int x = 0x7F; x >= 0; x--) { y -= f; t[x] = Clamp(y); }
        return t;
    }).ToArray();

    /// <summary>
    /// そのノート番号のスロット（なければ null）。X1 と同じく、受け取っているスロットだけから探し、
    /// 同じノート番号が2つあれば番号の小さいほう（x1\X21PLAY.ASM の X_N2SBUILD）
    /// </summary>
    public static int? Slot(NdxFile? set, int note)
    {
        if (set is null) return null;
        for (int i = 0; i < set.Waves.Length; i++)
            if (set.Waves[i] is { Length: > 0 } && set.Notes[i] == note) return i;
        return null;
    }

    static int St(int st) => Math.Clamp(st, 0, MidiDriver.PcmStages - 1);

    /// <summary>1ch目を鳴らし始める（波形がなければ止める）</summary>
    public void Start1(byte[]? w, int st)
    {
        Release(v1);
        (v1.Wave, v1.Pos, v1.Stage, fresh) = (w, 0, St(st), true);
    }

    public void Stop1()
    {
        Release(v1);
        (v1.Wave, fresh) = (null, true);
    }

    /// <summary>2ch目の声 id を、その声の音を止めてから鳴らす（そのノート番号のスロットがなければ止めたまま）</summary>
    public void Start2(NdxFile? set, int id, int note, int st)
    {
        Stop2(id);
        if (Slot(set, note) is not { } slot) return;
        byte[] w = set!.Waves[slot]!;
        int bank = set.SlotStart(slot) >= BankKb * 1024 ? 1 : 0;
        fresh = true;
        if (a.Wave is null) (a.Wave, a.Pos, a.Stage, a.Id, a.Bank) = (w, 0, St(st), id, bank);
        else if (bank == a.Bank) (b.Wave, b.Pos, b.Stage, b.Id) = (w, 0, St(st), id);
    }

    /// <summary>2ch目の声 id で鳴っている音を止める</summary>
    public void Stop2(int id)
    {
        if (a.Wave is not null && a.Id == id) { Release(a); StopA(); }
        else if (b.Wave is not null && b.Id == id) { Release(b); StopB(); }
    }

    /// <summary>全部止める（中央へ戻さない。X1 の PX_STOPALL）</summary>
    public void StopAll()
    {
        v1.Wave = null;
        StopB();
        StopA();
        rel = 0;
    }

    void StopA()
    {
        (a.Wave, a.Pos, a.Stage, a.Id) = (b.Wave, b.Pos, b.Stage, b.Id);
        StopB();
    }

    void StopB() => (b.Wave, b.Id, fresh) = (null, -1, true);

    /// <summary>今の値（0〜255）。PCM のサンプルが変わってから初めて呼ばれたときに、CC113 の目安の分も数える</summary>
    public int Value
    {
        get
        {
            int sum = 0;
            bool any = false, clip = false;
            double s = 0;
            foreach (var v in (Voice[])[b, a, v1])
            {
                if (v.Wave is not { } w) continue;
                int x = w[v.Pos], t = tables[v.Stage][x];
                if (t != RawValue(x, fs[v.Stage]) || any && sum + t is < -128 or > 127) clip = true;
                sum = any ? Math.Clamp(sum + t, -128, 127) : t;
                any = true;
                s += (x - 0x80) * Ratio[v.Stage] / 4096.0;
            }
            if (rel != 0) sum = any ? Math.Clamp(sum + rel, -128, 127) : rel;
            if (fresh && any)
            {
                if (clip) clipped++;
                if (Math.Abs(s) > sMax)
                {
                    sMax = Math.Abs(s);
                    atMax = [.. ((Voice[])[b, a, v1]).Where(v => v.Wave is not null).Select(v => ((int)v.Wave![v.Pos], v.Stage))];
                }
            }
            fresh = false;
            return sum + 0x80;
        }
    }

    /// <summary>n サンプル進める。波形が終わったら止まる</summary>
    public void Advance(int n)
    {
        if (n == 0) return;
        fresh = true;
        rel = rel > 0 ? Math.Max(rel - n, 0) : Math.Min(rel + n, 0);
        if (v1.Wave is { } w1 && (v1.Pos += n) >= w1.Length) v1.Wave = null;
        if (b.Wave is { } wb && (b.Pos += n) >= wb.Length) StopB();
        if (a.Wave is { } wa && (a.Pos += n) >= wa.Length) StopA();
    }
}

/// <summary>ポートと ch の名前</summary>
static class Channels
{
    /// <summary>表にないポート・ch は null</summary>
    public static string? Name(int device, int ch) =>
        Source(device, ch) is { } src ? $"{(device == 0 ? "1つ目" : "2つ目")} ch{ch + 1}（{src}）" : null;

    /// <summary>音源の名前（FM01 など）</summary>
    public static string? Source(int device, int ch) => (device, ch) switch
    {
        (0, < 8) => $"FM{ch + 1:D2}",
        (0, >= 8 and <= 10) => $"SSG{ch - 7}",
        (1, < 8) => $"FM{ch + 9:D2}",
        (1, 8) => "PCM1",
        (1, 9) => "PCM2",
        _ => null,
    };
}
