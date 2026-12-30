using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Text;
using Microsoft.Win32;

namespace Deskhand;

/// <summary>A program that opens with Windows. Turning it off works as in Task Manager: Windows keeps the entry and skips it.</summary>
public sealed record StartItem(string Name, string Path, string List, bool Everyone, bool On);
/// <summary>A service. Start is 2 automatic, 3 when needed, 4 off.</summary>
public sealed record Service(string Id, string Name, string Path, int Start, bool Running, bool Own);
/// <summary>All running copies of one program.</summary>
public sealed record Group(string Name, string? Path, List<int> Pids, double Cpu, long Memory, bool Own, bool MayQuit);

public static class Startup
{
    const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run", Run32 = @"Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run", Approved = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\";
    /// <summary>For the checks and pictures.</summary>
    internal static (List<StartItem> Items, List<Service> Services, List<Group> Groups)? Fake;

    // ---- Startup items ----
    /// <summary>An odd first byte means off. No note at all means on.</summary>
    public static bool IsOn(byte[]? note) => note is not { Length: > 0 } || (note[0] & 1) == 0;
    public static byte[] Note(bool on, DateTime now) { var b = new byte[12]; b[0] = (byte)(on ? 2 : 3); if (!on) BitConverter.GetBytes(now.ToFileTimeUtc()).CopyTo(b, 4); return b; }
    /// <summary>The program in a command such as "C:\A B\c.exe" -quiet.</summary>
    public static string ProgramOf(string command, Func<string, bool> exists)
    {
        var c = command.Trim();
        if (c.StartsWith('"')) { int e = c.IndexOf('"', 1); return e > 0 ? c[1..e] : c.Trim('"'); }
        for (int i = c.IndexOf(' '); i > 0; i = c.IndexOf(' ', i + 1)) { if (exists(c[..i])) return c[..i]; if (exists(c[..i] + ".exe")) return c[..i] + ".exe"; }
        int x = c.IndexOf(".exe", StringComparison.OrdinalIgnoreCase); return x > 0 ? c[..(x + 4)] : c;
    }
    public static List<StartItem> Items()
    {
        if (Fake is { } f) return f.Items; if (!OperatingSystem.IsWindows()) return [];
        var l = new List<StartItem>();
        foreach (var (root, key, list, all) in new[] { (Registry.CurrentUser, Run, "Run", false), (Registry.LocalMachine, Run, "Run", true), (Registry.LocalMachine, Run32, "Run32", true) })
            try
            {
                using var k = root.OpenSubKey(key); using var a = root.OpenSubKey(Approved + list);
                foreach (var n in k?.GetValueNames() ?? []) if (n != "" && n != "Deskhand" && k!.GetValue(n) is string c && c.Trim() != "") l.Add(new(n, ProgramOf(Environment.ExpandEnvironmentVariables(c), File.Exists), list, all, IsOn(a?.GetValue(n) as byte[])));
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException) { Program.Log("Startup items: " + e.Message); }
        foreach (var (dir, root, all) in new[] { (Environment.SpecialFolder.Startup, Registry.CurrentUser, false), (Environment.SpecialFolder.CommonStartup, Registry.LocalMachine, true) })
            try
            {
                var d = Environment.GetFolderPath(dir); if (!Directory.Exists(d)) continue; using var a = root.OpenSubKey(Approved + "StartupFolder");
                foreach (var p in Directory.GetFiles(d)) { var n = System.IO.Path.GetFileName(p); if (!n.Equals("desktop.ini", StringComparison.OrdinalIgnoreCase)) l.Add(new(n, p, "StartupFolder", all, IsOn(a?.GetValue(n) as byte[]))); }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException) { Program.Log("Startup folder: " + e.Message); }
        return [.. l.OrderBy(i => i.Name, StringComparer.CurrentCultureIgnoreCase)];
    }
    public static string? Set(StartItem i, bool on)
    {
        if (!OperatingSystem.IsWindows()) return null;
        if (i.Everyone) return Admin("startup", i.List, i.Name, on ? "on" : "off");
        try { Mark(Registry.CurrentUser, i.List, i.Name, on); return null; } catch (Exception e) { return "Windows didn't allow that: " + e.Message; }
    }
    [SupportedOSPlatform("windows")] static void Mark(RegistryKey root, string list, string name, bool on) { using var k = root.CreateSubKey(Approved + list); k.SetValue(name, Note(on, DateTime.UtcNow), RegistryValueKind.Binary); }

