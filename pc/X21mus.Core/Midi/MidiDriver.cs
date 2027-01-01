namespace X21mus.Core.Midi;

/// <summary>
/// 音源への書き込み1つ。中身は .X21 の書き込み列の命令と同じ。
/// $80・$81・$82 は A＝レジスタ、B＝値。PCM を鳴らし始める命令（$83・$85・$96）は A＝ノート番号（X1 が今の PCM からそのノート番号の
/// スロットを探す）、B＝音量の段（0〜21）
/// </summary>
public readonly record struct X21Write(byte Code, byte A = 0, byte B = 0)
{
    public const byte Opm1 = 0x80;
    public const byte Opm2 = 0x81;
    public const byte Ssg = 0x82;
    public const byte Pcm1Start = 0x83;
    public const byte Pcm1Stop = 0x84;
    public const byte Pcm2Start = 0x85;
    public const byte Pcm2Stop = 0x86;
    /// <summary>PCM2 の2つ目の声を鳴らし始める・止める</summary>
    public const byte Pcm2BStart = 0x96, Pcm2BStop = 0x97;

    public bool IsPcm => Code is Pcm1Start or Pcm1Stop or Pcm2Start or Pcm2Stop or Pcm2BStart or Pcm2BStop;

    public override string ToString() => Code switch
    {
        Pcm1Stop or Pcm2Stop or Pcm2BStop => $"{Code:X2}",
        _ => $"{Code:X2} {A:X2} {B:X2}",
    };
}

public enum MidiErrorKind
{
    /// <summary>プログラムチェンジのないまま音が来た（FM・SSG）</summary>
    NoProgram,
    /// <summary>音色にない番号のプログラムチェンジ（Value＝番号 1〜128）</summary>
    UnknownProgram,
}

/// <summary>打ち込みのまちがい。Device は 0＝1つ目・1＝2つ目、Channel は MIDI の ch（0〜15）</summary>
public readonly record struct MidiError(MidiErrorKind Kind, int Device, int Channel, int Value)
{
    public string Message => Kind switch
    {
        MidiErrorKind.NoProgram => "プログラムチェンジがないまま音が来ました",
        MidiErrorKind.UnknownProgram => $"音色にない番号のプログラムチェンジです（{Value}）",
        _ => Kind.ToString(),
    };
}

/// <summary>
/// MIDI のイベントを受けて、ティックごとに音源への書き込み（.X21 の命令）を作る。
/// 変換ツールとソフトウェア音源（X21Synth）の両方が使う。
/// 使い方：そのティックに届いたイベントを Receive で渡し、Tick で書き込みを受け取る。
/// 和音の検出・ティックへの丸め・ループは、使う側で行う。
/// </summary>
public sealed class MidiDriver
{
    /// <summary>ティックの長さ（秒）。X1 の CTC の定数78 × 256 クロック ÷ 4MHz</summary>
    public const double TickSeconds = 78 * 256 / 4_000_000.0;
    public const int OpmClock = 4_000_000;
    public const int SsgClock = 2_000_000;

    /// <summary>YM2151 の KC は 3.579545MHz で決まっているので、4MHz で鳴らす分を半音で引く（約1.92）</summary>
    static readonly double OpmShift = 12 * Math.Log2(OpmClock / 3_579_545.0);

    readonly ToneFile tones;
    readonly List<(int Device, byte Status, byte D1, byte D2)> queue = [];

    readonly FmCh[] fm = new FmCh[16];
    readonly SsgCh[] ssg = new SsgCh[3];
    readonly int?[] pcmNote = new int?[2];
    // PCM2 は同時に2つまで鳴らせる。p2Note[0] が1つ目（$85 など）、[1] が2つ目（$96 など）の音。
    // 3つ目が来たら、いちばん古い音（p2Older）を止めて替える
    readonly int?[] p2Note = new int?[2];
    int p2Older;
    int noisePeriod;
    /// <summary>曲の頭（Reset）からのティック数。ビブラートの時刻に使う</summary>
    long tickNo;

