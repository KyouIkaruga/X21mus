using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;
using X21mus.Core.Pcm;

namespace X21MAKER;

/// <summary>下の編集の欄。スロットの [ 編集 ] で、そのスロットの設定をここで変える。[ 適用 ] で反映する</summary>
public sealed partial class ToolUi
{
    static readonly string[] ChannelNames = ["平均", "L", "R"];
    static readonly string[] ResampleNames = ["高品質", "簡易"];

    int editSlot = -1;
    /// <summary>編集の欄で開いているスロットの欄（PCM1・PCM2）</summary>
    Pane? editPane;
    PcmSet? EditSet => editPane?.Set;
    /// <summary>編集中の内容（[ 適用 ] までセットには入れない）</summary>
    PcmSlot? editWork;
    string editMessage = "";
    bool editMessageWarn;

    Canvas? gEdit;
    TextBox tName = null!;
    ComboBox cbNote = null!, cbChannel = null!, cbResample = null!;
    NumberBox nPitch = null!, nGain = null!;
    CheckBox cReverse = null!, cNormalize = null!, cLimiter = null!, cHighBoost = null!, cDither = null!;
    Button bPickWav = null!, bPreview = null!, bApply = null!, bEditCancel = null!;
    TextBlock lEditMessage = null!;
    /// <summary>編集の欄の、入力する部品（スロットを開いていないときは全部押せない）</summary>
    FrameworkElement[] editInputs = [];

    void OpenEdit(Pane p, int slot)
    {
        if (p.Set?.Slots[slot] is not { } s) return;
        editPane = p;
        editSlot = slot;
        editWork = s;
        editMessage = File.Exists(s.WavPath) ? "" : $"{s.WavPath} が見つかりません";
        editMessageWarn = true;
    }

    void CloseEdit()
    {
        editSlot = -1;
        editPane = null;
        editWork = null;
        editMessage = "";
    }

    void EditSettings(Func<PcmEditSettings, PcmEditSettings> f)
    {
        if (rendering || editWork is null) return;
        editWork = editWork with { Settings = f(editWork.Settings) };
        editMessage = "";
        Render();
    }

    void BuildEdit(Rect r)
    {
        var g = gEdit = Group(Root, "編集", r);
        double y = U(28), x = Pad, sep = U(24);
        // 項目の名前と部品を並べる。項目と項目の間は同じ幅にそろえる
        void Item(string label, FrameworkElement c)
        {
            if (label.Length > 0) { var l = Lbl(g, x, y, label); x += TextWidth(l) + U(6); }
            c.Height = RowH;
            Put(g, c, x, y);
            x += (c is CheckBox ? WidthOf(c) : c.Width) + sep;
        }
        static double WidthOf(FrameworkElement c)
        {
            c.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            return c.DesiredSize.Width;
        }
        ComboBox Pick(double w, string[] items)
        {
            var c = new ComboBox { Width = w, ItemsSource = items, VerticalContentAlignment = VerticalAlignment.Center };
            return c;
        }
        tName = new TextBox { Width = U(140), MaxLength = PcmSet.NameWidth, VerticalContentAlignment = VerticalAlignment.Center };
        tName.TextChanged += (_, _) => { if (!rendering && editWork is not null) { editWork = editWork with { Name = tName.Text }; editMessage = ""; Render(); } };
        Item("名前", tName);
        // ノート：そのスロットを鳴らす MIDI のノート番号。`36 C2` の形で 0〜127 から選ぶ
        cbNote = Pick(U(88), Enumerable.Range(0, 128).Select(NoteText).ToArray());
        cbNote.MaxDropDownHeight = RowH * 16;
        OnPick(cbNote, () =>
        {
            if (editWork is null) return;
            int n = cbNote.SelectedIndex;
            editWork = editWork with { Note = n == NdxFile.DefaultNote(editSlot) ? null : n };
            editMessage = "";
            Render();
        });
        Item("ノート", cbNote);
        cbChannel = Pick(U(72), ChannelNames);
        OnPick(cbChannel, () => EditSettings(x => x with { Channel = (PcmChannel)cbChannel.SelectedIndex }));
        Item("使用チャンネル", cbChannel);
        nPitch = new NumberBox(PcmEditSettings.PitchMin, PcmEditSettings.PitchMax, 1, 0) { Width = U(60) };
        nPitch.ValueChanged += () => EditSettings(x => x with { Pitch = (int)nPitch.Value });
        Item("音程変更", nPitch);
        nGain = new NumberBox(PcmEditSettings.GainMin, PcmEditSettings.GainMax, PcmEditSettings.GainStep, 1) { Width = U(72) };
        nGain.ValueChanged += () => EditSettings(x => x with { Gain = nGain.Value });
        Item("ゲイン(dB)", nGain);
        cbResample = Pick(U(88), ResampleNames);
        OnPick(cbResample, () => EditSettings(x => x with { Resample = (PcmResample)cbResample.SelectedIndex }));
        Item("リサンプリング方式", cbResample);

        y += RowH + U(10);
        x = Pad;
        CheckBox Chk(string t, Func<PcmEditSettings, bool, PcmEditSettings> set)
        {
            var c = new CheckBox { Content = t, VerticalContentAlignment = VerticalAlignment.Center };
            c.Click += (_, _) => EditSettings(s => set(s, c.IsChecked == true));
            Item("", c);
            return c;
        }
        cReverse = Chk("リバース", (s, v) => s with { Reverse = v });
        cNormalize = Chk("正規化", (s, v) => s with { Normalize = v });
        cLimiter = Chk("リミッタ", (s, v) => s with { Limiter = v });
        cHighBoost = Chk("高域補正", (s, v) => s with { HighBoost = v });
        cDither = Chk("ディザ", (s, v) => s with { Dither = v });
        // ボタンは2行目のチェックの右（縦を1行ぶん減らすため）
        x += U(16);
        bPickWav = Btn(g, x, y, U(104), "WAVを選ぶ", PickEditWav); x += U(104) + Gap;
        bPreview = Btn(g, x, y, U(104), "試聴", PreviewEdit); x += U(104) + Gap;
        bApply = Btn(g, x, y, U(104), "適用", ApplyEdit); x += U(104) + Gap;
        bEditCancel = Btn(g, x, y, U(104), "キャンセル", CloseEdit); x += U(104) + Gap;
        lEditMessage = Lbl(g, x + U(8), y, "");
        editInputs = [tName, cbNote, cbChannel, nPitch, nGain, cbResample, cReverse, cNormalize, cLimiter, cHighBoost, cDither, bPickWav, bPreview, bApply, bEditCancel];
    }

