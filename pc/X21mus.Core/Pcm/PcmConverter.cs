namespace X21mus.Core.Pcm;

public sealed class PcmConvertResult
{
    /// <summary>8bit 符号なしの波形（末尾の 10ms の無音を含む）</summary>
    public required byte[] Data { get; init; }
    /// <summary>8bit にするときに範囲を超えたサンプルの数</summary>
    public required int ClipCount { get; init; }
    /// <summary>スロットに収まらず、後ろを切ったか</summary>
    public required bool Truncated { get; init; }
}

/// <summary>元 WAV から X1 用の 8bit PCM を作る</summary>
public static class PcmConverter
{
    const double DcCutHz = 10.0;
    const double LimiterLookaheadSec = 0.001;
    const double LimiterReleaseSec = 0.050;
    const int HighBoostTaps = 63;
    const int SincZeroCrossings = 16;

    /// <param name="maxBytes">スロットの大きさ（無音を含めてこれに収める）</param>
    /// <param name="rng">ディザ用（テストで固定するため）</param>
    public static PcmConvertResult Convert(WavFile wav, PcmEditSettings s, int rateNo, int maxBytes, Random? rng = null)
    {
        s.Validate();
        PcmFormat.CheckRateNo(rateNo);
        double outRate = PcmFormat.Rate(rateNo);

        double[] x = SelectChannel(wav, s.Channel);
        RemoveDc(x, wav.SampleRate);
        if (s.Reverse) Array.Reverse(x);
        // 音程変更は「元の周波数がこれだったことにする」形でリサンプリングと一緒に行う
        double srcRate = wav.SampleRate * Math.Pow(2, s.Pitch / 12.0);
        if (s.Normalize) Normalize(x);
        if (s.Gain != 0) Scale(x, Math.Pow(10, s.Gain / 20.0));
        if (s.Limiter) x = Limit(x, wav.SampleRate);
        if (s.HighBoost) x = HighBoost(x, srcRate, outRate);
        x = s.Resample == PcmResample.HQ ? ResampleSinc(x, srcRate, outRate) : ResampleLinear(x, srcRate, outRate);

        int silence = PcmFormat.SilenceSamples(rateNo);
        int maxWave = Math.Max(0, maxBytes - silence);
        bool truncated = x.Length > maxWave;
        int n = Math.Min(x.Length, maxWave);

        var data = new byte[n + silence];
        int clips = 0;
        rng ??= new Random();
        for (int i = 0; i < n; i++)
        {
            double v = x[i] * 127.0;
            if (s.Dither) v += rng.NextDouble() - rng.NextDouble();
            int u = (int)Math.Round(v, MidpointRounding.AwayFromZero) + 128;
            if (u < 0 || u > 255) clips++;
            data[i] = (byte)Math.Clamp(u, 0, 255);
        }
        Array.Fill(data, (byte)0x80, n, silence);
        return new PcmConvertResult { Data = data, ClipCount = clips, Truncated = truncated };
    }

    /// <summary>変換後の波形の長さ（無音を含む）の見込み。登録時の「長すぎる」判定に使う</summary>
    public static long EstimateBytes(int wavLength, int wavRate, int pitch, int rateNo)
    {
        double srcRate = wavRate * Math.Pow(2, pitch / 12.0);
        return (long)Math.Floor(wavLength * PcmFormat.Rate(rateNo) / srcRate) + PcmFormat.SilenceSamples(rateNo);
    }

    static double[] SelectChannel(WavFile wav, PcmChannel ch)
    {
        var c = wav.Channels;
        int n = wav.Length;
        var x = new double[n];
        if (c.Length == 1 || ch != PcmChannel.Avg)
        {
            float[] src = c.Length == 1 ? c[0] : c[ch == PcmChannel.R ? 1 : 0];
            for (int i = 0; i < n; i++) x[i] = src[i];
        }
        else
        {
            for (int i = 0; i < n; i++)
            {
                double sum = 0;
                foreach (var cc in c) sum += cc[i];
                x[i] = sum / c.Length;
            }
        }
        return x;
    }

    // 1次のハイパス（10Hz）
    static void RemoveDc(double[] x, double rate)
    {
        double rc = 1.0 / (2 * Math.PI * DcCutHz);
        double a = rc / (rc + 1.0 / rate);
        double prevX = 0, prevY = 0;
        for (int i = 0; i < x.Length; i++)
        {
            double y = a * (prevY + x[i] - prevX);
            prevX = x[i];
            x[i] = prevY = y;
        }
    }

    static void Normalize(double[] x)
    {
        double peak = 0;
        foreach (double v in x) peak = Math.Max(peak, Math.Abs(v));
        if (peak > 0) Scale(x, 1.0 / peak);
    }