    // 書き込んだ値の控え（同じ値は書かない。-1 はまだ書いていない）
    readonly int[][] shadow = [new int[256], new int[256], new int[16]];

    public MidiDriver(ToneFile tones)
    {
        this.tones = tones;
        Reset();
    }

    /// <summary>
    /// FM の音色を差し替える（ソフトウェア音源の音色の編集）。その番号で鳴っている ch には、すぐ書く。
    /// キーオンし直さないので、OP（使うオペレータ）は次のキーオンから。null ならその番号をなくす（使っている ch がないときだけ）
    /// </summary>
    public void SetFmTone(int no, FmTone? tone, List<X21Write> o)
    {
        if (tone is null)
        {
            tones.Fm.Remove(no);
            return;
        }
        tones.Fm[no] = tone;
        for (int i = 0; i < fm.Length; i++)
        {
            var c = fm[i];
            if (c.Pending?.Number == no) c.Pending = tone;
            if (c.Tone?.Number != no) continue;
            c.Tone = tone;
            FmWriteTone(i, o);
            FmPitch(i, o);      // TRPS
        }
    }

    /// <summary>SSG の音色を差し替える。鳴っている ch は、今の位置のまま、次のティックから新しい音色で進む</summary>
    public void SetSsgTone(int no, SsgTone? tone)
    {
        if (tone is null)
        {
            tones.Ssg.Remove(no);
            return;
        }
        tones.Ssg[no] = tone;
        foreach (var c in ssg)
        {
            if (c.Pending?.Number == no) c.Pending = tone;
            if (c.Tone?.Number == no) c.Tone = tone;
        }
    }

    /// <summary>その番号の音色を使っている ch（ポート 0・1 と MIDI の ch 0〜15）。プログラムチェンジで選んだか、まだその音色で鳴っている ch</summary>
    public List<(int Device, int Channel)> Users(bool isSsg, int no)
    {
        var r = new List<(int, int)>();
        if (isSsg)
        {
            for (int i = 0; i < ssg.Length; i++)
                if (ssg[i].Program == no || ssg[i].Tone?.Number == no) r.Add((0, 8 + i));
        }
        else
        {
            for (int i = 0; i < fm.Length; i++)
                if (fm[i].Program == no || fm[i].Tone?.Number == no) r.Add((i < 8 ? 0 : 1, i & 7));
        }
        return r;
    }

    /// <summary>すべての ch を最初の状態（プログラムチェンジや CC が来ていない状態）に戻す。音源も同時にリセットすること</summary>
    public void Reset()
    {
        queue.Clear();
        for (int i = 0; i < fm.Length; i++) fm[i] = new FmCh();
        for (int i = 0; i < ssg.Length; i++) ssg[i] = new SsgCh();
        pcmNote[0] = pcmNote[1] = null;
        p2Note[0] = p2Note[1] = null;
        noisePeriod = 0;
        tickNo = 0;
        foreach (var s in shadow) Array.Fill(s, -1);
    }

    /// <summary>ch のメッセージを1つ受け取る（次の Tick で処理する）。device：0＝1つ目、1＝2つ目</summary>
    public void Receive(int device, byte status, byte d1, byte d2) => queue.Add((device, status, d1, d2));

    /// <summary>1ティック分を進め、書き込みを output に足す。まちがいは errors に足す</summary>
    public void Tick(List<X21Write> output, List<MidiError> errors)
    {
        foreach (var (dev, st, d1, d2) in queue) Event(dev, st, d1, d2, output, errors);
        queue.Clear();

        for (int i = 0; i < 16; i++) FmUpdate(i, output);
        for (int i = 0; i < 3; i++) SsgUpdate(i, output);
        tickNo++;
    }

    /// <summary>今のティックの時刻（秒。曲の頭から）</summary>
    double Now => tickNo * TickSeconds;

    // ---- 振り分け----

