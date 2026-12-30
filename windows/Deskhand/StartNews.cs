using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.RegularExpressions;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Threading;
using Microsoft.Win32;

namespace Deskhand;

/// <summary>Something that starts by itself: a program that opens with Windows, or a service.</summary>
sealed record Starter(string Name, string Path, StartItem? Item, Service? Service)
{
    /// <summary>What makes an entry a new one. Numbers don't count, or every update of an app with its version in the path would be news.</summary>
    public string Key => Regex.Replace($"{(Service != null ? "service|" + Service.Id : Item!.List + "|" + Item.Everyone + "|" + Item.Name)}|{Path}".ToLowerInvariant(), "[0-9]+", "#");
    public bool Shortcut => Item?.List == "StartupFolder" && !Path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase);
    public string When => Service != null ? "With Windows, as a service" : Item!.Everyone ? "When anyone signs in" : "When you sign in";
}

/// <summary>Tells when a program sets itself up to start by itself. Windows says when something changes where that happens, so nothing is looked at in between.</summary>
static class StartNews
{
    internal static readonly List<Starter> New = []; static readonly Lock Gate = new(); static Thread? _thread; static AutoResetEvent? _stop; static string? _trouble; static bool _busy;
    internal static string? File = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Deskhand", "startup.json");

    internal static List<Starter> Now(IEnumerable<StartItem> items, IEnumerable<Service> services) => [.. items.Select(i => new Starter(i.List == "StartupFolder" ? System.IO.Path.GetFileNameWithoutExtension(i.Name) : i.Name, i.Path, i, null)),
        .. services.Where(s => !s.Own && s.Start == 2).Select(s => new Starter(s.Name, s.Path, null, s))];
    /// <summary>What is new and on. Deskhand's own helper is known by where it is, not by its name.</summary>
    internal static List<Starter> Fresh(List<Starter> now, HashSet<string> known) => [.. now.Where(s => s.Item?.On != false && !known.Contains(s.Key) && !Sys.Same(s.Path, HelperService.Copy)).DistinctBy(s => s.Key)];

    public static void Update()
    {
        bool on = Prefs.Now.StartNews && OperatingSystem.IsWindows();
        if (on == (_thread != null)) return;
        if (on) { var stop = _stop = new(false); _thread = new Thread(() => { try { Listen(stop); } catch (Exception e) { Program.Log("Startup news: " + e.Message); } }) { IsBackground = true, Name = "startup", Priority = ThreadPriority.BelowNormal }; _thread.Start(); }
        else { _stop!.Set(); _thread = null; lock (Gate) if (File != null) try { System.IO.File.Delete(File); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } New.Clear(); Ask.Show(); }
    }

