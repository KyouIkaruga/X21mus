using System.Windows;
using System.Windows.Threading;

namespace X21MAKER;

static class Program
{
    [STAThread]
    static void Main()
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
        var w = new MainWindow();
        string[] args = Environment.GetCommandLineArgs();
        // 開発用：起動したときに PCM のファイルを開く（X21MAKER.exe --pcm パス [--edit 番号]。.P21E か .P21。--edit は PCM1 のスロット）
        int e = Array.IndexOf(args, "--edit");
        int editSlot = e > 0 && e + 1 < args.Length && int.TryParse(args[e + 1], out int n) ? n : -1;
        w.Loaded += (_, _) =>
        {
            for (int i = 1; i < args.Length - 1; i++)
                if (args[i] == "--pcm") w.OpenForDevelopment(args[i + 1], editSlot);
            // 開発用：MIDI と音色ファイルを選ぶ（--midi パス [--tone パス]）
            int mi = Array.IndexOf(args, "--midi"), ti = Array.IndexOf(args, "--tone");
            if (mi > 0 && mi + 1 < args.Length) w.SongForDevelopment(args[mi + 1], ti > 0 && ti + 1 < args.Length ? args[ti + 1] : null);
            // 開発用：MIDI から音階を作る（--scale 基音.wav ノート番号 窓の画像.png。--midi と一緒に）
            int sc = Array.IndexOf(args, "--scale");
            if (sc > 0 && sc + 3 < args.Length && int.TryParse(args[sc + 2], out int bn)) w.ScaleForDevelopment(args[sc + 1], bn, args[sc + 3]);
            // 開発用：変更モードを見る（--change rate 1 ／ --change max -1 ／ --change combo 3）
            int ch = Array.IndexOf(args, "--change");
            if (ch > 0 && ch + 2 < args.Length && int.TryParse(args[ch + 2], out int steps)) w.ChangeForDevelopment(args[ch + 1], steps);
        };
        // 開発用：画面を画像に書き出して閉じる（--shot 出力.png。見た目を確かめるため）
        int sh = Array.IndexOf(args, "--shot");
        if (sh > 0 && sh + 1 < args.Length)
        {
            string png = args[sh + 1];
            w.ContentRendered += (_, _) => w.Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, () =>
            {
                w.SaveShot(png);
                Environment.Exit(0);
            });
        }
        app.Run(w);
    }
}
