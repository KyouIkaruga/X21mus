using System.Runtime.InteropServices;
using X21mus.Core;

namespace X21MAKER;

/// <summary>
/// 変換した 8bit PCM を PC で試聴する。
/// SoundPlayer はメモリの音を鳴らすとき、データを押さえておくのが頼む瞬間だけで、
/// 鳴っている途中に GC でデータが動くとゴミ（ノイズ）を鳴らす。
/// そのため Windows のメモリに WAV を作り、止めるまで放さずに PlaySound で鳴らす
/// </summary>
public static class PcmPreview
{
    const uint SND_ASYNC = 0x0001, SND_NODEFAULT = 0x0002, SND_MEMORY = 0x0004;

    [DllImport("winmm.dll", SetLastError = true)]
    static extern bool PlaySound(IntPtr sound, IntPtr module, uint flags);

    /// <summary>今鳴らしている WAV（Windows のメモリ。次に鳴らすか止めるまで放さない）</summary>
    static IntPtr buffer;

    /// <summary>最後に試聴した WAV の写し</summary>
    public static string LastFile => Path.Combine(Path.GetTempPath(), "X21MAKER_preview.wav");

    public static void Play(byte[] pcm8, int rateNo)
    {
        Stop();
        int rate = (int)Math.Round(PcmFormat.Rate(rateNo));
        var ms = new MemoryStream();
        var w = new BinaryWriter(ms);
        w.Write("RIFF"u8);
        w.Write(36 + pcm8.Length);
        w.Write("WAVEfmt "u8);
        w.Write(16);
        w.Write((short)1);
        w.Write((short)1);
        w.Write(rate);
        w.Write(rate);
        w.Write((short)1);
        w.Write((short)8);
        w.Write("data"u8);
        w.Write(pcm8.Length);
        w.Write(pcm8);
        w.Flush();
        byte[] wav = ms.ToArray();
        // 調べるため：鳴らしたのと同じ WAV を残す（ほかのプレイヤーで鳴らして、データと鳴らし方のどちらが悪いかを見る）
        try { File.WriteAllBytes(LastFile, wav); } catch (IOException) { }
        buffer = Marshal.AllocHGlobal(wav.Length);
        Marshal.Copy(wav, 0, buffer, wav.Length);
        PlaySound(buffer, IntPtr.Zero, SND_MEMORY | SND_ASYNC | SND_NODEFAULT);
    }

    public static void Stop()
    {
        // 鳴っている音を止めてから（止まるまで戻らない）、メモリを放す
        PlaySound(IntPtr.Zero, IntPtr.Zero, 0);
        if (buffer != IntPtr.Zero)
        {
            Marshal.FreeHGlobal(buffer);
            buffer = IntPtr.Zero;
        }
    }
}