    void RenderEdit()
    {
        var set = EditSet;
        if (set is null || editWork is null || editSlot < 0 || editSlot >= set.MaxCount || set.Slots[editSlot] is null)
        {
            if (editSlot >= 0) CloseEdit();
            SetHeader(gEdit!, "編集　（スロットの [編集] を押すと、ここで設定を変えられます）");
            foreach (var c in editInputs) c.IsEnabled = false;
            tName.Text = "";
            lEditMessage.Text = "";
            return;
        }
        var s = editWork.Settings;
        bool live = !sending && !Modal;
        SetHeader(gEdit!, $"編集　{editPane!.Name} @{editSlot:D2} {set.Slots[editSlot]!.Name}　元WAV {Path.GetFileName(editWork.WavPath)}");
        if (tName.Text != editWork.Name) tName.Text = editWork.Name;
        cbNote.SelectedIndex = SlotNote(editWork, editSlot);
        cbChannel.SelectedIndex = (int)s.Channel;
        nPitch.Value = s.Pitch;
        nGain.Value = s.Gain;
        cbResample.SelectedIndex = (int)s.Resample;
        cReverse.IsChecked = s.Reverse;
        cNormalize.IsChecked = s.Normalize;
        cLimiter.IsChecked = s.Limiter;
        cHighBoost.IsChecked = s.HighBoost;
        cDither.IsChecked = s.Dither;
        foreach (var c in new FrameworkElement[] { tName, cbNote, cbChannel, nPitch, nGain, cbResample, cReverse, cNormalize, cLimiter, cHighBoost, cDither, bPickWav, bApply })
            c.IsEnabled = live;
        bPreview.IsEnabled = !Modal;
        bEditCancel.IsEnabled = !Modal;
        lEditMessage.Text = editMessage;
        lEditMessage.Foreground = editMessageWarn ? WarnBrush : TextBrush;
    }

    /// <summary>このスロットの WAV だけを入れ替える（名前と設定はそのまま。[ 適用 ] で反映）</summary>
    void PickEditWav()
    {
        if (editWork is null || EditSet is not { } set) return;
        var d = new OpenFileDialog { Filter = "WAV (*.wav)|*.wav|すべてのファイル (*.*)|*.*", Title = $"@{editSlot:D2} の WAV" };
        if (Path.GetDirectoryName(editWork.WavPath) is { } dir && Directory.Exists(dir)) d.InitialDirectory = dir;
        if (d.ShowDialog(owner) != true) return;
        try
        {
            var wav = WavFile.Load(d.FileName);
            if (PcmConverter.EstimateBytes(wav.Length, wav.SampleRate, 0, set.RateNo) > set.SlotSizeOf(editSlot))
            {
                editMessage = $"{Path.GetFileName(d.FileName)} は長すぎるので使えません";
                editMessageWarn = true;
                return;
            }
        }
        catch (Exception ex)
        {
            editMessage = "読めませんでした：" + ex.Message;
            editMessageWarn = true;
            return;
        }
        editWork = editWork with { WavPath = d.FileName };
        editMessage = $"WAV を {Path.GetFileName(d.FileName)} にします（[ 適用 ] で反映）";
        editMessageWarn = false;
    }

    void PreviewEdit()
    {
        if (editWork is null || EditSet is not { } set) return;
        var work = editWork;
        int slot = editSlot;
        try
        {
            Busy(() =>
            {
                var r = PcmConverter.Convert(WavFile.Load(work.WavPath), work.Settings, set.RateNo, set.SlotSizeOf(slot));
                string w = Warnings(r);
                editMessage = w.Length > 0 ? $"@{slot:D2} {work.Name}：{w}" : "";
                editMessageWarn = true;
                PcmPreview.Play(r.Data, set.RateNo);
            });
        }
        catch (Exception ex)
        {
            editMessage = ex.Message;
            editMessageWarn = true;
        }
    }

    void ApplyEdit()
    {
        if (editWork is null || EditSet is not { } set || editPane is not { } p) return;
        if (!PcmSet.IsValidName(editWork.Name))
        {
            editMessage = "名前は全角8文字（半角16文字）までにしてください";
            editMessageWarn = true;
            return;
        }
        // 適用したら編集の欄を閉じる（変わっていなければ、そのまま閉じる）
        if (editWork != set.Slots[editSlot])
        {
            int slot = editSlot;
            set.Slots[slot] = editWork;
            pcmDirty = true;
            Log(p.Log, $"@{slot:D2} {editWork.Name} を編集しました（未転送）");
            TryConvert(p, slot);
        }
        CloseEdit();
    }
}
