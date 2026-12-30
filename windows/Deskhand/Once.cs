using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Microsoft.Win32;

namespace Deskhand;

/// <summary>
/// Asks for administrator rights only once: the helper is then a Windows service that this one person may start without a question.
/// It is a small program of its own in Program Files, where only an administrator can change it. Starting Deskhand's own file, which can be anywhere, would let any program that swaps it have those rights too.
/// </summary>
static unsafe partial class Once
{
    internal static bool? Fake;
    [GeneratedRegex("^S-1-[0-9]{1,3}(-[0-9]{1,10}){1,14}\\z")] private static partial Regex Person();
    /// <summary>Who may do what: Windows and administrators everything, this person may see and start it. Null for anything that isn't a person's number.</summary>
    internal static string? Rights(string sid) => Person().IsMatch(sid) ? $"D:(A;;CCLCSWRPWPDTLOCRRC;;;SY)(A;;CCDCLCSWRPWPDTLOCRSDRCWDWO;;;BA)(A;;LCRPRC;;;{sid})" : null;
    /// <summary>The order for the helper, from the person who runs Deskhand.</summary>
    internal static string Order(bool on) => on ? "once on " + (OperatingSystem.IsWindows() ? System.Security.Principal.WindowsIdentity.GetCurrent().User?.Value : "S-1-5-21-1") : "once off";
    /// <summary>The small helper, as it is packed into Deskhand.</summary>
    internal static readonly Lazy<byte[]> Packed = new(() => { using var s = typeof(Once).Assembly.GetManifestResourceStream("helper") ?? throw new FileNotFoundException("The helper is missing from this copy of Deskhand."); var b = new byte[s.Length]; s.ReadExactly(b); return b; });

    public static bool On
    {
        get
        {
            if (Fake is { } f) return f; if (!OperatingSystem.IsWindows()) return false;
            nint m = HelperService.OpenSCManagerW(null, null, 1); if (m == 0) return false; nint s = HelperService.OpenServiceW(m, HelperService.Id, 0x14); HelperService.CloseServiceHandle(m); if (s == 0) return false; HelperService.CloseServiceHandle(s); return File.Exists(HelperService.Copy);
        }
    }
    /// <summary>Whether the one that is set up is the one packed into this Deskhand. After an update that changed it, Windows has to ask once more.</summary>
    internal static bool Current(string copy) { try { var f = new FileInfo(copy); return f.Exists && f.Length == Packed.Value.Length && File.ReadAllBytes(copy).AsSpan().SequenceEqual(Packed.Value); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; } }

    /// <summary>Starts the helper without a question. False when that isn't set up, or doesn't work.</summary>
    public static bool Start(string pipe)
    {
        if (!On || !Current(HelperService.Copy)) return false;
        nint m = HelperService.OpenSCManagerW(null, null, 1), s = m == 0 ? 0 : HelperService.OpenServiceW(m, HelperService.Id, 0x14);
        try
        {
            if (s == 0) return false;
            fixed (char* p = pipe) { char* one = p; for (int i = 0; i < 20; i++) { if (HelperService.StartServiceW(s, 1, (nint)(&one))) return true; int no = Marshal.GetLastWin32Error(); if (no != 1056) { Program.Log("Helper service: " + new System.ComponentModel.Win32Exception(no).Message); return false; } Thread.Sleep(250); } } // the one before is still ending
            return false;
        }
        finally { if (s != 0) HelperService.CloseServiceHandle(s); if (m != 0) HelperService.CloseServiceHandle(m); }
    }

    /// <summary>In a Deskhand that was given administrator rights: takes "on" and a person's number, or "off". Returns what went wrong, or null.</summary>
    public static string? Obey(string what)
    {
        if (what == "off") return HelperService.Try(HelperService.Remove);
        return what.StartsWith("on ") && Rights(what[3..]) is { } rights ? HelperService.Try(() => Install(rights)) : "Windows didn't say who you are.";
    }
    static void Install(string rights)
    {
        nint m = HelperService.OpenSCManagerW(null, null, 3); HelperService.Must(m != 0); nint s = 0;
        try
        {
            s = HelperService.OpenServiceW(m, HelperService.Id, 0xF01FF); if (s != 0) HelperService.Stop(s);
            Directory.CreateDirectory(HelperService.Folder); File.WriteAllBytes(HelperService.Copy, Packed.Value); if (Directory.Exists(HelperService.Unpacked)) Directory.Delete(HelperService.Unpacked, true);
            // Runs as Windows itself, on its own, only when started.
            if (s == 0) { s = CreateServiceW(m, HelperService.Id, "Deskhand Helper", 0xF01FF, 0x10, 3, 0, $"\"{HelperService.Copy}\" --service", null, 0, null, null, null); HelperService.Must(s != 0); }
            using (var k = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\" + HelperService.Id, true)!)
            {
                k.SetValue("Description", "Lets Deskhand block apps and hear about connections without asking for permission each time. Only runs while Deskhand needs it.");
                k.DeleteValue("Environment", false); // from 1.9.2
            }
            HelperService.Must(ConvertStringSecurityDescriptorToSecurityDescriptorW(rights, 1, out nint d, 0)); try { HelperService.Must(SetServiceObjectSecurity(s, 4, d)); } finally { LocalFree(d); }
        }
        catch { if (s != 0) HelperService.DeleteService(s); throw; } // never half of it
        finally { if (s != 0) HelperService.CloseServiceHandle(s); HelperService.CloseServiceHandle(m); }
    }
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] static extern nint CreateServiceW(nint m, string id, string name, uint access, uint type, uint start, uint error, string path, string? group, nint tag, string? needs, string? user, string? password);
    [DllImport("advapi32", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool ConvertStringSecurityDescriptorToSecurityDescriptorW(string text, uint version, out nint d, nint size);
    [DllImport("advapi32", SetLastError = true)] static extern bool SetServiceObjectSecurity(nint s, uint what, nint d);
    [DllImport("kernel32")] static extern nint LocalFree(nint p);
}
