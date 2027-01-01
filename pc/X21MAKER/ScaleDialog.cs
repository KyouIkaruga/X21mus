using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
using X21mus.Core;
using X21mus.Core.Midi;
using X21mus.Core.Pcm;

namespace X21MAKER;

/// <summary>
/// [ MIDIから音階を作る ] の小さな窓。基音の WAV とその高さを選ぶと、
/// 作る前に、使う音階・最大個数・音が足りないノートを見せる。[ 作る ] で閉じ、呼んだ側が Result のセットに入れ替える
/// </summary>
public sealed class ScaleDialog : Window
{
    /// <summary>作ると決めたセットと計画（キャンセルなら null）</summary>
    public (PcmSet Set, ScaleMaker.Plan Plan)? Result { get; private set; }

    readonly List<Pcm1Note> uses;
    readonly int rateNo;
    readonly (string WavPath, int BaseNote, PcmEditSettings Settings)? before;
    readonly Func<Window, bool> confirmReplace;

    readonly TextBox tWav = new() { IsReadOnly = true, VerticalContentAlignment = VerticalAlignment.Center, Height = 28 };
    readonly ComboBox cbBase = new() { Width = 104, Height = 28, HorizontalAlignment = HorizontalAlignment.Left, VerticalContentAlignment = VerticalAlignment.Center, MaxDropDownHeight = 450 };
    readonly TextBox tPlan = new() { IsReadOnly = true, TextWrapping = TextWrapping.Wrap, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Height = 260, Padding = new Thickness(4) };
    readonly Button bMake, bCancel;
    readonly StackPanel panel;

    string? wavPath;
    WavFile? wav;
    ScaleMaker.Plan? plan;

    /// <param name="before">PCM1 に前に作った音階があれば、その基音（初めの値にする）</param>
    /// <param name="confirmReplace">[ 作る ] のとき、今の登録が消えてよいかを聞く</param>
    public ScaleDialog(string midiPath, List<Pcm1Note> uses, int rateNo, (string, int, PcmEditSettings)? before, double zoom, Func<Window, bool> confirmReplace)
    {
        this.uses = uses;
        this.rateNo = rateNo;
        this.before = before;
        this.confirmReplace = confirmReplace;
        Title = "MIDIから音階を作る（PCM1）";
        FontFamily = new FontFamily(ToolUi.FontName);
        FontSize = ToolUi.FontSize;
        ResizeMode = ResizeMode.NoResize;
        SizeToContent = SizeToContent.WidthAndHeight;
        ShowInTaskbar = false;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);

