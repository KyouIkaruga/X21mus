using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;

namespace X21MAKER;

/// <summary>
/// PC 側ツールの画面の中身（WPF の標準の部品）。
/// 部品は Build で1回だけ作り、状態が変わるたびに Render で部品の文字・押せるか・色をそろえる。
/// 並べ方は倍率 100% のときの位置（WPF の単位。表示の拡大 100% で1ドット）で決め、倍率は MainWindow が全体を拡大して効かせる
/// </summary>
public sealed partial class ToolUi
{
    /// <summary>並べ方の基準の大きさ（見本 docs\layout-sample-6.png の 9 ポイントのときの値の 7/6 倍）</summary>
    const double K = 10.5 / 9;
    public const string FontName = "Meiryo UI";
    /// <summary>文字の大きさ（10.5 ポイント。表示の拡大 100% で 14 ドット）</summary>
    public const double FontSize = 14;

    readonly Window owner;
    readonly AppSettings settings;
    readonly Action saveSettings;
    readonly Func<double> zoom;
    /// <summary>部品を置く入れ物（窓の中身のうち、いちばん下の帯を除いた所）</summary>
    public Canvas Root { get; } = new();

    public ToolUi(Window owner, AppSettings settings, Action saveSettings, Func<double> zoom)
    {
        this.owner = owner;
        this.settings = settings;
        this.saveSettings = saveSettings;
        this.zoom = zoom;
        // 字の種類と大きさは入れ物に持たせる（作るときに字の幅を測るので、窓に入れる前から同じ字で測れるように）
        Root.SetValue(TextElement.FontFamilyProperty, new FontFamily(FontName));
        Root.SetValue(TextElement.FontSizeProperty, FontSize);
        TextOptions.SetTextFormattingMode(Root, TextFormattingMode.Display);
        InitLeft();
        InitPcm();
    }

    /// <summary>基準の値（見本の 9 ポイントのときの値）を、100% のときの位置にする</summary>
    static double U(double v) => Math.Round(v * K);

    // 並べ方の基準（どの欄でも同じ）
    static double RowH => U(24);        // ボタン・選ぶ欄・入力の欄の高さ
    static double Gap => U(8);          // 部品の間
    static double Pad => U(12);         // 枠の内側の余白
    static double SlotH => U(26);       // スロットの1行

    /// <summary>窓の中身（いちばん下の帯を除く）の大きさ（倍率 100%）</summary>
    public static Size ContentSize => new(U(8) * 4 + U(420) + U(552) + U(564), U(8) * 3 + LeftHeight + U(100));
    static double LeftHeight => U(64) + U(8) + PcmHeight;
    static double PcmHeight => U(660) - 4 * SlotH;
    /// <summary>PCM の上の段（ファイルのボタンの行と周波数の行）</summary>
    static double PcmTopHeight => U(100);

    /// <summary>部品を作る（初めの1回だけ）</summary>
    public void Build()
    {
        var cs = ContentSize;
        Root.Width = cs.Width;
        Root.Height = cs.Height;
        // PCM2 の欄は、容量の列があるぶん PCM1 より少し広い（ノートを `C#2(37)` の形で出すため）。
        // 広げすぎると、4K の画面（拡大 175%）で 125% が入りきらなくなる
        double g = U(8), leftW = U(420), pcmW = U(552), pcm2W = U(564);
        double x1 = g + leftW + g, x2 = x1 + pcmW + g;
        BuildLeft(new Rect(g, g, leftW, LeftHeight));
        // PCM の上の段（ファイルと周波数）。欄の中のファイルのボタンの段がなくなったぶん、上の段を高くした
        BuildPcmTop(new Rect(x1, g, pcmW + g + pcm2W, PcmTopHeight));
        BuildPane(pane1, new Rect(x1, g + PcmTopHeight + g, pcmW, PcmHeight - (PcmTopHeight - U(64))));
        BuildPane(pane2, new Rect(x2, g + PcmTopHeight + g, pcm2W, PcmHeight - (PcmTopHeight - U(64))));
        BuildEdit(new Rect(g, g + LeftHeight + g, cs.Width - g * 2, U(100)));
        Render();
    }

    // ───────── 書き直し ─────────

    bool rendering;

    /// <summary>状態に合わせて、部品の文字・押せるか・色をそろえる</summary>
    public void Render()
    {
        if (rendering || gEdit is null) return;
        rendering = true;
        try
        {
            RenderLeft();
            RenderPcmTop();
            RenderPane(pane1);
            RenderPane(pane2);
            RenderEdit();
        }
        finally { rendering = false; }
    }

