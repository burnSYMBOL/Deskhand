using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace Deskhand;

/// <summary>
/// Asks for administrator rights only once. The helper is then a Windows service that only runs while Deskhand needs it, and that this one person may start without a question.
/// It is a copy in Program Files, where only an administrator can change it: starting Deskhand's own file, which can be anywhere, would let any program that swaps it have those rights too.
/// A service also doesn't take over the person's own environment, and unpacks into its own folder instead of a temporary one that everybody can write to.
/// </summary>
static unsafe partial class Once
{
    const string Id = "DeskhandHelper"; internal static bool? Fake;
    static string Folder => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Deskhand");
    static string Copy => Path.Combine(Folder, "Deskhand Helper.exe"); static string Unpacked => Path.Combine(Folder, "Helper files");

    [GeneratedRegex("^S-1-[0-9]{1,3}(-[0-9]{1,10}){1,14}\\z")] private static partial Regex Person();
    [GeneratedRegex("^Deskhand-[0-9a-f]{32}\\z")] private static partial Regex Pipe();
    public static bool GoodPipe(string name) => Pipe().IsMatch(name);
    /// <summary>Who may do what: Windows and administrators everything, this person may see and start it. Null for anything that isn't a person's number.</summary>
    internal static string? Rights(string sid) => Person().IsMatch(sid) ? $"D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;LCRPRC;;;{sid})" : null;
    /// <summary>The order for the helper, from the person who runs Deskhand.</summary>
    internal static string Order(bool on) => on ? "once on " + (OperatingSystem.IsWindows() ? System.Security.Principal.WindowsIdentity.GetCurrent().User?.Value : "S-1-5-21-1") : "once off";

    public static bool On
    {
        get
        {
            if (Fake is { } f) return f; if (!OperatingSystem.IsWindows()) return false;
            nint m = Startup.OpenSCManagerW(null, null, 1); if (m == 0) return false; nint s = Startup.OpenServiceW(m, Id, 0x14); Startup.CloseServiceHandle(m); if (s == 0) return false; Startup.CloseServiceHandle(s); return File.Exists(Copy);
        }
    }
    /// <summary>Whether the copy is this very version. After an update Windows has to ask once more, because the copy has to be replaced.</summary>
    public static bool Current { get { try { return Environment.ProcessPath is { } me && new FileInfo(me).Length == new FileInfo(Copy).Length && FileVersionInfo.GetVersionInfo(me).FileVersion == FileVersionInfo.GetVersionInfo(Copy).FileVersion; } catch (IOException) { return false; } } }

    /// <summary>Starts the helper without a question. False when that isn't set up, or doesn't work.</summary>
    public static bool Start(string pipe)
    {
        if (!On || !Current) return false;
        nint m = Startup.OpenSCManagerW(null, null, 1), s = m == 0 ? 0 : Startup.OpenServiceW(m, Id, 0x14);
        try
        {
            if (s == 0) return false;
            fixed (char* p = pipe) { char* one = p; for (int i = 0; i < 20; i++) { if (Startup.StartServiceW(s, 1, (nint)(&one))) return true; int no = Marshal.GetLastWin32Error(); if (no != 1056) { Program.Log("Helper service: " + new Win32Exception(no).Message); return false; } Thread.Sleep(250); } } // the one before is still ending
            return false;
        }
        finally { if (s != 0) Startup.CloseServiceHandle(s); if (m != 0) Startup.CloseServiceHandle(m); }
    }

