using System.IO.Ports;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using X21mus.Core.Convert;
using X21mus.Core.Midi;
using X21mus.Core.Pcm;
using X21mus.Core.Transfer;

namespace X21MAKER;

/// <summary>左の欄：X1 への送信の設定、曲データ（MIDI・音色・X1でのファイル名）、X21 ファイル、ログ、開発用のボタン</summary>
public sealed partial class ToolUi
{
    readonly LogArea leftLog = new();
    string[] ports = [];

    bool converting;
    /// <summary>X1 へ送っている間（送信はどれか1つずつ）</summary>
    bool sending;
    /// <summary>ソースのフォルダから動かしているときの x1 フォルダ（build.bat がある所）。配った版では null で、開発用のボタンを出さない</summary>
    readonly string? devX1Folder = FindX1Folder();

    ComboBox cbPort = null!, cbBaud = null!;
    Button bRefresh = null!, bBrowse = null!, bBrowseTone = null!, bConvert = null!, bSendLast = null!, bPickSend = null!, bProgram = null!, bHddFile = null!;
    TextBox tSong = null!, tTone = null!, tSongX1 = null!, tX21 = null!;
    Border[] songNameFrames = [];
    CheckBox cCompress = null!;

    void InitLeft() => LoadPorts();

    static string? FindX1Folder()
    {
        var d = new DirectoryInfo(AppContext.BaseDirectory);
        while (d is not null && !File.Exists(Path.Combine(d.FullName, "x1", "build.bat"))) d = d.Parent;
        return d is null ? null : Path.Combine(d.FullName, "x1");
    }

    void LoadPorts()
    {
        ports = SerialPort.GetPortNames().Order().ToArray();
        if (settings.ComPort is null || !ports.Contains(settings.ComPort))
        {
            settings.ComPort = ports.FirstOrDefault();
            saveSettings();
        }
    }

    void BuildLeft(Rect r)
    {
        double w = r.Width, y = r.Y;
        var send = Group(Root, "X1への送信設定", new Rect(r.X, y, w, U(100)));
        Lbl(send, Pad, U(28), "COM ポート");
        cbPort = Combo(send, U(104), U(28), U(104));
        OnPick(cbPort, () => { if (cbPort.SelectedIndex < ports.Length) { settings.ComPort = ports[cbPort.SelectedIndex]; saveSettings(); } });
        bRefresh = Btn(send, U(104) + U(104) + Gap, U(28), U(80), "更新", () => { LoadPorts(); Log(leftLog, ports.Length == 0 ? "COM ポートが見つかりません" : "COM ポート：" + string.Join("、", ports)); });
        Lbl(send, Pad, U(62), "速度(bps)");
        cbBaud = Combo(send, U(104), U(62), U(104));
        OnPick(cbBaud, () => { settings.Baud = SerialSender.Bauds[cbBaud.SelectedIndex]; saveSettings(); });
        y += U(100) + U(8);

        // 曲データ：MIDI [参照]、音色ファイル [参照]、X1でのファイル名、圧縮する、[X21に変換] [X21に変換してX1に送信]
        var song = Group(Root, "", new Rect(r.X, y, w, U(208)));
        HeaderHelp(song, "曲データ(X21ファイル)への変換", SongHelp);
        double lw = U(116), pathW = w - Pad * 2 - lw - U(64) - Gap;
        Lbl(song, Pad, U(28), "MIDI");
        tSong = ReadOnlyBox(song, Pad + lw, U(28), pathW);
        bBrowse = Btn(song, Pad + lw + pathW + Gap, U(28), U(64), "参照", BrowseMidi);
        Lbl(song, Pad, U(62), "音色ファイル");
        tTone = ReadOnlyBox(song, Pad + lw, U(62), pathW);
        bBrowseTone = Btn(song, Pad + lw + pathW + Gap, U(62), U(64), "参照", BrowseTone);
        Lbl(song, Pad, U(96), "X1でのファイル名");
        tSongX1 = new TextBox { Width = U(96), Height = RowH, MaxLength = 8, VerticalContentAlignment = VerticalAlignment.Center };
        Put(song, tSongX1, Pad + lw, U(96));
        PutHelp(song, Pad + lw + U(96) + Gap, U(96), X1NameHelp);
        tSongX1.TextChanged += (_, _) =>
        {
            if (rendering || tSongX1.Text == settings.X1Name) return;
            settings.X1Name = tSongX1.Text;
            saveSettings();
            Render();
        };
        cCompress = new CheckBox { Content = "圧縮する", Height = RowH, VerticalContentAlignment = VerticalAlignment.Center };
        cCompress.Click += (_, _) => { settings.Compress = cCompress.IsChecked == true; saveSettings(); };
        Put(song, cCompress, Pad, U(130));
        bConvert = Btn(song, Pad, U(166), U(128), "X21に変換", () => _ = ConvertAsync(false));
        bSendLast = Btn(song, Pad + U(128) + Gap, U(166), U(200), "X21に変換してX1に送信", () => _ = ConvertAsync(true));
        songNameFrames = [RedFrame(song, tSongX1), RedFrame(song, bConvert), RedFrame(song, bSendLast)];
        y += U(208) + U(8);

        var x21 = Group(Root, "曲データ(X21ファイル)をX1に送信する", new Rect(r.X, y, w, U(100)));
        tX21 = ReadOnlyBox(x21, Pad, U(28), w - Pad * 2);
        bPickSend = Btn(x21, Pad, U(62), U(176), "ファイルを選んで送信", () => _ = PickAndSendX21Async());
        y += U(100) + U(8);

        // 開発用のボタンは、ソースのフォルダから動かしているときだけ（配った版では出さない。ログがその分広がる）
        double devH = devX1Folder is null ? 0 : U(80);
        double logH = r.Bottom - y - (devH > 0 ? U(8) + devH : 0);
        var log = Group(Root, "ログ", new Rect(r.X, y, w, logH));
        LogBox(log, new Rect(Pad, U(28), w - Pad * 2, logH - U(28) - Pad), leftLog);
        y += logH + U(8);
        if (devX1Folder is not null)
        {
            var dev = Group(Root, "開発用（ソースのフォルダから動かしているときだけ）", new Rect(r.X, y, w, devH));
            bProgram = Btn(dev, Pad, U(30), U(184), "X1のプログラムを更新", () => _ = SendProgramAsync());
            bHddFile = Btn(dev, Pad + U(184) + Gap, U(30), U(184), "ファイルをX1のHDDに書く", () => _ = SendFileAsync());
        }
        else bProgram = bHddFile = null!;
    }

