using System.Globalization;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Win32;
using X21mus.Core;
using X21mus.Core.Pcm;
using X21mus.Core.Transfer;

namespace X21MAKER;

/// <summary>
/// PCM の欄。PCM1（EMM）と PCM2（GRAM）を同じ作りで扱う。
/// ファイル（PC の編集データ .P21E、X1 用の .P21）は PCM1 と PCM2 で1つ。ファイルの操作と周波数は、2つの欄の上の段に置く。
/// PCM1 は最大個数で全部のスロットが同じ大きさ、PCM2 は組合せでスロットごとに大きさが違う。
/// X1 へはどちらも1スロットずつ送る（PCM2 は置き場所の表を付ける）
/// </summary>
public sealed partial class ToolUi
{
    /// <summary>PCM1 は1ページ8個。PCM2 は1ページ12個で、スロットの段はその高さ</summary>
    const int Pcm1RowsPerPage = 8, SlotRows = 12;
    const int GapBetweenPacketsMs = 300;

    /// <summary>スロットの1行の部品</summary>
    sealed class SlotRow
    {
        public Canvas Panel = null!;
        public TextBlock Num = null!, Name = null!, Note = null!, Kb = null!, Sec = null!;
        public Button[] Buttons = null!;
        // 行の下の端の棒：全体がスロットの最大の長さ、塗った所が登録した音の長さ
        public System.Windows.Shapes.Rectangle Track = null!, Fill = null!;
        // 秒数を出す所：棒の上（名前の欄の左端から棒の右端まで、行の高さ全部）。ボタンの上では出さない
        public System.Windows.Shapes.Rectangle Hover = null!;
    }

    /// <summary>PCM の欄1つ分の状態と部品</summary>
    sealed class Pane(bool is2)
    {
        public readonly bool Is2 = is2;
        public readonly LogArea Log = new();
        public PcmSet? Set;
        public int Page;
        // 変換結果の控え（スロットの内容が変わったら作り直す）。.P21 を開いたときは、ファイルの波形をここに入れる
        public readonly Dictionary<int, (PcmSlot Key, PcmConvertResult Result)> Cache = [];
        public string Name => Is2 ? "PCM2" : "PCM1";
        public bool IsEmpty => Set is null || Set.Slots.All(s => s is null);
        public int RowsPerPage => Is2 ? SlotRows : Pcm1RowsPerPage;

        // 部品
        public Canvas Box = null!;
        /// <summary>[ MIDIから音階を作る ]（PCM1 だけ）</summary>
        public Button? MakeScale;
        public Button Change = null!, Decide = null!, Cancel = null!, PrevPage = null!, NextPage = null!, StopSend = null!;
        public TextBlock PageLabel = null!;
        public TextBlock SizeLabel = null!;
        /// <summary>最大個数の右の「1つの最大 2.10秒」（PCM1 だけ）</summary>
        public TextBlock? SizeInfo;
        /// <summary>容量の組合せの表の入れ物（PCM2 だけ）と、今かいてある組合せの番号</summary>
        public Canvas? SizeTable;
        public int SizeTableCombo;
        public PointingComboBox SizeCombo = null!;
        public SlotRow[] Rows = null!;

        public void Reset(PcmSet set)
        {
            Set = set;
            Page = 0;
            Cache.Clear();
        }
    }

    // ───────── PCM のファイル（PCM1 と PCM2 で1つ） ─────────

    /// <summary>開いている .P21E（.P21 を開いているときはその .P21。新規なら null）</summary>
    string? pcmPath;
    /// <summary>保存していない変更がある</summary>
    bool pcmDirty;
    /// <summary>.P21 を開いている（読み込み専用。できるのは試聴と X1 への送信だけ）</summary>
    bool pcmReadOnly;
    /// <summary>X1でのファイル名（.P21 の名前。PCM を送るときに X1 へも送る）</summary>
    string x1Name = "";
    /// <summary>このファイルで前に .P21 を出力したフォルダ（開いている間だけ覚える）</summary>
    string? lastOutDir;

    readonly Pane pane1 = new(false), pane2 = new(true);
    IEnumerable<Pane> Panes => [pane1, pane2];
    Pane Other(Pane p) => p == pane1 ? pane2 : pane1;
    CancellationTokenSource? cancel;

    /// <summary>起動したときと [新規作成]：空の編集データ（最大個数 16、組合せ 1、15.625kHz）</summary>
    const int StartRate = 0, StartMaxCount = 16, StartCombo = 1;

    void InitPcm() => ResetPcm();

    void ResetPcm()
    {
        if (editPane is not null) CloseEdit();
        pane1.Reset(new PcmSet(StartRate, StartMaxCount));
        pane2.Reset(PcmSet.Pcm2(StartRate, StartCombo));
        pcmPath = null;
        pcmDirty = false;
        pcmReadOnly = false;
        x1Name = "";
        lastOutDir = null;
    }

    // ───────── 選んでいる途中の値（変更モード。決定するまでセットは変えない） ─────────

    enum DraftKind { Rate, Size }

    /// <summary>選んでいる途中の周波数と、最大個数（PCM1）か組合せ（PCM2）</summary>
    (int Rate, int Size)? draft;
    /// <summary>選ぶ欄を開いている間の、カーソルが差している行の値。見せるだけで、選ぶまで draft は変えない</summary>
    (int Rate, int Size)? pointed;
    DraftKind draftKind;
    /// <summary>最大個数・組合せを選んでいる欄（周波数のときは両方に効く）</summary>
    Pane draftPane = null!;

    /// <summary>選んでいる途中に、画面に見せる値</summary>
    (int Rate, int Size)? Shown => draft is null ? null : pointed ?? draft;

    /// <summary>共通の周波数（PCM1 と PCM2 で1つ）。選んでいる途中なら見せる値</summary>
    int CommonRate => Shown?.Rate ?? pane1.Set!.RateNo;

    /// <summary>その欄の最大個数（PCM1）か組合せ（PCM2）。選んでいる途中なら見せる値</summary>
    int SizeOf(Pane p) => ChoosingSize(p) ? Shown!.Value.Size : p.Set!.Size;

    /// <summary>変更モードで、その欄の音がどうなるかを見せている</summary>
    bool Previewing(Pane p) => draft is not null && p.Set is not null && (draftKind == DraftKind.Rate || draftKind == DraftKind.Size && draftPane == p);

    /// <summary>その欄で、最大個数・組合せを選んでいる</summary>
    bool ChoosingSize(Pane p) => draft is not null && draftPane == p && draftKind != DraftKind.Rate;

    /// <summary>最大個数（PCM1）か組合せ（PCM2）から、スロットごとの大きさ（バイト）</summary>
    static int[] SizesFor(Pane p, int size) =>
        p.Is2 ? PcmFormat.Pcm2SlotSizes(size) : Enumerable.Repeat(PcmFormat.SlotSize(size), size).ToArray();

    int ListCount(Pane p)
    {
        int n = SizesFor(p, SizeOf(p)).Length;
        return Previewing(p) ? Math.Max(p.Set!.MaxCount, n) : n;
    }

    int PageCount(Pane p) => Math.Max(1, (ListCount(p) + p.RowsPerPage - 1) / p.RowsPerPage);

    static string RateText(int rateNo) => string.Format(CultureInfo.InvariantCulture, "{0:0.000}kHz", PcmFormat.Rate(rateNo) / 1000);

