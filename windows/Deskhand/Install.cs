using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Microsoft.Win32;

namespace Deskhand;

/// <summary>Makes Deskhand a proper program of this PC: in the Programs folder of this account, in the Start menu, and in Settings under Apps, where it can be removed. No administrator is needed for any of it.</summary>
static class Installed
{
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Deskhand";
    internal static string Folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Deskhand");
    public static string Exe => Path.Combine(Folder, "Deskhand.exe");
    static string Data => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Deskhand");
    static string Menu => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Deskhand.lnk"); static string Desk => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "Deskhand.lnk");
    public static bool Here => Sys.Same(Environment.ProcessPath, Exe); internal static bool? Fake;
    /// <summary>Opened from a download, and the user didn't say to leave it there.</summary>
    public static bool Offer(Prefs p) => Fake ?? (OperatingSystem.IsWindows() && !Here && !p.Portable);
    public static bool Before => File.Exists(Exe);

    /// <summary>Null when it worked, or else why not.</summary>
    public static string? Put(bool desk)
    {
        try { Place(Environment.ProcessPath!, Exe); Register(); Link(Menu, true); Link(Desk, desk); return null; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException or COMException) { Program.Log("Installing: " + e); return "Windows didn't allow that: " + e.Message; }
    }
    /// <summary>A program that is running can be renamed but not overwritten. Whatever goes wrong, a working one stays. Copied as plain bytes: you opened the download already, so Windows need not ask about it again.</summary>
    internal static void Place(string from, string to)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(to)!); using (var a = new FileStream(from, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) using (var b = File.Create(to + ".new")) a.CopyTo(b);
        for (int i = 0; ; i++) try { if (File.Exists(to)) Updater.Swap(to); else File.Move(to + ".new", to); return; } catch (Exception e) when (e is IOException or UnauthorizedAccessException && i < 7 && File.Exists(to + ".new")) { Thread.Sleep(400); } // a virus scanner may still hold it
    }
    /// <summary>The entry under Settings, Apps. Written again after every update, for the version.</summary>
    public static void Register()
    {
        if (!OperatingSystem.IsWindows()) return; using var k = Registry.CurrentUser.CreateSubKey(Key); if (k.GetValue("DisplayVersion") is string v && v == Program.Version && k.GetValue("InstallLocation") is string at && at == Folder) return;
        foreach (var (n, t) in Entry(Exe, Folder, Program.Version)) k.SetValue(n, t); k.SetValue("NoModify", 1, RegistryValueKind.DWord); k.SetValue("NoRepair", 1, RegistryValueKind.DWord); k.SetValue("EstimatedSize", (int)(new FileInfo(Exe).Length / 1024), RegistryValueKind.DWord);
    }
    internal static (string, string)[] Entry(string exe, string folder, string version) => [("DisplayName", "Deskhand"), ("DisplayVersion", version), ("Publisher", "burnSYMBOL.com"), ("DisplayIcon", exe + ",0"), ("InstallLocation", folder), ("URLInfoAbout", "https://burnsymbol.com"), ("UninstallString", $"\"{exe}\" --uninstall"), ("QuietUninstallString", $"\"{exe}\" --uninstall --quiet"), ("InstallDate", DateTime.Now.ToString("yyyyMMdd"))];
    static void Link(string path, bool on)
    {
        if (!on) { if (File.Exists(path)) File.Delete(path); return; } if (!OperatingSystem.IsWindows()) return;
        var l = (IShellLink)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("00021401-0000-0000-C000-000000000046"))!)!; l.SetPath(Exe); l.SetWorkingDirectory(Folder); l.SetDescription("Deskhand"); ((IPersistFile)l).Save(path, true);
    }
    // As in Windows' shobjidl_core.h. Only some are used, but the order counts.
    [ComImport, Guid("000214F9-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellLink
    {
        void _1(); void _2(); void _3(); void _4(); void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string s); void _6(); void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string s);
        void _8(); void _9(); void _10(); void _11(); void _12(); void _13(); void _14(); void _15(); void _16(); void _17(); void SetPath([MarshalAs(UnmanagedType.LPWStr)] string s);
    }

    // ---- One Deskhand takes over from another ----
    internal static EventWaitHandle? Leave; static string Running => Path.Combine(Data, "running.txt");
    public static void Write() { try { Directory.CreateDirectory(Data); File.WriteAllText(Running, Program.Version); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } }
    /// <summary>Another Deskhand runs. A newer one that was opened by hand asks it to end and goes on, any other just shows the window of the first.</summary>
    public static bool TakeOver(Mutex one)
    {
        if (Here) return false; string had; try { had = File.ReadAllText(Running).Trim(); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { had = ""; }
        if (had == "") { Say("An older Deskhand is running. Right-click its icon by the clock and choose “Quit Deskhand”, then open this one again.", 0x40); return false; }
        return Release.Newer(Program.Version, had) && End(one);
    }
    static bool End(Mutex one) { using var e = new EventWaitHandle(false, EventResetMode.AutoReset, "Deskhand.Leave"); e.Set(); try { return one.WaitOne(15_000); } catch (AbandonedMutexException) { return true; } } // it ended without giving it back, which is fine
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern int MessageBoxW(nint w, string text, string title, uint kind);
    static int Say(string text, uint kind) => MessageBoxW(0, text, "Deskhand", kind | 0x10000);

    /// <summary>From Settings, Apps. Everything Deskhand changed in Windows is put back first.</summary>
    public static int Remove(bool quiet)
    {
        int yes = quiet ? 7 : Say("Remove Deskhand from this PC?\n\nYes: also delete its settings and everything it recorded.\nNo: remove it, but keep those for later.", 0x23); if (yes is not (6 or 7)) return 0; // 6 yes, 7 no
        using (var one = new Mutex(true, "Deskhand.One", out bool first)) if (!first && !End(one)) { if (!quiet) Say("Deskhand is still running. Quit it first.", 0x30); return 1; }
        try
        {
            Prefs.Load(); Prefs.Now.LowOn = false; Prefs.Now.SaverForce = 0; for (int i = 0; i < 3; i++) Saver.Update();
            // Blocks stay when Deskhand is closed, so they have to go now, or nobody could lift them any more. The saved settings keep the list.
            string? no = null; if (Net.Active() is { Count: > 0 } || Net.Left()) { var file = Prefs.File; Prefs.File = null; Prefs.Set(p => { p.NetOn = p.AskOn = p.LogOn = false; p.Passes = []; }); no = Task.Run(Net.Apply).Result; Prefs.File = file; }
            if (no == null && Once.On) no = Task.Run(() => Net.AskOnce(false)).Result;
            if (no != null && !quiet && Say("Some apps may still be blocked, because Windows didn't allow changing that.\n\nRemove Deskhand anyway?", 0x34) != 6) return 1;
            StartUp.Set(false); Link(Menu, false); Link(Desk, false); Registry.CurrentUser.DeleteSubKeyTree(Key, false);
            if (yes == 6 && Directory.Exists(Data)) Directory.Delete(Data, true); else File.Delete(Running);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or AggregateException or System.Security.SecurityException) { Program.Log("Removing: " + e.Message); }
        // A program can't delete itself while it runs, so Windows' command line does it a moment later. Only its own files: the folder goes only if it is empty then.
        if (Here) Process.Start(new ProcessStartInfo("cmd.exe") { Arguments = Bye(Exe, Folder), UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Path.GetTempPath() })?.Dispose();
        return 0;
    }
    internal static string Bye(string exe, string folder) => $"/d /c \"ping -n 4 127.0.0.1 >nul & del /f /q \"{exe}\" \"{exe}.old\" \"{exe}.new\" & rmdir \"{folder}\"\"";
    public static void Open() { using var _ = Process.Start(new ProcessStartInfo(Exe) { ArgumentList = { "--after", Environment.ProcessId.ToString() }, UseShellExecute = false }); }
}