    // 説明の「？」の文
    const string SongHelp =
        "X21ファイルはX1で演奏するための独自フォーマットのファイルです。\n" +
        "MIDIファイルの作り方は特定のルールがあります。同梱の説明書で確認して下さい。\n" +
        "音色ファイルはテキストファイルで作成します。同梱のフォーマットを参考に作って下さい。\n" +
        "PCMトラックを使う場合は、あわせてPCMデータ(P21ファイル)が必要です。";
    const string X1NameHelp =
        "X1でFDやHDD等に保存する時のファイル名です。\n" +
        "半角英数記号8文字以内です。";

    /// <summary>パスを見せるだけの欄</summary>
    static TextBox ReadOnlyBox(Canvas p, double x, double y, double w)
    {
        var t = new TextBox { Width = w, Height = RowH, IsReadOnly = true, IsTabStop = false, VerticalContentAlignment = VerticalAlignment.Center };
        Put(p, t, x, y);
        return t;
    }

    void RenderLeft()
    {
        bool free = !Modal;
        SetItems(cbPort, ports.Length == 0 ? ["なし"] : ports, Math.Max(0, Array.IndexOf(ports, settings.ComPort)));
        cbPort.IsEnabled = ports.Length > 0 && !sending && free;
        bRefresh.IsEnabled = !sending && free;
        SetItems(cbBaud, SerialSender.Bauds.Select(b => b.ToString()).ToArray(), Math.Max(0, Array.IndexOf(SerialSender.Bauds, settings.Baud)));
        cbBaud.IsEnabled = !sending && free;

        tSong.Text = settings.MidiPath ?? "（選んでいません）";
        tTone.Text = settings.TonePath ?? "（選んでいません）";
        bBrowse.IsEnabled = !converting && free;
        bBrowseTone.IsEnabled = !converting && free;
        if (tSongX1.Text != settings.X1Name) tSongX1.Text = settings.X1Name;
        tSongX1.IsEnabled = !converting && free;
        tSongX1.Foreground = settings.X1Name.Length == 0 || P21File.IsValidX1Name(settings.X1Name) ? TextBrush : WarnBrush;
        cCompress.IsChecked = settings.Compress;
        cCompress.IsEnabled = !converting && free;
        // X1でのファイル名が空（か使えない名前）なら変換できない
        bool srcOk = !string.IsNullOrEmpty(settings.MidiPath) && !string.IsNullOrEmpty(settings.TonePath) && P21File.IsValidX1Name(settings.X1Name);
        foreach (var f in songNameFrames) Show(f, !P21File.IsValidX1Name(settings.X1Name));
        bConvert.IsEnabled = srcOk && !converting && free;
        bSendLast.IsEnabled = srcOk && !converting && !sending && free;

        tX21.Text = settings.X21Path ?? "（選んでいません）";
        bPickSend.IsEnabled = !sending && free;
        if (bProgram is not null)
        {
            bProgram.IsEnabled = !sending && !converting && free;
            bHddFile.IsEnabled = !sending && !converting && free;
        }
    }

