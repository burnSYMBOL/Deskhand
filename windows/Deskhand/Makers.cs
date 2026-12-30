using System.Text.Json;
using Avalonia.Threading;

namespace Deskhand;

/// <summary>Remembers who made the programs that may go online, on this PC only. A program that is suddenly made by someone else, or by nobody known, has to be answered for again.
/// The helper only says that a file has changed. Reading it, which can take a moment, happens here, without administrator rights.</summary>
static class Makers
{
    public sealed record Seen(string? Name, string Stamp);
    static Dictionary<string, Seen>? _all; static readonly Lock Gate = new(); static readonly SemaphoreSlim One = new(1); // files are read one after the other
    internal static string? File = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Deskhand", "makers.json");
    /// <summary>Later versions of an app live in other folders, so go by the app and the name of the file.</summary>
    internal static string Id(string path) => Programs.Key(path) + "|" + Sys.FileOf(path).ToLowerInvariant();
    static Dictionary<string, Seen> All { get { if (_all != null) return _all; try { if (File != null && System.IO.File.Exists(File)) return _all = JsonSerializer.Deserialize<Dictionary<string, Seen>>(System.IO.File.ReadAllText(File)) ?? []; } catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { Program.Log("Makers: " + e.Message); } return _all = []; } }
    public static Seen? Has(string path) { lock (Gate) return All.GetValueOrDefault(Id(path)); }
    public static void Keep(string path, Seen s)
    {
        lock (Gate) { All[Id(path)] = s; if (File is { } f) try { Directory.CreateDirectory(Path.GetDirectoryName(f)!); System.IO.File.WriteAllText(f + ".new", JsonSerializer.Serialize(All)); System.IO.File.Move(f + ".new", f, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Makers: " + e.Message); } }
    }
    /// <summary>Companies change what follows their name, such as Inc. or LLC, and how it is written.</summary>
    internal static string Plain(string name) => string.Concat(name.ToLowerInvariant().Split([' ', ',', '.', '(', ')', '-', '&', '"'], StringSplitOptions.RemoveEmptyEntries).Where(w => w is not ("inc" or "llc" or "ltd" or "limited" or "corp" or "corporation" or "co" or "company" or "gmbh" or "ag" or "sa" or "bv" or "b" or "v" or "s" or "a" or "ab" or "oy" or "plc" or "pty" or "the" or "technologies" or "technology")));
    /// <summary>A program that never had a known maker can't lose it, and one that gets a maker is no reason to worry.</summary>
    internal static bool Changed(Seen? had, string? now) => had?.Name is { } was && (now == null || Plain(was) != Plain(now));

    public static void Ran(string path) { if (!Sys.Same(path, Environment.ProcessPath)) Task.Run(() => Look(path)); }
    static async Task Look(string path)
    {
        await One.WaitAsync();
        try
        {
            var stamp = Sys.Stamp(path); var had = Has(path); if (stamp == "" || had?.Stamp == stamp) return;
            var now = Maker.Of(path, true); if (!Changed(had, now)) { Keep(path, new(now, stamp)); return; }
            if (now == null) { await Task.Delay(1500); stamp = Sys.Stamp(path); now = Maker.Of(path, true); if (!Changed(had, now)) { Keep(path, new(now, stamp)); return; } } // it may have been in the middle of an update
            Dispatcher.UIThread.Post(() => Ask.Again(path, had!.Name!));
        }
        catch (Exception e) { Program.Log("Maker of a program: " + e.Message); }
        finally { One.Release(); }
    }
    /// <summary>The user said yes to it as it is now. That goes for the app's other programs too, or each of them would ask.</summary>
    public static void Accept(string path) => Task.Run(() => { lock (Gate) foreach (var k in All.Keys.Where(k => k.StartsWith(Programs.Key(path) + "|", StringComparison.Ordinal)).ToList()) All.Remove(k); Keep(path, new(Maker.Of(path, true), Sys.Stamp(path))); });
}
