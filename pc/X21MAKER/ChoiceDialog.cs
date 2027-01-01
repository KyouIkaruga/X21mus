using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace X21MAKER;

/// <summary>
/// 確かめの小さな窓。文と、横に並んだボタン。
/// 最初はキャンセルの側が選ばれている。Esc はキャンセル。大きさは本体の窓の倍率に合わせる
/// </summary>
public sealed class ChoiceDialog : Window
{
    public int Chosen { get; private set; }

    ChoiceDialog(string message, string[] buttons, int cancelIndex, int defaultIndex, double zoom)
    {
        Title = MainWindow.AppTitle;
        FontFamily = new FontFamily(ToolUi.FontName);
        FontSize = ToolUi.FontSize;
        ResizeMode = ResizeMode.NoResize;
        SizeToContent = SizeToContent.WidthAndHeight;
        ShowInTaskbar = false;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
        Chosen = cancelIndex;

        var panel = new StackPanel { Margin = new Thickness(16), LayoutTransform = new ScaleTransform(zoom, zoom) };
        panel.Children.Add(new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap, MaxWidth = 520, Margin = new Thickness(0, 0, 0, 20) });
        var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        Button? first = null;
        for (int i = 0; i < buttons.Length; i++)
        {
            int idx = i;
            var b = new Button
            {
                Content = buttons[i],
                MinWidth = 96,
                Height = 28,
                Padding = new Thickness(14, 0, 14, 0),
                Margin = new Thickness(i == 0 ? 0 : 9, 0, 0, 0),
                IsCancel = i == cancelIndex,
                IsDefault = i == defaultIndex,
            };
            b.Click += (_, _) => { Chosen = idx; DialogResult = true; };
            row.Children.Add(b);
            if (i == defaultIndex) first = b;
        }
        panel.Children.Add(row);
        Content = panel;
        Loaded += (_, _) => first?.Focus();
    }

    /// <summary>聞いて、押されたボタンの番号を返す（閉じたらキャンセル）</summary>
    public static int Ask(Window owner, string message, string[] buttons, int cancelIndex, double zoom, int? defaultIndex = null)
    {
        var d = new ChoiceDialog(message, buttons, cancelIndex, defaultIndex ?? cancelIndex, zoom) { Owner = owner };
        return d.ShowDialog() == true ? d.Chosen : cancelIndex;
    }
}
