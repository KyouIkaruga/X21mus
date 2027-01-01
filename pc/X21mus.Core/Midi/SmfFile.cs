namespace X21mus.Core.Midi;

/// <summary>MIDI ファイル（SMF）のイベント1つ。ch のメッセージ（Status が $80〜$EF）か、メタイベント（Status＝$FF、Meta に種類）</summary>
public sealed record SmfEvent(long Tick, int Track, int Order, int? Port, byte Status, byte D1, byte D2, byte Meta = 0, byte[]? Data = null)
{
    public bool IsChannel => Status is >= 0x80 and < 0xF0;
    public bool IsMeta => Status == 0xFF;
    public int Kind => Status & 0xF0;
    public int Channel => Status & 0x0F;
    /// <summary>ノートオフ（$8n か、ベロシティ 0 の $9n）</summary>
    public bool IsNoteOff => Kind == 0x80 || (Kind == 0x90 && D2 == 0);
    public bool IsNoteOn => Kind == 0x90 && D2 != 0;
}

/// <summary>
/// MIDI ファイル（SMF。フォーマット0・1）を読む。
/// ポートは、そのトラックで前にあったポート番号のメタイベント（FF 21 01 pp）の値（まだなければ null）
/// </summary>
public sealed class SmfFile
{
    /// <summary>四分音符あたりのティック数</summary>
    public required int Division { get; init; }
    public required int Format { get; init; }
    public required int TrackCount { get; init; }
    /// <summary>すべてのトラックのイベント（時刻、トラック、トラックの中の順の順に並べたもの。トラックの終わり FF 2F は入れない）</summary>
    public required List<SmfEvent> Events { get; init; }

    public static SmfFile Load(string path) => Parse(File.ReadAllBytes(path));

    public static SmfFile Parse(byte[] d)
    {
        int p = 0;
        if (d.Length < 14 || Id(d, 0) != "MThd") throw new InvalidDataException("MIDI ファイル（SMF）ではありません");
        int hlen = Be32(d, 4);
        int format = Be16(d, 8), ntrk = Be16(d, 10), div = Be16(d, 12);
        if (format > 1) throw new InvalidDataException($"SMF フォーマット{format} は読めません（0 か 1 で書き出してください）");
        if ((div & 0x8000) != 0) throw new InvalidDataException("時間の単位が SMPTE の MIDI ファイルは読めません");
        if (div == 0) throw new InvalidDataException("MIDI ファイルの分解能が 0 です");
        p = 8 + hlen;

        var events = new List<SmfEvent>();
        for (int tr = 0; tr < ntrk; tr++)
        {
            if (p + 8 > d.Length || Id(d, p) != "MTrk") throw new InvalidDataException($"{tr + 1}本目のトラックが見つかりません");
            int len = Be32(d, p + 4);
            int q = p + 8, end = q + len;
            if (end > d.Length) throw new InvalidDataException($"{tr + 1}本目のトラックが途中で切れています");
            ReadTrack(d, q, end, tr, events);
            p = end;
        }
        // 時刻の順に。同じ時刻はトラックの順、トラックの中の順（安定に並べる）
        var sorted = events.OrderBy(e => e.Tick).ThenBy(e => e.Track).ThenBy(e => e.Order).ToList();
        return new SmfFile { Division = div, Format = format, TrackCount = ntrk, Events = sorted };
    }

    static void ReadTrack(byte[] d, int q, int end, int tr, List<SmfEvent> o)
    {
        long tick = 0;
        int order = 0;
        byte running = 0;
        int? port = null;
        while (q < end)
        {
            tick += Vlq(d, ref q, end);
            if (q >= end) throw Cut(tr);
            byte st = d[q];
            if (st >= 0x80) q++;
            else if (running == 0) throw new InvalidDataException($"{tr + 1}本目のトラックの形がおかしいです（ステータスがありません）");
            else st = running;

            if (st == 0xFF)
            {
                if (q >= end) throw Cut(tr);
                byte type = d[q++];
                int len = (int)Vlq(d, ref q, end);
                if (q + len > end) throw Cut(tr);
                byte[] data = d[q..(q + len)];
                q += len;
                if (type == 0x2F) break;                    // トラックの終わり
                if (type == 0x21 && len >= 1) port = data[0];
                o.Add(new SmfEvent(tick, tr, order++, port, 0xFF, 0, 0, type, data));
                running = 0;
            }
            else if (st is 0xF0 or 0xF7)
            {
                int len = (int)Vlq(d, ref q, end);           // システムエクスクルーシブは使わない
                q += len;
                running = 0;
            }
            else if (st >= 0xF0) throw new InvalidDataException($"{tr + 1}本目のトラックに読めないイベント（${st:X2}）があります");
            else
            {
                running = st;
                int n = (st & 0xF0) is 0xC0 or 0xD0 ? 1 : 2;
                if (q + n > end) throw Cut(tr);
                byte d1 = d[q], d2 = n == 2 ? d[q + 1] : (byte)0;
                q += n;
                o.Add(new SmfEvent(tick, tr, order++, port, st, d1, d2));
            }
        }
    }

    static InvalidDataException Cut(int tr) => new($"{tr + 1}本目のトラックが途中で切れています");

    static long Vlq(byte[] d, ref int q, int end)
    {
        long v = 0;
        for (int k = 0; k < 4; k++)
        {
            if (q >= end) throw new InvalidDataException("MIDI ファイルが途中で切れています");
            byte b = d[q++];
            v = (v << 7) | (uint)(b & 0x7F);
            if ((b & 0x80) == 0) return v;
        }
        throw new InvalidDataException("MIDI ファイルの時間の書き方がおかしいです");
    }

    static string Id(byte[] d, int p) => System.Text.Encoding.ASCII.GetString(d, p, 4);
    static int Be16(byte[] d, int p) => d[p] << 8 | d[p + 1];
    static int Be32(byte[] d, int p) => d[p] << 24 | d[p + 1] << 16 | d[p + 2] << 8 | d[p + 3];
}
