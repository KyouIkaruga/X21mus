using NAudio.CoreAudioApi;
using NAudio.Midi;
using NAudio.Wave;
using X21mus.Core.Midi;
using X21mus.Core.Pcm;

namespace X21Synth;

/// <summary>X21Synth の窓（画面の案）</summary>
sealed class MainForm : Form
{
    public const string AppTitle = "X21Synth";
    const string None = "なし";
    const int MaxLogLines = 3000;

    readonly AppSettings settings = AppSettings.Load();
    readonly SynthCore core;
    readonly WasapiOut output;

    readonly Label toneName = new() { AutoSize = true, Text = "", Anchor = AnchorStyles.Left };
    readonly Label pcmName = new() { AutoSize = true, Text = "", Anchor = AnchorStyles.Left };
    readonly ComboBox[] inputs = [NewCombo(), NewCombo()];
    readonly MidiIn?[] midiIn = new MidiIn?[2];
    readonly Label status = new() { AutoSize = true, Text = "", Font = new Font(SystemFonts.MessageBoxFont!.FontFamily, 11f, FontStyle.Bold) };
    readonly Button resume = new() { Text = "再開", AutoSize = true, Enabled = false };
    // 全部の音を止める（パニックボタン。[ 再開 ] と同じく全部の ch を最初の状態に戻す。いつでも押せる）
    readonly Button panic = new() { Text = "全部の音を止める", AutoSize = true };
    // エラーの行だけ赤くするので RichTextBox
    readonly RichTextBox log = new() { ReadOnly = true, ScrollBars = RichTextBoxScrollBars.ForcedVertical, Dock = DockStyle.Fill, WordWrap = true, DetectUrls = false, LanguageOption = RichTextBoxLanguageOptions.UIFonts, BackColor = SystemColors.Window };
    int logLines;
    readonly CheckBox logMidi = new() { Text = "届いた MIDI をログに出す", AutoSize = true };

    // 音量。0〜200%、初めは 100%
    static readonly string[] VolumeNames = ["OPM1", "OPM2", "SSG", "PCM"];
    const int VolumeMax = 200;
    readonly TrackBar[] volume = VolumeNames.Select(_ => new TrackBar { Minimum = 0, Maximum = VolumeMax, TickFrequency = 25, SmallChange = 1, LargeChange = 10, Width = 260, AutoSize = false, Height = 30 }).ToArray();
    readonly Label[] volumeText = VolumeNames.Select(_ => new Label { AutoSize = true, Anchor = AnchorStyles.Left }).ToArray();

    // CC113 の目安。鳴らしている間、0.25秒ごとに出し直す
    readonly Label pcmStats = new() { AutoSize = true, Margin = new Padding(0, 4, 0, 0) };
    readonly System.Windows.Forms.Timer statsTimer = new() { Interval = 250 };

    // 開いている音色ファイルと .P21（前は .X21S を1つ開いていた）。.P21 は保存されたら読み直す
    ToneDocument? doc;
    string? pcmPath;
    readonly TonePanel tonePanel;
    FileSystemWatcher? watcher;
    readonly System.Windows.Forms.Timer reloadTimer = new() { Interval = 300 };
    int reloadTries;
    bool updatingInputs;