    /// <summary>ログに出す、組合せの容量の並び。同じ容量は1つにまとめる（`32KB, 16KB × 2, 8KB × 4`）。画面には表で出す（DrawSizeTable）</summary>
    static string ComboText(int combo) =>
        string.Join(", ", PcmFormat.Pcm2Combos[combo - 1].GroupBy(k => k).OrderByDescending(g => g.Key)
            .Select(g => g.Count() > 1 ? $"{g.Key}KB × {g.Count()}" : $"{g.Key}KB"));

    /// <summary>ノート番号の名前（69 が A4。X1 の画面と同じ数え方）</summary>
    static string NoteName(int n) => n is < 0 or > 127 ? "" : ScaleMaker.NoteName(n);

    /// <summary>スロットの鳴らすノート番号（変えていなければ「36 ＋ スロット番号」）</summary>
    static int SlotNote(PcmSlot? s, int slot) => s?.Note ?? NdxFile.DefaultNote(slot);

    /// <summary>`36 C2` のような、ノート番号と音の名前</summary>
    static string NoteText(int n) => $"{n} {NoteName(n)}";

    // ───────── 部品を作る ─────────

    PointingComboBox cbRate = null!;
    Button bRateChange = null!, bDecide = null!, bCancel = null!;
    Button[] fileButtons = null!;
    TextBox tX1Name = null!;
    Button bBulk = null!;
    Border[] pcmNameFrames = [];
    Canvas gPcm = null!;
    TextBlock pcmFileText = null!;

    // 説明の「？」の文
    const string PcmHelp =
        "PCMデータはPCMトラック1とPCMトラック2でそれぞれ独立したものが必要です。\n" +
        "データは曲に合わせて工夫して、周波数、最大個数、容量の組合せを決める必要があります。";

    /// <summary>
    /// 2つの欄の上の段。1行目に `X1でのファイル名 [    ] (?)    周波数 [15.625kHz] [変更]`、
    /// 2行目に `[新規作成] [開く] [保存] [名前を付けて保存] [P21を出力]`（X1でのファイル名を見出しのすぐ下に置くため、
    /// 設定を1行目、ファイルのボタンを2行目にした）。周波数の [変更] を押したときの [決定] [キャンセル] も1行目に出す
    /// </summary>
    void BuildPcmTop(Rect r)
    {
        var g = gPcm = Group(Root, "", r);
        // 見出し「PCMデータ(P21ファイル)の作成 [?]　編集中：yzs007.P21E」
        var sp = new StackPanel { Orientation = Orientation.Horizontal };
        sp.Children.Add(new TextBlock { Text = "PCMデータ(P21ファイル)の作成", VerticalAlignment = VerticalAlignment.Center });
        var mark = HelpMark(PcmHelp);
        mark.Margin = new Thickness(U(6), 0, 0, 0);
        sp.Children.Add(mark);
        pcmFileText = new TextBlock { VerticalAlignment = VerticalAlignment.Center };
        sp.Children.Add(pcmFileText);
        ((GroupBox)g.Tag).Header = sp;
        double x = Pad, y = U(26);
        // 1行目：X1でのファイル名（左の欄の「X1でのファイル名」と同じ並びと間隔）と周波数
        Lbl(g, x, y, "X1でのファイル名");
        x += U(116);
        tX1Name = new TextBox { Width = U(96), Height = RowH, MaxLength = 8, VerticalContentAlignment = VerticalAlignment.Center };
        Put(g, tX1Name, x, y);
        PutHelp(g, x + U(96) + Gap, y, X1NameHelp);
        tX1Name.TextChanged += (_, _) =>
        {
            if (rendering || tX1Name.Text == x1Name) return;
            x1Name = tX1Name.Text;
            if (!pcmReadOnly) pcmDirty = true;
            Render();
        };
        x += U(96) + Gap + U(16) + U(40);
        Lbl(g, x, y, "周波数");
        cbRate = Combo(g, x + U(56), y, U(128));
        OnPick(cbRate, () =>
        {
            if (draft is { } d && draftKind == DraftKind.Rate) Choose((cbRate.SelectedIndex, d.Size));
        });
        cbRate.Pointed += i => PointAt(i, d => (i, d.Size));
        double bx = x + U(56) + U(128) + Gap;
        bRateChange = Btn(g, bx, y, U(80), "変更", () => BeginChange(DraftKind.Rate, pane1));
        bDecide = Btn(g, bx, y, U(80), "決定", DecideDraft);
        bCancel = Btn(g, bx + U(80) + Gap, y, U(96), "キャンセル", CancelDraft);

        // 2行目：ファイルのボタン
        x = Pad;
        y += RowH + Gap;
        string[] names = ["新規作成", "開く", "保存", "名前を付けて保存", "P21を出力"];
        Action[] acts =
        [
            () => UnsavedThen(() => { ResetPcm(); Log(pane1.Log, "新しく作りました"); }),
            () => UnsavedThen(OpenPcm),
            () => SavePcm(false),
            () => SavePcm(true),
            ExportP21,
        ];
        double[] fw = [U(72), U(56), U(56), U(120), U(88)];
        fileButtons = new Button[names.Length];
        for (int k = 0; k < names.Length; k++) { fileButtons[k] = Btn(g, x, y, fw[k], names[k], acts[k]); x += fw[k] + Gap; }
        // [ PCMデータをX1に一括送信 ]：X1 の PCM1・PCM2 を PC と同じにする（前は欄ごとの [ 一括転送 ] で、
        // 登録したスロットだけを送っていた）。左端は1行目の周波数の [ 変更 ] にそろえる
        bBulk = Btn(g, bx, y, U(176), "PCMデータをX1に一括送信", () => _ = SendAll());
        pcmNameFrames = [RedFrame(g, tX1Name), RedFrame(g, fileButtons[4]), RedFrame(g, bBulk)];
    }

