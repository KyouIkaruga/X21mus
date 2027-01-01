namespace X21mus.Core.Convert;

/// <summary>
/// ZX0（版2の形式。Einar Saukas 作。https://github.com/einar-saukas/ZX0）の圧縮と展開。
/// ビットの読み書きは、公式のプログラム（BSD 3条項、Copyright (c) 2021, Einar Saukas）と同じ組み立て。
/// 一致を探す所は公式とは別のやり方で、ハッシュの連鎖で一番長い一致を探し、1つ先も見る（貪欲＋1つ先読み）。
/// 最適ではないが正しい ZX0 になる
/// </summary>
public static class Zx0
{
    const int MaxOffset = 32640;       // 上位 255×128 − 下位 0
    const int MaxChain = 512;          // 一致を探す候補の数の上限
    const int EndMarker = 256;

    // ---- 圧縮 ----

    enum Last { None, Literals, Rep, NewOffset }

    sealed class BitWriter
    {
        public readonly List<byte> Data = [];
        int bitIndex = -1, bitMask;
        bool backtrack;

        public void Byte(int b) => Data.Add((byte)b);

        public void Bit(int v)
        {
            if (backtrack)
            {
                if (v != 0) Data[^1] |= 1;
                backtrack = false;
                return;
            }
            if (bitMask == 0) { bitMask = 128; bitIndex = Data.Count; Data.Add(0); }
            if (v != 0) Data[bitIndex] |= (byte)bitMask;
            bitMask >>= 1;
        }

        // 交互の Elias γ 符号（続きの印 0 と値のビットを交互に書き、最後に 1）
        public void Gamma(int value, bool invert)
        {
            int i = 2;
            while (i <= value) i <<= 1;
            i >>= 1;
            while ((i >>= 1) != 0)
            {
                Bit(0);
                int b = (value & i) != 0 ? 1 : 0;
                Bit(invert ? b ^ 1 : b);
            }
            Bit(1);
        }

        public void SetBacktrack() => backtrack = true;
    }

    public static byte[] Compress(ReadOnlySpan<byte> src)
    {
        if (src.Length == 0) throw new ArgumentException("空のデータは圧縮できません");
        var w = new BitWriter();
        int n = src.Length;
        var head = new int[65536];
        Array.Fill(head, -1);
        var prev = new int[n];
        int lastOffset = 1;
        var last = Last.None;
        int litStart = 0;   // まだ書いていない文字の先頭
        int pos = 0;
        int inserted = 0;

        void Insert(int upTo, ReadOnlySpan<byte> s)
        {
            for (; inserted < upTo && inserted + 1 < n; inserted++)
            {
                int h = s[inserted] | s[inserted + 1] << 8;
                prev[inserted] = head[h];
                head[h] = inserted;
            }
        }

        (int Len, int Off) Longest(int p, ReadOnlySpan<byte> s)
        {
            if (p + 1 >= n) return (0, 0);
            Insert(p, s);
            int best = 0, bestOff = 0, chain = 0;
            for (int c = head[s[p] | s[p + 1] << 8]; c >= 0 && chain < MaxChain; c = prev[c], chain++)
            {
                int off = p - c;
                if (off > MaxOffset) break;
                int l = 0;
                while (p + l < n && s[c + l] == s[p + l]) l++;
                if (l > best) { best = l; bestOff = off; if (p + l == n) break; }
            }
            return (best, bestOff);
        }

        int RepLength(int p, int off, ReadOnlySpan<byte> s)
        {
            if (off > p) return 0;
            int l = 0;
            while (p + l < n && s[p - off + l] == s[p + l]) l++;
            return l;
        }

        void FlushLiterals(ReadOnlySpan<byte> s)
        {
            int len = pos - litStart;
            if (len == 0) return;
            if (last != Last.None) w.Bit(0);
            w.Gamma(len, false);
            for (int i = litStart; i < pos; i++) w.Byte(s[i]);
            last = Last.Literals;
        }

        while (pos < n)
        {
            if (pos == 0) { pos = 1; continue; }   // 最初は必ず文字

            var (len, off) = Longest(pos, src);
            bool canRep = pos > litStart;          // 直前が文字なら「前と同じ距離」のコピーが使える
            int rep = canRep ? RepLength(pos, lastOffset, src) : 0;

            bool useNew = len >= 3 || (len == 2 && off <= 128);
            bool useRep = rep >= 1 && (rep + 1 >= len || !useNew);
            if (!useRep && useNew && pos + 1 < n)
            {
                // 1つ先にもっと長い一致があれば、今は文字にする
                var (len2, _) = Longest(pos + 1, src);
                if (len2 > len + 1) useNew = false;
            }

            if (useRep)
            {
                FlushLiterals(src);
                w.Bit(0);
                w.Gamma(rep, false);
                pos += rep;
                litStart = pos;
                last = Last.Rep;
            }
            else if (useNew)
            {
                FlushLiterals(src);
                w.Bit(1);
                w.Gamma((off - 1) / 128 + 1, true);
                w.Byte((127 - (off - 1) % 128) << 1);
                w.SetBacktrack();
                w.Gamma(len - 1, false);
                pos += len;
                litStart = pos;
                lastOffset = off;
                last = Last.NewOffset;
            }
            else pos++;
        }
        FlushLiterals(src);
        w.Bit(1);
        w.Gamma(EndMarker, true);
        return [.. w.Data];
    }

    // ---- 展開 ----

    /// <summary>展開する。読んだバイト数を consumed に返す（続けて次の圧縮データを読めるように）</summary>
    public static byte[] Decompress(ReadOnlySpan<byte> src, out int consumed)
    {
        var o = new List<byte>();
        int ip = 0, bitMask = 0, bitValue = 0;
        bool backtrack = false;
        int lastOffset = 1;

        int ReadByte(ReadOnlySpan<byte> s) => s[ip++];
        int ReadBit(ReadOnlySpan<byte> s)
        {
            if (backtrack) { backtrack = false; return s[ip - 1] & 1; }
            bitMask >>= 1;
            if (bitMask == 0) { bitMask = 128; bitValue = s[ip++]; }
            return (bitValue & bitMask) != 0 ? 1 : 0;
        }
        int Gamma(ReadOnlySpan<byte> s, bool inverted)
        {
            int v = 1;
            while (ReadBit(s) == 0) v = v << 1 | (ReadBit(s) ^ (inverted ? 1 : 0));
            return v;
        }
        void Copy(int off, int len)
        {
            if (off > o.Count) throw new InvalidDataException("ZX0 の距離がおかしいです");
            for (int i = 0; i < len; i++) o.Add(o[^off]);
        }

        while (true)
        {
            int len = Gamma(src, false);
            for (int i = 0; i < len; i++) o.Add((byte)ReadByte(src));
            if (ReadBit(src) == 0)
            {
                len = Gamma(src, false);
                Copy(lastOffset, len);
                if (ReadBit(src) == 0) continue;
            }
            while (true)
            {
                int msb = Gamma(src, true);
                if (msb == EndMarker) { consumed = ip; return [.. o]; }
                lastOffset = msb * 128 - (ReadByte(src) >> 1);
                backtrack = true;
                len = Gamma(src, false) + 1;
                Copy(lastOffset, len);
                if (ReadBit(src) == 0) break;
            }
        }
    }
}