    void Event(int dev, byte st, byte d1, byte d2, List<X21Write> o, List<MidiError> e)
    {
        int ch = st & 0x0F, kind = st & 0xF0;
        if (kind == 0x90 && d2 == 0) kind = 0x80;
        if (dev == 0 && ch < 8) FmEvent(ch, kind, d1, d2, dev, ch, o, e);
        else if (dev == 1 && ch < 8) FmEvent(8 + ch, kind, d1, d2, dev, ch, o, e);
        else if (dev == 0 && ch is >= 8 and <= 10) SsgEvent(ch - 8, kind, d1, d2, dev, ch, o, e);
        else if (dev == 1 && ch is 8 or 9) PcmEvent(ch - 8, kind, d1, d2, dev, ch, o, e);
        // 表にないデバイス・ch は使わない
    }

    // ---- ch に共通の音の高さ（ピッチベンド・ベンドレンジ・ビブラート）----

    /// <summary>
    /// ch の音の高さの状態。ビブラートの決まり：
    /// 深さ＝CC1÷127 ＋（CC77 が 65 以上なら、キーオンから CC78 の時間がたったあとに (CC77−64)÷63）。
    /// 揺れ＝深さ × sin(2π × 速さ × キーオンからの秒) × 揺れ幅（RPN 0,5。半音＋ 1/128 半音。初期値 64/128 半音）。
    /// 速さ＝CC76 × 6÷64 Hz、遅れ＝(CC78−64) × 0.05 秒（64 以下は 0）。
    /// 計算するのは決まった間隔ごと（FM は 10ms、SSG は 1/60 秒。曲の頭から数える）
    /// </summary>
    class PitchState
    {
        public int Bend;                    // -8192〜8191
        public int RangeSemi = 2, RangeCent;
        public int RpnMsb = 127, RpnLsb = 127;
        public int DataMsb;                 // CC6（RPN 0,5 の CC38 で使う）
        public int Mod;                     // CC1
        public int Rate = 64;               // CC76
        public int VibDepth = 64;           // CC77
        public int VibDelay = 64;           // CC78
        public int DepthNote, DepthCent = 64;   // RPN 0,5（Vibrato Depth Range）
        public int Detune = 64;             // CC94
        /// <summary>キーオンの時刻（秒）</summary>
        public double NoteOnTime;
        /// <summary>今の揺れ（半音）</summary>
        public double Vibrato;
        /// <summary>次にビブラートを計算する時刻（秒。曲の頭から間隔ごと）</summary>
        public double NextUpdate;

        /// <summary>CC のうち音の高さに関わるものを受ける。受けたら true</summary>
        public bool Cc(int cc, int v)
        {
            switch (cc)
            {
                case 1: Mod = v; return true;
                case 76: Rate = v; return true;
                case 77: VibDepth = v; return true;
                case 78: VibDelay = v; return true;
                case 94: Detune = v; return true;
                case 101: RpnMsb = v; return true;
                case 100: RpnLsb = v; return true;
                case 6:
                    DataMsb = v;
                    if (RpnMsb == 0 && RpnLsb == 0) RangeSemi = v;
                    if (RpnMsb == 0 && RpnLsb == 5) DepthNote = v;
                    return true;
                case 38:
                    if (RpnMsb == 0 && RpnLsb == 0) RangeCent = v;
                    if (RpnMsb == 0 && RpnLsb == 5) { DepthNote = DataMsb; DepthCent = v; }
                    return true;
            }
            return false;
        }

        /// <summary>キーオン（スラーでも）：遅れと揺れの時刻を 0 から数え直す</summary>
        public void NoteOn(double now)
        {
            NoteOnTime = now;
            Vibrato = 0;
        }

        /// <summary>ベンド・ビブラート・デチューンの分（半音）。デチューンは 64 を 0 とし、1つで KF の1段（半音の 1/64）</summary>
        public double Offset()
        {
            double bend = Bend / 8192.0 * (RangeSemi + RangeCent / 100.0);
            double detune = (Detune - 64) / 64.0;
            return bend + Vibrato + detune;
        }

        /// <summary>今の時刻までに来た計算の時刻ごとに、ビブラートを計算する（鳴っていない間は止めておく）</summary>
        public void Advance(double now, double interval, bool keyOn)
        {
            while (NextUpdate <= now + 1e-9)
            {
                // 計算の時刻がキーオンのティックより少し前のことがあるので、0 より前にはしない
                if (keyOn) Vibrato = VibratoAt(Math.Max(0, NextUpdate - NoteOnTime));
                NextUpdate += interval;
            }
        }