        var g = new Grid { Width = 600 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition());
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        void Row(int r, string label, FrameworkElement c)
        {
            g.RowDefinitions.Add(new RowDefinition { Height = new GridLength(37) });
            var l = new TextBlock { Text = label, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 14, 0) };
            Grid.SetRow(l, r);
            g.Children.Add(l);
            c.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetRow(c, r);
            Grid.SetColumn(c, 1);
            g.Children.Add(c);
        }
        Row(0, "MIDI", new TextBlock { Text = Path.GetFileName(midiPath), TextTrimming = TextTrimming.CharacterEllipsis, ToolTip = midiPath });
        Row(1, "基音のWAV", tWav);
        var pick = new Button { Content = "参照", Width = 75, Height = 28, Margin = new Thickness(9, 0, 0, 0) };
        pick.Click += (_, _) => PickWav();
        Grid.SetRow(pick, 1);
        Grid.SetColumn(pick, 2);
        g.Children.Add(pick);
        cbBase.ItemsSource = Enumerable.Range(0, 128).Select(n => $"{n} {ScaleMaker.NoteName(n)}").ToArray();
        cbBase.SelectedIndex = before?.Item2 ?? 60;
        cbBase.SelectionChanged += (_, _) => Replan();
        Row(2, "基音の高さ", cbBase);

        panel = new StackPanel { Margin = new Thickness(16), LayoutTransform = new ScaleTransform(zoom, zoom) };
        panel.Children.Add(g);
        tPlan.Margin = new Thickness(0, 8, 0, 16);
        panel.Children.Add(tPlan);
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        bMake = new Button { Content = "作る", MinWidth = 96, Height = 28, IsDefault = true };
        bMake.Click += (_, _) => MakeIt();
        bCancel = new Button { Content = "キャンセル", MinWidth = 96, Height = 28, Margin = new Thickness(9, 0, 0, 0), IsCancel = true };
        row.Children.Add(bMake);
        row.Children.Add(bCancel);
        panel.Children.Add(row);
        Content = panel;
        Loaded += (_, _) => pick.Focus();

        if (before is { } b && File.Exists(b.Item1)) LoadWav(b.Item1);
        else Replan();
    }

    void PickWav()
    {
        var d = new OpenFileDialog { Filter = "WAV (*.wav)|*.wav|すべてのファイル (*.*)|*.*", Title = "基音の WAV" };
        if (wavPath is not null && Path.GetDirectoryName(wavPath) is { } dir && Directory.Exists(dir)) d.InitialDirectory = dir;
        if (d.ShowDialog(this) == true) LoadWav(d.FileName);
    }

    /// <summary>基音の WAV を読む（開発用の入口からも呼ぶ）</summary>
    public void LoadWav(string path, int? baseNote = null)
    {
        wavPath = path;
        tWav.Text = path;
        tWav.ToolTip = path;
        tWav.CaretIndex = path.Length;
        if (baseNote is { } n) cbBase.SelectedIndex = n;
        string? error = null;
        try { wav = WavFile.Load(path); }
        catch (Exception ex) { wav = null; error = "WAV を読めませんでした：" + ex.Message; }
        Replan(error);
    }

    static string N(Pcm1Note n) => $"{ScaleMaker.NoteName(n.Note)}({n.Note})";
    static string S(double sec) => sec.ToString("0.00", CultureInfo.InvariantCulture) + "秒";
    static string P(int v) => v > 0 ? $"+{v}" : $"{v}";

    /// <summary>今の基音で計画を立て直し、結果を見せる</summary>
    void Replan(string? error = null)
    {
        plan = null;
        bMake.IsEnabled = false;
        var lines = new List<string> { $"使っている音階：{N(uses[0])} 〜 {N(uses[^1])}、{uses.Count}音" };
        if (wav is null)
        {
            lines.Add(error ?? "基音のWAVを選んでください");
            tPlan.Text = string.Join("\r\n", lines);
            return;
        }
        plan = ScaleMaker.Make(uses, cbBase.SelectedIndex, wav.Length, wav.SampleRate, rateNo);
        lines.Add($"音程変更：{P(plan.PitchOf(uses[0]))} 〜 {P(plan.PitchOf(uses[^1]))} 半音");
        if (!plan.Ok)
        {
            lines.Add("");
            lines.Add($"基音から {PcmEditSettings.PitchMax} 半音より離れているので作れません：{string.Join("、", plan.OutOfRange.Select(N))}");
            tPlan.Text = string.Join("\r\n", lines);
            return;
        }
        double max = (PcmFormat.SlotSize(plan.MaxCount) - PcmFormat.SilenceSamples(rateNo)) / PcmFormat.Rate(rateNo);
        lines.Add($"最大個数：{plan.MaxCount}（1つの最大 {S(max)}。周波数 {(PcmFormat.Rate(rateNo) / 1000).ToString("0.000", CultureInfo.InvariantCulture)}kHz）");
        lines.Add("");
        if (plan.Short.Count == 0) lines.Add("音の長さ：すべてのノートが最後まで鳴ります");
        else
        {
            lines.Add("途中で音が終わるノート：");
            foreach (var s in plan.Short)
                lines.Add($"　{N(s.Use)}：いちばん長いノートは {S(s.Use.Seconds)}（{s.Use.Measure}小節目）、音は {S(s.Playable)} まで（{(s.TooBig ? "スロットに入りきらない" : "WAV が短い")}）");
        }
        tPlan.Text = string.Join("\r\n", lines);
        bMake.IsEnabled = true;
    }

    /// <summary>[ 作る ]</summary>
    public void MakeIt()
    {
        if (plan is not { Ok: true } p || wavPath is null || !confirmReplace(this)) return;
        // 同じ WAV で作り直すときは、前の編集の設定（ゲインなど）を使う
        var settings = before is { } b && string.Equals(b.WavPath, wavPath, StringComparison.OrdinalIgnoreCase) ? b.Settings : new PcmEditSettings();
        Result = (ScaleMaker.Build(p, wavPath, rateNo, settings), p);
        DialogResult = true;
    }

    /// <summary>開発用：窓の中身を画像に書き出す</summary>
    public void SaveShot(string png)
    {
        panel.UpdateLayout();
        double w = panel.ActualWidth + 32, h = panel.ActualHeight + 32;
        var bmp = new RenderTargetBitmap((int)(w * 1.5), (int)(h * 1.5), 144, 144, PixelFormats.Pbgra32);
        var v = new DrawingVisual();
        using (var dc = v.RenderOpen())
        {
            dc.DrawRectangle(Brushes.White, null, new Rect(0, 0, w, h));
            dc.DrawRectangle(new VisualBrush(panel), null, new Rect(16, 16, panel.ActualWidth, panel.ActualHeight));
        }
        bmp.Render(v);
        var enc = new PngBitmapEncoder();
        enc.Frames.Add(BitmapFrame.Create(bmp));
        using var fs = File.Create(png);
        enc.Save(fs);
    }
}
