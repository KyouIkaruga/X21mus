using System.Text;

namespace X21mus.Core.Transfer;

/// <summary>PC から X1 へ送るデータの並び。数値は下位バイトが先。</summary>
public static class X21Packet
{
    public const byte TypeSong = 1;
    public const byte TypePcmSlot = 2;
    /// <summary>X1 のプログラム（開発用。本体は x1/X21PLAY.BIN）</summary>
    public const byte TypeProgram = 3;
    /// <summary>PCM2 の1スロット</summary>
    public const byte TypePcm2Slot = 4;
    /// <summary>X1 の HDD に書くファイル（開発用。本体はファイル名（8＋3文字）と中身）</summary>
    public const byte TypeFile = 5;
    /// <summary>PCM の X1 でのファイル名（8文字。X1 が U で .P21 に保存するときの名前）。PCM を送る前に送る</summary>
    public const byte TypePcmName = 6;
    /// <summary>PCM を消す（本体なし）：X1 は PCM1 と PCM2 の登録をすべて消す。[ 一括転送 ] が先に送る</summary>
    public const byte TypePcmClear = 7;

    public const int PcmHeaderSize = 9;
    public const int NameLength = 8;

    /// <summary>X21T＋種類＋長さ（3）＋本体＋CRC（種類から本体の終わりまで）</summary>
    public static byte[] Build(byte type, ReadOnlySpan<byte> body)
    {
        if (body.Length > 0xFFFFFF) throw new ArgumentException("本体が長すぎます");
        var d = new byte[4 + 1 + 3 + body.Length + 2];
        "X21T"u8.CopyTo(d);
        d[4] = type;
        Put3(d, 5, body.Length);
        body.CopyTo(d.AsSpan(8));
        ushort crc = Crc16.Compute(d.AsSpan(4, 4 + body.Length));
        d[^2] = (byte)crc;
        d[^1] = (byte)(crc >> 8);
        return d;
    }

    /// <summary>
    /// PCM 1スロットの本体：周波数の番号、最大個数、スロット番号、ノート番号（1）、長さ（3）、スロットの CRC（2）、波形。
    /// 名前は送らない（X1 側の PCM の名前はなくした）
    /// </summary>
    public static byte[] PcmSlotBody(int rateNo, int maxCount, int slot, int note, ReadOnlySpan<byte> wave)
    {
        PcmFormat.CheckRateNo(rateNo);
        PcmFormat.CheckMaxCount(maxCount);
        if (slot < 0 || slot >= maxCount) throw new ArgumentOutOfRangeException(nameof(slot));
        if (wave.Length > PcmFormat.SlotSize(maxCount)) throw new ArgumentException("波形がスロットに収まりません");

        var b = new byte[PcmHeaderSize + wave.Length];
        b[0] = (byte)rateNo;
        b[1] = (byte)maxCount;
        b[2] = (byte)slot;
        b[3] = Note(note);
        Put3(b, 4, wave.Length);
        ushort crc = Crc16.Compute(wave);
        b[7] = (byte)crc;
        b[8] = (byte)(crc >> 8);
        wave.CopyTo(b.AsSpan(PcmHeaderSize));
        return b;
    }

    /// <summary>
    /// PCM2 の1スロットの本体：周波数の番号、置き場所の表（スロットの数、スロットごとに始まりと容量。KB）、スロット番号、
    /// ノート番号（1）、長さ（3）、スロットの CRC（2）、波形（名前は送らない）
    /// </summary>
    public static byte[] Pcm2SlotBody(int rateNo, int[] sizesKb, int slot, int note, ReadOnlySpan<byte> wave)
    {
        PcmFormat.CheckRateNo(rateNo);
        int[] starts = PcmFormat.Pcm2Starts(sizesKb);
        int n = sizesKb.Length;
        if (slot < 0 || slot >= n) throw new ArgumentOutOfRangeException(nameof(slot));
        if (wave.Length > sizesKb[slot] * 1024) throw new ArgumentException("波形がスロットに収まりません");

        int h = 2 + n * 2;
        var b = new byte[h + 7 + wave.Length];
        b[0] = (byte)rateNo;
        b[1] = (byte)n;
        for (int i = 0; i < n; i++)
        {
            b[2 + i * 2] = (byte)starts[i];
            b[3 + i * 2] = (byte)sizesKb[i];
        }
        b[h] = (byte)slot;
        b[h + 1] = Note(note);
        Put3(b, h + 2, wave.Length);
        ushort crc = Crc16.Compute(wave);
        b[h + 5] = (byte)crc;
        b[h + 6] = (byte)(crc >> 8);
        wave.CopyTo(b.AsSpan(h + 7));
        return b;
    }

    /// <summary>PCM の名前の本体：X1 でのファイル名（半角英数字1〜8文字。大文字にして余りは空白）</summary>
    public static byte[] PcmNameBody(string x1Name)
    {
        if (!Pcm.P21File.IsValidX1Name(x1Name)) throw new ArgumentException($"{x1Name} は X1 のファイル名にできません（半角英数字と記号 {Pcm.P21File.X1NameSymbols} の8文字まで）");
        return Encoding.ASCII.GetBytes(x1Name.ToUpperInvariant().PadRight(NameLength));
    }

    static byte Note(int note) => note is >= 0 and <= 127 ? (byte)note : throw new ArgumentOutOfRangeException(nameof(note));

    /// <summary>
    /// X1 の HDD に書くファイルの本体：ファイル名（8文字＋拡張子3文字。大文字、余りは空白）と中身（開発用）。
    /// 名前は半角英数字で、8文字・3文字以内。中身は 1 バイト以上、64KB − 12 バイト以下
    /// </summary>
    public static byte[] FileBody(string fileName, ReadOnlySpan<byte> data)
    {
        string name = Path.GetFileNameWithoutExtension(fileName).ToUpperInvariant();
        string ext = Path.GetExtension(fileName).TrimStart('.').ToUpperInvariant();
        if (name.Length is < 1 or > 8 || ext.Length > 3 || !(name + ext).All(char.IsAsciiLetterOrDigit))
            throw new ArgumentException($"{fileName} は X1 のファイル名にできません（半角英数字、8文字＋拡張子3文字まで）");
        if (data.Length < 1 || data.Length > 0xFFFF - 11) throw new ArgumentException("ファイルが空か、大きすぎます（64KB 未満）");
        var b = new byte[11 + data.Length];
        Encoding.ASCII.GetBytes(name.PadRight(8) + ext.PadRight(3)).CopyTo(b, 0);
        data.CopyTo(b.AsSpan(11));
        return b;
    }

    static void Put3(byte[] d, int p, int v)
    {
        d[p] = (byte)v;
        d[p + 1] = (byte)(v >> 8);
        d[p + 2] = (byte)(v >> 16);
    }
}