    void BuildPane(Pane p, Rect r)
    {
        var g = p.Box = Group(Root, p.Is2 ? "PCM2（GRAM）" : "PCM1（EMM）", r);
        double y = U(28);

        // PCM2 は「容量の組合せ」。ラベルが長いぶん、選ぶ欄を右へずらす。容量は表で、欄の右端に寄せて出す
        double cx = p.Is2 ? U(112) : U(76);
        p.SizeLabel = Lbl(g, Pad, y, p.Is2 ? "容量の組合せ" : "最大個数");
        p.SizeCombo = Combo(g, cx, y, U(80));
        int SizeAt(int row) => p.Is2 ? row + 1 : PcmFormat.MaxCounts[row];
        OnPick(p.SizeCombo, () =>
        {
            if (ChoosingSize(p)) Choose((draft!.Value.Rate, SizeAt(p.SizeCombo.SelectedIndex)));
        });
        p.SizeCombo.Pointed += i => PointAt(i, d => (d.Rate, SizeAt(i)));
        if (p.Is2) Put(g, p.SizeTable = new Canvas(), r.Width - Pad - SizeTableW, y);
        else p.SizeInfo = Lbl(g, cx + U(80) + Gap * 2, y, "");
        y += RowH + U(8);
        // [最大個数を変更]・[容量の組合せを変更] は選ぶ欄の下の行。押すとその場所に [決定] [キャンセル] を出す
        p.Change = Btn(g, Pad, y, p.Is2 ? U(160) : U(128), p.Is2 ? "容量の組合せを変更" : "最大個数を変更", () => BeginChange(DraftKind.Size, p));
        p.Decide = Btn(g, Pad, y, U(80), "決定", DecideDraft);
        p.Cancel = Btn(g, Pad + U(80) + Gap, y, U(96), "キャンセル", CancelDraft);
        // PCM2 は [容量の組合せを変更] の右に「？」。押したあとの [キャンセル] とも重ならない位置
        if (p.Is2) PutHelp(g, Pad + U(80) + Gap + U(96) + Gap, y, BankHelp);
        // PCM1 は同じ行の右端に [MIDIから音階を作る]
        else p.MakeScale = Btn(g, r.Width - Pad - U(152), y, U(152), "MIDIから音階を作る", () => MakeScale());
        y += RowH + U(12);

        // スロットの一覧（1行に番号・名前・ノート・(容量)・ボタン5つ。ボタンは欄の右端にそろえる）
        p.Rows = new SlotRow[SlotRows];
        double bw = U(46), bgap = U(4), rowW = r.Width - Pad * 2, rowH = SlotH - U(2);
        for (int i = 0; i < SlotRows; i++)
        {
            int idx = i;
            // 背景を透明で塗っておく（塗らないと、行の空いた所に WAV を落とせない）
            var row = new SlotRow { Panel = new Canvas { Width = rowW, Height = SlotH, Background = Brushes.Transparent, AllowDrop = true } };
            Put(g, row.Panel, Pad, y + i * SlotH);
            row.Num = Lbl(row.Panel, 0, 0, "", rowH);
            // 名前は全角8文字（半角16文字）まで入る幅（前は半角8文字分で、窓を横に広げた）
            row.Name = Lbl(row.Panel, U(52) - Pad, 0, "", rowH);
            row.Note = Lbl(row.Panel, U(168) - Pad, 0, "", rowH);
            row.Kb = Lbl(row.Panel, U(240) - Pad, 0, "", rowH);       // 右端を U(292) にそろえる
            row.Kb.Width = U(52);
            row.Kb.TextAlignment = TextAlignment.Right;
            // PCM2 の容量の組合せを選んでいる間だけ、容量の右に「最大 2.10秒」（スロットのボタンが消えて空く所）
            row.Sec = Lbl(row.Panel, U(308) - Pad, 0, "", rowH);
            // 棒の右端は、ボタンの左端から少し空ける（PCM1 の欄は PCM2 より狭いので、欄ごとに決める）
            double barW = rowW - (bw * 5 + bgap * 4) - U(14) - (U(52) - Pad);
            row.Track = new System.Windows.Shapes.Rectangle { Width = barW, Height = U(3), Fill = LenTrackBrush, IsHitTestVisible = false };
            row.Fill = new System.Windows.Shapes.Rectangle { Width = 0, Height = U(3), Fill = LenFillBrush, IsHitTestVisible = false };
            Put(row.Panel, row.Track, U(52) - Pad, SlotH - U(4));
            Put(row.Panel, row.Fill, U(52) - Pad, SlotH - U(4));
            row.Hover = new System.Windows.Shapes.Rectangle { Width = barW, Height = SlotH, Fill = Brushes.Transparent };
            Put(row.Panel, row.Hover, U(52) - Pad, 0);
            string[] bt = ["登録", "試聴", "転送", "編集", "削除"];
            Action<int>[] ba =
            [
                s => Register(p, s),
                s => Play(p, s),
                s => _ = SendSlots(p, [s]),
                s => OpenEdit(p, s),
                s => DeleteSlot(p, s),
            ];
            row.Buttons = new Button[5];
            double bx = rowW - (bw * 5 + bgap * 4);
            for (int k = 0; k < 5; k++)
            {
                int kk = k;
                row.Buttons[k] = Btn(row.Panel, bx, 0, bw, bt[k], () => ba[kk](p.Page * p.RowsPerPage + idx), rowH);
                bx += bw + bgap;
            }
            // WAV をスロットの行に落として登録する。行の中のボタンに落としても、行に伝わってくる
            void Effect(DragEventArgs e)
            {
                e.Effects = !Modal && e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
                e.Handled = true;
            }
            row.Panel.DragEnter += (_, e) => Effect(e);
            row.Panel.DragOver += (_, e) => Effect(e);
            row.Panel.Drop += (_, e) =>
            {
                e.Handled = true;
                if (Modal || e.Data.GetData(DataFormats.FileDrop) is not string[] { Length: > 0 } files) return;
                RegisterFile(p, p.Page * p.RowsPerPage + idx, files[0]);
                Render();
            };
            p.Rows[i] = row;
        }
        // PCM1 のページ：1ページ8個なので、一覧の下の空いた所（9行目の位置）に [◀ 前のページ] ページ 1/4 [次のページ ▶] を置く
        // （前は情報の行の [ページ 1/4] を押すたびに次へ進み、4ページあると使いにくかった）。
        // PCM2 は1ページ12個で一覧の下が空いていないので、[送信をやめる] の右に置き、2ページ以上のときだけ出す（組合せ13 の21個）
        double py = p.Is2 ? y + SlotRows * SlotH + U(12) : y + Pcm1RowsPerPage * SlotH + U(8), pw = U(120), lw = U(100);
        double px = p.Is2 ? Pad + U(104) + Gap * 4 : Pad;
        p.PrevPage = Btn(g, px, py, pw, "◀ 前のページ", () => p.Page = Math.Max(0, p.Page - 1));
        p.PageLabel = Lbl(g, px + pw + Gap, py, "");
        p.PageLabel.Width = lw;
        p.PageLabel.TextAlignment = TextAlignment.Center;
        p.NextPage = Btn(g, px + pw + Gap + lw + Gap, py, pw, "次のページ ▶", () => p.Page = Math.Min(PageCount(p) - 1, p.Page + 1));
        y += SlotRows * SlotH + U(12);

        p.StopSend = Btn(g, Pad, y, U(104), "送信をやめる", () => cancel?.Cancel());
        y += RowH + Gap;
        LogBox(g, new Rect(Pad, y, r.Width - Pad * 2, r.Height - y - Pad), p.Log);
    }

    // ───────── 状態に合わせる ─────────

    void RenderPcmTop()
    {
        bool idle = !sending, free = !Modal, choosingRate = draft is not null && draftKind == DraftKind.Rate;
        string file = (pcmPath is null ? "（新規）" : Path.GetFileName(pcmPath)) + (pcmReadOnly ? "（読み込み専用）" : "") + (pcmDirty ? " *" : "");
        pcmFileText.Text = "　編集中：" + file;
        fileButtons[0].IsEnabled = idle && free;
        fileButtons[1].IsEnabled = idle && free;
        for (int i = 2; i < 5; i++) fileButtons[i].IsEnabled = !pcmReadOnly && idle && free;
        // X1でのファイル名が空か使えなければ、P21 の出力と送信はできない（赤い枠で知らせる）
        bool nameOk = P21File.IsValidX1Name(x1Name);
        fileButtons[4].IsEnabled &= nameOk;
        bBulk.IsEnabled = nameOk && idle && free;
        foreach (var f in pcmNameFrames) Show(f, !nameOk);
        if (tX1Name.Text != x1Name) tX1Name.Text = x1Name;
        tX1Name.IsEnabled = idle && free;
        tX1Name.Foreground = x1Name.Length == 0 || P21File.IsValidX1Name(x1Name) ? TextBrush : WarnBrush;
        // 選ぶ欄に出すのは、カーソルが差している値でなく、選んである値
        SetItems(cbRate, Enumerable.Range(0, PcmFormat.CtcConst.Length).Select(RateText).ToArray(), draft?.Rate ?? CommonRate);
        cbRate.IsEnabled = choosingRate;
        Show(bRateChange, !choosingRate);
        bRateChange.IsEnabled = !pcmReadOnly && idle && free;
        Show(bDecide, choosingRate);
        Show(bCancel, choosingRate);
    }