    static void Scale(double[] x, double g)
    {
        for (int i = 0; i < x.Length; i++) x[i] *= g;
    }

    // 先読みつきのピークリミッタ：先読みの範囲の一番小さい必要ゲインまで即座に下げ、ゆっくり戻す
    static double[] Limit(double[] x, double rate)
    {
        int look = Math.Max(1, (int)Math.Round(LimiterLookaheadSec * rate));
        double rel = 1 - Math.Exp(-1.0 / (LimiterReleaseSec * rate));
        var req = new double[x.Length];
        for (int i = 0; i < x.Length; i++) req[i] = Math.Abs(x[i]) > 1 ? 1 / Math.Abs(x[i]) : 1;

        var y = new double[x.Length];
        double env = 1;
        for (int i = 0; i < x.Length; i++)
        {
            double target = 1;
            int end = Math.Min(x.Length - 1, i + look);
            for (int k = i; k <= end; k++) target = Math.Min(target, req[k]);
            env = target < env ? target : env + (target - env) * rel;
            y[i] = x[i] * env;
        }
        return y;
    }

    // LPTDAC の0次ホールドによる高域低下 1/sinc(f/fs) を打ち消す FIR（元の周波数で設計）
    static double[] HighBoost(double[] x, double srcRate, double outRate)
    {
        int m = (HighBoostTaps - 1) / 2;
        var h = new double[HighBoostTaps];
        const int steps = 1024;
        for (int n = 0; n < HighBoostTaps; n++)
        {
            double sum = 0;
            for (int k = 0; k < steps; k++)
            {
                double nu = (k + 0.5) / steps * 0.5;               // 元のサンプルあたりの周波数 0〜0.5
                double f = Math.Min(nu * srcRate, outRate / 2);    // 鳴る周波数（出力の半分で頭打ち）
                double g = 1 / Sinc(f / outRate);
                sum += g * Math.Cos(2 * Math.PI * nu * (n - m));
            }
            h[n] = 2 * sum * 0.5 / steps * Blackman(n, HighBoostTaps);
        }
        double dc = h.Sum();
        for (int n = 0; n < h.Length; n++) h[n] /= dc;

        var y = new double[x.Length];
        for (int i = 0; i < x.Length; i++)
        {
            double acc = 0;
            for (int n = 0; n < HighBoostTaps; n++)
            {
                int j = i + m - n;
                if (j >= 0 && j < x.Length) acc += h[n] * x[j];
            }
            y[i] = acc;
        }
        return y;
    }

    static double[] ResampleLinear(double[] x, double srcRate, double outRate)
    {
        int n = (int)Math.Floor(x.Length * outRate / srcRate);
        var y = new double[n];
        for (int i = 0; i < n; i++)
        {
            double t = i * srcRate / outRate;
            int a = (int)t;
            double fr = t - a;
            double v0 = a < x.Length ? x[a] : 0;
            double v1 = a + 1 < x.Length ? x[a + 1] : 0;
            y[i] = v0 * (1 - fr) + v1 * fr;
        }
        return y;
    }

    // 窓関数（Blackman）つき sinc 補間。下げるときは出力の半分の周波数で切る
    static double[] ResampleSinc(double[] x, double srcRate, double outRate)
    {
        int n = (int)Math.Floor(x.Length * outRate / srcRate);
        var y = new double[n];
        double ratio = outRate / srcRate;
        double fc = 0.5 * Math.Min(1.0, ratio);         // 元のサンプルあたりの切る周波数
        double half = SincZeroCrossings / (2 * fc);     // 窓の片側の幅（元のサンプル数）
        for (int i = 0; i < n; i++)
        {
            double t = i / ratio;
            int j0 = Math.Max(0, (int)Math.Ceiling(t - half));
            int j1 = Math.Min(x.Length - 1, (int)Math.Floor(t + half));
            double acc = 0;
            for (int j = j0; j <= j1; j++)
            {
                double d = t - j;
                double w = 0.42 + 0.5 * Math.Cos(Math.PI * d / half) + 0.08 * Math.Cos(2 * Math.PI * d / half);
                acc += x[j] * 2 * fc * Sinc(2 * fc * d) * w;
            }
            y[i] = acc;
        }
        return y;
    }

    static double Sinc(double v) => v == 0 ? 1 : Math.Sin(Math.PI * v) / (Math.PI * v);

    static double Blackman(int n, int len) =>
        0.42 - 0.5 * Math.Cos(2 * Math.PI * n / (len - 1)) + 0.08 * Math.Cos(4 * Math.PI * n / (len - 1));
}
