using System.Text;

namespace X21mus.Core.Convert;

/// <summary>曲データ（.X21）の作成結果</summary>
public sealed class X21Result
{
    /// <summary>.X21 ファイルの中身（先頭64バイト＋本体）</summary>
    public required byte[] File { get; init; }
    /// <summary>展開後の書き込み列の長さ</summary>
    public required int StreamLength { get; init; }
    /// <summary>曲の長さ（ティック）。ループする曲は「イントロ＋ループ1周」</summary>
    public required int TotalTicks { get; init; }
    public required int? LoopTick { get; init; }
    public required int? StartTick { get; init; }
    public required List<string> Warnings { get; init; }
}

/// <summary>音源チップ</summary>
public enum Chip : byte { Opm1, Opm2, Psg }

/// <summary>MIDI から作った音源への書き込みから曲データ .X21 を作る</summary>
public static class X21Builder
{
    public const int BankSize = 0x8000;
    public const int MaxStream = 512 * 1024;    // バンクRAM
    /// <summary>.X21 の先頭部分の大きさ</summary>
    public const int HeaderSize = 64;
    /// <summary>先頭部分の形式の版（3：+6 を PCM のマスターの音量にし、PCM を鳴らし始める命令に音量の段を足した）</summary>
    public const byte Version = 3;

    const byte CmdOpm1 = 0x80, CmdOpm2 = 0x81, CmdPsg = 0x82;
    const byte CmdLoop = 0x87, CmdEnd = 0x88, CmdNextBank = 0x89;

    /// <summary>MIDI から作ったティックごとの書き込みから .X21 を作る</summary>
    /// <param name="fileName">#FILENAME（X1 でのファイル名。8文字まで）。PCM の名前と周波数は持たない（曲と PCM の紐づけをやめた）</param>
    public static X21Result Build(Midi.MidiConvertResult song, string fileName, bool compress)
    {
        bool loop = song.LoopTick is not null;
        int lastTick = song.EndTick;
        var shadow = new Shadow();
        Shadow? loopSnap = null;
        var outp = new Stream();
        int loopPos = -1;

        for (int t = 0; t <= lastTick; t++)
        {
            if (loop && t == song.LoopTick)
            {
                loopSnap = shadow.Clone();
                loopPos = outp.Count;
            }
            var ws = song.Ticks[t];
            if (ws.Count > 0) EmitTick(outp, ws, shadow);
            if (t == lastTick)
            {
                if (loop)
                {
                    // 戻る直前に、ループの始まりと影が違うレジスタを書き直す
                    foreach (var (cmd, reg, val) in shadow.Diff(loopSnap!)) outp.Emit(cmd, reg, val);
                    outp.Emit(CmdLoop);
                }
                else outp.Emit(CmdEnd);
                break;
            }
            // 次に書き込みのあるティックまで待つ
            int next = t + 1;
            while (next < lastTick && song.Ticks[next].Count == 0 && !(loop && next == song.LoopTick)) next++;
            int gap = next - t;
            while (gap > 128) { outp.Emit(0x7F); gap -= 128; }
            outp.Emit((byte)(gap - 1));
            t = next - 1;
        }
        return Finish(outp, compress, song.LoopTick, loopPos, song.StartTick, fileName, lastTick, new List<string>(song.Log), song.PcmMaster);
    }

    static X21Result Finish(Stream outp, bool compress, int? loopTick, int loopPos, int? startTick, string? fileName, int lastTick, List<string> warnings, int pcmMaster)
    {
        bool loop = loopTick is not null;
        byte[] stream = outp.ToArray();
        if (stream.Length > MaxStream)
            throw new InvalidOperationException($"曲データが {stream.Length:N0} バイトで、バンクRAM（512KB）に収まりません");
        byte[] body = stream;
        if (compress)
        {
            body = CompressBanks(stream, out var sizes);
            int pos = MaxStream - body.Length;
            for (int k = 0; k < sizes.Count; k++)
            {
                if (Math.Min((k + 1) * BankSize, stream.Length) > pos)
                    throw new InvalidOperationException($"展開後 {stream.Length:N0} バイト・圧縮後 {body.Length:N0} バイトでは、X1 のバンクRAM（512KB）の中で展開できません。圧縮なしにしてください");
                pos += sizes[k];
            }
        }
        var h = new byte[HeaderSize];
        Encoding.ASCII.GetBytes("X21S").CopyTo(h, 0);
        h[4] = Version;
        h[5] = (byte)((compress ? 1 : 0) | (loop ? 2 : 0) | (startTick is not null ? 4 : 0));
        h[6] = (byte)pcmMaster;
        Put3(h, 18, stream.Length);
        Put3(h, 21, body.Length);
        Put3(h, 24, loop ? loopPos : 0);
        Put3(h, 27, startTick ?? 0);
        ushort crc = Crc16.Compute(body);
        h[30] = (byte)crc;
        h[31] = (byte)(crc >> 8);
        Encoding.ASCII.GetBytes((fileName ?? "").ToUpperInvariant().PadRight(8)[..8]).CopyTo(h, 43);
        return new X21Result
        {
            File = [.. h, .. body],
            StreamLength = stream.Length,
            TotalTicks = lastTick,
            LoopTick = loopTick,
            StartTick = startTick,
            Warnings = warnings,
        };
    }