    static ComboBox NewCombo() => new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 280 };

    public MainForm()
    {
        Text = AppTitle;
        Font = SystemFonts.MessageBoxFont!;
        StartPosition = FormStartPosition.CenterScreen;

        var openTones = new Button { Text = "音色を開く", AutoSize = true };
        openTones.Click += (_, _) => OpenTonesDialog();
        var openPcm = new Button { Text = "PCMを開く", AutoSize = true };
        openPcm.Click += (_, _) => OpenPcmDialog();
        resume.Click += (_, _) => Resume();
        panic.Click += (_, _) =>
        {
            Resume();
            Log("全部の音を止め、全部の ch を最初の状態に戻しました");
        };

        var table = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, Padding = new Padding(10) };
        table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        table.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        table.RowStyles.Add(new RowStyle(SizeType.AutoSize));

        table.Controls.Add(Row(openTones, toneName));
        table.Controls.Add(Row(openPcm, pcmName));
        table.Controls.Add(Row(new Label { Text = "1つ目のポート", AutoSize = true, Width = 110, Anchor = AnchorStyles.Left }, inputs[0]));
        table.Controls.Add(Row(new Label { Text = "2つ目のポート", AutoSize = true, Width = 110, Anchor = AnchorStyles.Left }, inputs[1]));

        var volumes = new TableLayoutPanel { ColumnCount = 3, AutoSize = true, Margin = new Padding(0, 8, 0, 0) };
        for (int k = 0; k < VolumeNames.Length; k++)
        {
            int kk = k;
            volumes.Controls.Add(new Label { Text = VolumeNames[k], AutoSize = true, Width = 60, Anchor = AnchorStyles.Left }, 0, k);
            volumes.Controls.Add(volume[k], 1, k);
            volumes.Controls.Add(volumeText[k], 2, k);
            volume[k].Value = Math.Clamp(settings.Volume.Length > k ? settings.Volume[k] : 100, 0, VolumeMax);
            volume[k].ValueChanged += (_, _) => SetVolume(kk);
        }
        table.Controls.Add(volumes);
        table.Controls.Add(pcmStats);

        status.Margin = new Padding(0, 12, 0, 0);
        table.Controls.Add(status);

        // ボタン2つは「ログ」の行の右（前は状態の行の右にあり、強制停止の長い文と並ぶと幅が要った）
        var logRow = new TableLayoutPanel { ColumnCount = 3, AutoSize = true, Dock = DockStyle.Top, Margin = new Padding(0, 0, 0, 2) };
        logRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        logRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        logRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        logRow.Controls.Add(new Label { Text = "ログ", AutoSize = true, Anchor = AnchorStyles.Left | AnchorStyles.Bottom, Margin = new Padding(0, 0, 0, 4) }, 0, 0);
        logRow.Controls.Add(resume, 1, 0);
        logRow.Controls.Add(panic, 2, 0);
        table.Controls.Add(logRow);
        table.Controls.Add(log);
        table.Controls.Add(logMidi);

        for (int d = 0; d < 2; d++)
        {
            int dev = d;
            inputs[d].SelectedIndexChanged += (_, _) => { if (!updatingInputs) SelectInput(dev); };
        }

        // 音の出口：Windows の既定の出力
        int rate;
        using (var en = new MMDeviceEnumerator())
        using (var dev = en.GetDefaultAudioEndpoint(DataFlow.Render, Role.Multimedia))
            rate = dev.AudioClient.MixFormat.SampleRate;
        core = new SynthCore(rate);
        // 左は今までの窓、右は音色の編集
        tonePanel = new TonePanel(core, s => Log(s)) { Margin = new Padding(0, 10, 10, 10) };
        tonePanel.Saved += ShowTones;
        var split = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1 };
        split.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        split.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        split.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        split.Controls.Add(table, 0, 0);
        split.Controls.Add(tonePanel, 1, 0);
        Controls.Add(split);
        // 左の幅は、いちばん長い行に合わせる（前は 580 ドットに決めていて、Windows の拡大 175% で右端が切れ、100% では余った）。
        // 文の変わる行（状態・CC113 の目安）は、長くなったときの文で測る
        status.Text = StoppedText;
        pcmStats.Text = PcmStatsText(127, 127, 999999);
        int left = table.GetPreferredSize(Size.Empty).Width + table.Margin.Horizontal + tonePanel.Margin.Horizontal;
        status.Text = "";
        var right = tonePanel.PreferredSize;
        ClientSize = new Size(left + right.Width, Math.Max(680, right.Height + 20));
        MinimumSize = new Size(Width, 360);
        core.Muted += msgs => BeginInvoke(() => OnMuted(msgs));
        core.Warned += msgs => BeginInvoke(() => LogErrors(msgs));
        for (int k = 0; k < VolumeNames.Length; k++) SetVolume(k);
        output = new WasapiOut(AudioClientShareMode.Shared, true, 20);
        output.Init(new SynthProvider(core, rate).ToWaveProvider());
        output.Play();

        reloadTimer.Tick += (_, _) => ReloadChanged();
        statsTimer.Tick += (_, _) => ShowPcmStats();
        ShowPcmStats();
        statsTimer.Start();

        Load += (_, _) =>
        {
            FillInputs();
            foreach (var (p, open) in new (string?, Action<string>)[] { (settings.TonePath, OpenTones), (settings.PcmPath, OpenPcm) })
            {
                if (p is null) continue;
                if (File.Exists(p)) open(p);
                else Log($"{Path.GetFileName(p)} が見つかりませんでした");
            }
        };
        FormClosing += (_, e) => e.Cancel = !ConfirmUnsaved();
        FormClosed += (_, _) =>
        {
            settings.Save();
            doc?.Dispose();
            watcher?.Dispose();
            for (int d = 0; d < 2; d++) CloseInput(d);
            output.Stop();
            output.Dispose();
            core.Dispose();
        };
    }

    void ShowPcmStats()
    {
        var (safe, master, clipped) = core.PcmStats();
        pcmStats.Text = PcmStatsText(safe, master, clipped);
    }

    static string PcmStatsText(int? safe, int master, long clipped) =>
        $"CC113 の目安：割れない最大 {(safe is { } m ? m.ToString() : "―")}　今 {master}　頭が切れた {clipped} 回";

    void SetVolume(int k)
    {
        int v = volume[k].Value;
        core.Volume[k] = v / 100.0;
        volumeText[k].Text = $"{v}%";
        if (settings.Volume.Length != VolumeNames.Length) settings.Volume = [100, 100, 100, 100];
        settings.Volume[k] = v;
    }

    internal static FlowLayoutPanel Row(params Control[] cs)
    {
        var p = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 2, 0, 2) };
        foreach (var c in cs)
        {
            c.Margin = new Padding(0, 4, 8, 4);
            p.Controls.Add(c);
        }
        return p;
    }

    void Log(string s, bool error = false)
    {
        string text = $"{DateTime.Now:HH:mm:ss} {s}".Replace("\r", "");
        if (logLines > MaxLogLines)
        {
            // 古い行を消す（残す行の色はそのまま）
            string all = log.Text;
            int cut = 0;
            for (; logLines > MaxLogLines / 2; logLines--) cut = all.IndexOf('\n', cut) + 1;
            log.ReadOnly = false;       // 読み取り専用のままでは消せない
            log.Select(0, cut);
            log.SelectedText = "";
            log.ReadOnly = true;
        }
        log.Select(log.TextLength, 0);
        log.SelectionColor = error ? Color.Firebrick : SystemColors.WindowText;
        log.AppendText((log.TextLength > 0 ? "\n" : "") + text);
        logLines += text.Count(c => c == '\n') + 1;
        log.ScrollToCaret();
    }

    /// <summary>打ち込みのまちがい：ログに赤い文字で出し、Windows のエラー音を1回鳴らす</summary>
    void LogErrors(IEnumerable<string> msgs)
    {
        foreach (var m in msgs) Log(m, error: true);
        System.Media.SystemSounds.Hand.Play();
    }

    // ---- MIDI の入力 ----

    void FillInputs()
    {
        var names = new List<string> { None };
        for (int i = 0; i < MidiIn.NumberOfDevices; i++) names.Add(MidiIn.DeviceInfo(i).ProductName);
        updatingInputs = true;
        string?[] want = [settings.Input1, settings.Input2];
        for (int d = 0; d < 2; d++)
        {
            inputs[d].Items.Clear();
            inputs[d].Items.AddRange(names.ToArray());
            int idx = want[d] is { } n ? names.IndexOf(n) : 0;
            if (idx < 0)
            {
                Log($"{want[d]} が見つかりませんでした");
                idx = 0;
            }
            inputs[d].SelectedIndex = idx;
        }
        updatingInputs = false;
        for (int d = 0; d < 2; d++) SelectInput(d, remember: false);
    }

    void SelectInput(int dev, bool remember = true)
    {
        CloseInput(dev);
        string name = (string)inputs[dev].SelectedItem!;
        if (remember)
        {
            if (dev == 0) settings.Input1 = name == None ? null : name;
            else settings.Input2 = name == None ? null : name;
            settings.Save();
        }
        if (name == None) return;
        int id = inputs[dev].SelectedIndex - 1;
        try
        {
            var m = new MidiIn(id);
            m.MessageReceived += (_, e) => OnMidi(dev, e.RawMessage);
            m.Start();
            midiIn[dev] = m;
        }
        catch (Exception ex)
        {
            Log($"{name} を開けませんでした：{ex.Message}");
        }
    }

    void CloseInput(int dev)
    {
        if (midiIn[dev] is not { } m) return;
        try
        {
            m.Stop();
            m.Dispose();
        }
        catch (Exception)
        {
            // 閉じられなくても続ける
        }
        midiIn[dev] = null;
    }

    void OnMidi(int dev, int raw)
    {
        core.Receive(dev, raw);
        if (logMidi.Checked) BeginInvoke(() => Log(MidiText(dev, raw)));
    }

    /// <summary>届いた MIDI をログの文にする（例：1つ目 ch1 ノートオン 60 127）</summary>
    static string MidiText(int dev, int raw)
    {
        int st = raw & 0xFF, d1 = (raw >> 8) & 0x7F, d2 = (raw >> 16) & 0x7F, ch = (st & 0x0F) + 1;
        string head = $"{(dev == 0 ? "1つ目" : "2つ目")} ch{ch}";
        return (st & 0xF0) switch
        {
            0x90 when d2 > 0 => $"{head} ノートオン {d1} {d2}",
            0x90 or 0x80 => $"{head} ノートオフ {d1} {d2}",
            0xB0 => $"{head} CC{d1} {d2}",
            0xC0 => $"{head} プログラムチェンジ {d1 + 1}",
            0xE0 => $"{head} ピッチベンド {(d1 | (d2 << 7)) - 8192}",
            _ => $"{(dev == 0 ? "1つ目" : "2つ目")} {st:X2} {d1:X2} {d2:X2}",
        };
    }

    // ---- 音色ファイル ----

    void OpenTonesDialog()
    {
        using var dlg = new OpenFileDialog { Filter = "音色ファイル (*.txt)|*.txt|すべてのファイル (*.*)|*.*", Title = "音色ファイルを開く" };
        if (doc is not null) dlg.InitialDirectory = Path.GetDirectoryName(doc.Path);
        if (dlg.ShowDialog(this) == DialogResult.OK && ConfirmUnsaved()) OpenTones(dlg.FileName);
    }

    /// <summary>保存していない音色があれば聞く。続けてよければ true（保存した・保存しない・変更がない）</summary>
    bool ConfirmUnsaved()
    {
        var changed = doc?.ChangedKeys() ?? [];
        if (changed.Count == 0) return true;
        var save = new TaskDialogButton("上書き保存");
        var discard = new TaskDialogButton("保存しない");
        var cancel = new TaskDialogButton("取りやめ");
        var r = TaskDialog.ShowDialog(this, new TaskDialogPage
        {
            Caption = AppTitle,
            Heading = "保存していない音色があります",
            Text = string.Join("・", changed),
            Icon = TaskDialogIcon.Warning,
            Buttons = { save, discard, cancel },
            DefaultButton = save,
        });
        return r == save ? tonePanel.Save() : r == discard;
    }

    void OpenTones(string path)
    {
        ToneDocument next;
        try { next = ToneDocument.Open(path); }
        catch (Exception ex) when (ex is ToneFileException or InvalidDataException or IOException or UnauthorizedAccessException)
        {
            Log(ex is ToneFileException ? $"{Path.GetFileName(path)}：{ex.Message}" : ex.Message);
            return;
        }
        core.SetTones(next.Tones);
        doc?.Dispose();
        doc = next;
        tonePanel.SetDocument(doc);
        ShowTones();
        SetPlaying();
        Log($"{Path.GetFileName(path)} を開きました");
    }

    /// <summary>窓の音色ファイルの名前と、次に起動したら開くファイル</summary>
    void ShowTones()
    {
        toneName.Text = Path.GetFileName(doc!.Path);
        settings.TonePath = doc.Path;
        settings.Save();
    }

    // ---- PCM（.P21）----

    void OpenPcmDialog()
    {
        using var dlg = new OpenFileDialog { Filter = "X1 用の PCM (*.P21)|*.P21|すべてのファイル (*.*)|*.*", Title = "PCM を開く" };
        if (pcmPath is not null) dlg.InitialDirectory = Path.GetDirectoryName(pcmPath);
        if (dlg.ShowDialog(this) == DialogResult.OK) OpenPcm(dlg.FileName);
    }

    /// <summary>.P21 を読む。まちがいがあれば例外（文はログにそのまま出せる形）</summary>
    static P21File.Contents LoadPcm(string path)
    {
        try { return P21File.Parse(File.ReadAllBytes(path)); }
        catch (InvalidDataException ex) { throw new InvalidDataException($"{Path.GetFileName(path)}：{ex.Message}", ex); }
    }

    void OpenPcm(string path)
    {
        P21File.Contents c;
        try { c = LoadPcm(path); }
        catch (Exception ex) when (ex is InvalidDataException or IOException or UnauthorizedAccessException)
        {
            Log(ex.Message);
            return;
        }
        core.SetPcm(c.Pcm1, c.Pcm2);
        pcmPath = Path.GetFullPath(path);
        pcmName.Text = Path.GetFileName(pcmPath);
        settings.PcmPath = pcmPath;
        settings.Save();
        Watch();
        Log($"{Path.GetFileName(path)} を開きました");
    }

    // 読み直し（.P21 を保存したら、ch の状態を残したまま入れ替える）

    void Watch()
    {
        watcher?.Dispose();
        watcher = null;
        string dir = Path.GetDirectoryName(pcmPath)!;
        if (!Directory.Exists(dir)) return;
        watcher = new FileSystemWatcher(dir)
        {
            NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.Size,
            SynchronizingObject = this,
        };
        watcher.Changed += (_, e) => OnFileEvent(e.FullPath);
        watcher.Created += (_, e) => OnFileEvent(e.FullPath);
        watcher.Renamed += (_, e) => OnFileEvent(e.FullPath);
        watcher.EnableRaisingEvents = true;
    }

    void OnFileEvent(string path)
    {
        if (!string.Equals(Path.GetFullPath(path), pcmPath, StringComparison.OrdinalIgnoreCase)) return;
        reloadTries = 0;
        reloadTimer.Stop();
        reloadTimer.Start();   // 保存が続けて来ても、落ち着いてから1回だけ読む
    }

    void ReloadChanged()
    {
        reloadTimer.Stop();
        if (pcmPath is null) return;
        P21File.Contents c;
        try { c = LoadPcm(pcmPath); }
        catch (IOException) when (++reloadTries < 10)
        {
            reloadTimer.Start();   // 保存している途中で読めなかった。少し待ってもう一度
            return;
        }
        catch (Exception ex) when (ex is InvalidDataException or IOException or UnauthorizedAccessException)
        {
            Log(ex.Message);
            Log("前の中身のまま鳴らします");
            return;
        }
        core.SetPcm(c.Pcm1, c.Pcm2);
        Log($"{Path.GetFileName(pcmPath)} を読み直しました");
    }

    // ---- 演奏中・強制停止 ----

    const string StoppedText = "演奏・強制停止（データエラー）";

    void SetPlaying()
    {
        status.Text = "演奏中";
        status.ForeColor = SystemColors.ControlText;
        resume.Enabled = false;
    }

    void OnMuted(IReadOnlyList<string> msgs)
    {
        LogErrors([.. msgs, StoppedText + "。[ 再開 ] で戻ります"]);
        status.Text = StoppedText;
        status.ForeColor = Color.Firebrick;
        resume.Enabled = true;
    }

    void Resume()
    {
        core.Resume();
        SetPlaying();
    }
}

/// <summary>NAudio に渡す音の出どころ（ステレオ、32bit 浮動小数）</summary>
sealed class SynthProvider(SynthCore core, int rate) : ISampleProvider
{
    public WaveFormat WaveFormat { get; } = WaveFormat.CreateIeeeFloatWaveFormat(rate, 2);

    public int Read(float[] buffer, int offset, int count)
    {
        core.Render(buffer.AsSpan(offset, count));
        return count;
    }
}