public sealed partial class MainWindow
{
    string? _installNo; bool _installs; internal Func<bool, string?> Putting = Installed.Put;
    /// <summary>The first thing to see when Deskhand was opened from a download.</summary>
    Control InstallPage()
    {
        bool desk = false, again = Installed.Before; var right = Ui.Col(18, Ui.T(again ? "Update Deskhand" : "Install Deskhand", 28, FontWeight.Bold), Ui.Note((again ? "This puts version " + Program.Version + " in place of the one on this PC. Your settings stay." : "Puts Deskhand on this PC like any other program: in the Start menu, and under Apps in Windows' settings, where you can remove it.") + " It doesn't need an administrator."));
        right.Children.Add(Ui.CardOf(Ui.Option("Icon on the desktop", null, false, v => desk = v))); if (_installNo != null) right.Children.Add(Ui.Notice("alert", _installNo, Ui.Warn));
        var go = Ui.Push(_installs ? "One moment…" : again ? "Update" : "Install", async () => { if (_installs) return; _installs = true; _installNo = null; Refresh(); _installNo = await Task.Run(() => Putting(desk)); _installs = false; if (_installNo != null || Program.Headless) Refresh(); else WindowSide.Send("installed"); }, true); go.Height = 38; go.IsEnabled = !_installs;
        var stay = Ui.Push("Run it from here", () => Set(p => p.Portable = true, true)); stay.Height = 38; stay.IsEnabled = !_installs; var row = Ui.Row(10, stay, go); row.HorizontalAlignment = HorizontalAlignment.Right; right.Children.Add(row); right.VerticalAlignment = VerticalAlignment.Center; right.Margin = new(40);
        var g = new Grid { ColumnDefinitions = new("9*,11*") }; g.Children.Add(new Border { Background = Ui.B(Ui.Scene), Child = new DeskScene(true) { Margin = new(36) } }); Grid.SetColumn(right, 1); g.Children.Add(right); return g;
    }
    /// <summary>For those who said "Run it from here" and changed their mind.</summary>
    Control[] InstallRow() => (Installed.Fake != null || OperatingSystem.IsWindows() && !Installed.Here) && Prefs.Now.Portable ? [Ui.Line2("Not installed", "Deskhand runs from the place you opened it", Ui.Push("Install…", () => Set(p => p.Portable = false, true)))] : [];
}
