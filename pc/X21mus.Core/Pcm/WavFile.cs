using System.Text;

namespace X21mus.Core.Pcm;

/// <summary>WAV の中身（チャンネルごとに -1〜1 の値）</summary>
public sealed class WavFile
{
    public required int SampleRate { get; init; }
    public required float[][] Channels { get; init; }

    public int Length => Channels[0].Length;
    public double Seconds => (double)Length / SampleRate;

    /// <summary>読む。対応：PCM 8/16/24/32bit、浮動小数 32bit（WAVE_FORMAT_EXTENSIBLE も）</summary>
    public static WavFile Load(string path) => Parse(File.ReadAllBytes(path));

    public static WavFile Parse(byte[] f)
    {
        if (f.Length < 12 || Encoding.ASCII.GetString(f, 0, 4) != "RIFF" || Encoding.ASCII.GetString(f, 8, 4) != "WAVE")
            throw new InvalidDataException("WAV ファイルではありません");

        int pos = 12;
        int format = -1, channels = 0, rate = 0, bits = 0;
        while (pos + 8 <= f.Length)
        {
            string id = Encoding.ASCII.GetString(f, pos, 4);
            int size = BitConverter.ToInt32(f, pos + 4);
            int body = pos + 8;
            if (id == "fmt ")
            {
                format = BitConverter.ToUInt16(f, body);
                channels = BitConverter.ToUInt16(f, body + 2);
                rate = BitConverter.ToInt32(f, body + 4);
                bits = BitConverter.ToUInt16(f, body + 14);
                if (format == 0xFFFE && size >= 26)
                    format = BitConverter.ToUInt16(f, body + 24);   // サブフォーマットの先頭2バイト
            }
            else if (id == "data")
            {
                if (format < 0) throw new InvalidDataException("WAV に fmt がありません");
                return Decode(f, body, Math.Min(size, f.Length - body), format, channels, rate, bits);
            }
            pos = body + size + (size & 1);
        }
        throw new InvalidDataException("WAV に data がありません");
    }

    static WavFile Decode(byte[] f, int start, int size, int format, int channels, int rate, int bits)
    {
        bool isFloat = format == 3 && bits == 32;
        if (!(format == 1 && (bits == 8 || bits == 16 || bits == 24 || bits == 32)) && !isFloat)
            throw new InvalidDataException($"対応していない WAV の形式です（形式 {format}、{bits}bit）");
        if (channels < 1 || rate <= 0) throw new InvalidDataException("WAV の fmt がおかしいです");

        int bps = bits / 8;
        int n = size / (bps * channels);
        var ch = new float[channels][];
        for (int c = 0; c < channels; c++) ch[c] = new float[n];

        for (int i = 0; i < n; i++)
        {
            for (int c = 0; c < channels; c++)
            {
                int p = start + (i * channels + c) * bps;
                ch[c][i] = bits switch
                {
                    8 => (f[p] - 128) / 128f,
                    16 => BitConverter.ToInt16(f, p) / 32768f,
                    24 => (f[p] | (f[p + 1] << 8) | ((sbyte)f[p + 2] << 16)) / 8388608f,
                    _ => isFloat ? BitConverter.ToSingle(f, p) : BitConverter.ToInt32(f, p) / 2147483648f,
                };
            }
        }
        return new WavFile { SampleRate = rate, Channels = ch };
    }

    /// <summary>16bit PCM の WAV にする（テストと試聴用）</summary>
    public static byte[] ToWav16(int rate, params float[][] channels)
    {
        int nch = channels.Length, n = channels[0].Length;
        using var ms = new MemoryStream();
        using var w = new BinaryWriter(ms);
        w.Write("RIFF"u8);
        w.Write(36 + n * nch * 2);
        w.Write("WAVEfmt "u8);
        w.Write(16);
        w.Write((short)1);
        w.Write((short)nch);
        w.Write(rate);
        w.Write(rate * nch * 2);
        w.Write((short)(nch * 2));
        w.Write((short)16);
        w.Write("data"u8);
        w.Write(n * nch * 2);
        for (int i = 0; i < n; i++)
            for (int c = 0; c < nch; c++)
                w.Write((short)Math.Clamp(Math.Round(channels[c][i] * 32767.0), -32768, 32767));
        w.Flush();
        return ms.ToArray();
    }
}