    // 1ティック分（MIDI から）：PSG と PCM を先に元の順で、そのあと OPM#1 と OPM#2 を交互に
    static void EmitTick(Stream outp, List<Midi.X21Write> ws, Shadow shadow)
    {
        var opm1 = new List<Midi.X21Write>();
        var opm2 = new List<Midi.X21Write>();
        foreach (var w in ws)
        {
            switch (w.Code)
            {
                case Midi.X21Write.Ssg:
                    if (shadow.Update(Chip.Psg, w.A, w.B)) outp.Emit(CmdPsg, w.A, w.B);
                    break;
                case Midi.X21Write.Opm1:
                    if (shadow.Update(Chip.Opm1, w.A, w.B)) opm1.Add(w);
                    break;
                case Midi.X21Write.Opm2:
                    if (shadow.Update(Chip.Opm2, w.A, w.B)) opm2.Add(w);
                    break;
                case Midi.X21Write.Pcm1Stop or Midi.X21Write.Pcm2Stop or Midi.X21Write.Pcm2BStop:
                    outp.Emit(w.Code);
                    break;
                default:
                    outp.Emit(w.Code, w.A, w.B);    // PCM を鳴らし始める（$83・$85・$96。ノート番号と音量の段）
                    break;
            }
        }
        int i = 0, j = 0;
        while (i < opm1.Count || j < opm2.Count)
        {
            if (i < opm1.Count) { outp.Emit(CmdOpm1, opm1[i].A, opm1[i].B); i++; }
            if (j < opm2.Count) { outp.Emit(CmdOpm2, opm2[j].A, opm2[j].B); j++; }
        }
    }

    // 32KB のバンクごとに ZX0 で圧縮してつなげる
    static byte[] CompressBanks(byte[] stream, out List<int> sizes)
    {
        var r = new List<byte>();
        sizes = [];
        for (int p = 0; p < stream.Length; p += BankSize)
        {
            byte[] z = Zx0.Compress(stream.AsSpan(p, Math.Min(BankSize, stream.Length - p)));
            sizes.Add(z.Length);
            r.AddRange(z);
        }
        return [.. r];
    }

    /// <summary>.X21 の本体を展開後の書き込み列にする（圧縮なしならそのまま）</summary>
    public static byte[] Expand(byte[] x21)
    {
        byte[] body = x21[HeaderSize..];
        if ((x21[5] & 1) == 0) return body;
        int expanded = x21[18] | x21[19] << 8 | x21[20] << 16;
        var r = new List<byte>(expanded);
        int pos = 0;
        while (r.Count < expanded)
        {
            r.AddRange(Zx0.Decompress(body.AsSpan(pos), out int used));
            pos += used;
        }
        return [.. r];
    }

    static void Put3(byte[] d, int p, int v)
    {
        d[p] = (byte)v;
        d[p + 1] = (byte)(v >> 8);
        d[p + 2] = (byte)(v >> 16);
    }

    // レジスタの影（同じ値の書き込みを省く、ループの戻りで書き直す）
    sealed class Shadow
    {
        // OPM の $19 は bit7 で AMD と PMD を書き分けるので、AMD（bit7=0）は 256 番目に分けて持つ
        const int Amd = 256;
        readonly int[] opm1 = Fill(257), opm2 = Fill(257), psg = Fill(16);

        static int[] Fill(int n) => Enumerable.Repeat(-1, n).ToArray();

        public Shadow Clone()
        {
            var s = new Shadow();
            opm1.CopyTo(s.opm1, 0); opm2.CopyTo(s.opm2, 0); psg.CopyTo(s.psg, 0);
            return s;
        }

        /// <summary>書き込みを影に入れる。書く必要があれば true（同じ値なら false。$08 と PSG の13は必ず true）</summary>
        public bool Update(Chip chip, byte reg0, byte value)
        {
            int[] a = chip switch { Chip.Opm1 => opm1, Chip.Opm2 => opm2, _ => psg };
            int reg = chip == Chip.Psg ? reg0 & 0x0F : reg0 == 0x19 && value < 0x80 ? Amd : reg0;
            bool always = (chip != Chip.Psg && reg == 0x08) || (chip == Chip.Psg && reg == 13);
            if (!always && a[reg] == value) return false;
            a[reg] = value;
            return true;
        }

        public IEnumerable<(byte Cmd, byte Reg, byte Val)> Diff(Shadow snap)
        {
            for (int r = 0; r <= Amd; r++)
            {
                if (r == 0x08) continue;
                byte reg = (byte)(r == Amd ? 0x19 : r);
                if (snap.opm1[r] >= 0 && snap.opm1[r] != opm1[r]) yield return (CmdOpm1, reg, (byte)snap.opm1[r]);
                if (snap.opm2[r] >= 0 && snap.opm2[r] != opm2[r]) yield return (CmdOpm2, reg, (byte)snap.opm2[r]);
            }
            for (int r = 0; r < 16; r++)
            {
                if (r == 13) continue;
                if (snap.psg[r] >= 0 && snap.psg[r] != psg[r]) yield return (CmdPsg, (byte)r, (byte)snap.psg[r]);
            }
        }
    }

    // バンクの境目に命令がまたがらないように $89 を入れながら書く
    sealed class Stream
    {
        readonly List<byte> data = [];
        public int Count => data.Count;

        public void Emit(params byte[] instr)
        {
            int inBank = data.Count % BankSize;
            if (inBank + instr.Length > BankSize - 1)
            {
                data.Add(CmdNextBank);
                while (data.Count % BankSize != 0) data.Add(0);
            }
            data.AddRange(instr);
        }

        public byte[] ToArray() => [.. data];
    }
}
