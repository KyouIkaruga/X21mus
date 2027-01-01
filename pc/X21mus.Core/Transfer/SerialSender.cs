using System.IO.Ports;

namespace X21mus.Core.Transfer;

/// <summary>X1 へシリアルで送る（8bit、パリティなし、ストップ1、RTS/CTS）。X1 からは何も返ってこない。</summary>
public static class SerialSender
{
    public const int DefaultBaud = 62500;
    public static readonly int[] Bauds = [62500, 125000];   // 標準は 62500bps。125000bps は任意（X1 側も Y キーで合わせる）

    const int ChunkSize = 4096;

    /// <summary>
    /// 送るたびに頭の印（X21T）の前に付ける、読み捨てられるバイトの数。X1 は待機中のティック割込み
    /// （止まっていても約1,100〜1,600クロック）の間は SIO を読めず、125000bps（1バイト 320クロック）では受け口（3バイト）が
    /// あふれる。頭がそこに当たると、そのデータを丸ごと取りこぼしていた（一括送信で30個ほど送ると2〜3個）。
    /// X1 は印を探すまでほかのバイトを読み捨てるので、あふれるのはこのバイトだけになる。64バイトは約20,000クロック（1ティック分）
    /// </summary>
    public const int PreambleBytes = 64;

    /// <summary>
    /// X1 が受け取れるようになるまで待つ長さ（ミリ秒）。X21PLAY は、起動してからジングルが終わるまでの約5秒は RTS を下げたままなので、
    /// それより長くする（前は3秒。プログラムを更新したすぐあとに送ると、まちがってエラーになるため）
    /// </summary>
    public const int ReadyTimeoutMs = 8000;

    /// <summary>送る。progress には送ったバイト数を渡す（前置きの分は数えない）。</summary>
    public static void Send(string port, int baud, byte[] data, IProgress<int>? progress = null, CancellationToken cancel = default)
    {
        data = [.. new byte[PreambleBytes], .. data];
        using var sp = new SerialPort(port, baud, Parity.None, 8, StopBits.One)
        {
            Handshake = Handshake.RequestToSend,
            WriteTimeout = ReadyTimeoutMs,
            WriteBufferSize = 65536,
        };
        sp.Open();
        int pos = 0;
        while (pos < data.Length)
        {
            cancel.ThrowIfCancellationRequested();
            int n = Math.Min(ChunkSize, data.Length - pos);
            try
            {
                sp.Write(data, pos, n);
            }
            catch (TimeoutException)
            {
                throw new IOException("X1 が受け取れる状態になりません（CTS が立たない）。X1 のプログラムが動いているか、ケーブルを確かめてください");
            }
            pos += n;
            progress?.Report(Math.Max(0, pos - PreambleBytes));
        }
        while (sp.BytesToWrite > 0)
        {
            cancel.ThrowIfCancellationRequested();
            Thread.Sleep(10);
        }
        Thread.Sleep(100);
    }

    /// <summary>送るのにかかる時間の目安（秒）</summary>
    public static double EstimateSeconds(int bytes, int baud) => bytes * 10.0 / baud;
}