        /// <summary>キーオンから t 秒の揺れ（半音）</summary>
        double VibratoAt(double t)
        {
            double rateHz = Rate * 6 / 64.0;
            double delaySec = VibDelay > 64 ? (VibDelay - 64) * 0.05 : 0;
            double depth = Mod / 127.0;
            if (VibDepth > 64 && t >= delaySec) depth += (VibDepth - 64) / 63.0;
            return depth * Math.Sin(2 * Math.PI * rateHz * t) * (DepthNote + DepthCent / 128.0);
        }
    }

    /// <summary>ビブラートを計算する間隔（秒）</summary>
    const double FmVibratoInterval = 0.010, SsgVibratoInterval = 1.0 / 60;

    /// <summary>半音の 1/64 を単位にした高さ（四捨五入）</summary>
    static int Pitch64(double semitone) => (int)Math.Round(semitone * 64, MidpointRounding.AwayFromZero);

    // ---- FM----

    class FmCh
    {
        public int? Program;                // 受けたプログラム番号（1〜128）
        public FmTone? Pending;             // 次の鳴り始めに書く音色
        public FmTone? Tone;                // 書いた音色
        public int? Note;                   // 鳴っている（最後に鳴らした）ノート
        public bool KeyOn;
        public int Velocity = 127, Volume = 127, Expression = 127;
        public int? PanCc;                  // CC10（来ていなければ null）
        public PitchState P = new();
    }

    static readonly int[] OpOffset = [0x00, 0x10, 0x08, 0x18];

    /// <summary>ALG ごとのキャリア（OP1〜OP4 の bit0〜3）</summary>
    static int Carriers(int alg) => alg switch
    {
        <= 3 => 0b1000,
        4 => 0b1010,
        5 or 6 => 0b1110,
        _ => 0b1111,
    };

    void FmEvent(int i, int kind, int d1, int d2, int dev, int mch, List<X21Write> o, List<MidiError> e)
    {
        var c = fm[i];
        switch (kind)
        {
            case 0xC0:
                c.Program = d1 + 1;
                c.Pending = tones.Fm.GetValueOrDefault(d1 + 1);
                if (c.Pending is null) e.Add(new MidiError(MidiErrorKind.UnknownProgram, dev, mch, d1 + 1));
                break;

            case 0x90:
                if (c.Program is null)
                {
                    e.Add(new MidiError(MidiErrorKind.NoProgram, dev, mch, d1));
                    break;
                }
                if (c.Pending is null && c.Tone?.Number != c.Program)
                {
                    // 音色にない番号（プログラムチェンジのときに知らせた）：前の音色では鳴らさない。鳴っている音も終わらせる
                    if (c.KeyOn) FmKeyOff(i, o);
                    break;
                }
                if (c.KeyOn)
                {
                    // 重なった：スラー（キーオンし直さずに高さだけ変える）
                    c.Note = d1;
                    c.Velocity = d2;
                    c.P.NoteOn(Now);
                    FmVolume(i, o);
                    FmPitch(i, o);
                    break;
                }
                if (c.Pending is not null)
                {
                    c.Tone = c.Pending;
                    c.Pending = null;
                    FmWriteTone(i, o);
                }
                c.Note = d1;
                c.Velocity = d2;
                c.KeyOn = true;
                c.P.NoteOn(Now);
                FmVolume(i, o);
                FmPitch(i, o);
                Opm(i, 0x08, (c.Tone!.OpMask << 3) | (i & 7), o, force: true);
                break;

            case 0x80:
                if (c.KeyOn && c.Note == d1) FmKeyOff(i, o);
                break;

            case 0xB0:
                if (c.P.Cc(d1, d2)) break;
                switch (d1)
                {
                    case 7: c.Volume = d2; FmVolume(i, o); break;
                    case 11: c.Expression = d2; FmVolume(i, o); break;
                    case 10: c.PanCc = d2; FmPan(i, o); break;
                }
                break;

            case 0xE0:
                c.P.Bend = (d1 | (d2 << 7)) - 8192;
                break;
        }
    }