    /// <summary>
    /// MIDI を選ぶ。前にその MIDI で変換したことがあれば、そのときの音色ファイルと X1でのファイル名を入れる。
    /// 初めての MIDI なら、音色ファイルは今のまま、X1でのファイル名は MIDI のファイル名が使えればその名前、使えなければ空
    /// </summary>
    void BrowseMidi()
    {
        var d = new OpenFileDialog { Filter = "MIDI (*.mid)|*.mid|すべてのファイル (*.*)|*.*" };
        if (settings.MidiPath is { } p && Path.GetDirectoryName(p) is { } dir && Directory.Exists(dir)) d.InitialDirectory = dir;
        if (d.ShowDialog(owner) != true) return;
        SelectMidi(d.FileName);
    }

    void SelectMidi(string path)
    {
        settings.MidiPath = Path.GetFullPath(path);
        if (settings.Songs.TryGetValue(settings.MidiPath, out var memo))
        {
            if (memo.Tone is not null) settings.TonePath = memo.Tone;
            settings.X1Name = memo.X1Name;
        }
        else
        {
            string name = Path.GetFileNameWithoutExtension(path);
            settings.X1Name = P21File.IsValidX1Name(name) ? name.ToUpperInvariant() : "";
        }
        saveSettings();
    }

    void BrowseTone()
    {
        var d = new OpenFileDialog { Filter = "音色ファイル (*.txt)|*.txt|すべてのファイル (*.*)|*.*" };
        string? dir = Path.GetDirectoryName(settings.TonePath ?? settings.MidiPath ?? "");
        if (!string.IsNullOrEmpty(dir) && Directory.Exists(dir)) d.InitialDirectory = dir;
        if (d.ShowDialog(owner) != true) return;
        settings.TonePath = d.FileName;
        saveSettings();
    }

    /// <summary>開発用：MIDI と音色ファイルを選んだ状態にする</summary>
    public void SelectSongForDevelopment(string midi, string? tone)
    {
        SelectMidi(midi);
        if (tone is not null) settings.TonePath = Path.GetFullPath(tone);
        saveSettings();
        Render();
    }

    /// <summary>[X21に変換]：.X21 を作る。send なら続けて X1 へ送る（[X21を変換して送信]。変換でエラーが出たら送らない）</summary>
    async Task ConvertAsync(bool send)
    {
        string? path = settings.MidiPath, tone = settings.TonePath, x1 = settings.X1Name;
        if (converting || string.IsNullOrEmpty(path) || string.IsNullOrEmpty(tone)) return;
        converting = true;
        Render();
        try
        {
            bool compress = settings.Compress;
            Log(leftLog, $"[{DateTime.Now:HH:mm:ss}] {Path.GetFileName(path)} を変換しています...");
            var r = await Task.Run(() => MidiBuild.Build(path, tone, x1, compress));
            // MIDI ごとに、音色ファイルと X1でのファイル名を覚える（変換したとき）
            settings.Songs[Path.GetFullPath(path)] = new AppSettings.SongMemo { Tone = tone, X1Name = x1 };
            saveSettings();
            foreach (var l in r.Log) Log(leftLog, "  " + l);
            Log(leftLog, "  " + MidiBuild.Summary(r.X21));
            Log(leftLog, $"  {Path.GetFileName(r.X21Path)} を保存しました");
            converting = false;
            if (send) await SendX21FileAsync(r.X21Path);
        }
        catch (MidiConvertException ex)
        {
            foreach (var m in ex.Messages) Log(leftLog, "  エラー：" + m);
        }
        catch (Exception ex) { Log(leftLog, "  できませんでした：" + ex.Message); }
        finally
        {
            converting = false;
            Render();
        }
    }

    async Task PickAndSendX21Async()
    {
        var d = new OpenFileDialog { Filter = "曲データ (*.X21)|*.X21|すべてのファイル (*.*)|*.*" };
        string? dir = Path.GetDirectoryName(settings.X21Path ?? settings.MidiPath ?? "");
        if (!string.IsNullOrEmpty(dir) && Directory.Exists(dir)) d.InitialDirectory = dir;
        if (d.ShowDialog(owner) != true) return;
        settings.X21Path = d.FileName;
        saveSettings();
        Render();
        await SendX21FileAsync(d.FileName);
    }

