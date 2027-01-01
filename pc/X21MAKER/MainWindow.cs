using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;

namespace X21MAKER;

/// <summary>
/// 窓。WPF で作る。
/// 大きさは自由には変えられず、倍率で選ぶ（いちばん下の帯の右端）。倍率は Windows の表示の拡大とは別で、拡大の分は WPF がそのまま効かせる。
/// 倍率は、今いる画面に窓が入りきるものだけ使う
/// </summary>
public sealed class MainWindow : Window
{
    public const string AppTitle = "X21 File MAKER (OPMx2+SSG+PCMx2)";
    /// <summary>選べる倍率（%）。足すときはここに足す</summary>
    public static readonly int[] Scales = [65, 70, 80, 90, 100, 125, 150, 175, 200];
    /// <summary>いちばん下の帯の高さ（倍率 100%）</summary>
    const double BarHeight = 32;

    readonly AppSettings settings = AppSettings.Load();
    readonly ToolUi ui;
    readonly ScaleTransform zoom = new(1, 1);
    /// <summary>窓の中身全体（画像に書き出すときにも使う）</summary>
    readonly Border frame = new();
    readonly ComboBox scaleCombo = new() { Width = 84, Height = 24, VerticalContentAlignment = VerticalAlignment.Center };
    bool fillingCombo;
    IntPtr hwnd;
    /// <summary>今見せている倍率（%）。選んだ倍率が画面に入りきらなければ、選んだものより小さい</summary>
    int shown = 100;
    /// <summary>タイトルバーのダブルクリックで、入りきるいちばん大きい倍率にする前に選んでいた倍率（もう一度ダブルクリックで戻す）</summary>
    int? restorePercent;

