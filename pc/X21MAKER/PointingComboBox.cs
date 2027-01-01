using System.Windows;
using System.Windows.Controls;

namespace X21MAKER;

/// <summary>
/// 選ぶ欄。開いている間、カーソルが差している行（上下のキーで動かした行、マウスを乗せた行）を、選ぶ前に知らせる
/// （WPF の ComboBox は、選ばれるまで何も知らせない）
/// </summary>
sealed class PointingComboBox : ComboBox
{
    /// <summary>カーソルが差している行の番号。閉じたら −1</summary>
    public event Action<int>? Pointed;

    protected override DependencyObject GetContainerForItemOverride() => new Row(this);

    protected override void OnDropDownClosed(EventArgs e)
    {
        base.OnDropDownClosed(e);
        Pointed?.Invoke(-1);
    }

    sealed class Row(PointingComboBox owner) : ComboBoxItem
    {
        protected override void OnPropertyChanged(DependencyPropertyChangedEventArgs e)
        {
            base.OnPropertyChanged(e);
            if (e.Property == IsHighlightedProperty && IsHighlighted) owner.Pointed?.Invoke(owner.ItemContainerGenerator.IndexFromContainer(this));
        }
    }
}