    [DllImport("advapi32", CharSet = CharSet.Unicode)] static extern int RegOpenKeyExW(nint root, string key, uint options, uint access, out nint h);
    [DllImport("advapi32")] static extern int RegNotifyChangeKeyValue(nint h, bool below, uint what, nint e, bool later);
    [DllImport("advapi32")] static extern int RegCloseKey(nint h);
    /// <summary>Sleeps until Windows reports a change.</summary>
    static void Listen(AutoResetEvent stop)
    {
        const string run = @"Software\Microsoft\Windows\CurrentVersion\Run"; nint user = unchecked((int)0x80000001), pc = unchecked((int)0x80000002);
        // Names and values of the first three, only names of services: those change whenever one is added.
        var keys = new List<(nint Key, uint What, AutoResetEvent Hit)>(); var folders = new List<FileSystemWatcher>(); using var files = new AutoResetEvent(false);
        try
        {
            foreach (var (root, name, what) in new[] { (user, run, 5u), (pc, run, 5u), (pc, @"Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run", 5u), (pc, @"SYSTEM\CurrentControlSet\Services", 1u) })
                if (RegOpenKeyExW(root, name, 0, 0x10, out var k) == 0) { var e = new AutoResetEvent(false); keys.Add((k, what, e)); RegNotifyChangeKeyValue(k, false, what, e.SafeWaitHandle.DangerousGetHandle(), true); }
            foreach (var d in new[] { Environment.SpecialFolder.Startup, Environment.SpecialFolder.CommonStartup }.Select(Environment.GetFolderPath).Where(Directory.Exists))
                try { var f = new FileSystemWatcher(d) { NotifyFilter = NotifyFilters.FileName, InternalBufferSize = 4096 }; f.Created += (_, _) => Hit(); f.Renamed += (_, _) => Hit(); f.Deleted += (_, _) => Hit(); f.EnableRaisingEvents = true; folders.Add(f); } catch (Exception e) when (e is IOException or ArgumentException) { }
            void Hit() { try { files.Set(); } catch (ObjectDisposedException) { } }
            Look(); // also what came while Deskhand was closed
            WaitHandle[] all = [stop, files, .. keys.Select(k => k.Hit)];
            while (WaitHandle.WaitAny(all) is var i and > 0)
            {
                if (i > 1) { var k = keys[i - 2]; if (RegNotifyChangeKeyValue(k.Key, false, k.What, k.Hit.SafeWaitHandle.DangerousGetHandle(), true) != 0) k.Hit.Reset(); } // it tells only once, so ask again before looking
                if (stop.WaitOne(2000)) break; // whoever writes there is often not done yet
                Look();
            }
        }
        finally { folders.ForEach(f => f.Dispose()); foreach (var (k, _, e) in keys) { RegCloseKey(k); e.Dispose(); } }
    }
    static HashSet<string>? Known() { try { return File != null && System.IO.File.Exists(File) ? JsonSerializer.Deserialize<HashSet<string>>(System.IO.File.ReadAllText(File)) : null; } catch (Exception e) when (e is IOException or JsonException or UnauthorizedAccessException) { return null; } }
    static void Keep(HashSet<string> known) { if (File is { } f) try { Directory.CreateDirectory(System.IO.Path.GetDirectoryName(f)!); System.IO.File.WriteAllText(f + ".new", JsonSerializer.Serialize(known.Order())); System.IO.File.Move(f + ".new", f, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Startup news: " + e.Message); } }
    /// <summary>The first time everything counts as known.</summary>
    internal static void Look()
    {
        var now = Now(Startup.Items(), Startup.Services()); List<Starter> fresh;
        lock (Gate)
        {
            var known = Known(); if (known == null) { Keep([.. now.Select(s => s.Key)]); return; }
            // What is off counts as known, so turning it on by hand is no news. What was not answered for yet comes again the next time.
            fresh = Fresh(now, known); int had = known.Count; known.UnionWith(now.Where(s => s.Item?.On == false).Select(s => s.Key)); if (known.Count != had) Keep(known);
        }
        foreach (var s in fresh) if (!s.Shortcut) Maker.Of(s.Path);
        Dispatcher.UIThread.Post(() => { if (!Prefs.Now.StartNews || New.SequenceEqual(fresh)) return; New.Clear(); New.AddRange(fresh); if (!_busy) _trouble = null; Ask.Show(); });
    }

    static async void Say(Starter s, bool keep)
    {
        if (_busy) return;
        if (!keep)
        {
            _busy = true; _trouble = null; Ask.Show();
            _trouble = await Task.Run(() => s.Item is { } i ? Startup.Set(i, false) : Startup.Change(s.Service!, "4")); _busy = false;
            if (_trouble != null) { Ask.Show(); return; }
        }
        _trouble = null; await Task.Run(() => { lock (Gate) if (Known() is { } k && k.Add(s.Key)) Keep(k); }); New.RemoveAll(n => n.Key == s.Key); Ask.Show();
    }
    public static Control Card() => View(New[0], New.Count - 1, _trouble, _busy, Say);
    public static Control View(Starter s, int more, string? trouble, bool busy, Action<Starter, bool> say)
    {
        bool seen = Maker.Seen(s.Path, out var maker); var title = Ui.T(s.Name + " now starts by itself", 14, FontWeight.SemiBold); title.TextWrapping = TextWrapping.Wrap;
        var where = Ui.T(s.Path, 11, c: Ui.B(Ui.Soft)); where.TextTrimming = TextTrimming.PrefixCharacterEllipsis; ToolTip.SetTip(where, s.Path);
        var last = Ui.T(trouble ?? s.When, trouble == null ? 11 : 11.5, c: Ui.B(trouble == null ? Ui.Soft : Ui.Warn)); last.TextWrapping = TextWrapping.Wrap;
        var words = Ui.Col(3, title, Ui.T(s.Shortcut ? "A file in the Startup folder" : seen ? Maker.Text(maker) : " ", 12, c: Ui.B(!s.Shortcut && seen && maker == null ? Ui.Warn : Ui.Soft)), where, last);
        var top = new Grid { ColumnDefinitions = new("Auto,*"), ColumnSpacing = 12 }; top.Children.Add(Ui.AppIcon(s.Path, 40)); Grid.SetColumn(words, 1); top.Children.Add(words);
        var off = Ui.Push(busy ? "One moment…" : "Turn off", () => say(s, false)); var fine = Ui.Push("That's fine", () => say(s, true), true); off.IsEnabled = fine.IsEnabled = !busy;
        return new Border { Width = 370, Background = Ui.B(Ui.Card), BorderBrush = Ui.B(Ui.Line), BorderThickness = new(1), CornerRadius = new(8), Padding = new(16), Child = Ui.Col(14, top, Ui.Split(Ui.T(more > 0 ? more + " more" : "", 11.5, c: Ui.B(Ui.Soft)), Ui.Row(8, off, fine))) };
    }
}