    void FmKeyOff(int i, List<X21Write> o)
    {
        fm[i].KeyOn = false;
        Opm(i, 0x08, i & 7, o, force: true);
    }

    void FmWriteTone(int i, List<X21Write> o)
    {
        var t = fm[i].Tone!;
        int ch = i & 7;
        for (int k = 0; k < 4; k++)
        {
            var op = t.Ops[k];
            int r = OpOffset[k] + ch;
            Opm(i, 0x40 + r, (op.Dt1 << 4) | op.Mul, o);
            Opm(i, 0x80 + r, (op.Ks << 6) | op.Ar, o);
            Opm(i, 0xA0 + r, op.Dr, o);         // AME はいつも 0
            Opm(i, 0xC0 + r, (op.Dt2 << 6) | op.Sr, o);
            Opm(i, 0xE0 + r, (op.Sl << 4) | op.Rr, o);
        }
        FmPan(i, o);
        FmVolume(i, o);
    }

    /// <summary>パンと FB・ALG（$20）。CC10 が来るまでは音色の PAN</summary>
    void FmPan(int i, List<X21Write> o)
    {
        var c = fm[i];
        if (c.Tone is not { } t) return;
        int pan = c.PanCc switch
        {
            null => t.Pan,
            <= 42 => 1,
            <= 84 => 3,
            _ => 2,
        };
        Opm(i, 0x20 + (i & 7), (pan << 6) | (t.Fb << 3) | t.Alg, o);
    }

    /// <summary>
    /// TL（$60）。キャリアは、ベロシティ・CC7・CC11 をそれぞれ 40×log10(値÷127) dB に直して足し、
    /// その分（0.75dB で1段、四捨五入）だけ下げる。127 を超えたら 127。どれかが 0 なら 127（音を出さない）
    /// </summary>
    void FmVolume(int i, List<X21Write> o)
    {
        var c = fm[i];
        if (c.Tone is not { } t) return;
        int down;
        if (c.Velocity == 0 || c.Volume == 0 || c.Expression == 0) down = 127;
        else
        {
            double db = 40 * (Math.Log10(c.Velocity / 127.0) + Math.Log10(c.Volume / 127.0) + Math.Log10(c.Expression / 127.0));
            down = (int)Math.Round(-db / 0.75, MidpointRounding.AwayFromZero);
        }
        int car = Carriers(t.Alg);
        for (int k = 0; k < 4; k++)
        {
            int tl = t.Ops[k].Tl;
            if ((car >> k & 1) != 0) tl = Math.Min(127, tl + down);
            Opm(i, 0x60 + OpOffset[k] + (i & 7), tl, o);
        }
    }

    /// <summary>KC（$28）・KF（$30）。ノート番号 69 が 440Hz</summary>
    void FmPitch(int i, List<X21Write> o)
    {
        var c = fm[i];
        if (c.Note is not { } note || c.Tone is not { } t) return;
        int p = Pitch64(note + t.Trps - OpmShift + c.P.Offset());
        int semi = (int)Math.Floor(p / 64.0), kf = p - semi * 64;
        int oct = (int)Math.Floor((semi - 1) / 12.0) - 1, idx = semi - 1 - (oct + 1) * 12;
        if (oct < 0) (oct, idx, kf) = (0, 0, 0);
        else if (oct > 7) (oct, idx, kf) = (7, 11, 63);
        int kc = (oct << 4) | (idx + idx / 3);
        Opm(i, 0x28 + (i & 7), kc, o);
        Opm(i, 0x30 + (i & 7), kf << 2, o);
    }

    void FmUpdate(int i, List<X21Write> o)
    {
        fm[i].P.Advance(Now, FmVibratoInterval, fm[i].KeyOn);
        FmPitch(i, o);
    }

