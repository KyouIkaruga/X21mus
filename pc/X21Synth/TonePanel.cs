using System.Runtime.InteropServices;
using X21mus.Core.Midi;

namespace X21Synth;

/// <summary>
/// 音色の編集（窓の右）。上が編集する側、下がファイルの値（閲覧専用）。
/// 変えるとすぐ SynthCore に渡す。変えた音色は ToneDocument が音色ごとに覚える
/// </summary>
sealed class TonePanel : UserControl, IMessageFilter
{
    static readonly (string Name, int Min, int Max)[] MiscCols = [("PAN", 0, 3), ("ALG", 0, 7), ("FB", 0, 7), ("OP", 0, 15), ("TRPS", -64, 63)];

    readonly SynthCore core;
    readonly Action<string> log;
    ToneDocument? doc;
    ToneKey? current;
    readonly int?[] lastNo = new int?[2];   // FM・SSG で最後に選んだ番号
    bool filling;
    int wheel;

    readonly RadioButton fmRadio = new() { Text = "FM（@）", AutoSize = true, Checked = true, Anchor = AnchorStyles.Left };
    readonly RadioButton ssgRadio = new() { Text = "SSG（@S）", AutoSize = true, Anchor = AnchorStyles.Left };
    readonly ComboBox tones = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 250, MaxDropDownItems = 24, Anchor = AnchorStyles.Left };
    readonly Label users = new() { AutoSize = true };
    readonly Label changedText = new() { AutoSize = true, Margin = new Padding(3, 12, 3, 4) };
    readonly Button revert = NewButton("書き戻し（ファイルの値に戻す）");
    readonly Button copy = NewButton("別の番号に写す");
    readonly Button save = NewButton("上書き保存");
    readonly Button saveAs = NewButton("名前を付けて保存");

    // FM：OP1〜OP4 の10列、PAN の行、名前
    readonly NumberBox[][] op = Enumerable.Range(0, 4).Select(_ => ToneFile.OpCols.Select(c => new NumberBox(0, c.Max)).ToArray()).ToArray();
    readonly NumberBox[] misc = MiscCols.Select(c => new NumberBox(c.Min, c.Max)).ToArray();
    readonly NameBox fmName = new();
    readonly Label[][] opFile = Enumerable.Range(0, 4).Select(_ => ToneFile.OpCols.Select(_ => FileLabel(ContentAlignment.MiddleRight)).ToArray()).ToArray();
    readonly Label[] miscFile = MiscCols.Select(_ => FileLabel(ContentAlignment.MiddleRight)).ToArray();
    readonly Label fmNameFile = FileLabel(ContentAlignment.MiddleLeft);
    readonly TableLayoutPanel[] fmTables;

    // SSG
    readonly LevelsBox env = new(), rel = new();
    readonly NumberBox spd = new(1, 255);
    readonly NameBox ssgName = new();
    readonly Label[] ssgFile = Enumerable.Range(0, 4).Select(_ => FileLabel(ContentAlignment.MiddleLeft)).ToArray();
    readonly TableLayoutPanel[] ssgTables;

    readonly System.Windows.Forms.Timer usersTimer = new() { Interval = 200 };

    /// <summary>保存したとき（窓のファイル名の表示を直す）</summary>
    public event Action? Saved;

    public TonePanel(SynthCore core, Action<string> log)
    {
        this.core = core;
        this.log = log;
        Font = SystemFonts.MessageBoxFont!;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        cellW = TextRenderer.MeasureText("TRPS", Font).Width + 10;
        headW = TextRenderer.MeasureText("名前", Font).Width + 8;
        using (var b = new TextBox { Font = Font }) cellH = b.PreferredHeight + 4;
        headH = Font.Height + 6;
        users.MaximumSize = changedText.MaximumSize = new Size(headW + cellW * 10, 0);

        fmTables = [FmTable(op, misc, fmName), FmTable(opFile, miscFile, fmNameFile)];
        ssgTables = [SsgTable([env, spd, rel, ssgName]), SsgTable(ssgFile)];

        var root = new TableLayoutPanel { ColumnCount = 1, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink };
        root.Controls.Add(MainForm.Row(Head("音色"), fmRadio, ssgRadio, tones));
        root.Controls.Add(users);
        root.Controls.Add(Title("編集"));
        root.Controls.Add(Both(fmTables[0], ssgTables[0]));
        root.Controls.Add(MainForm.Row(revert, copy));
        root.Controls.Add(Title("編集前の元の値"));
        root.Controls.Add(Both(fmTables[1], ssgTables[1]));
        root.Controls.Add(changedText);
        root.Controls.Add(MainForm.Row(save, saveAs));
        Controls.Add(root);

        foreach (var b in FmBoxes()) Hook(b, EditFm);
        foreach (var b in SsgBoxes()) Hook(b, EditSsg);
        fmRadio.CheckedChanged += (_, _) => { if (!filling) FillList(); };
        tones.SelectedIndexChanged += (_, _) => { if (!filling) SelectTone(((Item)tones.SelectedItem!).Key); };
        revert.Click += (_, _) => Revert();
        copy.Click += (_, _) => CopyTone();
        save.Click += (_, _) => Save();
        saveAs.Click += (_, _) => SaveAs();
        usersTimer.Tick += (_, _) => ShowUsers();
        usersTimer.Start();
        Application.AddMessageFilter(this);
        SetDocument(null);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            Application.RemoveMessageFilter(this);
            usersTimer.Dispose();
        }
        base.Dispose(disposing);
    }

    // ---- 画面の組み立て ----

    // 欄の大きさ（文字の大きさから決める。画面の倍率が変わってもそろうように）
    readonly int cellW, cellH, headH, headW;

    static Button NewButton(string text) => new() { Text = text, AutoSize = true, Enabled = false };

    static Label FileLabel(ContentAlignment a) => new() { Text = "―", TextAlign = a, BorderStyle = BorderStyle.FixedSingle, BackColor = SystemColors.Control };

    static Label Head(string text) => new() { Text = text, AutoSize = true, Anchor = AnchorStyles.None, Margin = new Padding(1) };

    static Label Title(string text) => new() { Text = text, AutoSize = true, Font = new Font(SystemFonts.MessageBoxFont!, FontStyle.Bold), Margin = new Padding(3, 12, 3, 2) };

    /// <summary>FM と SSG を同じ場所に置く。切り替えても下がずれないよう、大きいほう（FM）の高さを取る</summary>
    TableLayoutPanel Both(Control fm, Control ssg)
    {
        var t = new TableLayoutPanel { ColumnCount = 1, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, MinimumSize = new Size(0, headH * 2 + cellH * 6) };
        t.Controls.Add(fm);
        t.Controls.Add(ssg);
        return t;
    }

    TableLayoutPanel NewTable(int[] heights)
    {
        var t = new TableLayoutPanel { ColumnCount = 11, RowCount = heights.Length, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Margin = new Padding(0) };
        t.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, headW));
        for (int c = 0; c < 10; c++) t.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, cellW));
        foreach (int h in heights) t.RowStyles.Add(new RowStyle(SizeType.Absolute, h));
        return t;
    }

    TableLayoutPanel FmTable(Control[][] ops, Control[] misc, Control name)
    {
        var t = NewTable([headH, cellH, cellH, cellH, cellH, headH, cellH, cellH]);
        for (int c = 0; c < 10; c++) t.Controls.Add(Head(ToneFile.OpCols[c].Name), c + 1, 0);
        for (int k = 0; k < 4; k++)
        {
            t.Controls.Add(Head($"OP{k + 1}"), 0, k + 1);
            for (int c = 0; c < 10; c++) Cell(t, ops[k][c], c + 1, k + 1);
        }
        for (int c = 0; c < 5; c++)
        {
            t.Controls.Add(Head(MiscCols[c].Name), c + 1, 5);
            Cell(t, misc[c], c + 1, 6);
        }
        t.Controls.Add(Head("名前"), 0, 7);
        Cell(t, name, 1, 7);
        t.SetColumnSpan(name, 10);
        return t;
    }

    TableLayoutPanel SsgTable(Control[] cells)
    {
        string[] names = ["ENV", "SPD", "REL", "名前"];
        var t = NewTable([cellH, cellH, cellH, cellH]);
        for (int r = 0; r < 4; r++)
        {
            t.Controls.Add(Head(names[r]), 0, r);
            Cell(t, cells[r], 1, r);
            if (r != 1) t.SetColumnSpan(cells[r], 10);
            else if (cells[r] is Label l) l.TextAlign = ContentAlignment.MiddleRight;
        }
        return t;
    }

    static void Cell(TableLayoutPanel t, Control c, int col, int row)
    {
        // 文字の欄は高さが決まっているので、マスの上下の真ん中に置く
        if (c is TextBox) c.Anchor = AnchorStyles.Left | AnchorStyles.Right;
        else c.Dock = DockStyle.Fill;
        c.Margin = new Padding(1);
        t.Controls.Add(c, col, row);
    }

    IEnumerable<EditBox> FmBoxes() => op.SelectMany(x => x).Concat<EditBox>(misc).Append(fmName);
    IEnumerable<EditBox> SsgBoxes() => [env, spd, rel, ssgName];
    IEnumerable<Label> FmLabels() => opFile.SelectMany(x => x).Concat(miscFile).Append(fmNameFile);

    void Hook(EditBox b, Action edit)
    {
        b.Edited += edit;
        b.MoveRequested += MoveFocus;
    }

    // ---- 欄の移動（見た目の上下左右）----

    void MoveFocus(EditBox from, int dx, int dy)
    {
        EditBox[][] rows = fmRadio.Checked ? [.. op, misc, [fmName]] : [[env], [spd], [rel], [ssgName]];
        int r = Array.FindIndex(rows, x => x.Contains(from));
        int c = Array.IndexOf(rows[r], from);
        if (dx != 0)
        {
            if (c + dx >= 0 && c + dx < rows[r].Length) rows[r][c + dx].Focus();
        }
        else if (r + dy >= 0 && r + dy < rows.Length)
        {
            rows[r + dy].MinBy(b => Math.Abs(b.Left - from.Left))!.Focus();
        }
    }

    // ---- マウスのホイール（カーソルのある数字の欄。なければ、マウスを乗せた数字の欄）----

    [DllImport("user32.dll")]
    static extern IntPtr WindowFromPoint(Point p);

    public bool PreFilterMessage(ref Message m)
    {
        if (m.Msg != 0x020A) return false;      // WM_MOUSEWHEEL
        if (FindForm() is not { CanFocus: true }) return false;
        var b = FmBoxes().Concat(SsgBoxes()).OfType<NumberBox>().FirstOrDefault(x => x.Focused) ?? FromHandle(WindowFromPoint(MousePosition)) as NumberBox;
        if (b is null || !Contains(b) || !b.Enabled) return false;
        wheel += (short)((long)m.WParam >> 16);
        int n = wheel / 120;
        wheel -= n * 120;
        if (n != 0) b.Step(n * ((ModifierKeys & Keys.Shift) != 0 ? 10 : 1));
        return true;
    }

    // ---- 音色を選ぶ ----

    sealed record Item(ToneKey Key, string Text)
    {
        public override string ToString() => Text;
    }

    string ItemText(ToneKey k)
    {
        string name = k.IsSsg ? doc!.Tones.Ssg[k.No].Name : doc!.Tones.Fm[k.No].Name;
        string mark = !doc.IsChanged(k) ? "" : doc.IsAdded(k) ? "　＊追加" : "　＊変更";
        return $"{k.No}  {name}{mark}";
    }

    /// <summary>開いた音色ファイルを編集の相手にする</summary>
    public void SetDocument(ToneDocument? d)
    {
        doc = d;
        lastNo[0] = lastNo[1] = null;
        if (d is not null && d.Tones.Fm.Count == 0 && d.Tones.Ssg.Count > 0)
        {
            filling = true;
            ssgRadio.Checked = true;
            filling = false;
        }
        FillList();
    }

    void FillList()
    {
        bool ssg = ssgRadio.Checked;
        var keys = doc?.Keys(ssg) ?? [];
        filling = true;
        tones.BeginUpdate();
        tones.Items.Clear();
        foreach (var k in keys) tones.Items.Add(new Item(k, ItemText(k)));
        int at = keys.FindIndex(k => k.No == lastNo[ssg ? 1 : 0]);
        if (at < 0) at = keys.Count > 0 ? 0 : -1;
        tones.SelectedIndex = at;
        tones.EndUpdate();
        filling = false;
        foreach (var t in fmTables) t.Visible = !ssg;
        foreach (var t in ssgTables) t.Visible = ssg;
        SelectTone(at < 0 ? null : keys[at]);
    }

    void SelectTone(ToneKey? k)
    {
        current = k;
        if (k is { } key) lastNo[key.IsSsg ? 1 : 0] = key.No;
        Fill();
    }

    /// <summary>選んでいる音色を、2つの側の欄に入れる</summary>
    void Fill()
    {
        bool on = doc is not null && current is not null;
        foreach (var b in FmBoxes().Concat(SsgBoxes())) b.Enabled = on;
        copy.Enabled = on;
        tones.Enabled = saveAs.Enabled = doc is not null;
        if (doc is null || current is not { } k)
        {
            foreach (var b in FmBoxes().Concat(SsgBoxes())) b.SetGood("");
            SetLabels(FmLabels().Concat(ssgFile), null);
        }
        else if (k.IsSsg)
        {
            SetBoxes(SsgBoxes(), SsgValues(doc.Tones.Ssg[k.No])!);
            SetLabels(ssgFile, SsgValues(doc.FileTones.Ssg.GetValueOrDefault(k.No)));
        }
        else
        {
            SetBoxes(FmBoxes(), FmValues(doc.Tones.Fm[k.No])!);
            SetLabels(FmLabels(), FmValues(doc.FileTones.Fm.GetValueOrDefault(k.No)));
        }
        ShowState();
    }

    static void SetBoxes(IEnumerable<EditBox> boxes, string[] v)
    {
        foreach (var (b, s) in boxes.Zip(v)) b.SetGood(s);
    }

    static void SetLabels(IEnumerable<Label> labels, string[]? v)
    {
        int i = 0;
        foreach (var l in labels) l.Text = v is null ? "―" : v[i++];
    }

    /// <summary>欄の順の値</summary>
    static string[]? FmValues(FmTone? t) => t is null ? null :
        [.. t.Ops.SelectMany(o => new[] { o.Ar, o.Dr, o.Sr, o.Rr, o.Sl, o.Tl, o.Ks, o.Mul, o.Dt1, o.Dt2 }).Concat([t.Pan, t.Alg, t.Fb, t.OpMask, t.Trps]).Select(x => x.ToString()), t.Name];

    static string[]? SsgValues(SsgTone? t) => t is null ? null : [ToneFile.LevelsText(t.Env), t.Spd.ToString(), ToneFile.LevelsText(t.Rel), t.Name];

    /// <summary>変えた所の色、印、ボタン</summary>
    void ShowState()
    {
        if (doc is not null && current is { } k)
        {
            var file = k.IsSsg ? SsgValues(doc.FileTones.Ssg.GetValueOrDefault(k.No)) : FmValues(doc.FileTones.Fm.GetValueOrDefault(k.No));
            int i = 0;
            foreach (var b in k.IsSsg ? SsgBoxes() : FmBoxes())
            {
                b.ForeColor = file is null || file[i] != b.Good ? EditBox.ChangedFore : SystemColors.WindowText;
                i++;
            }
            int at = tones.SelectedIndex;
            if (at >= 0 && ((Item)tones.Items[at]!).Text != ItemText(k))
            {
                filling = true;
                tones.Items[at] = new Item(k, ItemText(k));
                tones.SelectedIndex = at;
                filling = false;
            }
        }
        var changed = doc?.ChangedKeys() ?? [];
        changedText.Text = "変えた音色：" + (changed.Count == 0 ? "なし" : string.Join("・", changed));
        changedText.ForeColor = changed.Count == 0 ? SystemColors.ControlText : EditBox.ChangedFore;
        save.Enabled = changed.Count > 0;
        revert.Enabled = doc is not null && current is { } c && doc.IsChanged(c);
        ShowUsers();
    }

    void ShowUsers()
    {
        string s = "";
        if (doc is not null && current is { } k)
        {
            var u = core.ToneUsers(k);
            s = "この音色を使っている ch：" + (u.Count == 0 ? "なし" : string.Join("・", u));
        }
        if (users.Text != s) users.Text = s;
    }

    // ---- 編集 ----

    void EditFm()
    {
        if (doc is null || current is not { IsSsg: false } k) return;
        var ops = op.Select(b => new FmOperator(b[0].Value, b[1].Value, b[2].Value, b[3].Value, b[4].Value, b[5].Value, b[6].Value, b[7].Value, b[8].Value, b[9].Value)).ToArray();
        doc.Tones.Fm[k.No] = new FmTone(k.No, ops, misc[0].Value, misc[1].Value, misc[2].Value, misc[3].Value, misc[4].Value, fmName.Good);
        core.SetTone(k, doc.Tones);
        ShowState();
    }

    void EditSsg()
    {
        if (doc is null || current is not { IsSsg: true } k) return;
        doc.Tones.Ssg[k.No] = new SsgTone(k.No, env.Value, spd.Value, rel.Value, ssgName.Good);
        core.SetTone(k, doc.Tones);
        ShowState();
    }

    void Revert()
    {
        if (doc is null || current is not { } k) return;
        if (doc.IsAdded(k))
        {
            var u = core.ToneUsers(k);
            if (u.Count > 0)
            {
                log($"{k} は使っている ch（{string.Join("・", u)}）があるので、書き戻せません（書き戻すと音色がなくなります）");
                return;
            }
            if (k.IsSsg) doc.Tones.Ssg.Remove(k.No);
            else doc.Tones.Fm.Remove(k.No);
            core.SetTone(k, doc.Tones);
            FillList();
            log($"増やした {k} をなくしました");
            return;
        }
        if (k.IsSsg) doc.Tones.Ssg[k.No] = doc.FileTones.Ssg[k.No];
        else doc.Tones.Fm[k.No] = doc.FileTones.Fm[k.No];
        core.SetTone(k, doc.Tones);
        Fill();
        log($"{k} をファイルの値に戻しました");
    }

    void CopyTone()
    {
        if (doc is null || current is not { } k) return;
        using var dlg = new CopyDialog(doc, k);
        if (dlg.ShowDialog(FindForm()) != DialogResult.OK) return;
        var to = new ToneKey(k.IsSsg, dlg.Number);
        if (k.IsSsg) doc.Tones.Ssg[to.No] = doc.Tones.Ssg[k.No] with { Number = to.No };
        else doc.Tones.Fm[to.No] = doc.Tones.Fm[k.No] with { Number = to.No };
        core.SetTone(to, doc.Tones);
        FillList();
        log($"{k} を {to} に写しました");
    }

    // ---- 保存 ----

    /// <summary>上書き保存。保存できたら true</summary>
    public bool Save() => Write(null);

    void SaveAs()
    {
        if (doc is null) return;
        string dir = Path.GetDirectoryName(doc.Path)!;
        using var dlg = new SaveFileDialog
        {
            Filter = "音色ファイル (*.txt)|*.txt",
            Title = "名前を付けて保存（今と同じフォルダ）",
            InitialDirectory = dir,
            FileName = Path.GetFileName(doc.Path),
        };
        if (dlg.ShowDialog(FindForm()) != DialogResult.OK) return;
        string path = Path.GetFullPath(dlg.FileName);
        if (!string.Equals(Path.GetDirectoryName(path), dir, StringComparison.OrdinalIgnoreCase))
        {
            log($"同じフォルダ（{dir}）にだけ保存できます。保存しませんでした");
            return;
        }
        Write(path);
    }

    bool Write(string? path)
    {
        if (doc is null) return false;
        try { doc.Save(path); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidDataException or ArgumentException)
        {
            log($"保存できませんでした：{ToneDocument.SaveError(ex)}");
            return false;
        }
        log($"{Path.GetFileName(doc.Path)} に保存しました");
        if (!doc.IsHeld) log("ほかのソフトがこのファイルを使っているので、書き込みを止められていません");
        FillList();
        Saved?.Invoke();
        return true;
    }
}

