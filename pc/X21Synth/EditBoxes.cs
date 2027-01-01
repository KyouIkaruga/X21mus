using System.Globalization;
using X21mus.Core.Midi;

namespace X21Synth;

/// <summary>
/// 音色の編集の欄の元。正しい値になるたびに Edited を呼ぶ。
/// 正しくない間は背景の色を変えて知らせ、欄を離れたら、最後の正しい値に戻す
/// </summary>
abstract class EditBox : TextBox
{
    public static readonly Color BadBack = Color.MistyRose;
    public static readonly Color ChangedFore = Color.FromArgb(0xC0, 0x30, 0x00);

    bool setting;

    /// <summary>最後の正しい文</summary>
    public string Good { get; private set; } = "";

    /// <summary>人が変えて、正しい値になったとき</summary>
    public event Action? Edited;

    /// <summary>上下左右（と WASD）で隣の欄へ移る。dx・dy は -1〜1</summary>
    public event Action<EditBox, int, int>? MoveRequested;

    protected abstract bool Valid(string s);

    /// <summary>プログラムから値を入れる（Edited は呼ばない）</summary>
    public void SetGood(string s)
    {
        Good = s;
        BackColor = SystemColors.Window;
        if (Text == s) return;
        setting = true;
        Text = s;
        setting = false;
    }

    protected override void OnTextChanged(EventArgs e)
    {
        base.OnTextChanged(e);
        if (setting) return;
        bool ok = Valid(Text);
        BackColor = ok ? SystemColors.Window : BadBack;
        if (!ok || Text == Good) return;
        Good = Text;
        Edited?.Invoke();
    }

    protected override void OnLeave(EventArgs e)
    {
        base.OnLeave(e);
        SetGood(Good);
    }

    protected void RaiseMove(int dx, int dy) => MoveRequested?.Invoke(this, dx, dy);

    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
        switch (keyData)
        {
            case Keys.Up: RaiseMove(0, -1); return true;
            case Keys.Down: RaiseMove(0, 1); return true;
            case Keys.Enter:
                FindForm()?.SelectNextControl(this, true, true, true, true);
                return true;
        }
        return base.ProcessCmdKey(ref msg, keyData);
    }
}

/// <summary>数字の欄。上下左右・WASD で移動、テンキーの ＋・− とホイールで 1（Shift で 10）ずつ</summary>
sealed class NumberBox : EditBox
{
    readonly int min, max;

    public NumberBox(int min, int max)
    {
        (this.min, this.max) = (min, max);
        TextAlign = HorizontalAlignment.Right;
        ImeMode = ImeMode.Disable;
        MaxLength = 4;
    }

    public int Value => int.Parse(Good, CultureInfo.InvariantCulture);

    protected override bool Valid(string s) =>
        int.TryParse(s, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out int v) && v >= min && v <= max;

    public void Step(int d)
    {
        Text = Math.Clamp(Value + d, min, max).ToString(CultureInfo.InvariantCulture);
        if (Focused) SelectAll();
    }

    protected override void OnLeave(EventArgs e)
    {
        base.OnLeave(e);
        if (Good.Length > 0) SetGood(Value.ToString(CultureInfo.InvariantCulture));   // 007 などを 7 に
    }

    protected override void OnEnter(EventArgs e)
    {
        base.OnEnter(e);
        BeginInvoke(SelectAll);     // 打つと入れ替わるように（マウスで入ったときも）
    }

    protected override void OnKeyPress(KeyPressEventArgs e)
    {
        if (!char.IsControl(e.KeyChar) && !char.IsAsciiDigit(e.KeyChar) && !(e.KeyChar == '-' && min < 0)) e.Handled = true;
        base.OnKeyPress(e);
    }

    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
        int step = (keyData & Keys.Shift) != 0 ? 10 : 1;
        if ((keyData & (Keys.Control | Keys.Alt)) == 0)
        {
            switch (keyData & Keys.KeyCode)
            {
                case Keys.Add: Step(step); return true;
                case Keys.Subtract: Step(-step); return true;
                case Keys.Left or Keys.A: RaiseMove(-1, 0); return true;
                case Keys.Right or Keys.D: RaiseMove(1, 0); return true;
                case Keys.W: RaiseMove(0, -1); return true;
                case Keys.S: RaiseMove(0, 1); return true;
            }
        }
        return base.ProcessCmdKey(ref msg, keyData);
    }
}

/// <summary>SSG の ENV・REL の欄（0〜F の並び）</summary>
sealed class LevelsBox : EditBox
{
    public LevelsBox()
    {
        CharacterCasing = CharacterCasing.Upper;
        ImeMode = ImeMode.Disable;
    }

    public byte[] Value => ToneFile.ParseLevels(Good)!;
    protected override bool Valid(string s) => ToneFile.ParseLevels(s) is not null;
}

/// <summary>音色の名前の欄</summary>
sealed class NameBox : EditBox
{
    protected override bool Valid(string s) => ToneText.ValidName(s);
}