    void Opm(int i, int reg, int val, List<X21Write> o, bool force = false)
    {
        int chip = i < 8 ? 0 : 1;
        if (!force && shadow[chip][reg] == val) return;
        shadow[chip][reg] = val;
        o.Add(new X21Write(chip == 0 ? X21Write.Opm1 : X21Write.Opm2, (byte)reg, (byte)val));
    }

    // ---- SSG----

    class SsgCh
    {
        public int? Program;
        public SsgTone? Pending;
        public SsgTone? Tone;
        public int? Note;
        public bool KeyOn;
        public bool Sounding;               // ENV か REL を進めている
        public bool Releasing;
        public int T;                       // 鳴り始め（REL の間はノートオフ）からのティック数
        public int Cap;                     // ノートオフの時点の音量
        public bool Ended;                  // REL が 0 になった
        public int Volume = 127;            // CC7
        public int Mode;                    // CC20
        public PitchState P = new();
    }

    void SsgEvent(int i, int kind, int d1, int d2, int dev, int mch, List<X21Write> o, List<MidiError> e)
    {
        var c = ssg[i];
        switch (kind)
        {
            case 0xC0:
                c.Program = d1 + 1;
                c.Pending = tones.Ssg.GetValueOrDefault(d1 + 1);
                if (c.Pending is null) e.Add(new MidiError(MidiErrorKind.UnknownProgram, dev, mch, d1 + 1));
                break;

            case 0x90:
                if (c.Program is null)
                {
                    e.Add(new MidiError(MidiErrorKind.NoProgram, dev, mch, d1));
                    break;
                }
                if (c.Pending is null && c.Tone?.Number != c.Program)
                {
                    // 音色にない番号：FM と同じ
                    if (c.KeyOn) SsgKeyOff(i, o);
                    break;
                }
                if (c.KeyOn)
                {
                    // スラー：エンベロープはやり直さずに続きから
                    c.Note = d1;
                    c.P.NoteOn(Now);
                    SsgPitch(i, o);
                    break;
                }
                if (c.Pending is not null)
                {
                    c.Tone = c.Pending;
                    c.Pending = null;
                }
                c.Note = d1;
                c.KeyOn = c.Sounding = true;
                c.Releasing = c.Ended = false;
                c.T = 0;
                c.P.NoteOn(Now);
                SsgPitch(i, o);
                SsgReg(8 + i, SsgLevel(c), o);
                break;

            case 0x80:
                if (c.KeyOn && c.Note == d1) SsgKeyOff(i, o);
                break;

            case 0xB0:
                if (c.P.Cc(d1, d2)) break;
                switch (d1)
                {
                    case 7: c.Volume = d2; SsgReg(8 + i, SsgLevel(c), o); break;
                    case 20: c.Mode = d2; SsgMixer(o); break;
                    case 21: noisePeriod = d2 / 4; SsgReg(6, noisePeriod, o); break;
                }
                break;

            case 0xE0:
                c.P.Bend = (d1 | (d2 << 7)) - 8192;
                break;
        }
    }

    void SsgKeyOff(int i, List<X21Write> o)
    {
        var c = ssg[i];
        c.Cap = SsgLevel(c);
        c.KeyOn = false;
        c.Releasing = true;
        c.T = 0;
        SsgReg(8 + i, SsgLevel(c), o);
    }

    /// <summary>エンベロープの今の位置の値（ENV・REL の段の切り替わりは、時間をいちばん近いティックに丸める）</summary>
    static int EnvValue(byte[] env, int spd, int t)
    {
        int k = 0;
        while (k + 1 < env.Length && StepTick(k + 1, spd) <= t) k++;
        return env[k];
    }

    static int StepTick(int k, int spd) => (int)Math.Round(k * spd / 60.0 / TickSeconds, MidpointRounding.AwayFromZero);

    /// <summary>今の音量（0〜15）。基準＝CC7（16 以上は 15）、音量＝基準 −（15 − 値）</summary>
    static int SsgLevel(SsgCh c)
    {
        if (!c.Sounding || c.Ended || c.Tone is not { } t) return 0;
        int b = Math.Min(15, c.Volume);
        if (!c.Releasing) return Math.Max(0, b - (15 - EnvValue(t.Env, t.Spd, c.T)));
        return Math.Min(c.Cap, Math.Max(0, b - (15 - EnvValue(t.Rel, t.Spd, c.T))));
    }

