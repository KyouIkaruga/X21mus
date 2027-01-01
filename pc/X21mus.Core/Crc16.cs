namespace X21mus.Core;

/// <summary>CRC-16/CCITT-FALSE（多項式$1021、初期値$FFFF）。X21MAKER のチェックサムはすべてこれ。</summary>
public static class Crc16
{
    static readonly ushort[] Table = MakeTable();

    static ushort[] MakeTable()
    {
        var t = new ushort[256];
        for (int i = 0; i < 256; i++)
        {
            int c = i << 8;
            for (int b = 0; b < 8; b++)
                c = (c & 0x8000) != 0 ? (c << 1) ^ 0x1021 : c << 1;
            t[i] = (ushort)c;
        }
        return t;
    }

    public static ushort Compute(ReadOnlySpan<byte> data, ushort crc = 0xFFFF)
    {
        foreach (byte b in data)
            crc = (ushort)((crc << 8) ^ Table[(crc >> 8) ^ b]);
        return crc;
    }
}