    // ---- Services ----
    /// <summary>Whether a service belongs to Windows. Those are shown, but can't be changed here.</summary>
    public static bool IsOwn(string image, string windows) { var p = ServicePath(image, windows); return p == "" || p.StartsWith(windows.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase); }
    public static string ServicePath(string image, string windows)
    {
        var p = ProgramOf(image.Replace("%SystemRoot%", windows, StringComparison.OrdinalIgnoreCase), _ => false); if (p.StartsWith(@"\??\")) p = p[4..];
        if (p.StartsWith(@"\SystemRoot\", StringComparison.OrdinalIgnoreCase)) p = windows + p[11..]; else if (p.StartsWith("system32", StringComparison.OrdinalIgnoreCase)) p = windows + "\\" + p;
        return p;
    }
    public static unsafe List<Service> Services()
    {
        if (Fake is { } f) return f.Services; if (!OperatingSystem.IsWindows()) return [];
        var l = new List<Service>(); var win = Environment.GetFolderPath(Environment.SpecialFolder.Windows); nint m = OpenSCManagerW(null, null, 4); if (m == 0) return l;
        try
        {
            uint more = 0; EnumServicesStatusExW(m, 0, 0x30, 3, null, 0, out uint need, out _, ref more, null);
            for (int tries = 0; tries < 4; tries++)
            {
                var b = new byte[need + 16384]; more = 0;
                fixed (byte* p = b)
                {
                    if (!EnumServicesStatusExW(m, 0, 0x30, 3, p, (uint)b.Length, out uint extra, out uint n, ref more, null)) { need = (uint)b.Length + extra; continue; }
                    var e = (Entry*)p;
                    for (int i = 0; i < n; i++)
                    {
                        var id = new string(e[i].Id); using var k = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\" + id); if (k == null) continue;
                        var image = k.GetValue("ImagePath") as string ?? ""; l.Add(new(id, new string(e[i].Name), ServicePath(image, win), k.GetValue("Start") is int s ? s : 3, e[i].State == 4, IsOwn(image, win)));
                    }
                    break;
                }
            }
        }
        finally { CloseServiceHandle(m); }
        return [.. l.OrderBy(s => s.Name, StringComparer.CurrentCultureIgnoreCase)];
    }
    /// <param name="what">start, stop, 2, 3 or 4</param>
    public static string? Change(Service s, string what) => s.Own ? "Services of Windows can't be changed here." : Admin("service", s.Id, what);

    // ---- With administrator rights ----
    /// <summary>Asks for administrator rights for this one change. Called from the window, so Windows shows its question in front.</summary>
    static string? Admin(params string[] a)
    {
        try
        {
            using var p = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, "--change " + Pack(a)) { UseShellExecute = true, Verb = "runas" })!;
            if (!p.WaitForExit(40_000)) return "Windows is still working on it. Look again in a moment.";
            return p.ExitCode == 0 ? null : "That didn't work: " + new Win32Exception(p.ExitCode).Message;
        }
        catch (Win32Exception e) { return e.NativeErrorCode == 1223 ? "Nothing was changed, because Windows was not given permission." : "That didn't work: " + e.Message; }
    }
    public static string Pack(string[] a) => Convert.ToHexString(Encoding.UTF8.GetBytes(string.Join('\0', a)));
    public static string[]? Unpack(string s) { try { return Encoding.UTF8.GetString(Convert.FromHexString(s)).Split('\0'); } catch (FormatException) { return null; } }
    /// <summary>What the copy with administrator rights does. It takes these few requests and nothing else.</summary>
    public static int Perform(string packed)
    {
        if (!OperatingSystem.IsWindows()) return 1;
        try
        {
            switch (Unpack(packed))
            {
                case ["startup", "Run" or "Run32" or "StartupFolder", { Length: > 0 }, "on" or "off"] a: Mark(Registry.LocalMachine, a[1], a[2], a[3] == "on"); return 0;
                case ["service", { Length: > 0 } id, var what]:
                    if (Services().FirstOrDefault(s => s.Id.Equals(id, StringComparison.OrdinalIgnoreCase)) is not { Own: false } s) return 5;
                    return Work(s.Id, what);
                default: return 87;
            }
        }
        catch (Exception e) { Program.Log("Change: " + e.Message); return e is Win32Exception w && w.NativeErrorCode != 0 ? w.NativeErrorCode : 5; }
    }
    static unsafe int Work(string id, string what)
    {
        nint m = OpenSCManagerW(null, null, 1); if (m == 0) return Marshal.GetLastWin32Error(); nint s = OpenServiceW(m, id, 0x2 | 0x4 | 0x10 | 0x20);
        try
        {
            if (s == 0) return Marshal.GetLastWin32Error();
            bool ok = what switch { "start" => StartServiceW(s, 0, 0), "stop" => ControlService(s, 1, out _), "2" or "3" or "4" => ChangeServiceConfigW(s, uint.MaxValue, (uint)(what[0] - '0'), uint.MaxValue, null, null, 0, null, null, null, null), _ => false };
            if (!ok) return Marshal.GetLastWin32Error() is var e and not 0 ? e : 87;
            uint want = what == "start" ? 4u : what == "stop" ? 1u : 0; for (int i = 0; want != 0 && i < 100; i++) { if (QueryServiceStatus(s, out var now) && now.State == want) break; Thread.Sleep(100); }
            return 0;
        }
        finally { if (s != 0) CloseServiceHandle(s); CloseServiceHandle(m); }
    }
    [StructLayout(LayoutKind.Sequential)] unsafe struct Entry { public char* Id, Name; public uint Type, State, Accepts, Exit, Special, Point, Hint, Pid, Flags; }
    [StructLayout(LayoutKind.Sequential)] internal struct Status { public uint Type, State, Accepts, Exit, Special, Point, Hint; }
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] internal static extern nint OpenSCManagerW(string? machine, string? db, uint access);
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] internal static extern nint OpenServiceW(nint m, string id, uint access);
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] static extern unsafe bool EnumServicesStatusExW(nint m, int level, uint type, uint state, byte* b, uint size, out uint need, out uint n, ref uint resume, string? group);
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool ChangeServiceConfigW(nint s, uint type, uint start, uint error, string? path, string? group, nint tag, string? needs, string? user, string? password, string? name);
    [DllImport("advapi32", SetLastError = true)] internal static extern bool StartServiceW(nint s, uint n, nint args);
    [DllImport("advapi32", SetLastError = true)] internal static extern bool ControlService(nint s, uint what, out Status now);
    [DllImport("advapi32", SetLastError = true)] internal static extern bool QueryServiceStatus(nint s, out Status now);
    [DllImport("advapi32")] internal static extern bool CloseServiceHandle(nint h);

    // ---- Processes ----
    static Dictionary<int, TimeSpan> _used = []; static long _at;
    /// <summary>Reads what runs now. The processor share is counted since the last look, so the first one shows none.</summary>
    public static List<Group> Processes()
    {
        if (Fake is { } f) return f.Groups; if (!OperatingSystem.IsWindows()) return [];
        long now = Stopwatch.GetTimestamp(); double gone = _at == 0 ? 0 : Stopwatch.GetElapsedTime(_at, now).TotalSeconds; var used = new Dictionary<int, TimeSpan>(); var l = new List<(string Name, string? Path, int Pid, double Cpu, long Memory)>();
        foreach (var p in Process.GetProcesses())
            using (p)
                try
                {
                    if (p.Id is 0 or 4) continue; double cpu = 0;
                    try { var t = p.TotalProcessorTime; used[p.Id] = t; if (gone > 0 && _used.TryGetValue(p.Id, out var b) && t > b) cpu = (t - b).TotalSeconds / gone / Environment.ProcessorCount * 100; } catch (Exception e) when (e is Win32Exception or InvalidOperationException) { }
                    l.Add((p.ProcessName, Win.PathOf((uint)p.Id), p.Id, cpu, p.PrivateMemorySize64));
                }
                catch (InvalidOperationException) { } // it has just ended
        (_used, _at) = (used, now);
        return Groups(l, Environment.GetFolderPath(Environment.SpecialFolder.Windows), Environment.ProcessPath);
    }
    public static List<Group> Groups(IEnumerable<(string Name, string? Path, int Pid, double Cpu, long Memory)> l, string windows, string? me) =>
        [.. l.GroupBy(p => p.Path?.ToLowerInvariant() ?? p.Name).Select(g =>
        {
            var a = g.First(); bool own = a.Path == null || a.Path.StartsWith(windows.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase);
            return new Group(a.Name, a.Path, [.. g.Select(p => p.Pid)], g.Sum(p => p.Cpu), g.Sum(p => p.Memory), own, !own && !string.Equals(a.Path, me, StringComparison.OrdinalIgnoreCase));
        })];
    /// <summary>Asks nicely first, so a program can still offer to save. Force ends it at once.</summary>
    public static string? Quit(Group g, bool force)
    {
        if (!g.MayQuit) return null; bool asked = false; string? no = null;
        foreach (var id in g.Pids)
            try { using var p = Process.GetProcessById(id); if (!string.Equals(Win.PathOf((uint)id), g.Path, StringComparison.OrdinalIgnoreCase)) continue; /* the number belongs to another program by now */ if (force) { p.Kill(); asked = true; } else asked |= p.CloseMainWindow(); }
            catch (ArgumentException) { } catch (Exception e) when (e is Win32Exception or InvalidOperationException) { no = $"Windows didn't let Deskhand end {g.Name}."; }
        return no ?? (asked ? null : $"{g.Name} has no window to close. Use Force quit to end it.");
    }
}
