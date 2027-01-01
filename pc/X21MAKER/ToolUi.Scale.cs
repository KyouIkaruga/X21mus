using System.Windows;
using X21mus.Core.Midi;
using X21mus.Core.Pcm;

namespace X21MAKER;

/// <summary>PCM1 の [ MIDIから音階を作る ]。左の欄で選んでいる MIDI を使う</summary>
public sealed partial class ToolUi
{
    /// <summary>devWav は開発用（窓を出してその WAV を選び、devShot に画像を書き、[ 作る ] を押したのと同じにする）</summary>
    void MakeScale(string? devWav = null, int devBase = 60, string? devShot = null)
    {
        var p = pane1;
        if (sending || Modal || pcmReadOnly) return;
        if (settings.MidiPath is not { Length: > 0 } midi) { Log(p.Log, "音階を作れません：左の欄で MIDI を選んでください"); return; }
        List<Pcm1Note> uses;
        try { uses = MidiConverter.Pcm1Notes(SmfFile.Load(midi)); }
        catch (MidiConvertException ex) { foreach (var m in ex.Messages) Log(p.Log, $"音階を作れません：{m}"); return; }
        catch (Exception ex) { Log(p.Log, $"音階を作れません：{Path.GetFileName(midi)} を読めませんでした（{ex.Message}）"); return; }
        if (uses.Count == 0) { Log(p.Log, $"音階を作れません：{Path.GetFileName(midi)} の PCM1 のトラック（OPM2+PCM 側の ch9）にノートがありません"); return; }

        int count = p.Set!.Slots.Count(s => s is not null);
        bool Replace(Window w) => count == 0 || devWav is not null
            || ChoiceDialog.Ask(w, $"PCM1 に登録している {count} 個の音は消えて、作った音階に入れ替わります", ["決定", "キャンセル"], 1, zoom()) == 0;
        var d = new ScaleDialog(midi, uses, p.Set.RateNo, ScaleMaker.BaseOf(p.Set), zoom(), Replace) { Owner = owner };
        if (devWav is not null)
        {
            d.LoadWav(devWav, devBase);
            d.ContentRendered += (_, _) => { if (devShot is not null) d.SaveShot(devShot); d.MakeIt(); };
        }
        if (d.ShowDialog() != true || d.Result is not { } r) return;

        if (editPane == p) CloseEdit();
        p.Reset(r.Set);
        pcmDirty = true;
        // 長い WAV はほとんどのスロットで後ろが切れるので、切れたことは1つずつ出さず、まとめて出す（足りないノートは別に出す）
        int cut = 0;
        Busy(() =>
        {
            for (int i = 0; i < r.Plan.Notes.Count; i++)
            {
                var s = r.Set.Slots[i]!;
                try
                {
                    var c = r.Set.Convert(i);
                    p.Cache[i] = (s, c);
                    if (c.Truncated) cut++;
                    if (c.ClipCount > 0) Log(p.Log, $"@{i:D2} {s.Name}：{c.ClipCount} サンプルがクリップしました");
                }
                catch (Exception ex) { Log(p.Log, $"@{i:D2}：{ex.Message}"); }
            }
        });
        Log(p.Log, $"{Path.GetFileName(r.Set.Slots[0]!.WavPath)}（基音 {ScaleMaker.NoteName(r.Plan.BaseNote)}）から {r.Plan.Notes.Count} 個の音階を作りました（最大個数 {r.Set.MaxCount}）");
        if (cut > 0) Log(p.Log, $"{cut} 個は、スロットに収まらないので後ろを切りました");
        if (r.Plan.Short.Count > 0) Log(p.Log, "途中で音が終わるノート：" + string.Join("、", r.Plan.Short.Select(s => $"{ScaleMaker.NoteName(s.Use.Note)}({s.Use.Note})")));
    }

    /// <summary>開発用：音階を作る窓を出して画像に書き、そのまま作る</summary>
    public void MakeScaleForDevelopment(string wav, int baseNote, string shot)
    {
        MakeScale(wav, baseNote, shot);
        Render();
    }
}
