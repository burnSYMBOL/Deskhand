using System.Collections.Concurrent;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;

namespace Deskhand;

/// <summary>One connection as Windows reports it, at the moment it is allowed or stopped. Again means an open one was only checked anew.</summary>
public readonly record struct Flow(string App, bool Stopped, bool Incoming, int Protocol, int LocalPort, IPAddress Address, int Port, bool Again)
{
    public bool Inside => IPAddress.IsLoopback(Address);
    /// <summary>Worth counting and noting. Looking up names, finding printers and the like is not.</summary>
    public bool Real => !Again && !Inside && !Address.IsIPv6LinkLocal && !Address.IsIPv6Multicast && !Address.Equals(IPAddress.Any) && !Address.Equals(IPAddress.IPv6Any)
        && !(Address.AddressFamily == AddressFamily.InterNetwork && Address.GetAddressBytes() is { } b && (b[0] >= 224 || b[3] == 255 && Protocol == 17))
        && (Protocol == 6 || Protocol == 17 && Port is not (0 or 53 or 137 or 138 or 1900 or 5353 or 5355));
}

/// <summary>Has Windows' own filter (the Windows Filtering Platform, which also carries Windows Firewall) tell about every connection. Nothing is looked at in between:
/// one thread sleeps until there is a report. Needs administrator rights, so this runs in the helper.</summary>
static unsafe class Reports
{
    [DllImport("fwpuclnt")] static extern uint FwpmEngineOpen0(char* server, uint service, void* identity, void* session, out nint engine);
    [DllImport("fwpuclnt")] static extern uint FwpmEngineClose0(nint engine);
    [DllImport("fwpuclnt")] static extern uint FwpmEngineGetOption0(nint engine, int option, out Value* value);
    [DllImport("fwpuclnt")] static extern uint FwpmEngineSetOption0(nint engine, int option, Value* value);
    [DllImport("fwpuclnt")] static extern void FwpmFreeMemory0(void** p);
    [DllImport("fwpuclnt")] static extern uint FwpmNetEventSubscribe1(nint engine, Subscription* s, Hear heard, void* context, out nint events);
    [DllImport("fwpuclnt")] static extern uint FwpmNetEventUnsubscribe0(nint engine, nint events);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)] delegate void Hear(void* context, byte* e);
    [StructLayout(LayoutKind.Sequential)] struct Value { public int Type; public ulong Number; }
    [StructLayout(LayoutKind.Sequential)] struct Template { public long From, To; public uint N; public void* Conditions; }
    [StructLayout(LayoutKind.Sequential)] internal struct Subscription { public void* Template; public uint Flags; public Guid Session; }
    // The start of Windows' FWPM_NET_EVENT2, and of what it points to for an allowed or a stopped connection.
    [StructLayout(LayoutKind.Sequential)] internal struct Event
    {
        public long Time; public uint Flags; public int Version; public byte Protocol; public Address Local, Remote; public ushort LocalPort, RemotePort; public uint Scope;
        public Blob App; public void* User; public int Family; public void* Package; public int Type; public Detail* Detail;
    }
    [StructLayout(LayoutKind.Sequential)] internal struct Blob { public uint Size; public byte* Data; }
    [StructLayout(LayoutKind.Sequential)] internal struct Address { public uint A, B, C, D; }
    [StructLayout(LayoutKind.Sequential)] internal struct Detail { public ulong Filter; public ushort Layer; public uint Reason, First, Now, Direction; public int Loop; }
    const int Collect = 0, Keywords = 1, Number = 3, Stopped = 3, Allowed = 6; const uint Allows = 16;

    /// <summary>Turns a report into a connection. Null for everything that isn't one.</summary>
    internal static Flow? Read(byte* p)
    {
        var e = (Event*)p; const uint need = 0x100 | 4 | 0x20 | 1; // the version, the other end, the program and the protocol
        if (e == null || e->Type is not (Stopped or Allowed) || e->Detail == null || (e->Flags & need) != need || e->App.Data == null || e->App.Size < 2) return null;
        bool? incoming = e->Detail->Direction switch { 1 or 0x3900 => true, 0 or 0x3901 => false, _ => null }; if (incoming == null) return null;
        IPAddress a;
        if (e->Version == 0) { uint n = e->Remote.A; a = new([(byte)(n >> 24), (byte)(n >> 16), (byte)(n >> 8), (byte)n]); }
        else if (e->Version == 1) { var b = new byte[16]; Marshal.Copy((nint)(&e->Remote), b, 0, 16); a = new(b); if (a.IsIPv4MappedToIPv6) a = a.MapToIPv4(); } else return null;
        return new(new string((char*)e->App.Data, 0, (int)(e->App.Size / 2)).TrimEnd('\0'), e->Type == Stopped, incoming.Value, e->Protocol, (e->Flags & 8) != 0 ? e->LocalPort : 0, a, (e->Flags & 16) != 0 ? e->RemotePort : 0, (e->Flags & 0x200) != 0 && e->Detail->Reason != 0);
    }

    static nint _engine, _events; static uint _before; static bool _changed; static BlockingCollection<Flow>? _queue; static volatile int _probe; static readonly ManualResetEventSlim Proof = new();
    static readonly Hear Ear = Heard; // kept, because Windows holds on to it
    static void Heard(void* context, byte* e) { try { if (Read(e) is { } f) _queue?.TryAdd(f); } catch (Exception) { } } // nothing may be thrown into Windows

    /// <summary>Starts listening, and finds out with a connection from this program to itself whether Windows really reports.</summary>
    public static void Start(Action<Flow> heard, Action<bool, string> proved)
    {
        if (_engine != 0) return;
        void Must(uint code, string what) { if (code != 0) { Stop(); throw new InvalidOperationException($"{what}: {code:x}"); } }
        Must(FwpmEngineOpen0(null, 10, null, null, out _engine), "Opening Windows' filter");
        Must(Get(Collect, out uint on), "Reading its settings"); if (on == 0) Must(Set(Collect, 1), "Turning reports on");
        Must(Get(Keywords, out _before), "Reading its settings"); Must(Set(Keywords, _before | Allows), "Asking for allowed connections"); _changed = (_before & Allows) == 0;
        var q = _queue = new(50_000);
        new Thread(() => { foreach (var f in q.GetConsumingEnumerable()) { if (f.Inside && _probe != 0 && (f.Port == _probe || f.LocalPort == _probe) && !f.Stopped) Proof.Set(); heard(f); } }) { IsBackground = true, Name = "reports" }.Start();
        var t = new Template(); var s = new Subscription { Template = &t };
        Must(FwpmNetEventSubscribe1(_engine, &s, Ear, null, out _events), "Listening");
        new Thread(() => { var no = "Windows didn't report a test connection."; bool yes = false; try { yes = Prove(); } catch (SocketException e) { no = e.Message; } proved(yes, no); }) { IsBackground = true, Name = "proof" }.Start();
    }
    static bool Prove()
    {
        for (int i = 0; i < 2; i++)
        {
            Proof.Reset(); var l = new TcpListener(IPAddress.Loopback, 0); l.Start(); _probe = ((IPEndPoint)l.LocalEndpoint).Port;
            try { using var c = new TcpClient(); c.Connect(IPAddress.Loopback, _probe); if (Proof.Wait(4000)) { _probe = 0; return true; } } finally { l.Stop(); }
        }
        _probe = 0; return false;
    }
    /// <summary>Stops listening and leaves Windows' settings as they were.</summary>
    public static void Stop()
    {
        if (_engine == 0) return;
        if (_events != 0) FwpmNetEventUnsubscribe0(_engine, _events); if (_changed) Set(Keywords, _before); _changed = false;
        FwpmEngineClose0(_engine); _engine = _events = 0; _queue?.CompleteAdding(); _queue = null;
    }
    static uint Get(int option, out uint n) { n = 0; uint r = FwpmEngineGetOption0(_engine, option, out var v); if (r == 0 && v != null) { n = (uint)v->Number; FwpmFreeMemory0((void**)&v); } return r; }
    static uint Set(int option, uint n) { var v = new Value { Type = Number, Number = n }; return FwpmEngineSetOption0(_engine, option, &v); }
}