    /// <summary>変更モード（周波数・最大個数・組合せ）の間。ほかの操作はできない</summary>
    bool Modal => draft is not null;

    // ───────── 部品を作る ─────────

    static void Put(Canvas p, UIElement c, double x, double y)
    {
        Canvas.SetLeft(c, x);
        Canvas.SetTop(c, y);
        p.Children.Add(c);
    }

    /// <summary>
    /// 見出し付きの枠。中の部品は、返す入れ物に枠の左上からの位置で置く（枠の見出しの高さに左右されないように、枠と入れ物を重ねる）。
    /// 見出しは SetHeader で変える
    /// </summary>
    static Canvas Group(Canvas parent, string title, Rect r)
    {
        var box = new GroupBox { Width = r.Width, Height = r.Height, Header = new TextBlock { Text = title } };
        Put(parent, box, r.X, r.Y);
        var c = new Canvas { Width = r.Width, Height = r.Height, Tag = box };
        Put(parent, c, r.X, r.Y);
        return c;
    }

    /// <summary>枠の見出しを変える（文字で渡すと「_」が消えるので、文字の部品にして渡す）</summary>
    static void SetHeader(Canvas group, string title) => ((TextBlock)((GroupBox)group.Tag).Header).Text = title;

    /// <summary>
    /// 説明の「？」の印。マウスを乗せると、四角い枠に説明（help。改行はそのまま）を出す
    /// </summary>
    static Border HelpMark(string help)
    {
        double d = U(16);
        var tip = new TextBlock { Text = help, TextWrapping = TextWrapping.Wrap, MaxWidth = U(480) };
        var mark = new Border
        {
            Width = d,
            Height = d,
            CornerRadius = new CornerRadius(d / 2),
            BorderThickness = new Thickness(1),
            BorderBrush = GrayBrush,
            Background = Brushes.Transparent,
            Child = new TextBlock { Text = "?", FontSize = FontSize * 0.8, Foreground = GrayBrush, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            ToolTip = tip,
            VerticalAlignment = VerticalAlignment.Center,
        };
        ToolTipService.SetInitialShowDelay(mark, 200);
        ToolTipService.SetShowDuration(mark, 60000);
        return mark;
    }

    /// <summary>「？」の印を、部品の高さ（RowH）の真ん中に置く</summary>
    static void PutHelp(Canvas p, double x, double y, string help) => Put(p, HelpMark(help), x, y + (RowH - U(16)) / 2);

    /// <summary>枠の見出しの右に「？」の印を付ける（見出しは title。SetHeader では変えられなくなる）</summary>
    static void HeaderHelp(Canvas group, string title, string help)
    {
        var sp = new StackPanel { Orientation = Orientation.Horizontal };
        sp.Children.Add(new TextBlock { Text = title, VerticalAlignment = VerticalAlignment.Center });
        var m = HelpMark(help);
        m.Margin = new Thickness(U(6), 0, 0, 0);
        sp.Children.Add(m);
        ((GroupBox)group.Tag).Header = sp;
    }

    /// <summary>文字。部品の高さの中で上下の真ん中に置く</summary>
    static TextBlock Lbl(Canvas p, double x, double y, string t, double h = 0)
    {
        var tb = new TextBlock { Text = t, VerticalAlignment = VerticalAlignment.Center };
        var holder = new Grid { Height = h > 0 ? h : RowH };
        holder.Children.Add(tb);
        Put(p, holder, x, y);
        return tb;
    }

    static double TextWidth(TextBlock t)
    {
        t.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
        return t.DesiredSize.Width;
    }

    Button Btn(Canvas p, double x, double y, double w, string t, Action click, double h = 0)
    {
        var b = new Button { Content = t, Width = w, Height = h > 0 ? h : RowH };
        b.Click += (_, _) => { click(); Render(); };
        Put(p, b, x, y);
        return b;
    }

    static PointingComboBox Combo(Canvas p, double x, double y, double w)
    {
        var c = new PointingComboBox { Width = w, Height = RowH, VerticalContentAlignment = VerticalAlignment.Center };
        Put(p, c, x, y);
        return c;
    }

    /// <summary>選ぶ欄で、使う人が選んだときだけ呼ぶ（Render で選び直したときは呼ばない）</summary>
    void OnPick(ComboBox c, Action picked) => c.SelectionChanged += (_, _) => { if (!rendering && c.SelectedIndex >= 0) picked(); };

    /// <summary>選ぶ欄の中身を入れ替える（同じなら何もしない）</summary>
    static void SetItems(ComboBox c, IReadOnlyList<string> items, int selected)
    {
        if (c.ItemsSource is not string[] cur || !cur.SequenceEqual(items)) c.ItemsSource = items.ToArray();
        if (c.SelectedIndex != selected) c.SelectedIndex = selected;
    }

    static void Show(UIElement e, bool visible) => e.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>
    /// 部品の外側に重ねる赤い枠（X1でのファイル名が空か使えないとき、その欄と、それで使えなくなるボタンを囲む）。
    /// 押せないボタンの枠の色は WPF では変えても出ないので、外側に重ねて描く。初めは出さない
    /// </summary>
    static Border RedFrame(Canvas p, FrameworkElement e)
    {
        var b = new Border
        {
            BorderBrush = WarnBrush, BorderThickness = new Thickness(2), IsHitTestVisible = false,
            Width = e.Width + 4, Height = e.Height + 4, Visibility = Visibility.Collapsed,
        };
        Put(p, b, Canvas.GetLeft(e) - 2, Canvas.GetTop(e) - 2);
        return b;
    }

    static readonly Brush WarnBrush = Frozen(Color.FromRgb(200, 0, 0));
    static readonly Brush ChangedBrush = Frozen(Color.FromRgb(0, 90, 200));
    static Brush TextBrush => SystemColors.ControlTextBrush;
    static Brush GrayBrush => SystemColors.GrayTextBrush;

    static SolidColorBrush Frozen(Color c)
    {
        var b = new SolidColorBrush(c);
        b.Freeze();
        return b;
    }

    /// <summary>時間のかかる処理の間、砂時計にする</summary>
    static void Busy(Action a)
    {
        Mouse.OverrideCursor = Cursors.Wait;
        try { a(); }
        finally { Mouse.OverrideCursor = null; }
    }

    // ───────── ログ ─────────

    sealed class LogArea
    {
        public readonly List<(string Text, bool Error)> Lines = [];
        public RichTextBox? Box;
    }

    /// <summary>ログの欄。エラーの行だけ赤くするので、行ごとに段落を分ける</summary>
    static void LogBox(Canvas p, Rect r, LogArea a)
    {
        var t = new RichTextBox
        {
            IsReadOnly = true,
            IsUndoEnabled = false,
            VerticalScrollBarVisibility = ScrollBarVisibility.Visible,
            Width = r.Width,
            Height = r.Height,
        };
        t.Document.Blocks.Clear();
        foreach (var (text, error) in a.Lines) t.Document.Blocks.Add(LogLine(text, error));
        a.Box = t;
        Put(p, t, r.X, r.Y);
        t.ScrollToEnd();
    }

    static Paragraph LogLine(string text, bool error)
    {
        var p = new Paragraph(new Run(text)) { Margin = new Thickness(0) };
        if (error) p.Foreground = WarnBrush;
        return p;
    }

    void Log(LogArea a, string s, bool error = false)
    {
        foreach (string line in s.Replace("\r", "").Split('\n'))
        {
            a.Lines.Add((line, error));
            a.Box?.Document.Blocks.Add(LogLine(line, error));
        }
        while (a.Lines.Count > 2000)
        {
            a.Lines.RemoveAt(0);
            if (a.Box?.Document.Blocks is { FirstBlock: { } first } blocks) blocks.Remove(first);
        }
        a.Box?.ScrollToEnd();
        Render();
    }

    // ───────── 確かめ（小さな窓） ─────────

    /// <summary>小さな窓で聞き、押されたボタンの番号で done を呼ぶ</summary>
    void Ask(string message, string[] buttons, int cancelIndex, Action<int> done)
    {
        int i = ChoiceDialog.Ask(owner, message, buttons, cancelIndex, zoom());
        done(i);
        Render();
    }

    /// <summary>「決定」「キャンセル」で聞き、決定なら then を行う</summary>
    void Confirm(string message, Action then) => Ask(message, ["決定", "キャンセル"], 1, i => { if (i == 0) then(); });

    /// <summary>窓を閉じてよいか。保存していない PCM セットがあれば聞く</summary>
    public bool CanClose()
    {
        if (sending) { Log(pane1.Log, "送信中は閉じられません（[ 送信をやめる ] で止めてください）"); return false; }
        // 選んでいる途中（変更モード）なら、キャンセルしてから閉じる流れに進む
        if (draft is not null) CancelDraft();
        bool ok = false;
        UnsavedThen(() => ok = true);
        return ok;
    }
}
