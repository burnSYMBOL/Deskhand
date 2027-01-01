using System.Runtime.InteropServices;
using Avalonia.Threading;
using Microsoft.Win32;

namespace Deskhand;

/// <summary>Tells which app starts using the microphone or the camera. Windows writes that down for its own privacy page, and wakes the one thread here when it does. Deskhand never listens or looks itself.</summary>
static class Spy
{
    const string Root = @"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\"; static readonly string[] Kinds = ["microphone", "webcam"];
    static Thread? _thread; static AutoResetEvent? _stop; internal static (List<AppRef> Mic, List<AppRef> Camera)? Fake;
    [DllImport("advapi32", CharSet = CharSet.Unicode)] static extern int RegOpenKeyExW(nint root, string key, uint options, uint access, out nint h);
    [DllImport("advapi32")] static extern int RegNotifyChangeKeyValue(nint h, bool below, uint what, nint e, bool later);
    [DllImport("advapi32")] static extern int RegCloseKey(nint h);
    internal static bool On => _thread != null;

    public static void Update()
    {
        bool on = Prefs.Now.SpyOn && OperatingSystem.IsWindows(); if (on == On) return; if (!on) { _stop!.Set(); _thread = null; return; }
        var stop = _stop = new(false); _thread = new(() => { try { Listen(stop); } catch (Exception e) { Program.Log("Camera and microphone: " + e.Message); } }) { IsBackground = true, Name = "privacy", Priority = ThreadPriority.BelowNormal }; _thread.Start();
    }
    static void Listen(AutoResetEvent stop)
    {
        var keys = new List<(nint Key, int Kind, AutoResetEvent Hit)>();
        try
        {
            for (int i = 0; i < 2; i++) if (RegOpenKeyExW(unchecked((int)0x80000001), Root + Kinds[i], 0, 0x10, out var k) == 0) keys.Add((k, i, new(false)));
            void Wait((nint Key, int, AutoResetEvent Hit) k) => RegNotifyChangeKeyValue(k.Key, true, 5, k.Hit.SafeWaitHandle.DangerousGetHandle(), true); // new names and changed values, also further down
            foreach (var k in keys) Wait(k); var had = new List<AppRef>[] { Users(0), Users(1) }; WaitHandle[] all = [stop, .. keys.Select(k => k.Hit)];
            while (WaitHandle.WaitAny(all) is var i and > 0)
            {
                var k = keys[i - 1]; Wait(k); if (stop.WaitOne(150)) break; // start and end are written one after the other
                var now = Users(k.Kind); foreach (var a in New(had[k.Kind], now)) { bool camera = k.Kind == 1; Dispatcher.UIThread.Post(() => Notes.Show(Card(a, camera))); } had[k.Kind] = now;
            }
        }
        finally { foreach (var (k, _, e) in keys) { RegCloseKey(k); e.Dispose(); } }
    }
    internal static List<AppRef> New(List<AppRef> had, List<AppRef> now) => [.. now.Where(a => !had.Any(h => h.Id == a.Id && h.Name == a.Name))];
    internal static Note Card(AppRef a, bool camera) => new(camera ? "camera" : "mic", a.Name + (camera ? " is using the camera" : " is using the microphone"), "It started just now.", camera ? "camera" : "mic", a.Path);

    public static (List<AppRef> Mic, List<AppRef> Camera) Now() => Fake ?? (OperatingSystem.IsWindows() ? (Users(0), Users(1)) : ([], []));
    static List<AppRef> Users(int kind)
    {
        var l = new List<AppRef>(); if (!OperatingSystem.IsWindows()) return l;
        try
        {
            using var root = Registry.CurrentUser.OpenSubKey(Root + Kinds[kind]); if (root == null) return l; List<string>? open = null;
            bool Uses(RegistryKey? k) => k?.GetValue("LastUsedTimeStart") is long s && s > 0 && k.GetValue("LastUsedTimeStop") is long and 0;
            foreach (var n in root.GetSubKeyNames()) if (n != "NonPackaged") using (var k = root.OpenSubKey(n)) if (Uses(k)) l.Add(new(Store(n), ""));
            using var others = root.OpenSubKey("NonPackaged"); foreach (var n in others?.GetSubKeyNames() ?? []) using (var k = others!.OpenSubKey(n)) if (Uses(k) && Path(n) is var p && (open ??= [.. Sys.Running().Select(x => x.Value)]).Any(x => Sys.Same(x, p))) l.Add(Traffic.Name(p)); // one that crashed is never written down as done
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException) { Program.Log("Camera and microphone: " + e.Message); }
        return l;
    }
    /// <summary>Windows writes a path with # where the folders part.</summary>
    internal static string Path(string key) => key.Replace('#', '\\');
    /// <summary>Microsoft.WindowsCamera_8wekyb3d8bbwe is "Windows Camera".</summary>
    internal static string Store(string package) { var n = package.Split('_')[0]; n = n[(n.LastIndexOf('.') + 1)..]; return System.Text.RegularExpressions.Regex.Replace(n, "(?<=[a-z])(?=[A-Z])", " "); }
}