    async Task SendX21FileAsync(string path)
    {
        byte[] data;
        try { data = File.ReadAllBytes(path); }
        catch (Exception ex) { Log(leftLog, "読めませんでした：" + ex.Message); return; }
        if (data.Length < 64 || data[0] != 'X' || data[1] != '2' || data[2] != '1' || data[3] != 'S')
        {
            Log(leftLog, $"{Path.GetFileName(path)} は X21 の曲データではありません");
            return;
        }
        byte[] pkt = X21Packet.Build(X21Packet.TypeSong, data);
        Log(leftLog, $"[{DateTime.Now:HH:mm:ss}] {Path.GetFileName(path)} を X1 へ送信中（{pkt.Length:N0} バイト、約{SerialSender.EstimateSeconds(pkt.Length, settings.Baud):0.0}秒）...");
        if (await SendAsync(pkt, leftLog)) Log(leftLog, "  送信完了");
    }

    /// <summary>X1 へ送る（送信はどれか1つずつ）。うまく送れたら true</summary>
    async Task<bool> SendAsync(byte[] pkt, LogArea log, CancellationToken token = default)
    {
        if (string.IsNullOrEmpty(settings.ComPort)) { Log(log, "COM ポートを選んでください"); return false; }
        bool own = !sending;
        sending = true;
        Render();
        try
        {
            string port = settings.ComPort!;
            int baud = settings.Baud;
            await Task.Run(() => SerialSender.Send(port, baud, pkt, null, token), token);
            return true;
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception ex) { Log(log, "  送信できませんでした：" + ex.Message); return false; }
        finally
        {
            if (own) sending = false;
            Render();
        }
    }

    /// <summary>ファイルを選んで X1 へ送り、X1 の HDD に書かせる（開発用。調べるための試しの .COM などを、SD カードを差し替えずに入れる）</summary>
    async Task SendFileAsync()
    {
        var d = new OpenFileDialog { Filter = "COM (*.COM)|*.COM|すべてのファイル (*.*)|*.*", Title = "X1 の HDD に書くファイル" };
        if (devX1Folder is not null) d.InitialDirectory = devX1Folder;
        if (d.ShowDialog(owner) != true) return;
        byte[] pkt;
        try { pkt = X21Packet.Build(X21Packet.TypeFile, X21Packet.FileBody(Path.GetFileName(d.FileName), File.ReadAllBytes(d.FileName))); }
        catch (Exception ex) { Log(leftLog, ex.Message); return; }
        Log(leftLog, $"[{DateTime.Now:HH:mm:ss}] {Path.GetFileName(d.FileName)} を X1 へ送信中...（X1 で保存先を確かめてから HDD に書きます。曲データは消えます）");
        if (await SendAsync(pkt, leftLog)) Log(leftLog, "  送信完了");
    }

    // x1/build.bat でアセンブルし、できた X21PLAY.BIN を X1 へ送る。動いている X21PLAY.COM が受け取って入れ替わる
    async Task SendProgramAsync()
    {
        if (devX1Folder is not { } x1) { Log(leftLog, "x1\\build.bat が見つかりません"); return; }
        converting = true;
        Render();
        try
        {
            Log(leftLog, $"[{DateTime.Now:HH:mm:ss}] x1\\build.bat を実行しています...");
            var (code, text) = await Task.Run(() =>
            {
                // build.bat（cmd.exe）の出力は Shift-JIS
                System.Text.Encoding.RegisterProvider(System.Text.CodePagesEncodingProvider.Instance);
                var sjis = System.Text.Encoding.GetEncoding(932);
                var psi = new System.Diagnostics.ProcessStartInfo("cmd.exe", $"/c \"{Path.Combine(x1, "build.bat")}\"")
                {
                    WorkingDirectory = x1,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    StandardOutputEncoding = sjis,
                    StandardErrorEncoding = sjis,
                };
                using var p = System.Diagnostics.Process.Start(psi)!;
                var err = p.StandardError.ReadToEndAsync();
                string o = p.StandardOutput.ReadToEnd() + err.Result;
                p.WaitForExit();
                return (p.ExitCode, o);
            });
            foreach (var l in text.Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)) Log(leftLog, "  " + l);
            if (code != 0) return;
            byte[] bin = File.ReadAllBytes(Path.Combine(x1, "X21PLAY.BIN"));
            byte[] pkt = X21Packet.Build(X21Packet.TypeProgram, bin);
            Log(leftLog, $"  X21PLAY.BIN（{bin.Length:N0} バイト）を X1 へ送信中...");
            if (await SendAsync(pkt, leftLog)) Log(leftLog, "  送信完了（X1 に PROGRAM OK と出たら、PCM と曲データを送り直してください）");
        }
        catch (Exception ex) { Log(leftLog, "  できませんでした：" + ex.Message); }
        finally
        {
            converting = false;
            Render();
        }
    }
}
