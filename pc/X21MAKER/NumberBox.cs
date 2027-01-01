using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;

namespace X21MAKER;

/// <summary>
/// 数を入れる欄（▲▼ のボタン付き）。WPF には数を入れる標準の部品がないので、入力の欄とボタンで作る。
/// 打ち込んだ数は、Enter か欄を離れたときに、範囲と刻みに合わせて入る。↑↓キーとホイールでも1刻みずつ変わる
/// </summary>
public sealed class NumberBox : Grid
{
    readonly TextBox box = new() { VerticalContentAlignment = VerticalAlignment.Center };
    readonly double min, max, step;
    readonly int decimals;
    double value;

    /// <summary>使う人が値を変えたとき（Value をコードで入れたときは呼ばない）</summary>
    public event Action? ValueChanged;

    public NumberBox(double min, double max, double step, int decimals)
    {
        this.min = min;
        this.max = max;
        this.step = step;
        this.decimals = decimals;
        ColumnDefinitions.Add(new ColumnDefinition());
        ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(16) });
        RowDefinitions.Add(new RowDefinition());
        RowDefinitions.Add(new RowDefinition());
        SetRowSpan(box, 2);
        Children.Add(box);
        var up = Arrow("▲", +1);
        var down = Arrow("▼", -1);
        SetColumn(up, 1);
        SetColumn(down, 1);
        SetRow(down, 1);
        Children.Add(up);
        Children.Add(down);
        box.LostKeyboardFocus += (_, _) => Commit();
        box.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter) { Commit(); e.Handled = true; }
            else if (e.Key == Key.Up) { StepBy(+1); e.Handled = true; }
            else if (e.Key == Key.Down) { StepBy(-1); e.Handled = true; }
        };
        box.MouseWheel += (_, e) => { if (box.IsKeyboardFocusWithin) { StepBy(Math.Sign(e.Delta)); e.Handled = true; } };
        Value = 0;
    }

    RepeatButton Arrow(string t, int dir)
    {
        var b = new RepeatButton { Content = t, FontSize = 7, Padding = new Thickness(0), Focusable = false };
        b.Click += (_, _) => StepBy(dir);
        return b;
    }

    public double Value
    {
        get => value;
        set
        {
            this.value = Fit(value);
            box.Text = Format(this.value);
        }
    }

    string Format(double v) => v.ToString("F" + decimals, CultureInfo.InvariantCulture);

    /// <summary>範囲に収めて、刻みにそろえる</summary>
    double Fit(double v) => Math.Clamp(Math.Round(Math.Round((v - min) / step) * step + min, decimals), min, max);

    void Set(double v)
    {
        v = Fit(v);
        bool changed = v != value;
        value = v;
        box.Text = Format(v);
        if (changed) ValueChanged?.Invoke();
    }

    void StepBy(int dir)
    {
        Commit();
        Set(value + dir * step);
    }

    /// <summary>打ち込んだ数を入れる（数でなければ前の値に戻す）</summary>
    void Commit()
    {
        if (double.TryParse(box.Text, NumberStyles.Float, CultureInfo.InvariantCulture, out double v)) Set(v);
        else box.Text = Format(value);
    }
}
