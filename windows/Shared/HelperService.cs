using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;

namespace Deskhand;

/// <summary>The helper as a Windows service, for people who want to be asked for permission only once. It only runs while Deskhand needs it.</summary>
static unsafe class HelperService
{
    public const string Name = "Deskhand", Id = "DeskhandHelper";
    public static string Folder => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Deskhand");
    public static string Copy => Path.Combine(Folder, "Deskhand Helper.exe");
    /// <summary>Its notes, and what version 1.9.2 kept there.</summary>
    public static string Notes => Path.Combine(Folder, "Helper log.txt"); public static string Unpacked => Path.Combine(Folder, "Helper files");
    static readonly Regex Pipe = new(@"^Deskhand-[0-9a-f]{32}\z", RegexOptions.CultureInvariant);
    public static bool GoodPipe(string name) => Pipe.IsMatch(name);

    public static bool Removed { get; private set; }
    public static void Must(bool ok) { if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error()); }
    /// <summary>What went wrong, or null.</summary>
    public static string? Try(Action a)
    {
        try { a(); return null; }
        catch (Win32Exception e) when (e.NativeErrorCode == 1072) { return "Quit Deskhand and open it again first."; } // the old one goes away when it has ended
        catch (Exception e) when (e is Win32Exception or IOException or UnauthorizedAccessException or System.Security.SecurityException) { return "Windows didn't allow that: " + e.Message; }
    }
    /// <summary>The service that runs may only be told to go away. Setting it up is for a Deskhand that was given permission.</summary>
    public static string? Obey(string what) => what != "off" ? "Quit Deskhand and open it again first." : Removed ? null : Try(Remove);
    public static void Remove()
    {
        bool own = Sys.Same(Sys.Me, Copy); nint m = OpenSCManagerW(null, null, 1); Must(m != 0);
        nint s = OpenServiceW(m, Id, 0xF01FF); if (s != 0) { if (!own) Stop(s); bool ok = DeleteService(s); int no = Marshal.GetLastWin32Error(); CloseServiceHandle(s); if (!ok && no != 1072) { CloseServiceHandle(m); throw new Win32Exception(no); } }
        CloseServiceHandle(m); Removed = true;
        try { if (Directory.Exists(Unpacked)) Directory.Delete(Unpacked, true); File.Delete(Notes); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        if (own)
        {
            // A program that still runs can't be deleted, so Windows does that the next time it starts. Under another name, so a new one isn't taken along.
            var old = Path.Combine(Folder, $"Old helper {Guid.NewGuid():N}.exe"); File.Move(Copy, old); MoveFileExW(old, null, 4); MoveFileExW(Folder, null, 4); return; // the folder only goes if it is empty then
        }
        File.Delete(Copy); if (Directory.Exists(Folder) && !Directory.EnumerateFileSystemEntries(Folder).Any()) Directory.Delete(Folder);
    }
    public static void Stop(nint s) { if (!ControlService(s, 1, out _)) return; for (int i = 0; i < 100; i++) { if (QueryServiceStatus(s, out var now) && now.State == 1) break; Thread.Sleep(100); } Thread.Sleep(300); }

    // ---- The service itself ----
    static nint _status;
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void Main(uint n, char** a);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate uint Tell(uint what, uint kind, void* data, void* context);
    static readonly Main Begin = Run; static readonly Tell Ear = Told; // kept, because Windows holds on to them
    /// <summary>Windows starts this program as a service and says which pipe Deskhand waits at.</summary>
    public static int Serve() { fixed (char* id = Id) { var table = stackalloc nint[4]; table[0] = (nint)id; table[1] = Marshal.GetFunctionPointerForDelegate(Begin); table[2] = table[3] = 0; return StartServiceCtrlDispatcherW(table) ? 0 : 1; } }
    static void Run(uint n, char** a)
    {
        try { fixed (char* id = Id) _status = RegisterServiceCtrlHandlerExW(id, Ear, null); Say(4); if (n >= 2) Keeper.Run(new string(a[1]), Obey); }
        catch (Exception e) { Sys.Log(e.ToString()); }
        Say(1);
    }
    static uint Told(uint what, uint kind, void* data, void* context) { if (what is 1 or 5) { Say(3); Keeper.Stop(); return 0; } return what == 4 ? 0u : 120u; }
    static void Say(uint state) { var s = new Status { Type = 0x10, State = state, Accepts = state == 4 ? 5u : 0, Hint = state == 3 ? 10_000u : 0 }; SetServiceStatus(_status, &s); }

    [StructLayout(LayoutKind.Sequential)] public struct Status { public uint Type, State, Accepts, Exit, Special, Point, Hint; }
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] public static extern nint OpenSCManagerW(string? machine, string? db, uint access);
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] public static extern nint OpenServiceW(nint m, string id, uint access);
    [DllImport("advapi32", SetLastError = true)] public static extern bool StartServiceW(nint s, uint n, nint args);
    [DllImport("advapi32", SetLastError = true)] public static extern bool ControlService(nint s, uint what, out Status now);
    [DllImport("advapi32", SetLastError = true)] public static extern bool QueryServiceStatus(nint s, out Status now);
    [DllImport("advapi32")] public static extern bool CloseServiceHandle(nint h);
    [DllImport("advapi32", SetLastError = true)] public static extern bool DeleteService(nint s);
    [DllImport("advapi32", SetLastError = true)] static extern bool StartServiceCtrlDispatcherW(nint* table);
    [DllImport("advapi32", SetLastError = true)] static extern nint RegisterServiceCtrlHandlerExW(char* id, Tell told, void* context);
    [DllImport("advapi32", SetLastError = true)] static extern bool SetServiceStatus(nint h, Status* s);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool MoveFileExW(string from, string? to, uint how);
}
