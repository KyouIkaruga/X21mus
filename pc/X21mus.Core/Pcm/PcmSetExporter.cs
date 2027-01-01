namespace X21mus.Core.Pcm;

/// <summary>PCMセットを変換して、.P21 の PCM1・PCM2 の部分（.N1X・.N2X と同じ形）を作る</summary>
public static class PcmSetExporter
{
    /// <summary>
    /// 全スロットを convert で変換して .N1X・.N2X を作る。log には見つからない WAV を書く。クリップなどの警告は convert が出す
    /// （PC 側ツールは変換した結果を覚えておき、同じ音の警告は初めて変換したときだけ出す）
    /// </summary>
    public static NdxFile BuildNdx(PcmSet set, Func<int, PcmConvertResult> convert, Action<string> log)
    {
        var ndx = set.IsPcm2 ? NdxFile.EmptyPcm2(set.RateNo, set.SlotSizes.Select(b => b / 1024).ToArray()) : NdxFile.Empty(set.RateNo, set.MaxCount);
        for (int i = 0; i < set.MaxCount; i++)
        {
            var s = set.Slots[i];
            if (s is null) continue;
            if (!File.Exists(s.WavPath))
            {
                log($"{s.WavPath} が見つかりませんでした（@{i:D2} は未登録扱い）");
                continue;
            }
            ndx.Notes[i] = s.Note ?? NdxFile.DefaultNote(i);
            ndx.Waves[i] = convert(i).Data;
        }
        return ndx;
    }

}
