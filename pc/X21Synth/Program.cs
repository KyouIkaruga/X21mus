using NAudio.Wave;
using X21mus.Core.Midi;

namespace X21Synth;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        // 開発用：X21Synth.exe --render 出力.wav 音色ファイル（試しの音を WAV に書き出す）
        if (args.Length == 3 && args[0] == "--render") return RenderTest(args[1], args[2]);
        ApplicationConfiguration.Initialize();
        Application.Run(new MainForm());
        return 0;
    }

    /// <summary>FM01 でド・ミ・ソ、SSG1 でラを鳴らして WAV に書く</summary>
    static int RenderTest(string wavPath, string tonePath)
    {
        const int rate = 48000;
        using var core = new SynthCore(rate);
        // PCM1：@00（ノート番号 36）に 0.3 秒の 500Hz の三角波（15.625kHz）
        var n1x = X21mus.Core.Pcm.NdxFile.Empty(0, 8);
        n1x.Waves[0] = Enumerable.Range(0, 4687).Select(i => (byte)(128 + 100 * (Math.Abs((i % 31.25) / 31.25 * 4 - 2) - 1))).ToArray();
        core.SetTones(ToneFile.Parse(ToneFile.Decode(File.ReadAllBytes(tonePath))));
        core.SetPcm(n1x, null);
        var log = new List<string>();
        core.Muted += m => log.AddRange(m);
        core.Warned += m => log.AddRange(m);

        // (秒, デバイス, 状態, データ1, データ2)
        var ev = new List<(double T, int Dev, int St, int D1, int D2)>
        {
            (0, 0, 0xC0, 0, 0), (0, 0, 0xC8, 0, 0),
            (0.1, 0, 0x90, 60, 127), (0.6, 0, 0x80, 60, 0),
            (0.6, 0, 0x90, 64, 127), (1.1, 0, 0x80, 64, 0),
            (1.1, 0, 0x90, 67, 127), (1.6, 0, 0x80, 67, 0),
            (1.8, 0, 0x98, 69, 127), (2.4, 0, 0x88, 69, 0),
            (2.5, 1, 0x98, 36, 127), (2.7, 1, 0x88, 36, 0),
        };
        var buf = new float[2 * 240];
        using var w = new WaveFileWriter(wavPath, WaveFormat.CreateIeeeFloatWaveFormat(rate, 2));
        foreach (var e in ev) core.ReceiveAt(e.Dev, e.St | (e.D1 << 8) | (e.D2 << 16), e.T);
        for (int frame = 0; frame < rate * 3.2; frame += 240)
        {
            core.Render(buf);
            w.WriteSamples(buf, 0, buf.Length);
        }
        foreach (var m in log) Console.Error.WriteLine(m);
        return log.Count == 0 ? 0 : 1;
    }
}