/// <summary>写す先の番号を聞く窓</summary>
sealed class CopyDialog : Form
{
    readonly NumericUpDown no = new() { Minimum = 1, Maximum = 128, Width = 70, ImeMode = ImeMode.Disable };

    public int Number => (int)no.Value;

    public CopyDialog(ToneDocument doc, ToneKey from)
    {
        Text = $"{from} を別の番号に写す";
        Font = SystemFonts.MessageBoxFont!;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = MinimizeBox = false;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.CenterParent;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;

        string? NameAt(int n) => from.IsSsg ? doc.Tones.Ssg.GetValueOrDefault(n)?.Name : doc.Tones.Fm.GetValueOrDefault(n)?.Name;
        var what = new Label { AutoSize = true, Anchor = AnchorStyles.Left, MinimumSize = new Size(220, 0) };
        var ok = new Button { Text = "写す", AutoSize = true };
        var cancel = new Button { Text = "取りやめ", AutoSize = true, DialogResult = DialogResult.Cancel };
        void ShowTarget()
        {
            what.Text = NameAt(Number) is { } n ? $"今の音色：{n}" : "まだ無い番号（音色が増えます）";
            ok.Enabled = Number != from.No;
        }
        no.ValueChanged += (_, _) => ShowTarget();
        int free = Enumerable.Range(1, 128).FirstOrDefault(n => NameAt(n) is null);
        no.Value = free > 0 ? free : from.No;
        ShowTarget();
        ok.Click += (_, _) =>
        {
            if (NameAt(Number) is { } n && MessageBox.Show(this, $"{new ToneKey(from.IsSsg, Number)}（{n}）に上書きします。よいですか？", Text, MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK) return;
            DialogResult = DialogResult.OK;
        };
        var t = new TableLayoutPanel { ColumnCount = 1, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Padding = new Padding(12) };
        t.Controls.Add(MainForm.Row(new Label { Text = $"写す先　{(from.IsSsg ? "@S" : "@")}", AutoSize = true, Anchor = AnchorStyles.Left }, no, what));
        t.Controls.Add(MainForm.Row(ok, cancel));
        Controls.Add(t);
        AcceptButton = ok;
        CancelButton = cancel;
    }
}
