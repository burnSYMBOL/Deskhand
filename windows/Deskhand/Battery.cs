using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;

namespace Deskhand;

/// <summary>What Windows says about the battery.</summary>
public readonly record struct Battery(int Percent, bool Plugged, bool Charging, int Seconds)
{
    [StructLayout(LayoutKind.Sequential)] struct Status { public byte Line, Flag, Percent, Saver; public int Left, Full; }
    [DllImport("kernel32")] static extern bool GetSystemPowerStatus(out Status s);
    public static Battery? Fake;
    /// <summary>Null on a PC without one.</summary>
    public static Battery? Read() => Fake ?? (OperatingSystem.IsWindows() && GetSystemPowerStatus(out var s) ? From(s.Line, s.Flag, s.Percent, s.Left) : null);
    public static Battery? From(byte line, byte flag, byte percent, int left) => flag is 255 || (flag & 128) != 0 || percent > 100 ? null : new Battery(percent, line == 1, (flag & 8) != 0, left);
    public string Words => Charging ? "Charging" : !Plugged ? "On battery" : Percent >= 100 ? "Full" : "Plugged in, not charging";
    public static string Time(int minutes) => minutes < 60 ? $"{minutes} min" : $"{minutes / 60} h {minutes % 60} min";
}

/// <summary>What a program did on battery. Without a name it is the whole PC: how much of the battery went, all the processor time, and for how long.</summary>
public sealed class Drain
{
    [JsonPropertyName("t")] public long At { get; set; }
    [JsonPropertyName("a"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public string? Name { get; set; }
    [JsonPropertyName("p"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public string? Path { get; set; }
    [JsonPropertyName("c")] public double Cpu { get; set; } // seconds
    [JsonPropertyName("g"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public double Gone { get; set; } // percent of the battery
    [JsonPropertyName("s"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public double Seconds { get; set; }
    [JsonPropertyName("u"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public bool Fresh { get; set; } // the charger was pulled out just before
    [JsonPropertyName("e"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public double Energy { get; set; } // percent of the battery, on a PC that can measure it
    [JsonPropertyName("d"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingDefault)] public string? Detail { get; set; } // which part of Windows
    [JsonIgnore] public string Id => (Path is { Length: > 0 } ? Path : Name ?? "").ToLowerInvariant();
    public Drain Copy() => (Drain)MemberwiseClone();
}

/// <summary>The energy meters many newer PCs have for the processor, the graphics in it and the memory (Windows' Energy Meter Interface). They count by themselves; reading them is all that happens here.</summary>
public static unsafe class Meter
{
    /// <summary>Joules since some moment in the past.</summary>
    public readonly record struct Count(double Processor, double Graphics, double Memory, bool Known);
    public static Count? Fake; static bool _told;
    [DllImport("cfgmgr32", CharSet = CharSet.Unicode)] static extern int CM_Get_Device_Interface_List_SizeW(out int chars, in Guid kind, string? device, int flags);
    [DllImport("cfgmgr32", CharSet = CharSet.Unicode)] static extern int CM_Get_Device_Interface_ListW(in Guid kind, string? device, char* to, int chars, int flags);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)] static extern nint CreateFileW(string name, uint access, uint share, nint safety, uint how, uint flags, nint like);
    [DllImport("kernel32", SetLastError = true)] static extern bool DeviceIoControl(nint h, uint code, void* from, int size, void* to, int room, out int got, nint overlapped);
    [DllImport("kernel32")] static extern bool CloseHandle(nint h);

    public static Count Read()
    {
        if (Fake is { } f) return f; if (!OperatingSystem.IsWindows()) return default;
        try
        {
            Guid kind = new("45BD8344-7ED6-49CF-A440-C276C933B053"); if (CM_Get_Device_Interface_List_SizeW(out int n, kind, null, 0) != 0 || n < 2) return default;
            var names = new char[n]; fixed (char* p = names) if (CM_Get_Device_Interface_ListW(kind, null, p, n, 0) != 0) return default;
            var all = new List<(string, double)>(); foreach (var d in new string(names).Split('\0', StringSplitOptions.RemoveEmptyEntries)) all.AddRange(One(d)); return Sort(all);
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException) { return default; }
    }
    static List<(string, double)> One(string device)
    {
        nint h = CreateFileW(device, 0x80000000, 3, 0, 3, 0, 0); if (h == -1) { if (!_told) { _told = true; Program.Log("Energy meter: " + Marshal.GetLastPInvokeError()); } return []; }
        try
        {
            ushort version; uint size; if (!DeviceIoControl(h, 0x224000, null, 0, &version, 2, out _, 0) || !DeviceIoControl(h, 0x224004, null, 0, &size, 4, out _, 0) || size is < 72 or > 1 << 20) return [];
            var about = new byte[size]; fixed (byte* p = about) if (!DeviceIoControl(h, 0x224008, null, 0, p, about.Length, out _, 0)) return [];
            var names = Names(version, about); if (names.Count == 0) return []; var v = new ulong[names.Count * 2]; fixed (ulong* p = v) if (!DeviceIoControl(h, 0x22400C, null, 0, p, v.Length * 8, out int got, 0) || got < v.Length * 8) return [];
            return [.. names.Select((n, i) => (n, v[i * 2] * 3.6e-9))]; // picowatt-hours
        }
        finally { CloseHandle(h); }
    }
    /// <summary>What each number of a meter stands for. Empty when it is in a form Deskhand doesn't know.</summary>
    public static List<string> Names(int version, byte[] b)
    {
        var l = new List<string>(); string Text(int at, int size) => Encoding.Unicode.GetString(b, at, size).TrimEnd('\0');
        if (version == 1) { if (b.Length < 72 || BitConverter.ToInt32(b, 0) != 0) return []; int size = BitConverter.ToUInt16(b, 70); return 72 + size > b.Length ? [] : [Text(72, size)]; }
        if (version != 2 || b.Length < 68) return []; int n = BitConverter.ToUInt16(b, 66), at = 68;
        for (int i = 0; i < n; i++) { if (at + 6 > b.Length || BitConverter.ToInt32(b, at) != 0) return []; int size = BitConverter.ToUInt16(b, at + 4); if (at + 6 + size > b.Length) return []; l.Add(Text(at + 6, size)); at += 6 + size; }
        return l;
    }
    /// <summary>Intel and AMD count the whole processor as PKG, with the graphics in it as PP1. Arm PCs count groups of cores and the graphics one by one.</summary>
    public static Count Sort(List<(string Name, double Joules)> l)
    {
        double Of(Func<string, bool> f) => l.Where(x => f(x.Name.ToUpperInvariant())).Sum(x => x.Joules);
        double memory = Of(n => n.Contains("DRAM")), whole = Of(n => n.EndsWith("_PKG")), inside = Of(n => n.EndsWith("_PP1")), cores = Of(n => n.StartsWith("CPU")), apart = Of(n => n.StartsWith("GPU"));
        return whole > 0 ? new(Math.Max(0, whole - inside), inside, memory, true) : cores > 0 ? new(cores, apart, memory, true) : default;
    }
    /// <summary>What was used in between. Unknown when the meter started over.</summary>
    public static Count Between(Count a, Count b) => a.Known && b.Known && b.Processor >= a.Processor && b.Graphics >= a.Graphics && b.Memory >= a.Memory ? new(b.Processor - a.Processor, b.Graphics - a.Graphics, b.Memory - a.Memory, true) : default;

    [StructLayout(LayoutKind.Sequential)] struct State { public byte Line, Present, Charging, Discharging, A, B, C, Tag; public uint Full, Left; public int Rate; public uint Time, Alert1, Alert2; }
    [DllImport("powrprof")] static extern int CallNtPowerInformation(int what, void* from, int size, void* to, int room);
    /// <summary>What a full battery holds and what is in it, in joules, and the watts that leave it.</summary>
    public static (double Full, double Left, double Watts) Holds()
    {
        State s; if (!OperatingSystem.IsWindows() || CallNtPowerInformation(5, null, 0, &s, sizeof(State)) != 0 || s.Present == 0 || s.Full is 0 or uint.MaxValue || s.Left == uint.MaxValue) return default;
        return (s.Full * 3.6, s.Left * 3.6, s.Discharging != 0 && s.Rate is < 0 and > -1_000_000 ? -s.Rate / 1000.0 : 0);
    }
}

/// <summary>Keeps track of what uses the battery. Windows doesn't tell ordinary programs how much energy each one takes. On a PC with energy meters the processor's part is known and shared out by
/// processor time, which Windows counts anyway; on others there is only the processor time. All of it is read when Windows says that the percentage changed or the charger came or went, and not in between.</summary>
public static unsafe class BatteryUse
{
    public const long Keep = 30L * 86400; public const string Own = "Windows", Graphics = "Graphics", Memory = "Memory", Small = "Small and ended programs", Asleep = "While asleep", Other = "Screen, Wi-Fi and other parts", Old = "Before this was split up";
    /// <summary>The picture and the explanation of what isn't a program.</summary>
    public static (string Icon, string Help) About(string part) => part switch
    {
        Own => ("grid", "The programs that belong to Windows"), Graphics => ("play", "The graphics inside the processor. It works for every program, and the meter doesn't tell for which"), Memory => ("columns", "The memory works for every program, and the meter doesn't tell for which"),
        Small => ("list", "Programs that did very little, and ones that ended before they could be read"), Asleep => ("clock", "What the battery lost while the PC slept"), Old => ("clock", "Recorded by an older version, which couldn't tell these apart"),
        _ => ("wifi", "The screen usually takes most of this. Then Wi-Fi, Bluetooth, storage, a separate graphics card, things that are plugged in, and what is lost on the way from the battery. Windows has no meters for these"),
    };
    /// <summary>What some of Windows' programs are for.</summary>
    static string Plain(string image) => image.ToLowerInvariant() switch
    {
        "dwm.exe" => "drawing the screen", "explorer.exe" => "the desktop and folders", "searchindexer.exe" or "searchhost.exe" or "searchprotocolhost.exe" or "searchfilterhost.exe" => "search", "audiodg.exe" => "sound", "tiworker.exe" or "trustedinstaller.exe" or "mousocoreworker.exe" or "usoclient.exe" => "updates",
        "msmpeng.exe" or "mpdefendercoreservice.exe" or "nissrv.exe" => "Defender", "system" => "the core of Windows", "svchost.exe" => "services", "registry" or "memory compression" => "memory upkeep", var n => n.EndsWith(".exe") ? n[..^4] : n,
    };
    public static string File = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Deskhand", "battery-use.log");
    public readonly record struct Count(double Cpu, long Started, string Image);
    static readonly Lock Gate = new(); static nint _percent, _line; static bool _on, _fresh; static (long At, int Percent, Dictionary<uint, Count> Counts, long Clock, double Busy, Meter.Count Power, double Held, bool Whole)? _last; static double _slept, _before;

    public static void Update()
    {
        lock (Gate)
        {
            bool want = Prefs.Now.BatteryUse && OperatingSystem.IsWindows() && Battery.Read() != null; if (want == _on) return; _on = want;
            if (!want) { foreach (var h in new[] { _percent, _line }) if (h != 0) PowerSettingUnregisterNotification(h); _percent = _line = 0; _last = null; return; }
            var ask = new Subscribe { Callback = &Told }; Guid percent = new("A7AD8041-B45A-4CAE-87A3-EECBB468A9E1"), line = new("5D3E9A59-E9D5-4B00-A6BD-FF34FF516548");
            uint a = PowerSettingRegisterNotification(percent, 2, ask, out _percent), b = PowerSettingRegisterNotification(line, 2, ask, out _line); if (a != 0 || b != 0) Program.Log($"Battery news: {a}, {b}");
        }
        Task.Run(() => { Trim(); Look(); });
    }
    [StructLayout(LayoutKind.Sequential)] struct Subscribe { public delegate* unmanaged[Stdcall]<nint, uint, nint, uint> Callback; public nint Context; }
    [DllImport("powrprof")] static extern uint PowerSettingRegisterNotification(in Guid setting, uint flags, in Subscribe s, out nint handle);
    [DllImport("powrprof")] static extern uint PowerSettingUnregisterNotification(nint handle);
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvStdcall)])] static uint Told(nint c, uint kind, nint setting) { Task.Run(() => Look()); return 0; }

    /// <summary>The percentage at the last look, also from before a restart. More than that at the next start means it was charged in between.</summary>
    internal static int Left
    {
        get { try { return int.TryParse(System.IO.File.ReadAllText(File + ".left"), out int n) ? n : 100; } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return 100; } }
        set { try { System.IO.File.WriteAllText(File + ".left", value.ToString(System.Globalization.CultureInfo.InvariantCulture)); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } }
    }
    static void Look(bool end = false)
    {
        lock (Gate)
            try
            {
                if (!_on || Battery.Read() is not { } b) return;
                if (_last is not { } was) { if (b.Plugged) _fresh = true; else { if (b.Percent > Left) _fresh = true; Left = b.Percent; _last = (Journal.Clock, b.Percent, Counts(), DateTime.UtcNow.ToFileTimeUtc(), Busy(), Meter.Read(), Meter.Holds().Left, false); _slept = 0; } return; }
                if (b.Percent == was.Percent && !b.Plugged && !end) return;
                var now = Counts(); double busy = Busy(); var power = Meter.Read(); var held = Meter.Holds();
                Write(Drains(was.Counts, now, was.Clock, busy - was.Busy, Meter.Between(was.Power, power), _slept, held.Full, Gone(was.Percent - b.Percent, was.Whole && !b.Plugged && !end ? 0 : was.Held, held.Left, held.Full), Journal.Clock - was.At, Journal.Clock, _fresh, Owner)); _slept = 0; Hog.Look();
                _fresh = b.Plugged; Left = b.Percent; _last = b.Plugged || end ? null : (Journal.Clock, b.Percent, now, DateTime.UtcNow.ToFileTimeUtc(), busy, power, held.Left, true);
            }
            catch (Exception e) { Program.Log("Battery use: " + e.Message); }
    }
    /// <summary>How much of the battery went, in percent. From one change of the percentage to the next that is a whole step. A stretch that began or ended somewhere in between goes by what the battery held.</summary>
    public static double Gone(int percent, double from, double to, double full) { double steps = Math.Max(0, percent); return from <= 0 || to <= 0 || full <= 0 ? steps : Math.Min(Math.Max(0, from - to) / full * 100, steps + 1); }
    /// <summary>Windows says when the PC goes to sleep and when it is back.</summary>
    public static void Sleep(bool now)
    {
        if (!_on) return; lock (Gate) { double left = Meter.Holds().Left; if (now) _before = left; else { if (_before > 0 && left > 0) _slept += Math.Max(0, _before - left); _before = 0; } }
    }
    [DllImport("kernel32")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    /// <summary>How long the processor has worked in all, in seconds, also for programs that have ended.</summary>
    public static double Busy() => OperatingSystem.IsWindows() && GetSystemTimes(out long idle, out long kernel, out long user) ? (kernel + user - idle) / 1e7 : 0; // the kernel's time includes doing nothing
    public static void Finish() => Look(true);
    public static void Clear() { lock (Gate) { _last = null; try { System.IO.File.Delete(File); } catch (IOException e) { Program.Log("Battery use: " + e.Message); } } Look(); }

    // ---- Processor time of every program ----
    [DllImport("ntdll")] static extern int NtQuerySystemInformation(int what, byte* to, uint size, out uint need);
    /// <summary>In one go, also for programs that may not be opened. Only on 64-bit Windows, the only kind Deskhand is made for.</summary>
    public static Dictionary<uint, Count> Counts()
    {
        if (!OperatingSystem.IsWindows()) return []; uint size = 1 << 20;
        for (int i = 0; i < 6; i++, size *= 2)
        {
            var b = new byte[size]; fixed (byte* p = b) { int r = NtQuerySystemInformation(5, p, size, out _); if (r == unchecked((int)0xC0000004)) continue; if (r != 0) return []; return Parse(p); }
        }
        return [];
    }
    static Dictionary<uint, Count> Parse(byte* p)
    {
        var l = new Dictionary<uint, Count>();
        while (true)
        {
            uint next = *(uint*)p, pid = (uint)*(nint*)(p + 80); int len = *(ushort*)(p + 56); var name = *(char**)(p + 64);
            if (pid != 0) l[pid] = new((*(long*)(p + 40) + *(long*)(p + 48)) / 1e7, *(long*)(p + 32), name == null ? "System" : new string(name, 0, len / 2)); // 0 is the time nothing was done
            if (next == 0) return l; p += next;
        }
    }
    /// <summary>How long each program kept the processor busy between two readings, in seconds. One that started in between counts from its start.</summary>
    public static Dictionary<uint, double> Between(Dictionary<uint, Count> a, Dictionary<uint, Count> b, long since)
    {
        var o = new Dictionary<uint, double>();
        foreach (var (pid, n) in b) if (a.TryGetValue(pid, out var w) && w.Started == n.Started) { if (n.Cpu > w.Cpu) o[pid] = n.Cpu - w.Cpu; } else if (n.Started >= since && n.Cpu > 0) o[pid] = n.Cpu;
        return o;
    }
    /// <summary>Parts of Windows count as one.</summary>
    public static AppRef Owner(uint pid, string image)
    {
        var path = pid > 4 ? Win.PathOf(pid) : null; var windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        return path == null || windows != "" && path.StartsWith(windows + "\\", StringComparison.OrdinalIgnoreCase) ? new(Own, "") : Traffic.Name(path);
    }
    /// <summary>The whole PC first, then every program, then what isn't one. Together the lines are everything.</summary>
    public static List<Drain> Drains(Dictionary<uint, Count> a, Dictionary<uint, Count> b, long since, double busy, Meter.Count power, double asleep, double full, double gone, double seconds, long at, bool fresh, Func<uint, string, AppRef> owner)
    {
        var apps = new Dictionary<string, Drain>(); var parts = new Dictionary<string, double>(); var use = Between(a, b, since); double apart = use.Values.Sum(), all = Math.Max(busy, apart), least = Math.Max(.02, all / 2000), small = all - apart, line = all / 200; // not worth asking for a name
        foreach (var (pid, s) in use)
        {
            if (s < least) { small += s; continue; } var image = b[pid].Image; var o = owner(pid, image); if (o.Path == "" && o.Name == Own) { var k = Plain(image); parts[k] = parts.GetValueOrDefault(k) + s; continue; }
            var id = (o.Path != "" ? o.Path : o.Name).ToLowerInvariant(); if (!apps.TryGetValue(id, out var d)) apps[id] = d = new() { At = at, Name = o.Name, Path = o.Path }; d.Cpu += s;
        }
        small += apps.Values.Where(d => d.Cpu < line).Sum(d => d.Cpu); bool known = power.Known && full > 0 && all > 0; double each = known ? power.Processor / all / full * 100 : 0;
        List<Drain> l = [.. apps.Values.Where(d => d.Cpu >= line).OrderByDescending(d => d.Cpu)]; void Add(string n, double cpu, double joules = 0, string? detail = null) { if (cpu > 0 || known && joules > 0) l.Add(new() { At = at, Name = n, Path = "", Cpu = cpu, Energy = known ? joules / full * 100 : 0, Detail = detail }); }
        foreach (var (k, s) in parts.Where(x => x.Value >= line).OrderByDescending(x => x.Value)) Add(Own, s, 0, k); Add(Own, parts.Values.Where(s => s < line).Sum()); if (small > 1e-6) Add(Small, small);
        foreach (var d in l) d.Energy = d.Cpu * each; Add(Graphics, 0, power.Graphics); Add(Memory, 0, power.Memory); Add(Asleep, 0, asleep);
        double sum = l.Sum(d => d.Energy), total = Math.Max(gone, sum); if (known && total > sum) Add(Other, 0, (total - sum) / 100 * full); // whole percents are coarse; the parts can't have used more than everything
        return [new() { At = at, Cpu = all, Gone = known ? total : gone, Energy = known ? total : 0, Seconds = seconds, Fresh = fresh }, .. l];
    }

    // ---- The file ----
    static string Text(IEnumerable<Drain> l) => string.Concat(l.Select(d => JsonSerializer.Serialize(d) + "\n"));
    static void Write(List<Drain> l) { Directory.CreateDirectory(System.IO.Path.GetDirectoryName(File)!); using var f = new FileStream(File, FileMode.Append, FileAccess.Write, FileShare.ReadWrite | FileShare.Delete); f.Write(Encoding.UTF8.GetBytes(Text(l))); }
    static void Trim() { lock (Gate) try { var old = Load(); var now = Trimmed(old, Journal.Clock); if (now.Count == old.Count) return; System.IO.File.WriteAllText(File + ".new", Text(now)); System.IO.File.Move(File + ".new", File, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Battery use: " + e.Message); } }
    /// <summary>Forgets after 30 days, and keeps one line per program and hour of what is older than two.</summary>
    public static List<Drain> Trimmed(List<Drain> l, long now)
    {
        var o = new List<Drain>(); var place = new Dictionary<string, Drain>();
        foreach (var d in l) { if (now - d.At >= Keep) continue; if (now - d.At <= 2 * 86400) { o.Add(d); continue; } var k = d.At / 3600 + " " + d.Id + " " + d.Detail + (d.Energy > 0); if (place.TryGetValue(k, out var x)) { x.Cpu += d.Cpu; x.Energy += d.Energy; x.Gone += d.Gone; x.Seconds += d.Seconds; x.Fresh |= d.Fresh; } else { place[k] = x = d.Copy(); o.Add(x); } }
        return o;
    }
    public static List<Drain> Load()
    {
        try { if (!System.IO.File.Exists(File)) return []; using var f = new FileStream(File, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete); using var r = new StreamReader(f); return [.. r.ReadToEnd().Split('\n').Select(Read).OfType<Drain>()]; } catch (IOException) { return []; }
        static Drain? Read(string s) { if (s.Length < 2) return null; try { return JsonSerializer.Deserialize<Drain>(s); } catch (JsonException) { return null; } }
    }

    // ---- For the page ----
    public static readonly (string Name, long Seconds)[] Spans = [("Since unplugged", 0), ("Past day", 86400), ("Past 7 days", 7 * 86400), ("Past 30 days", 30 * 86400)];
    public sealed record Share(AppRef App, double Percent, string Note = "");
    /// <summary>How much of the battery went, how long the PC ran on it, and each part: in percent of the battery where the PC can measure it, or else of the processor's work.</summary>
    public static (double Gone, double Seconds, List<Share> Apps, bool Measured) Shares(List<Drain> all, int span, long now)
    {
        long from = span == 0 ? all.FindLast(d => d.Fresh)?.At ?? 0 : now - Spans[span].Seconds; var l = all.Where(d => d.At >= from).ToList(); var whole = l.Where(d => d.Id == "").ToList(); bool measured = whole.Any(d => d.Energy > 0);
        double gone = whole.Sum(d => d.Gone), work = whole.Sum(d => d.Cpu); double Of(Drain d) => measured ? d.Energy : work > 0 ? d.Cpu / work * 100 : 0;
        var apps = l.Where(d => d.Id != "").GroupBy(d => d.Id).Select(g => new Share(new(g.First().Name!, g.First().Path ?? ""), g.Sum(Of), g.Key == Own.ToLowerInvariant() ? Note(g, Of) : "")).Where(s => s.Percent > 0).ToList();
        if (measured && gone - apps.Sum(s => s.Percent) is > .02 and var old) apps.Add(new(new(Old, ""), old)); return (gone, whole.Sum(d => d.Seconds), [.. apps.OrderByDescending(s => s.Percent)], measured);
    }
    static string Note(IEnumerable<Drain> l, Func<Drain, double> of)
    {
        var p = l.ToList(); double all = p.Sum(of); string[] n = [.. p.Where(d => d.Detail != null).GroupBy(d => d.Detail!).Where(g => g.Sum(of) > all / 20).OrderByDescending(g => g.Sum(of)).Take(3).Select(g => g.Key)];
        return n.Length == 0 ? "" : "Mostly " + (n.Length == 1 ? n[0] : string.Join(", ", n[..^1]) + " and " + n[^1]);
    }
    public static string Percent(double p) => p < .05 ? "under 0.1%" : p < 9.95 ? FormattableString.Invariant($"{p:0.0}%") : $"{Math.Round(p)}%";
}

/// <summary>The page "Battery", for PCs that have one.</summary>
public sealed partial class MainWindow
{
    bool _batPlugged; int _use = 1; StackPanel? _useRows; string _useShown = ""; (long At, Dictionary<uint, BatteryUse.Count> Counts, double Busy, Meter.Count Power)? _useBefore; (double Watts, List<BatteryUse.Share> Apps, bool Measured)? _nowUse; bool _meters; bool _reads; internal List<Drain>? Drains; TextBlock? _batPercent, _batWords; Border? _batFill; Grid? _batBar;
    Control BatteryPage()
    {
        if (Battery.Read() is not { } b) return Ui.Col(16, Head("Battery", "How full the batteries of your Bluetooth devices are."), GadgetCard()); _batPlugged = b.Plugged; _useShown = ""; _meters = Meter.Read().Known;
        _batPercent = Ui.T("", 40, FontWeight.SemiBold); _batWords = Ui.T("", 13.5, c: Ui.B(Ui.Soft)); _batWords.VerticalAlignment = VerticalAlignment.Bottom; _batWords.Margin = new(0, 0, 0, 8);
        _batFill = new Border { Background = Ui.B(Ui.Deep), CornerRadius = new(7) }; _batBar = new Grid { Height = 18, Children = { new Border { Background = Ui.B(Ui.Line), CornerRadius = new(7), [Grid.ColumnSpanProperty] = 2 }, _batFill } };
        _useRows = new StackPanel { Margin = new(0, 4, 0, 8) };
        var pick = Ui.Pick("Time", ["Right now", .. BatteryUse.Spans.Select(s => s.Name)], _use, i => { _use = i; _useBefore = null; _nowUse = null; _useShown = ""; FillUse(); BatteryLook(); });
        Button more = null!; more = Ui.Plain(Ui.Icon("more", 16, Ui.B(Ui.Soft), 3), "Options for battery use", () => { var m = new MenuFlyout(); void Add(string t, bool on, Action a) { var i = new MenuItem { Header = t, IsEnabled = on }; i.Click += (_, _) => a(); m.Items.Add(i); } Add("Clear what was recorded", Drains?.Count > 0, () => { if (!Program.Headless) WindowSide.Send("clearuse"); Drains = []; _useShown = ""; FillUse(); }); Add("Battery in Windows' settings", true, () => Launch("ms-settings:batterysaver")); m.ShowAt(more); }); more.Width = more.Height = 30;
        var head = new Border { Padding = new(16, 9), Child = Ui.Split(Ui.T(_meters ? "What used the battery" : "What worked while on battery", 13.5, FontWeight.Medium), Ui.Row(8, pick, more)) };
        FillBattery(b); FillUse(); if (!Program.Headless) Avalonia.Threading.Dispatcher.UIThread.Post(BatteryLook);
        return Ui.Col(16, Head("Battery", "See how full it is, and what has been using it."),
            Ui.Box(new Border { Padding = new(20, 16), Child = Ui.Col(12, Ui.Row(12, _batPercent, _batWords), _batBar) }), SaverCard(b), GadgetCard(),
            Ui.CardOf(head, _useRows, Ui.Option("Keep track of battery use", "Off by default. Kept only on this PC, for 30 days", Prefs.Now.BatteryUse, v => { Set(p => p.BatteryUse = v); _useShown = ""; if (!v) Set(p => p.HogOn = false); Refresh(); }), Ui.Option("Tell me when an app uses a lot of battery", "When it takes far more than it usually does. Goes by what is recorded, so that is turned on too", Prefs.Now.HogOn, v => { Set(p => { p.HogOn = v; p.BatteryUse |= v; }); _useShown = ""; Refresh(); })),
            Ui.Note(_meters ? "The PC measures what its processor uses. Each program's part goes by how much work it gave the processor. Windows has no meter for the screen, so it is together with Wi-Fi and the other parts." : "This PC doesn't let apps measure energy, so this goes by how much work each program gave the processor. The screen isn't counted, and it often takes the most."));
    }
    void FillBattery(Battery b)
    {
        if (_batPercent == null) return; _batPercent.Text = b.Percent + "%"; _batWords!.Text = b.Words + (!b.Plugged && b.Seconds > 0 ? $", about {Battery.Time(b.Seconds / 60)} left" : "");
        _batBar!.ColumnDefinitions = new($"{Math.Max(2, b.Percent)}*,{100 - Math.Max(2, b.Percent)}*"); Avalonia.Automation.AutomationProperties.SetName(_batBar, $"Battery {b.Percent} percent");
    }
    /// <summary>Every 3 seconds, only while the page is open.</summary>
    async void BatteryLook()
    {
        if (_reads || Program.Headless || _page != "Battery") return; _reads = true;
        try
        {
            if (Battery.Read() is { } b) { if (b.Plugged != _batPlugged) { Refresh(); return; } FillBattery(b); SaverLook(); } GadgetLook(); if (_batPercent == null) return; int use = _use;
            if (use > 0) { var l = await Task.Run(BatteryUse.Load); if (l.Count != Drains?.Count) { Drains = l; _useShown = ""; } }
            else
            {
                var (counts, at, busy, power) = await Task.Run(() => (BatteryUse.Counts(), DateTime.UtcNow.ToFileTimeUtc(), BatteryUse.Busy(), Meter.Read()));
                if (_useBefore is { } was && use == _use)
                {
                    double s = Math.Max(.1, (at - was.At) / 1e7); // as if a full battery held 100 joules for each second: then a percent is a watt
                    var d = await Task.Run(() => BatteryUse.Drains(was.Counts, counts, was.At, busy - was.Busy, Meter.Between(was.Power, power), 0, 100 * s, Meter.Holds().Watts, s, 1, true, BatteryUse.Owner));
                    var x = BatteryUse.Shares(d, 0, 1); double work = d[0].Cpu / s / Environment.ProcessorCount; _nowUse = (x.Gone, [.. (x.Measured ? x.Apps : x.Apps.Select(a => a with { Percent = a.Percent * work })).Where(a => a.Percent >= .05)], x.Measured); _useShown = "";
                }
                _useBefore = (at, counts, busy, power);
            }
            FillUse();
        }
        catch (Exception e) { Program.Log("Battery page: " + e.Message); }
        finally { _reads = false; }
    }
    internal void FillUse()
    {
        if (_useRows == null) return; var P = Prefs.Now; var (gone, seconds, apps, measured) = _use > 0 ? BatteryUse.Shares(Drains ?? [], _use - 1, Journal.Clock) : (_nowUse?.Watts ?? 0, 0, _nowUse?.Apps ?? [], _nowUse?.Measured ?? false); var key = _use + "|" + P.BatteryUse + Ui.Dark + apps.Count + gone; if (key == _useShown) return; _useShown = key; _useRows.Children.Clear();
        void Quiet(string t) { var x = Ui.T(t, 13, c: Ui.B(Ui.Soft)); x.HorizontalAlignment = HorizontalAlignment.Center; x.Margin = new(16, 22); _useRows.Children.Add(x); }
        if (_use == 0 && _nowUse == null) { Quiet("Measuring…"); return; } if (_use == 0 && apps.Count == 0) { Quiet("Nothing is working much right now."); return; }
        if (_use > 0 && !P.BatteryUse) { Quiet("Off. Once you turn it on, it shows what works from then on."); return; } if (_use > 0 && apps.Count == 0) { Quiet("Nothing recorded yet. Deskhand notes it while the PC runs on its battery."); return; }
        if (_use > 0) _useRows.Children.Add(new Border { Padding = new(16, 6, 16, 4), Child = Ui.Split(Ui.T($"{BatteryUse.Percent(gone)} of the battery went", 12.5, c: Ui.B(Ui.Soft)), Ui.T(Battery.Time((int)(seconds / 60)) + " on battery", 12.5, c: Ui.B(Ui.Soft))) });
        else if (measured) _useRows.Children.Add(new Border { Padding = new(16, 6, 16, 4), Child = Ui.T(FormattableString.Invariant($"{gone:0.0} W in all"), 12.5, c: Ui.B(Ui.Soft)) });
        double top = Math.Max(apps[0].Percent, .1); if (apps.Count > 14) apps = [.. apps.Take(13), new(new("Everything else", ""), apps.Skip(13).Sum(a => a.Percent))];
        foreach (var a in apps)
        {
            var name = Ui.T(a.App.Name, 13); name.TextTrimming = TextTrimming.CharacterEllipsis; double k = Math.Clamp(a.Percent / top, .02, 1); var value = Ui.T(_use == 0 ? FormattableString.Invariant($"{a.Percent:0.0}") + (measured ? " W" : "%") : BatteryUse.Percent(a.Percent), 12.5, FontWeight.Medium); value.HorizontalAlignment = HorizontalAlignment.Right;
            Control about = name; if (a.Note != "") { var n = Ui.T(a.Note, 11, c: Ui.B(Ui.Soft)); n.TextWrapping = TextWrapping.Wrap; about = Ui.Col(1, name, n); }
            var bar = new Grid { Height = 6, ColumnDefinitions = new(FormattableString.Invariant($"{k:0.###}*,{1 - k:0.###}*")), Children = { new Border { Background = Ui.B(Ui.Line, .6), CornerRadius = new(3), [Grid.ColumnSpanProperty] = 2 }, new Border { Background = Ui.B(a.App.Path == "" ? Ui.Soft : Ui.Brand), CornerRadius = new(3) } } };
            var r = new Grid { ColumnDefinitions = new("Auto,210,*,78"), ColumnSpacing = 11, Margin = new(16, 5) }; Control[] c = [a.App.Path == "" ? new Border { Width = 24, Height = 24, Child = Ui.Icon(a.App.Name == "Everything else" ? "list" : BatteryUse.About(a.App.Name).Icon, 17, Ui.B(Ui.Soft)) } : Ui.AppIcon(a.App.Path, 24), about, bar, value];
            for (int i = 0; i < c.Length; i++) { c[i].VerticalAlignment = VerticalAlignment.Center; Grid.SetColumn(c[i], i); r.Children.Add(c[i]); }
            ToolTip.SetTip(r, a.App.Path != "" ? a.App.Path : a.App.Name == "Everything else" ? "The programs further down the list" : BatteryUse.About(a.App.Name).Help); _useRows.Children.Add(r);
        }
    }
}