    void RenderPane(Pane p)
    {
        bool idle = !sending, free = !Modal, choosing = ChoosingSize(p);

        // 情報の行：PCM1 は `最大個数 [32] 1つの最大 2.10秒`、PCM2 は `容量の組合せ [1/17]` と容量の表
        int chosen = choosing ? draft!.Value.Size : p.Set!.Size;
        if (p.Is2) SetItems(p.SizeCombo, Enumerable.Range(1, PcmFormat.Pcm2Combos.Length).Select(i => $"{i}/{PcmFormat.Pcm2Combos.Length}").ToArray(), chosen - 1);
        else SetItems(p.SizeCombo, PcmFormat.MaxCounts.Select(m => m.ToString()).ToArray(), Math.Max(0, Array.IndexOf(PcmFormat.MaxCounts, chosen)));
        p.SizeCombo.IsEnabled = choosing;
        if (p.Is2) DrawSizeTable(p, SizeOf(p));
        else p.SizeInfo!.Text = MaxSecondsText(SizeOf(p));
        Show(p.Change, !choosing);
        p.Change.IsEnabled = !pcmReadOnly && idle && free;
        p.MakeScale?.IsEnabled = !pcmReadOnly && idle && free;
        Show(p.Decide, choosing);
        Show(p.Cancel, choosing);
        // カーソルが差している値でページが減っても、選ばずに閉じたら元のページに戻す
        int page = Math.Clamp(p.Page, 0, PageCount(p) - 1);
        if (pointed is null) p.Page = page;
        {
            p.PageLabel.Text = $"ページ {page + 1}/{PageCount(p)}";
            // ページは、最大個数・組合せを選んでいる間も変えられる。いちばん前・いちばん後ろでは、その向きのボタンは押せない
            bool pageOk = free || choosing;
            p.PrevPage.IsEnabled = pageOk && page > 0;
            p.NextPage.IsEnabled = pageOk && page < PageCount(p) - 1;
            p.PageLabel.Foreground = pageOk && PageCount(p) > 1 ? TextBrush : GrayBrush;
            bool showPages = !p.Is2 || PageCount(p) > 1;
            Show(p.PrevPage, showPages);
            Show(p.PageLabel, showPages);
            Show(p.NextPage, showPages);
        }

        for (int r = 0; r < SlotRows; r++)
        {
            var row = p.Rows[r];
            int slot = page * p.RowsPerPage + r;
            if (r >= p.RowsPerPage) { Show(row.Panel, false); continue; }
            if (Previewing(p)) RenderPreviewRow(p, row, slot);
            else RenderSlotRow(p, row, slot, idle && free);
        }

        p.StopSend.IsEnabled = cancel is not null;
    }

    static void ShowRow(SlotRow row, int slot, bool buttons)
    {
        Show(row.Panel, true);
        row.Num.Text = $"@{slot:D2}";
        foreach (var b in row.Buttons) Show(b, buttons);
        Show(row.Sec, false);
        Show(row.Track, false);
        Show(row.Fill, false);
        row.Hover.ToolTip = null;
    }

    // 長さの棒（名前の欄の左端から、ボタンの少し手前まで）
    static readonly Brush LenTrackBrush = Frozen(Color.FromRgb(215, 215, 215));
    static readonly Brush LenFillBrush = Frozen(Color.FromRgb(90, 130, 190));

    /// <summary>
    /// 行の下の端に、登録した音の長さを棒で出す（全体がスロットの最大。長すぎて後ろが切れるなら赤）。
    /// 棒の上にマウスを乗せると「1.23秒 / 最大 2.10秒」。長さは変換したものがあればそれ、なければ WAV から見積もる
    /// </summary>
    void ShowLength(Pane p, SlotRow row, int slot, PcmSlot s)
    {
        var set = p.Set!;
        int size = set.SlotSizeOf(slot);
        long bytes;
        bool cut;
        if (p.Cache.TryGetValue(slot, out var cv) && cv.Key == s) (bytes, cut) = (cv.Result.Data.Length, cv.Result.Truncated);
        else if (WavInfo(s.WavPath) is { } w) { bytes = PcmConverter.EstimateBytes(w.Length, w.Rate, s.Settings.Pitch, set.RateNo); cut = bytes > size; }
        else return;
        Show(row.Track, true);
        Show(row.Fill, true);
        row.Fill.Width = Math.Round(row.Track.Width * Math.Min(1.0, (double)bytes / size));
        row.Fill.Fill = cut ? WarnBrush : LenFillBrush;
        int silence = PcmFormat.SilenceSamples(set.RateNo);
        double sec = Math.Max(0, Math.Min(bytes, size) - silence) / PcmFormat.Rate(set.RateNo);
        row.Hover.ToolTip = string.Format(CultureInfo.InvariantCulture, "{0:0.00}秒 / 最大 {1:0.00}秒{2}", sec, MaxSeconds(size, set.RateNo), cut ? "（長すぎて後ろが切れます）" : "");
    }

    const string BankHelp = "同じ色に登録された音は2つまで同時に鳴らすことができます。";

    // PCM2 の行の背景：GRAM のバンク0 は薄い青、バンク1 は薄い黄色（2つ重ねて鳴らすのは同じバンクのスロットだけなので）
    static readonly Brush Bank0Brush = Frozen(Color.FromRgb(220, 235, 255));
    static readonly Brush Bank1Brush = Frozen(Color.FromRgb(255, 240, 200));

    /// <summary>PCM2 の行の背景をバンクで分ける（sizes はスロットの容量。バイト）。PCM1 は付けない</summary>
    static void TintBank(Pane p, SlotRow row, int slot, int[] sizes)
    {
        if (!p.Is2 || slot >= sizes.Length) { row.Panel.Background = Brushes.Transparent; return; }
        row.Panel.Background = InBank1(sizes.Select(b => b / 1024).ToArray())[slot] ? Bank1Brush : Bank0Brush;
    }

    /// <summary>容量の並び（KB）の、スロットごとにバンク1 に入るか</summary>
    static bool[] InBank1(int[] kb) => PcmFormat.Pcm2Starts(kb).Select(s => s >= PcmFormat.GramBankSize / 1024).ToArray();

    // 容量の組合せの表：幅（容量8種類の分。組合せ14・15 がちょうど8種類）、線の色、見出しの段の色
    static double SizeTableW => U(40) * 8;
    static readonly Brush TableLineBrush = Frozen(Color.FromRgb(190, 190, 190));
    static readonly Brush TableHeadBrush = Frozen(Color.FromRgb(225, 225, 225));

