using System.Runtime.InteropServices;

namespace X21Synth;

/// <summary>X21SynthYmfm.dll（ymfm。BSD 3条項、Copyright (c) 2021, Aaron Giles）の入口</summary>
static partial class YmfmNative
{
    const string Dll = "X21SynthYmfm.dll";

    [LibraryImport(Dll)] internal static partial IntPtr x21_opm_create();
    [LibraryImport(Dll)] internal static partial void x21_opm_destroy(IntPtr h);
    [LibraryImport(Dll)] internal static partial void x21_opm_reset(IntPtr h);
    [LibraryImport(Dll)] internal static partial uint x21_opm_sample_rate(IntPtr h, uint clock);
    [LibraryImport(Dll)] internal static partial void x21_opm_write(IntPtr h, byte reg, byte data);
    [LibraryImport(Dll)] internal static unsafe partial void x21_opm_generate(IntPtr h, int* output, uint n);

    [LibraryImport(Dll)] internal static partial IntPtr x21_ssg_create();
    [LibraryImport(Dll)] internal static partial void x21_ssg_destroy(IntPtr h);
    [LibraryImport(Dll)] internal static partial void x21_ssg_reset(IntPtr h);
    [LibraryImport(Dll)] internal static partial uint x21_ssg_clock_divider();
    [LibraryImport(Dll)] internal static partial void x21_ssg_write(IntPtr h, byte reg, byte data);
    [LibraryImport(Dll)] internal static unsafe partial void x21_ssg_generate(IntPtr h, int* output, uint n);
}

/// <summary>YM2151 1つ</summary>
sealed class Opm : IDisposable
{
    IntPtr h = YmfmNative.x21_opm_create();

    /// <summary>1サンプルの周波数（4MHz なら 62500Hz）</summary>
    public double SampleRate(int clock) => YmfmNative.x21_opm_sample_rate(h, (uint)clock);
    public void Reset() => YmfmNative.x21_opm_reset(h);
    public void Write(byte reg, byte data) => YmfmNative.x21_opm_write(h, reg, data);

    /// <summary>1サンプル作る（L, R）</summary>
    public unsafe (int L, int R) Next()
    {
        int* o = stackalloc int[2];
        YmfmNative.x21_opm_generate(h, o, 1);
        return (o[0], o[1]);
    }

    public void Dispose()
    {
        if (h != IntPtr.Zero) YmfmNative.x21_opm_destroy(h);
        h = IntPtr.Zero;
    }
}

/// <summary>SSG 1つ</summary>
sealed class Ssg : IDisposable
{
    IntPtr h = YmfmNative.x21_ssg_create();
    readonly int[] buf = new int[3 * 64];

    /// <summary>1サンプルの周波数（2MHz なら 250kHz）</summary>
    public static double SampleRate(int clock) => clock / (double)YmfmNative.x21_ssg_clock_divider();
    public void Reset() => YmfmNative.x21_ssg_reset(h);
    public void Write(byte reg, byte data) => YmfmNative.x21_ssg_write(h, reg, data);

    /// <summary>n サンプル作り、3ch を足したものの平均を返す</summary>
    public unsafe double Average(int n)
    {
        if (n <= 0) return 0;
        long sum = 0;
        for (int left = n; left > 0;)
        {
            int k = Math.Min(left, buf.Length / 3);
            fixed (int* p = buf) YmfmNative.x21_ssg_generate(h, p, (uint)k);
            for (int i = 0; i < k * 3; i++) sum += buf[i];
            left -= k;
        }
        return sum / (double)n;
    }

    public void Dispose()
    {
        if (h != IntPtr.Zero) YmfmNative.x21_ssg_destroy(h);
        h = IntPtr.Zero;
    }
}