    // ---- In the helper, with administrator rights ----
    /// <summary>Takes "on" and a person's number, or "off". Returns what went wrong, or null.</summary>
    public static string? Obey(string what)
    {
        if (_removed) return what == "off" ? null : "Quit Deskhand and open it again first."; // the old one goes away when it has ended
        try
        {
            if (what == "off") { Remove(); return null; }
            if (what.StartsWith("on ") && Rights(what[3..]) is { } rights) { Install(rights); return null; }
            return "Windows didn't say who you are.";
        }
        catch (Win32Exception e) when (e.NativeErrorCode == 1072) { return "Quit Deskhand and open it again first."; }
        catch (Exception e) when (e is Win32Exception or IOException or UnauthorizedAccessException or System.Security.SecurityException) { return "Windows will keep asking: " + e.Message; }
    }
    static bool _removed; static FileStream? _self;
    /// <summary>Keeps hold of the very file that got the rights. An update may still rename it, but nobody can slip another one in before it is copied.</summary>
    public static void Hold() { try { _self ??= new(Environment.ProcessPath!, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Helper: " + e.Message); } }
    static void Must(bool ok) { if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error()); }
    static void Install(string rights)
    {
        var me = Environment.ProcessPath!; bool own = me.Equals(Copy, StringComparison.OrdinalIgnoreCase);
        nint m = Startup.OpenSCManagerW(null, null, 3); Must(m != 0); nint s = 0;
        try
        {
            s = Startup.OpenServiceW(m, Id, 0xF01FF); if (s != 0 && !own) Stop(s);
            if (!own) { Directory.CreateDirectory(Folder); if (_self == null) throw new IOException("Deskhand's own file could not be read."); _self.Position = 0; using (var to = new FileStream(Copy, FileMode.Create, FileAccess.Write, FileShare.None)) _self.CopyTo(to, 1 << 20); if (Directory.Exists(Unpacked)) Directory.Delete(Unpacked, true); }
            Directory.CreateDirectory(Unpacked);
            // Runs as Windows itself, on its own, only when started.
            if (s == 0) { s = CreateServiceW(m, Id, "Deskhand Helper", 0xF01FF, 0x10, 3, 0, $"\"{Copy}\" --service", null, 0, null, null, null); Must(s != 0); }
            using (var k = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\" + Id, true)!)
            {
                k.SetValue("Description", "Lets Deskhand block apps and hear about connections without asking for permission each time. Only runs while Deskhand needs it.");
                k.SetValue("Environment", new[] { "DOTNET_BUNDLE_EXTRACT_BASE_DIR=" + Unpacked, "DOTNET_EnableDiagnostics=0" }, RegistryValueKind.MultiString);
            }
            Must(ConvertStringSecurityDescriptorToSecurityDescriptorW(rights, 1, out nint d, 0)); try { Must(SetServiceObjectSecurity(s, 4, d)); } finally { LocalFree(d); }
        }
        catch { if (s != 0 && !own) DeleteService(s); throw; } // never half of it
        finally { if (s != 0) Startup.CloseServiceHandle(s); Startup.CloseServiceHandle(m); }
    }
    static void Remove()
    {
        bool own = Environment.ProcessPath!.Equals(Copy, StringComparison.OrdinalIgnoreCase); nint m = Startup.OpenSCManagerW(null, null, 1); Must(m != 0);
        nint s = Startup.OpenServiceW(m, Id, 0xF01FF); if (s != 0) { if (!own) Stop(s); bool ok = DeleteService(s); int no = Marshal.GetLastWin32Error(); Startup.CloseServiceHandle(s); if (!ok && no != 1072) { Startup.CloseServiceHandle(m); throw new Win32Exception(no); } }
        Startup.CloseServiceHandle(m);
        if (own)
        {
            // A copy that still runs can't be deleted now, so Windows does that the next time it starts. Under another name, so a new one isn't taken along.
            _removed = true; var old = Path.Combine(Folder, $"Old helper {Guid.NewGuid():N}.exe"); File.Move(Copy, old); MoveFileExW(old, null, 4);
            try { if (Directory.Exists(Unpacked)) Directory.Delete(Unpacked, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } // still in use; a later one uses it again
            MoveFileExW(Folder, null, 4); return; // only goes if it is empty then
        }
        if (Directory.Exists(Unpacked)) Directory.Delete(Unpacked, true); File.Delete(Copy); if (Directory.Exists(Folder) && !Directory.EnumerateFileSystemEntries(Folder).Any()) Directory.Delete(Folder);
    }
    static void Stop(nint s) { if (!Startup.ControlService(s, 1, out _)) return; for (int i = 0; i < 100; i++) { if (Startup.QueryServiceStatus(s, out var now) && now.State == 1) break; Thread.Sleep(100); } Thread.Sleep(300); }

    // ---- The service itself ----
    static nint _status;
    /// <summary>Windows starts this copy as a service. It does the same as the helper that is started with a question, for as long as Deskhand is connected.</summary>
    public static int Serve() { fixed (char* id = Id) { var table = stackalloc nint[4]; table[0] = (nint)id; table[1] = (nint)(delegate* unmanaged[Stdcall]<uint, char**, void>)&Run; table[2] = table[3] = 0; return StartServiceCtrlDispatcherW(table) ? 0 : 1; } }
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    static void Run(uint n, char** a)
    {
        try
        {
            fixed (char* id = Id) _status = RegisterServiceCtrlHandlerExW(id, &Told, null); Tell(4);
            if (n >= 2) Net.Helper(new string(a[1]));
        }
        catch (Exception e) { Program.Log("Helper service: " + e); }
        Tell(1);
    }
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])]
    static uint Told(uint what, uint kind, void* data, void* context) { if (what is 1 or 5) { Tell(3); Net.StopHelper(); return 0; } return what == 4 ? 0u : 120u; }
    static void Tell(uint state) { var s = new Startup.Status { Type = 0x10, State = state, Accepts = state == 4 ? 5u : 0, Hint = state == 3 ? 10_000u : 0 }; SetServiceStatus(_status, &s); }

    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] static extern nint CreateServiceW(nint m, string id, string name, uint access, uint type, uint start, uint error, string path, string? group, nint tag, string? needs, string? user, string? password);
    [DllImport("advapi32", SetLastError = true)] static extern bool DeleteService(nint s);
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string text, uint version, out nint d, nint size);
    [DllImport("advapi32", SetLastError = true)] static extern bool SetServiceObjectSecurity(nint s, uint what, nint d);
    [DllImport("advapi32", SetLastError = true)] static extern bool StartServiceCtrlDispatcherW(nint* table);
    [DllImport("advapi32", SetLastError = true)] static extern nint RegisterServiceCtrlHandlerExW(char* id, delegate* unmanaged[Stdcall]<uint, uint, void*, void*, uint> told, void* context);
    [DllImport("advapi32", SetLastError = true)] static extern bool SetServiceStatus(nint h, Startup.Status* s);
    [DllImport("kernel32")] static extern nint LocalFree(nint p);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool MoveFileExW(string from, string? to, uint how);
}