    /// <summary>
    /// PCM2 の容量の組合せの表（前は `32KB, 16KB × 2, 8KB × 4` の形の文字で、組合せ14・15 が右端からはみ出した）。
    /// 上の段が容量（大きい順）、下の2段がその容量のスロットの個数。個数の段は、下の一覧の行と同じ色（バンク0 は薄い青、バンク1 は薄い黄色）。
    /// 高さは、選ぶ欄の上の端から [容量の組合せを変更] の下の端まで
    /// </summary>
    static void DrawSizeTable(Pane p, int combo)
    {
        if (p.SizeTable is not { } table || p.SizeTableCombo == combo) return;
        p.SizeTableCombo = combo;
        table.Children.Clear();
        int[] kb = PcmFormat.Pcm2Combos[combo - 1], kinds = kb.Distinct().OrderDescending().ToArray();
        bool[] bank1 = InBank1(kb);
        double colW = Math.Min(U(40), Math.Floor(SizeTableW / kinds.Length)), height = RowH + U(8) + RowH;
        for (int c = 0; c < kinds.Length; c++)
        {
            Cell(c, 0, $"{kinds[c]}KB", TableHeadBrush);
            Cell(c, 1, Count(kinds[c], false), Bank0Brush);
            Cell(c, 2, Count(kinds[c], true), Bank1Brush);
        }

        string Count(int size, bool inBank1)
        {
            int n = kb.Where((k, slot) => k == size && bank1[slot] == inBank1).Count();
            return n == 0 ? "" : $"{n}個";
        }
        double RowTop(int r) => Math.Round(r * (height - 1) / 3);
        // 隣のますと線が1本に見えるように、1ドット重ねて置く
        void Cell(int c, int r, string text, Brush back) => Put(table, new Border
        {
            Width = colW + 1,
            Height = RowTop(r + 1) - RowTop(r) + 1,
            BorderThickness = new Thickness(1),
            BorderBrush = TableLineBrush,
            Background = back,
            Child = new TextBlock { Text = text, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
        }, c * colW, RowTop(r));
    }

    /// <summary>容量の組合せを選んでいる間の「最大 2.10秒」（容量・色は Kb と同じ）</summary>
    void ShowSeconds(Pane p, SlotRow row, int bytes)
    {
        if (!p.Is2 || draftKind != DraftKind.Size) return;
        row.Sec.Text = string.Format(CultureInfo.InvariantCulture, "最大 {0:0.00}秒", MaxSeconds(bytes, CommonRate));
        row.Sec.Foreground = row.Kb.Foreground;
        Show(row.Sec, true);
    }

    void SetNameNote(Pane p, SlotRow row, int slot, string name, Brush nameColor, Brush noteColor)
    {
        row.Name.Text = name;
        row.Name.Foreground = nameColor;
        var s = p.Set is { } set && slot < set.MaxCount ? set.Slots[slot] : null;
        // 編集の欄で開いているスロットは、適用する前のノートを見せる
        if (editPane == p && editSlot == slot && editWork is not null) s = editWork;
        row.Note.Text = $"{NoteName(SlotNote(s, slot))}({SlotNote(s, slot)})";
        row.Note.Foreground = noteColor;
        Show(row.Kb, p.Is2);
    }

    /// <summary>ふだんのスロットの行：`@03 BASS C2 16KB [登録][試聴][転送][編集][削除]`（容量は PCM2 だけ）</summary>
    void RenderSlotRow(Pane p, SlotRow row, int slot, bool live)
    {
        if (p.Set is not { } set || slot >= set.MaxCount) { Show(row.Panel, false); return; }
        var s = set.Slots[slot];
        ShowRow(row, slot, true);
        TintBank(p, row, slot, Enumerable.Range(0, set.MaxCount).Select(set.SlotSizeOf).ToArray());
        row.Num.Foreground = TextBrush;
        if (s is null) SetNameNote(p, row, slot, "（なし）", GrayBrush, GrayBrush);
        else SetNameNote(p, row, slot, s.Name, pcmReadOnly || File.Exists(s.WavPath) ? TextBrush : WarnBrush, TextBrush);
        if (p.Is2) { row.Kb.Text = $"{set.SlotSizeOf(slot) / 1024}KB"; row.Kb.Foreground = TextBrush; }
        if (s is not null) ShowLength(p, row, slot, s);
        // .P21 を開いている間（読み込み専用）は、試聴と転送だけ
        row.Buttons[0].IsEnabled = live && !pcmReadOnly;
        row.Buttons[1].IsEnabled = s is not null && !Modal;
        row.Buttons[2].IsEnabled = s is not null && live && P21File.IsValidX1Name(x1Name);
        // 編集の欄を開いている間は、どのスロットの [編集] も押せない（[ 適用 ]・[ キャンセル ] で閉じてから）
        row.Buttons[3].IsEnabled = s is not null && editSlot < 0 && !Modal && !pcmReadOnly;
        row.Buttons[4].IsEnabled = s is not null && live && !pcmReadOnly;
    }

    /// <summary>変更モードで、その欄が変わった後の周波数とスロットの大きさ</summary>
    (int Rate, int[] Sizes) Target(Pane p) => (CommonRate, SizesFor(p, draftKind == DraftKind.Rate ? p.Set!.Size : SizeOf(p)));

    /// <summary>
    /// 変更モードの一覧の1行。入らなくなる音は名前を赤、なくなるスロットの音は名前に「（なくなる）」を付けて赤。
    /// なくなるスロットに音がなければ出さない。PCM2 の容量は、変わるが音は入るなら青、入らなくなるなら赤
    /// </summary>
    void RenderPreviewRow(Pane p, SlotRow row, int slot)
    {
        var set = p.Set!;
        var (rate, sizes) = Target(p);
        var s = slot < set.MaxCount ? set.Slots[slot] : null;
        if (slot >= sizes.Length)
        {
            if (s is null) { Show(row.Panel, false); return; }
            ShowRow(row, slot, false);
            row.Panel.Background = Brushes.Transparent;
            row.Num.Foreground = GrayBrush;
            SetNameNote(p, row, slot, s.Name + "（なくなる）", WarnBrush, GrayBrush);
            if (p.Is2) { row.Kb.Text = $"{set.SlotSizeOf(slot) / 1024}KB"; row.Kb.Foreground = GrayBrush; }
            return;
        }
        ShowRow(row, slot, false);
        TintBank(p, row, slot, sizes);
        row.Num.Foreground = TextBrush;
        bool outNow = s is not null && WhyOut(p, slot, s, rate, sizes) is not null;
        if (s is null) SetNameNote(p, row, slot, "（なし）", GrayBrush, GrayBrush);
        else SetNameNote(p, row, slot, s.Name, outNow ? WarnBrush : TextBrush, TextBrush);
        if (p.Is2)
        {
            bool changed = slot >= set.MaxCount || set.SlotSizeOf(slot) != sizes[slot];
            row.Kb.Text = $"{sizes[slot] / 1024}KB";
            row.Kb.Foreground = outNow && changed ? WarnBrush : changed && s is not null ? ChangedBrush : TextBrush;
            ShowSeconds(p, row, sizes[slot]);
        }
    }

    // ───────── 変更モード（周波数・最大個数・組合せ） ─────────
    // ふだんは値を見せるだけ。[ 変更 ] を押すと選べるようになり、選んでいる間は一覧で結果を先に見せる。
    // [ 決定 ] で、外れる音があれば警告を出してもう一度聞き、それから変える

    void BeginChange(DraftKind kind, Pane p)
    {
        draftKind = kind;
        draftPane = p;
        draft = (CommonRate, SizeOf(p));
        pointed = null;
    }

    /// <summary>選ぶ欄で選んだ（まだ [ 決定 ] していない）</summary>
    void Choose((int Rate, int Size) value)
    {
        draft = value;
        pointed = null;
        Render();
    }

    /// <summary>選ぶ欄を開いて動かしている間、カーソルが差している行（row。閉じたら −1）を選んだらどうなるかを見せる</summary>
    void PointAt(int row, Func<(int Rate, int Size), (int Rate, int Size)> at)
    {
        (int, int)? value = row >= 0 && draft is { } d ? at(d) : null;
        if (pointed == value) return;
        pointed = value;
        Render();
    }

    void DecideDraft()
    {
        if (draft is not { } d) return;
        FinishChange(draftKind, draftPane, d);
    }

    void CancelDraft()
    {
        if (draft is null) return;
        var p = draftPane;
        draft = null;
        Log(p.Log, "キャンセルしました");
        Render();
    }

    // WAV の長さの控え（変更モードで、入るかどうかを見積もるため）
    readonly Dictionary<string, (int Length, int Rate)> wavInfo = [];

    (int Length, int Rate)? WavInfo(string path)
    {
        if (wavInfo.TryGetValue(path, out var w)) return w;
        if (!File.Exists(path)) return null;
        try
        {
            var wav = WavFile.Load(path);
            return wavInfo[path] = (wav.Length, wav.SampleRate);
        }
        catch (Exception) { return null; }
    }

    static string Kb(long bytes) => (bytes / 1024.0).ToString("0.0", CultureInfo.InvariantCulture) + "KB";

    /// <summary>新しい周波数とスロットの大きさで、この音が外れるならその理由。外れなければ null</summary>
    string? WhyOut(Pane p, int slot, PcmSlot s, int rate, int[] sizes)
    {
        if (slot >= sizes.Length) return "スロットがなくなるので外れます";
        var set = p.Set!;
        long bytes;
        if (rate == set.RateNo && p.Cache.TryGetValue(slot, out var cv) && cv.Key == s) bytes = cv.Result.Data.Length;
        else if (WavInfo(s.WavPath) is { } w) bytes = PcmConverter.EstimateBytes(w.Length, w.Rate, s.Settings.Pitch, rate);
        else return rate == set.RateNo ? null : "元の WAV がないので外れます";
        int size = sizes[slot];
        return bytes > size ? $"{Kb(bytes)} の音が {Kb(size)} のスロットに入らないので外れます" : null;
    }

    List<(int Slot, string Why)> Outs(Pane p, int rate, int[] sizes)
    {
        var outs = new List<(int, string)>();
        if (p.Set is not { } set) return outs;
        for (int i = 0; i < set.MaxCount; i++)
            if (set.Slots[i] is { } s && WhyOut(p, i, s, rate, sizes) is { } why) outs.Add((i, why));
        return outs;
    }

    /// <summary>`@03～@07`・`@03,@07,@12`・`@03ほか5個`</summary>
    static string SlotListText(List<int> s)
    {
        if (s.Count == 1) return $"@{s[0]:D2}";
        if (s[^1] - s[0] == s.Count - 1) return $"@{s[0]:D2}～@{s[^1]:D2}";
        string all = string.Join(",", s.Select(x => $"@{x:D2}"));
        return all.Length <= 30 ? all : $"@{s[0]:D2}ほか{s.Count - 1}個";
    }

    void FinishChange(DraftKind kind, Pane p, (int Rate, int Size) d)
    {
        // 周波数は両方の欄、最大個数・組合せはその欄だけ
        var targets = kind == DraftKind.Rate ? Panes.Where(x => x.Set is not null).ToList() : [p];
        var outs = targets.ToDictionary(x => x, x => Outs(x, d.Rate, SizesFor(x, kind == DraftKind.Rate ? x.Set!.Size : d.Size)));
        void Apply()
        {
            draft = null;
            foreach (var x in targets) ApplyChange(kind, x, d.Rate, kind == DraftKind.Rate ? x.Set!.Size : d.Size, outs[x]);
        }
        var hit = targets.Where(x => outs[x].Count > 0).ToList();
        if (hit.Count == 0)
        {
            Apply();
            return;
        }
        // 警告の小さな窓を出している間も、一覧の見せ方はそのまま（draft は残す）。周波数のときは、どちらの欄の音かを付ける
        string list = string.Join("・", hit.Select(x => (kind == DraftKind.Rate ? x.Name + "の" : "") + SlotListText(outs[x].Select(o => o.Slot).ToList())));
        Ask($"{list}の登録が消えます", ["決定", "キャンセル"], 1, j =>
        {
            if (j == 0) Apply();
            else { draft = null; Log(p.Log, "キャンセルしました"); }
        });
    }

    void ApplyChange(DraftKind kind, Pane p, int rate, int size, List<(int Slot, string Why)> outs)
    {
        var old = p.Set!;
        foreach (var o in outs) Log(p.Log, $"@{o.Slot:D2} {old.Slots[o.Slot]!.Name}：{o.Why}");
        var ns = old.Remake(rate, size);
        for (int i = 0; i < Math.Min(old.MaxCount, ns.MaxCount); i++)
            if (!outs.Any(o => o.Slot == i)) ns.Slots[i] = old.Slots[i];
        p.Set = ns;
        p.Cache.Clear();
        pcmDirty = true;
        if (editPane == p && editSlot >= 0 && (editSlot >= ns.MaxCount || ns.Slots[editSlot] is null)) CloseEdit();
        if (kind == DraftKind.Rate)
        {
            // 新しい周波数で、元の WAV から作り直す
            Busy(() => { for (int i = 0; i < ns.MaxCount; i++) if (ns.Slots[i] is not null) TryConvert(p, i); });
            Log(p.Log, $"PCMの周波数を {RateText(rate)} にして、作り直しました");
        }
        else Log(p.Log, p.Is2 ? $"組合せを {size}（{ComboText(size)}）にしました" : $"最大個数を {size} にしました");
    }

    // ───────── 作る・開く・保存（.P21E と .P21） ─────────

    /// <summary>保存していなければ聞いてから then を行う</summary>
    void UnsavedThen(Action then)
    {
        if (!pcmDirty) { then(); return; }
        string name = pcmPath is null ? "新しい PCM" : Path.GetFileName(pcmPath);
        Ask($"{name}は保存していません", ["保存する", "保存しない", "キャンセル"], 2, i =>
        {
            if (i == 0 && SavePcm(false)) then();
            else if (i == 1) then();
        });
    }

    string MaxSecondsText(int maxCount) =>
        string.Format(CultureInfo.InvariantCulture, "1つの最大 {0:0.00}秒", MaxSeconds(PcmFormat.SlotSize(maxCount), CommonRate));

    static double MaxSeconds(int slotSize, int rateNo) => (slotSize - PcmFormat.SilenceSamples(rateNo)) / PcmFormat.Rate(rateNo);

    /// <summary>開発用：変更モードに入り、値を steps だけ進めた状態にする（what は rate・max・combo）</summary>
    public void StartChangeForDevelopment(string what, int steps)
    {
        var p = what == "combo" ? pane2 : pane1;
        BeginChange(what == "rate" ? DraftKind.Rate : DraftKind.Size, p);
        var d = draft!.Value;
        if (what == "rate") { int n = PcmFormat.CtcConst.Length; draft = (((d.Rate + steps) % n + n) % n, d.Size); }
        else if (what == "combo") { int n = PcmFormat.Pcm2Combos.Length; draft = (d.Rate, ((d.Size - 1 + steps) % n + n) % n + 1); }
        else { var m = PcmFormat.MaxCounts; int k = Array.IndexOf(m, d.Size); draft = (d.Rate, m[Math.Clamp(k + steps, 0, m.Length - 1)]); }
        Render();
    }

    void OpenPcm()
    {
        var d = new OpenFileDialog { Filter = "PCM (*.P21E;*.P21)|*.P21E;*.P21|すべてのファイル (*.*)|*.*" };
        if (pcmPath is not null && Path.GetDirectoryName(pcmPath) is { } dir) d.InitialDirectory = dir;
        if (d.ShowDialog(owner) != true) return;
        OpenPcmFile(d.FileName);
    }

    /// <summary>.P21E か .P21 を開く（どちらかは拡張子で決める）。editSlotAfter は開発用（PCM1 のそのスロットを編集の欄に開く）</summary>
    public void OpenPcmFile(string path, int editSlotAfter = -1)
    {
        string fn = Path.GetFileName(path);
        try
        {
            if (path.EndsWith(".P21", StringComparison.OrdinalIgnoreCase)) OpenP21(path);
            else
            {
                var r = P21EFile.Load(path);
                ResetPcm();
                pane1.Reset(r.Pcm1);
                pane2.Reset(r.Pcm2);
                pcmPath = path;
                x1Name = r.X1Name;
                Log(pane1.Log, $"{fn} を開きました（{RateText(r.Pcm1.RateNo)}、最大個数 {r.Pcm1.MaxCount}）");
                Log(pane2.Log, $"{fn} を開きました（{RateText(r.Pcm2.RateNo)}、組合せ {r.Pcm2.Combo}）");
                foreach (var m in r.Missing) Log(m.Pcm2 ? pane2.Log : pane1.Log, $"{m.Path} が見つかりませんでした（@{m.Slot:D2} は未登録扱い）");
            }
        }
        catch (Exception ex) { Log(pane1.Log, $"{fn} を開けませんでした：" + ex.Message); }
        if (editSlotAfter >= 0 && !pcmReadOnly) OpenEdit(pane1, editSlotAfter);
        Render();
    }

    /// <summary>
    /// .P21 を開く（読み込み専用）。スロットには元 WAV がないので、ファイルの波形を変換結果の控えに入れておき、
    /// 試聴と送信はそれを使う。X1でのファイル名は、ファイルの名前が使えればその名前
    /// </summary>
    void OpenP21(string path)
    {
        var c = P21File.Parse(File.ReadAllBytes(path));
        ResetPcm();
        var s1 = c.Pcm1 is { } a ? new PcmSet(c.RateNo, a.MaxCount) : new PcmSet(c.RateNo, StartMaxCount);
        var s2 = c.Pcm2 is { } b ? PcmSet.Pcm2(c.RateNo, PcmFormat.Pcm2ComboOf(b.SizesKb!)) : PcmSet.Pcm2(c.RateNo, StartCombo);
        pane1.Reset(s1);
        pane2.Reset(s2);
        foreach (var (p, n) in new[] { (pane1, c.Pcm1), (pane2, c.Pcm2) })
        {
            if (n is null) continue;
            for (int i = 0; i < n.MaxCount; i++)
            {
                if (n.Waves[i] is not { } w) continue;
                var slot = new PcmSlot { Name = $"PCM{i:D2}", WavPath = "", Note = n.Notes[i] == NdxFile.DefaultNote(i) ? null : n.Notes[i] };
                p.Set!.Slots[i] = slot;
                p.Cache[i] = (slot, new PcmConvertResult { Data = w, ClipCount = 0, Truncated = false });
            }
        }
        pcmPath = path;
        pcmReadOnly = true;
        string name = Path.GetFileNameWithoutExtension(path);
        x1Name = P21File.IsValidX1Name(name) ? name.ToUpperInvariant() : "";
        Log(pane1.Log, $"{Path.GetFileName(path)} を開きました（読み込み専用。試聴と送信だけできます）");
    }

    bool SavePcm(bool asNew)
    {
        if (pcmReadOnly) return false;
        string? path = pcmPath;
        if (asNew || path is null)
        {
            var d = new SaveFileDialog { Filter = "PCM の編集データ (*.P21E)|*.P21E|すべてのファイル (*.*)|*.*", DefaultExt = "P21E", FileName = path is null ? "" : Path.GetFileName(path) };
            if (d.ShowDialog(owner) != true) return false;
            path = d.FileName;
        }
        try
        {
            P21EFile.Save(path, pane1.Set!, pane2.Set!, x1Name);
            pcmPath = path;
            pcmDirty = false;
            Log(pane1.Log, $"保存しました：{Path.GetFileName(path)}");
            return true;
        }
        catch (Exception ex)
        {
            Log(pane1.Log, "保存できませんでした：" + ex.Message);
            return false;
        }
    }

    /// <summary>X1でのファイル名が使えなければ、ログに出して false</summary>
    bool CheckX1Name(string what)
    {
        if (P21File.IsValidX1Name(x1Name)) return true;
        Log(pane1.Log, $"{what}：X1でのファイル名（半角英数字と記号 {P21File.X1NameSymbols} の8文字まで）を入れてください");
        return false;
    }

    /// <summary>
    /// [ P21を出力 ]：X1 用の .P21 を、選んだフォルダに「X1でのファイル名.P21」で書く。
    /// 最初に出すフォルダは、このファイルで前に出したフォルダ。まだなら .P21E と同じフォルダ
    /// </summary>
    void ExportP21()
    {
        if (pcmReadOnly) return;
        if (!CheckX1Name("P21 を出力できません")) return;
        if (Panes.Any(p => SameNotesError(p, "P21 を出力できません"))) return;
        if (pane1.IsEmpty && pane2.IsEmpty) { Log(pane1.Log, "P21 を出力できません：音が1つも登録されていません"); return; }
        var d = new OpenFolderDialog { Title = $"{x1Name.ToUpperInvariant()}.P21 を出力するフォルダ" };
        if ((lastOutDir ?? (pcmPath is null ? null : Path.GetDirectoryName(pcmPath))) is { } dir && Directory.Exists(dir)) d.InitialDirectory = dir;
        if (d.ShowDialog(owner) != true) return;
        string outPath = Path.Combine(d.FolderName, x1Name.ToUpperInvariant() + ".P21");
        void Write()
        {
            try
            {
                Busy(() =>
                {
                    var n1 = PcmSetExporter.BuildNdx(pane1.Set!, i => Converted(pane1, i), l => Log(pane1.Log, l));
                    var n2 = PcmSetExporter.BuildNdx(pane2.Set!, i => Converted(pane2, i), l => Log(pane2.Log, l));
                    File.WriteAllBytes(outPath, P21File.Build(n1, n2));
                });
                lastOutDir = d.FolderName;
                Log(pane1.Log, $"P21 を出力しました：{outPath}");
            }
            catch (Exception ex) { Log(pane1.Log, "P21 を出力できませんでした：" + ex.Message); }
        }
        if (File.Exists(outPath)) Confirm($"{Path.GetFileName(outPath)} はもうあります。上書きしますか？", Write);
        else Write();
    }

    /// <summary>
    /// ノート番号が同じスロットがあれば、エラー音を鳴らし、ログに赤い文字で出して true（X1 はノート番号でスロットを探すので、出力と送信をしない）
    /// </summary>
    bool SameNotesError(Pane p, string what)
    {
        var same = p.Set!.SameNotes();
        foreach (var (note, slots) in same)
            Log(p.Log, $"{what}：{string.Join("・", slots.Select(s => $"@{s:D2}"))} が同じノート番号（{NoteName(note)}({note})）です", error: true);
        if (same.Count > 0) System.Media.SystemSounds.Hand.Play();
        return same.Count > 0;
    }

    // ───────── 変換 ─────────

    PcmConvertResult Converted(Pane p, int slot)
    {
        var set = p.Set!;
        var s = set.Slots[slot]!;
        if (p.Cache.TryGetValue(slot, out var c) && c.Key == s) return c.Result;
        var r = set.Convert(slot);
        p.Cache[slot] = (s, r);
        string w = Warnings(r);
        if (w.Length > 0) Log(p.Log, $"@{slot:D2} {s.Name}：{w}");
        return r;
    }

    public static string Warnings(PcmConvertResult r)
    {
        var w = new List<string>();
        if (r.ClipCount > 0) w.Add($"{r.ClipCount} サンプルがクリップしました");
        if (r.Truncated) w.Add("スロットに収まらないので後ろを切りました");
        return string.Join("。", w);
    }

    // ───────── 登録・試聴・削除 ─────────

    void Register(Pane p, int slot)
    {
        var d = new OpenFileDialog { Filter = "WAV (*.wav)|*.wav|すべてのファイル (*.*)|*.*", Title = $"{p.Name} @{slot:D2} に登録する WAV" };
        if (d.ShowDialog(owner) != true) return;
        RegisterFile(p, slot, d.FileName);
    }

    /// <summary>WAV を登録する（[ 登録 ] とドラッグ＆ドロップ）</summary>
    void RegisterFile(Pane p, int slot, string path)
    {
        if (p.Set is not { } set || slot >= set.MaxCount || sending || pcmReadOnly) return;
        if (!path.EndsWith(".wav", StringComparison.OrdinalIgnoreCase)) { Log(p.Log, $"{Path.GetFileName(path)} は WAV ではありません"); return; }
        WavFile wav;
        try { wav = WavFile.Load(path); }
        catch (Exception ex) { Log(p.Log, $"読めませんでした：{ex.Message}"); return; }
        int size = set.SlotSizeOf(slot);
        long bytes = PcmConverter.EstimateBytes(wav.Length, wav.SampleRate, 0, set.RateNo);
        if (bytes > size)
        {
            Log(p.Log, string.Format(CultureInfo.InvariantCulture, "{0} は長すぎるので登録できません（{1:0.00}秒。上限は約{2:0.00}秒）",
                Path.GetFileName(path), wav.Seconds, MaxSeconds(size, set.RateNo)));
            return;
        }
        void Do()
        {
            // 差し替えでも、そのスロットのノート番号はそのまま
            set.Slots[slot] = new PcmSlot { Name = PcmSet.NameFromFile(path, slot), WavPath = path, Note = set.Slots[slot]?.Note };
            Log(p.Log, string.Format(CultureInfo.InvariantCulture, "@{0:D2} に {1} を登録しました（{2:0.00}秒）", slot, Path.GetFileName(path), wav.Seconds));
            TryConvert(p, slot);
            pcmDirty = true;
            if (editPane == p && editSlot == slot) OpenEdit(p, slot);
        }
        if (set.Slots[slot] is { } old) Confirm($"@{slot:D2} {old.Name} を差し替えますか？", Do);
        else Do();
    }

    void TryConvert(Pane p, int slot)
    {
        try { Converted(p, slot); }
        catch (Exception ex) { Log(p.Log, $"@{slot:D2}：{ex.Message}"); }
    }

    void Play(Pane p, int slot)
    {
        try { Busy(() => PcmPreview.Play(Converted(p, slot).Data, p.Set!.RateNo)); }
        catch (FileNotFoundException) { Log(p.Log, $"{p.Set!.Slots[slot]!.WavPath} が見つかりませんでした"); }
        catch (Exception ex) { Log(p.Log, $"@{slot:D2}：{ex.Message}"); }
    }

    void DeleteSlot(Pane p, int slot)
    {
        if (p.Set?.Slots[slot] is not { } old) return;
        var set = p.Set;
        Confirm($"@{slot:D2} {old.Name} を削除しますか？（X1 には影響しません）", () =>
        {
            set.Slots[slot] = null;
            p.Cache.Remove(slot);
            Log(p.Log, $"@{slot:D2} を削除しました");
            pcmDirty = true;
            if (editPane == p && editSlot == slot) CloseEdit();
        });
    }

    // ───────── 転送 ─────────

    /// <summary>スロットの [ 転送 ]：その1スロットだけ送る（X1 のほかのスロットは消さない）</summary>
    async Task SendSlots(Pane p, List<int> slots)
    {
        if (p.Set is null || slots.Count == 0 || sending) return;
        if (string.IsNullOrEmpty(settings.ComPort)) { Log(p.Log, "COM ポートを選んでください"); return; }
        if (!CheckX1Name("送信できません")) return;
        if (SameNotesError(p, "送信できません")) return;
        await Sending(p, async token =>
        {
            // 先に X1でのファイル名を送る（X1 が U で .P21 に保存するときの名前）
            if (!await SendAsync(X21Packet.Build(X21Packet.TypePcmName, X21Packet.PcmNameBody(x1Name)), p.Log, token)) return;
            await SendPaneSlots(p, slots, token);
        });
    }

    /// <summary>
    /// [ 一括転送 ]：X1 の PCM1・PCM2 を PC と同じにする。X1でのファイル名を送り、
    /// X1 の PCM の登録をすべて消してから（種類7）、PC で登録している PCM1・PCM2 のスロットを全部送る
    /// </summary>
    async Task SendAll()
    {
        if (sending) return;
        if (string.IsNullOrEmpty(settings.ComPort)) { Log(pane1.Log, "COM ポートを選んでください"); return; }
        if (!CheckX1Name("送信できません")) return;
        if (SameNotesError(pane1, "送信できません") || SameNotesError(pane2, "送信できません")) return;
        await Sending(pane1, async token =>
        {
            if (!await SendAsync(X21Packet.Build(X21Packet.TypePcmName, X21Packet.PcmNameBody(x1Name)), pane1.Log, token)) return;
            await Task.Delay(GapBetweenPacketsMs, token);
            if (!await SendAsync(X21Packet.Build(X21Packet.TypePcmClear, []), pane1.Log, token)) return;
            Log(pane1.Log, "X1 の PCM1・PCM2 の登録を消しました");
            foreach (var p in new[] { pane1, pane2 })
            {
                var set = p.Set!;
                if (!await SendPaneSlots(p, Enumerable.Range(0, set.MaxCount).Where(i => set.Slots[i] is not null).ToList(), token)) return;
            }
        });
    }

    /// <summary>送っている間の印と、やめたときの後始末</summary>
    async Task Sending(Pane p, Func<CancellationToken, Task> body)
    {
        sending = true;
        cancel = new CancellationTokenSource();
        Render();
        try { await body(cancel.Token); }
        catch (OperationCanceledException) { Log(p.Log, "送信をやめました"); }
        finally
        {
            sending = false;
            cancel.Dispose();
            cancel = null;
            Render();
        }
    }

    /// <summary>その欄のスロットを1つずつ送る（PCM2 は置き場所の表を付ける）。送れなければ false</summary>
    async Task<bool> SendPaneSlots(Pane p, List<int> slots, CancellationToken token)
    {
        var set = p.Set!;
        foreach (int slot in slots)
        {
            var s = set.Slots[slot];
            if (s is null) continue;
            if (!pcmReadOnly && !File.Exists(s.WavPath)) { Log(p.Log, $"{s.WavPath} が見つかりませんでした（@{slot:D2} は送りません）"); continue; }
            var r = Converted(p, slot);
            byte[] pkt = set.IsPcm2
                ? X21Packet.Build(X21Packet.TypePcm2Slot, X21Packet.Pcm2SlotBody(set.RateNo, set.SlotSizes.Select(b => b / 1024).ToArray(), slot, SlotNote(s, slot), r.Data))
                : X21Packet.Build(X21Packet.TypePcmSlot, X21Packet.PcmSlotBody(set.RateNo, set.MaxCount, slot, SlotNote(s, slot), r.Data));
            Log(p.Log, string.Format(CultureInfo.InvariantCulture, "@{0:D2} {1} を送信中（{2} バイト、約{3:0.0}秒）", slot, s.Name, pkt.Length, SerialSender.EstimateSeconds(pkt.Length, settings.Baud)));
            await Task.Delay(GapBetweenPacketsMs, token);
            if (!await SendAsync(pkt, p.Log, token)) return false;
            Log(p.Log, $"@{slot:D2} 転送完了");
        }
        return true;
    }
}
