namespace X21mus.Core.Pcm;

public enum PcmChannel { Avg, L, R }

public enum PcmResample { HQ, Simple }

/// <summary>編集用の小ウィンドウの設定。名前は持たない。</summary>
public sealed record PcmEditSettings
{
    public PcmChannel Channel { get; init; } = PcmChannel.Avg;
    public bool Reverse { get; init; }
    /// <summary>音程変更（半音、-24〜+24）</summary>
    public int Pitch { get; init; }
    public bool Normalize { get; init; } = true;
    /// <summary>ゲイン（dB、-24〜+12、0.5刻み）</summary>
    public double Gain { get; init; }
    public bool Limiter { get; init; }
    public bool HighBoost { get; init; }
    public PcmResample Resample { get; init; } = PcmResample.HQ;
    public bool Dither { get; init; }

    public const int PitchMin = -24, PitchMax = 24;
    public const double GainMin = -24, GainMax = 12, GainStep = 0.5;

    public void Validate()
    {
        if (Pitch < PitchMin || Pitch > PitchMax) throw new ArgumentOutOfRangeException(nameof(Pitch), "音程変更は -24〜+24 です");
        if (Gain < GainMin || Gain > GainMax || Math.Abs(Gain / GainStep - Math.Round(Gain / GainStep)) > 1e-9)
            throw new ArgumentOutOfRangeException(nameof(Gain), "ゲインは -24〜+12dB（0.5dB刻み）です");
    }
}