    public MainWindow()
    {
        Title = AppTitle;
        ResizeMode = ResizeMode.CanMinimize;
        SizeToContent = SizeToContent.WidthAndHeight;
        FontFamily = new FontFamily(ToolUi.FontName);
        FontSize = ToolUi.FontSize;
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        Background = SystemColors.ControlBrush;
        if (!Scales.Contains(settings.ScalePercent)) settings.ScalePercent = 100;

        ui = new ToolUi(this, settings, SaveSettings, () => shown / 100.0);
        ui.Build();

        // いちばん下の帯：右端に「表示の大きさ」と倍率の選ぶ欄
        var right = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Center };
        // 「表示の大きさ」と倍率の欄がくっついて見えないように、間をあける
        right.Children.Add(new TextBlock { Text = "表示の大きさ", VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 12, 0) });
        scaleCombo.Margin = new Thickness(0, 0, 10, 0);
        scaleCombo.SelectionChanged += (_, _) =>
        {
            if (fillingCombo || scaleCombo.SelectedItem is not string s) return;
            ChooseScale(int.Parse(s.TrimEnd('%')));
        };
        right.Children.Add(scaleCombo);
        var bar = new Border
        {
            Height = BarHeight,
            BorderThickness = new Thickness(0, 1, 0, 0),
            BorderBrush = SystemColors.ControlDarkBrush,
            Child = right,
        };
        var all = new DockPanel { LayoutTransform = zoom };
        DockPanel.SetDock(bar, Dock.Bottom);
        all.Children.Add(bar);
        all.Children.Add(ui.Root);
        frame.Child = all;
        Content = frame;

        // 前回の位置。そこが今どの画面にも入らなければ、真ん中に出す
        if (settings.WindowX is int x && settings.WindowY is int y && MonitorFromPoint(new POINT(x + 100, y + 16), 0) != IntPtr.Zero)
            WindowStartupLocation = WindowStartupLocation.Manual;
        else
            WindowStartupLocation = WindowStartupLocation.CenterScreen;

        SourceInitialized += (_, _) =>
        {
            hwnd = new WindowInteropHelper(this).Handle;
            HwndSource.FromHwnd(hwnd).AddHook(WndProc);
            if (WindowStartupLocation == WindowStartupLocation.Manual)
                SetWindowPos(hwnd, IntPtr.Zero, settings.WindowX!.Value, settings.WindowY!.Value, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
            ApplyScale();
        };
        // 違う画面へ移ったら、その画面に入りきる倍率にする（拡大が同じでも、画面の広さが違うことがある）
        DpiChanged += (_, _) => ApplyScale();
        LocationChanged += (_, _) =>
        {
            if (hwnd == IntPtr.Zero) return;
            var m = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
            if (m == lastMonitor) return;
            lastMonitor = m;
            ApplyScale();
        };
        // Ctrl＋0 で 100% に戻す（ブラウザなどと同じ）
        PreviewKeyDown += (_, e) =>
        {
            if (Keyboard.Modifiers == ModifierKeys.Control && e.Key is Key.D0 or Key.NumPad0)
            {
                ChooseScale(100);
                e.Handled = true;
            }
        };
    }

    IntPtr lastMonitor;

    // ───────── 倍率 ─────────

    /// <summary>使う人が倍率を選んだ（下の帯・Ctrl＋0）</summary>
    void ChooseScale(int percent)
    {
        restorePercent = null;
        settings.ScalePercent = percent;
        SaveSettings();
        ApplyScale();
        KeepInside();
    }

    /// <summary>
    /// タイトルバーのダブルクリック：入りきるいちばん大きい倍率と、選んでいた倍率を行き来する
    /// （ブラウザの「最大化 ⇔ 元の大きさ」と同じ考え方）
    /// </summary>
    void ToggleLargest()
    {
        int largest = Fitting().Max();
        if (shown != largest)
        {
            restorePercent = settings.ScalePercent;
            settings.ScalePercent = largest;
        }
        else if (restorePercent is int back)
        {
            settings.ScalePercent = back;
            restorePercent = null;
        }
        else return;
        SaveSettings();
        ApplyScale();
        KeepInside();
    }

    /// <summary>
    /// 選んだ倍率のうち、今いる画面に入りきるいちばん大きいものを見せる。下の帯の一覧も、入りきる倍率だけにする。
    /// 入りきらない倍率を選べると、窓が画面からはみ出して倍率の欄に届かず、戻せなくなる
    /// </summary>
    void ApplyScale()
    {
        if (hwnd == IntPtr.Zero) return;
        var fit = Fitting();
        shown = fit.Where(p => p <= settings.ScalePercent).DefaultIfEmpty(fit[0]).Max();
        zoom.ScaleX = zoom.ScaleY = shown / 100.0;
        fillingCombo = true;
        var items = fit.Select(p => $"{p}%").ToArray();
        if (scaleCombo.ItemsSource is not string[] cur || !cur.SequenceEqual(items)) scaleCombo.ItemsSource = items;
        scaleCombo.SelectedItem = $"{shown}%";
        fillingCombo = false;
    }

    /// <summary>今いる画面に窓が入りきる倍率（いちばん小さい倍率はいつも入れる）</summary>
    List<int> Fitting()
    {
        var mi = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
        GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), ref mi);
        int dpi = GetDpiForWindow(hwnd);
        double f = dpi / 96.0;
        // 窓の枠とタイトルバーの大きさ（ドット）
        var r = new RECT();
        AdjustWindowRectExForDpi(ref r, GetWindowLong(hwnd, GWL_STYLE), false, GetWindowLong(hwnd, GWL_EXSTYLE), dpi);
        var cs = ToolUi.ContentSize;
        int workW = mi.rcWork.Right - mi.rcWork.Left, workH = mi.rcWork.Bottom - mi.rcWork.Top;
        var fit = Scales.Where(p =>
            Math.Ceiling(cs.Width * p / 100 * f) + (r.Right - r.Left) <= workW &&
            Math.Ceiling((cs.Height + BarHeight) * p / 100 * f) + (r.Bottom - r.Top) <= workH).ToList();
        if (!fit.Contains(Scales[0])) fit.Insert(0, Scales[0]);
        return fit;
    }

    /// <summary>倍率を変えて窓が大きくなったとき、画面からはみ出した分だけ窓を動かす</summary>
    void KeepInside() => Dispatcher.BeginInvoke(DispatcherPriority.Loaded, () =>
    {
        GetWindowRect(hwnd, out var w);
        var mi = new MONITORINFO { cbSize = Marshal.SizeOf<MONITORINFO>() };
        GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), ref mi);
        var a = mi.rcWork;
        int x = Math.Max(a.Left, Math.Min(w.Left, a.Right - (w.Right - w.Left)));
        int y = Math.Max(a.Top, Math.Min(w.Top, a.Bottom - (w.Bottom - w.Top)));
        if (x != w.Left || y != w.Top) SetWindowPos(hwnd, IntPtr.Zero, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    });

    IntPtr WndProc(IntPtr h, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        // タイトルバーのダブルクリック（左端のアイコンは Windows の決まりどおり「閉じる」のまま）
        if (msg == WM_NCLBUTTONDBLCLK && wParam == HTCAPTION)
        {
            ToggleLargest();
            handled = true;
        }
        return IntPtr.Zero;
    }

    // ───────── 開発用 ─────────

    /// <summary>開発用：PCM セットを開いておく</summary>
    public void OpenForDevelopment(string pcm, int editSlot) => ui.OpenPcmFile(pcm, editSlot);

    /// <summary>開発用：MIDI と音色ファイルを選んだ状態にする</summary>
    public void SongForDevelopment(string midi, string? tone) => ui.SelectSongForDevelopment(midi, tone);

    public void ScaleForDevelopment(string wav, int baseNote, string shot) => ui.MakeScaleForDevelopment(wav, baseNote, shot);

    public void ChangeForDevelopment(string what, int steps) => ui.StartChangeForDevelopment(what, steps);

    /// <summary>開発用：窓の中身を画像に書き出す（今の表示の拡大と倍率のドットで）</summary>
    public void SaveShot(string png)
    {
        double f = GetDpiForWindow(hwnd) / 96.0;
        var bmp = new RenderTargetBitmap((int)Math.Ceiling(frame.ActualWidth * f), (int)Math.Ceiling(frame.ActualHeight * f), 96 * f, 96 * f, PixelFormats.Pbgra32);
        var v = new DrawingVisual();
        using (var dc = v.RenderOpen()) dc.DrawRectangle(new VisualBrush(frame), null, new Rect(0, 0, frame.ActualWidth, frame.ActualHeight));
        bmp.Render(v);
        var enc = new PngBitmapEncoder();
        enc.Frames.Add(BitmapFrame.Create(bmp));
        using var fs = File.Create(png);
        enc.Save(fs);
    }

    // ───────── 閉じる・設定 ─────────

    void SaveSettings()
    {
        try { settings.Save(); }
        catch (Exception) { /* 設定が保存できなくても動きは続ける */ }
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        // 保存していない PCM セットがあれば、小さな窓で聞いてから閉じる
        if (!ui.CanClose())
        {
            e.Cancel = true;
            return;
        }
        if (WindowState == WindowState.Normal && GetWindowRect(hwnd, out var w))
        {
            settings.WindowX = w.Left;
            settings.WindowY = w.Top;
        }
        SaveSettings();
        PcmPreview.Stop();
        base.OnClosing(e);
    }

    // ───────── Windows の呼び出し（位置と画面の広さはドットで扱う） ─────────

    const int WM_NCLBUTTONDBLCLK = 0x00A3;
    static readonly IntPtr HTCAPTION = 2;
    const int GWL_STYLE = -16, GWL_EXSTYLE = -20;
    const uint MONITOR_DEFAULTTONEAREST = 2;
    const uint SWP_NOSIZE = 0x0001, SWP_NOZORDER = 0x0004, SWP_NOACTIVATE = 0x0010;

    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    struct POINT(int x, int y) { public int X = x, Y = y; }

    [StructLayout(LayoutKind.Sequential)]
    struct MONITORINFO { public int cbSize; public RECT rcMonitor, rcWork; public uint dwFlags; }

    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr hwnd, uint flags);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(POINT pt, uint flags);
    [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr monitor, ref MONITORINFO mi);
    [DllImport("user32.dll")] static extern int GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hwnd, int index);
    [DllImport("user32.dll")] static extern bool AdjustWindowRectExForDpi(ref RECT rect, int style, bool menu, int exStyle, int dpi);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
}