/// <summary>Reports name a program by its disk, such as \device\harddiskvolume3\program files\a\a.exe, all in small letters.</summary>
static class Disks
{
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern uint QueryDosDeviceW(string name, char[] to, int n);
    static List<(string Drive, string Device)> _all = []; static readonly Dictionary<string, string?> Had = [];
    static List<(string, string)> Now() { var l = new List<(string, string)>(); var b = new char[1024]; for (char c = 'A'; c <= 'Z'; c++) if (QueryDosDeviceW(c + ":", b, b.Length) > 0) l.Add((c + ":", new string(b, 0, Array.IndexOf(b, '\0')))); return l; }
    /// <summary>The path people know, in its own spelling. "" for Windows itself, null when no drive has it. Only called from one thread.</summary>
    public static string? Path(string app)
    {
        if (app.Equals("System", StringComparison.OrdinalIgnoreCase)) return "";
        if (Had.TryGetValue(app, out var p)) return p;
        p = Find(app, _all) ?? Find(app, _all = Now()); if (p == null) return null; // a drive may still get its letter
        if (Had.Count > 3000) Had.Clear(); return Had[app] = Spelled(p);
    }
    internal static string? Find(string app, List<(string Drive, string Device)> disks)
    {
        if (app.Length > 2 && app[1] == ':') return app;
        if (app.StartsWith(@"\device\mup\", StringComparison.OrdinalIgnoreCase)) return @"\\" + app.Substring(12);
        foreach (var (drive, device) in disks) if (app.StartsWith(device + "\\", StringComparison.OrdinalIgnoreCase)) return drive + app.Substring(device.Length);
        return null;
    }
    static string Spelled(string p)
    {
        if (p.StartsWith(@"\\")) return p;
        try { var s = p.Substring(0, 2).ToUpperInvariant() + "\\"; foreach (var part in p.Substring(3).Split('\\')) s = Directory.EnumerateFileSystemEntries(s, part).FirstOrDefault() ?? System.IO.Path.Combine(s, part); return s; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException) { return p; }
    }
}
