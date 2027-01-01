using System.Text;

namespace X21mus.Core.Midi;

/// <summary>音色の種類と番号（@1・@S1）</summary>
public readonly record struct ToneKey(bool IsSsg, int No)
{
    public override string ToString() => IsSsg ? $"@S{No}" : $"@{No}";
}

/// <summary>
/// X21Synth で開いている音色ファイル（音色の編集）。ファイルの値（FileTones）と、編集している値（Tones）を持つ。
/// 開いている間は、ほかのソフトから書き込めないようにする（読むことはできる）
/// </summary>
public sealed class ToneDocument : IDisposable
{
    FileStream? hold;
    byte[] data;

    public string Path { get; private set; }
    public ToneFile FileTones { get; private set; }
    public ToneFile Tones { get; }

    ToneDocument(string path, FileStream hold, byte[] data, ToneFile tones)
    {
        Path = path;
        this.hold = hold;
        this.data = data;
        FileTones = tones;
        Tones = tones.Clone();
    }

    /// <summary>まちがいがあれば ToneFileException、読めなければ IOException など</summary>
    public static ToneDocument Open(string path)
    {
        path = System.IO.Path.GetFullPath(path);
        var hold = Hold(path);
        try
        {
            var data = ReadAll(hold);
            return new ToneDocument(path, hold, data, ToneFile.Parse(ToneFile.Decode(data)));
        }
        catch
        {
            hold.Dispose();
            throw;
        }
    }

    static FileStream Hold(string path) => new(path, FileMode.Open, FileAccess.Read, FileShare.Read);

    static byte[] ReadAll(FileStream f)
    {
        var d = new byte[f.Length];
        f.ReadExactly(d);
        return d;
    }

    public bool IsChanged(ToneKey k) => k.IsSsg
        ? !ToneFile.Same(FileTones.Ssg.GetValueOrDefault(k.No), Tones.Ssg.GetValueOrDefault(k.No))
        : !ToneFile.Same(FileTones.Fm.GetValueOrDefault(k.No), Tones.Fm.GetValueOrDefault(k.No));

    /// <summary>ファイルにない、増やした音色か</summary>
    public bool IsAdded(ToneKey k) => k.IsSsg ? !FileTones.Ssg.ContainsKey(k.No) : !FileTones.Fm.ContainsKey(k.No);

    public List<ToneKey> Keys(bool ssg) => (ssg ? Tones.Ssg.Keys.Order() : Tones.Fm.Keys.Order()).Select(n => new ToneKey(ssg, n)).ToList();

    public List<ToneKey> ChangedKeys() => Keys(false).Concat(Keys(true)).Where(IsChanged).ToList();

    /// <summary>ほかのソフトから書き込めないようにできているか（保存のあとに、できなくなることがある）</summary>
    public bool IsHeld => hold is not null;

    /// <summary>上書き保存（path が null）か、名前を付けて保存。失敗したら例外（編集している値と元のファイルはそのまま）</summary>
    public void Save(string? path = null)
    {
        path = path is null ? Path : System.IO.Path.GetFullPath(path);
        byte[] next = ToneText.Rewrite(data, FileTones, Tones);
        var tones = ToneFile.Parse(ToneFile.Decode(next));
        bool same = string.Equals(path, Path, StringComparison.OrdinalIgnoreCase);
        string temp = System.IO.Path.Combine(System.IO.Path.GetDirectoryName(path)!, System.IO.Path.GetRandomFileName());
        try
        {
            using (var f = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                f.Write(next);
                f.Flush(true);
            }
            if (same) Overwrite(temp);
            else
            {
                Put(temp, path);
                var newHold = Hold(path);
                hold?.Dispose();
                hold = newHold;
                Path = path;
            }
            data = next;
            FileTones = tones;
        }
        finally
        {
            TryIo(() => File.Delete(temp));
        }
    }

    /// <summary>上書き保存：置き換える間だけ放し、また書き込めないようにする</summary>
    void Overwrite(string temp)
    {
        // 放していた間に、ほかのソフトが書き換えていないか
        hold ??= Hold(Path);
        hold.Position = 0;
        if (!ReadAll(hold).AsSpan().SequenceEqual(data))
            throw new InvalidDataException("ほかのソフトがファイルを書き換えています。[ 名前を付けて保存 ] を使ってください");
        hold.Dispose();
        hold = null;
        try { Put(temp, Path); }
        finally { TryIo(() => hold = Hold(Path)); }
    }

    static void Put(string temp, string path)
    {
        if (File.Exists(path)) File.Replace(temp, path, null);
        else File.Move(temp, path);
    }

    static void TryIo(Action a)
    {
        try { a(); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            // できなくても続ける
        }
    }

    /// <summary>例外をログの文にする</summary>
    public static string SaveError(Exception ex) => ex is EncoderFallbackException
        ? "このファイルの文字コード（Shift-JIS）で書けない文字が、音色の名前にあります"
        : ex.Message;

    public void Dispose()
    {
        hold?.Dispose();
        hold = null;
    }
}