    /// <summary>音程の周期（R0〜R5）。2MHz ÷ (16 × 周波数)</summary>
    void SsgPitch(int i, List<X21Write> o)
    {
        var c = ssg[i];
        if (c.Note is not { } note) return;
        int p = Pitch64(note + c.P.Offset());
        double hz = 440 * Math.Pow(2, (p / 64.0 - 69) / 12);
        int period = Math.Clamp((int)Math.Round(SsgClock / (16 * hz), MidpointRounding.AwayFromZero), 1, 4095);
        SsgReg(i * 2, period & 0xFF, o);
        SsgReg(i * 2 + 1, period >> 8, o);
    }

    /// <summary>R7。CC20：0〜42＝トーン、43〜84＝ノイズ、85〜127＝両方（bit が 1 で止める）</summary>
    void SsgMixer(List<X21Write> o)
    {
        int v = 0;
        for (int i = 0; i < 3; i++)
        {
            int m = ssg[i].Mode;
            if (m is >= 43 and <= 84) v |= 1 << i;      // トーンを止める
            if (m <= 42) v |= 8 << i;                   // ノイズを止める
        }
        SsgReg(7, v, o);
    }

    void SsgUpdate(int i, List<X21Write> o)
    {
        var c = ssg[i];
        if (i == 0) SsgMixer(o);
        c.P.Advance(Now, SsgVibratoInterval, c.KeyOn);
        SsgPitch(i, o);
        int lv = SsgLevel(c);
        if (c.Releasing && lv == 0) c.Ended = true;
        SsgReg(8 + i, lv, o);
        if (c.Sounding && !c.Ended) c.T++;
    }

    void SsgReg(int reg, int val, List<X21Write> o)
    {
        if (shadow[2][reg] == val) return;
        shadow[2][reg] = val;
        o.Add(new X21Write(X21Write.Ssg, (byte)reg, (byte)val));
    }

    // ---- PCM----

    /// <summary>音量の段の数（1dB 刻み）</summary>
    public const int PcmStages = 22;

    /// <summary>ベロシティ → 音量の段（127〜122＝段0 から約6ずつ、1＝段21）</summary>
    public static int PcmStage(int velocity) => Math.Clamp((127 - velocity) * PcmStages / 128, 0, PcmStages - 1);

    void PcmEvent(int n, int kind, int d1, int d2, int dev, int mch, List<X21Write> o, List<MidiError> e)
    {
        switch (kind)
        {
            case 0x90:
                // ノート番号のまま入れる。X1 が今の PCM からスロットを探し、なければ鳴っている音を止めて無音にする
                int stage = PcmStage(d2);
                if (n == 1)
                {
                    // PCM2：空いている方に入れる。同じノートが鳴っていればその音を鳴らし直す。どちらも鳴っていれば古い方を替える
                    int v = p2Note[0] == d1 ? 0 : p2Note[1] == d1 ? 1 : p2Note[0] is null ? 0 : p2Note[1] is null ? 1 : p2Older;
                    o.Add(new X21Write(v == 0 ? X21Write.Pcm2Start : X21Write.Pcm2BStart, (byte)d1, (byte)stage));
                    p2Note[v] = d1;
                    p2Older = 1 - v;
                    break;
                }
                o.Add(new X21Write(X21Write.Pcm1Start, (byte)d1, (byte)stage));
                pcmNote[n] = d1;
                break;

            case 0x80:
                if (n == 1)
                {
                    for (int v = 0; v < 2; v++)
                        if (p2Note[v] == d1)
                        {
                            o.Add(new X21Write(v == 0 ? X21Write.Pcm2Stop : X21Write.Pcm2BStop));
                            p2Note[v] = null;
                        }
                    break;
                }
                if (pcmNote[n] == d1)
                {
                    o.Add(new X21Write(X21Write.Pcm1Stop));
                    pcmNote[n] = null;
                }
                break;
        }
    }
}
