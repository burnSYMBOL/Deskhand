using System.Runtime.InteropServices;
using System.Text;

namespace Deskhand;

/// <summary>The Windows functions Deskhand calls.</summary>
static unsafe class Win
{
    public const int WM_INPUT = 0xFF, WM_HOTKEY = 0x312, WM_NCHITTEST = 0x84, WM_MOUSEWHEEL = 0x20A, WM_MOUSEHWHEEL = 0x20E, WM_MOUSEMOVE = 0x200, WM_LBUTTONDOWN = 0x201, WM_LBUTTONUP = 0x202, WM_RBUTTONDOWN = 0x204, WM_APP = 0x8000;
    public delegate nint Proc(nint hwnd, uint msg, nint w, nint l);
    public delegate nint HookProc(int code, nint w, nint l);
    public delegate bool EnumProc(nint hwnd, nint l);

    [StructLayout(LayoutKind.Sequential)] public struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct Msg { public nint Hwnd; public uint Message; public nint W, L; public uint Time; public Point Pt; public uint Private; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct WndClass { public uint Size, Style; public nint Proc; public int ClsExtra, WndExtra; public nint Instance, Icon, Cursor, Background; public string? Menu; public string Name; public nint IconSm; }
    [StructLayout(LayoutKind.Sequential)] public struct RawDevice { public ushort Page, Usage; public uint Flags; public nint Target; }
    [StructLayout(LayoutKind.Sequential)] public struct MouseHook { public Point Pt; public uint Data, Flags, Time; public nuint Extra; }
    [StructLayout(LayoutKind.Sequential)] public struct MonitorInfo { public int Size; public Box Monitor, Work; public uint Flags; }
    [StructLayout(LayoutKind.Sequential)] public struct CursorInfo { public int Size; public uint Flags; public nint Cursor; public Point Pt; }
    [StructLayout(LayoutKind.Sequential)] public struct Key { public ushort Vk, Scan; public uint Flags, Time; public nuint Extra; }
    // The real structure is a union whose biggest member is the mouse one: 40 bytes in all on 64-bit Windows.
    [StructLayout(LayoutKind.Explicit, Size = 40)] public struct Input { [FieldOffset(0)] public uint Type; [FieldOffset(8)] public Key Key; [FieldOffset(8)] public MouseIn Mouse; }
    [StructLayout(LayoutKind.Sequential)] public struct MouseIn { public int X, Y; public uint Data, Flags, Time; public nuint Extra; }
    [StructLayout(LayoutKind.Sequential)] public struct IconInfo { public int IsIcon; public uint X, Y; public nint Mask, Color; }
    [StructLayout(LayoutKind.Sequential)] public struct BitmapHeader { public int Size, Width, Height; public short Planes, Bits; public int Compression, ImageSize, XPels, YPels, Used, Important; }

    [DllImport("user32", CharSet = CharSet.Unicode, SetLastError = true)] public static extern ushort RegisterClassExW(ref WndClass c);
    [DllImport("user32", CharSet = CharSet.Unicode, SetLastError = true)] public static extern nint CreateWindowExW(uint ex, string cls, string name, uint style, int x, int y, int w, int h, nint parent, nint menu, nint inst, nint p);
    public delegate void EventProc(nint hook, uint ev, nint h, int obj, int child, uint thread, uint time);
    [DllImport("user32")] public static extern nint SetWinEventHook(uint from, uint to, nint module, EventProc p, uint process, uint thread, uint flags);
    [DllImport("user32")] public static extern uint MapVirtualKeyW(uint code, uint type);
    [DllImport("user32")] public static extern nint DefWindowProcW(nint h, uint m, nint w, nint l);
    [DllImport("user32")] public static extern int GetMessageW(out Msg m, nint h, uint a, uint b);
    [DllImport("user32")] public static extern nint DispatchMessageW(ref Msg m);
    [DllImport("user32")] public static extern bool PostMessageW(nint h, uint m, nint w, nint l);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] public static extern nint GetModuleHandleW(string? n);
    [DllImport("user32", SetLastError = true)] public static extern nint SetWindowsHookExW(int id, HookProc p, nint mod, uint thread);
    [DllImport("user32")] public static extern bool UnhookWindowsHookEx(nint h);
    [DllImport("user32")] public static extern nint CallNextHookEx(nint h, int c, nint w, nint l);
    [DllImport("user32", SetLastError = true)] public static extern bool RegisterHotKey(nint h, int id, uint mods, uint vk);
    [DllImport("user32")] public static extern bool UnregisterHotKey(nint h, int id);
    [DllImport("user32")] public static extern nint GetKeyboardLayout(uint thread);

    [DllImport("user32", SetLastError = true)] public static extern bool RegisterRawInputDevices(RawDevice[] d, uint n, uint size);
    [DllImport("user32")] public static extern uint GetRawInputData(nint raw, uint cmd, byte* data, ref uint size, uint header);
    [DllImport("user32")] public static extern uint GetRawInputDeviceInfoW(nint dev, uint cmd, byte* data, ref uint size);
    [DllImport("hid")] public static extern int HidP_GetCaps(byte* pre, byte* caps);
    [DllImport("hid")] public static extern int HidP_GetValueCaps(int type, byte* caps, ref ushort n, byte* pre);
    [DllImport("hid")] public static extern int HidP_GetUsageValue(int type, ushort page, ushort link, ushort usage, out uint value, byte* pre, byte* report, uint len);
    [DllImport("hid")] public static extern int HidP_GetUsages(int type, ushort page, ushort link, ushort* usages, ref uint n, byte* pre, byte* report, uint len);

    [DllImport("user32")] public static extern bool GetCursorPos(out Point p);
    [DllImport("user32")] public static extern bool GetCursorInfo(ref CursorInfo i);
    [DllImport("user32")] public static extern nint LoadCursorW(nint i, nint n);
    [DllImport("user32")] public static extern nint WindowFromPoint(Point p);
    [DllImport("user32")] public static extern nint GetAncestor(nint h, uint f);
    [DllImport("user32")] public static extern nint GetForegroundWindow();
    [DllImport("user32")] public static extern bool SetForegroundWindow(nint h);
    [DllImport("user32")] public static extern bool AllowSetForegroundWindow(uint pid);
    [DllImport("user32")] public static extern bool GetWindowRect(nint h, out Box r);
    [DllImport("user32", SetLastError = true)] public static extern bool SetWindowPos(nint h, nint after, int x, int y, int w, int hh, uint f);
    [DllImport("user32")] public static extern bool ShowWindow(nint h, int c);
    [DllImport("user32")] public static extern bool IsZoomed(nint h);
    [DllImport("user32")] public static extern bool IsIconic(nint h);
    [DllImport("user32")] public static extern bool IsWindow(nint h);
    [DllImport("user32")] public static extern bool IsWindowVisible(nint h);
    [DllImport("user32")] public static extern nint GetWindow(nint h, uint c);
    [DllImport("user32")] public static extern bool EnumWindows(EnumProc p, nint l);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(nint h, StringBuilder s, int n);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern int GetClassNameW(nint h, StringBuilder s, int n);
    [DllImport("user32")] public static extern uint GetWindowThreadProcessId(nint h, out uint pid);
    [DllImport("user32", EntryPoint = "GetWindowLongPtrW")] public static extern nint GetWindowLong(nint h, int i);
    [DllImport("user32", EntryPoint = "SetWindowLongPtrW")] public static extern nint SetWindowLong(nint h, int i, nint v);
    [DllImport("user32")] public static extern nint SendMessageTimeoutW(nint h, uint m, nint w, nint l, uint f, uint ms, out nint r);
    [DllImport("user32")] public static extern uint GetDpiForWindow(nint h);
    [DllImport("user32")] public static extern nint MonitorFromWindow(nint h, uint f);
    [DllImport("user32")] public static extern nint MonitorFromPoint(Point p, uint f);
    [DllImport("user32")] public static extern bool GetMonitorInfoW(nint m, ref MonitorInfo i);
    public delegate bool MonitorProc(nint m, nint dc, nint r, nint l);
    [DllImport("user32")] public static extern bool EnumDisplayMonitors(nint dc, nint clip, MonitorProc p, nint l);
    [DllImport("dwmapi")] public static extern int DwmGetWindowAttribute(nint h, int a, out Box r, int n);
    [DllImport("dwmapi")] public static extern int DwmGetWindowAttribute(nint h, int a, out int r, int n);

    [DllImport("user32", SetLastError = true)] public static extern uint SendInput(uint n, Input[] i, int size);
    public static void Wheel(int delta, uint kind) => SendInput(1, [new() { Type = 0, Mouse = new() { Data = (uint)delta, Flags = kind, Extra = Smooth.Mark } }], sizeof(Input));
    [DllImport("user32", SetLastError = true)] public static extern bool SystemParametersInfoW(uint what, uint n, out int v, uint save);
    [DllImport("user32", SetLastError = true)] public static extern bool SystemParametersInfoW(uint what, uint n, nint v, uint save);
    [DllImport("winmm")] public static extern uint timeBeginPeriod(uint ms);
    [DllImport("winmm")] public static extern uint timeEndPeriod(uint ms);
    [DllImport("shcore")] public static extern int GetDpiForMonitor(nint m, int kind, out uint x, out uint y);
    [DllImport("iphlpapi")] public static extern uint GetExtendedUdpTable(byte* t, ref uint size, bool order, uint af, int cls, uint res);
    [DllImport("user32")] public static extern short GetAsyncKeyState(int vk);
    [DllImport("user32")] public static extern bool OpenClipboard(nint h);
    [DllImport("user32")] public static extern bool CloseClipboard();
    [DllImport("user32")] public static extern bool EmptyClipboard();
    [DllImport("user32")] public static extern nint GetClipboardData(uint f);
    [DllImport("user32", SetLastError = true)] public static extern nint SetClipboardData(uint f, nint h);
    [DllImport("user32")] public static extern bool IsClipboardFormatAvailable(uint f);
    [DllImport("user32")] public static extern int CountClipboardFormats();
    [DllImport("user32")] public static extern uint EnumClipboardFormats(uint after);
    [DllImport("user32", CharSet = CharSet.Unicode)] static extern int GetClipboardFormatNameW(uint f, StringBuilder s, int n);
    public static string FormatName(uint f) { if (f < 0xC000) return ""; var s = new StringBuilder(128); return GetClipboardFormatNameW(f, s, 128) > 0 ? s.ToString() : ""; }
    [DllImport("kernel32")] public static extern nuint GlobalSize(nint h);
    [DllImport("kernel32")] public static extern nint GlobalFree(nint h);
    [DllImport("user32")] public static extern bool SetLayeredWindowAttributes(nint h, uint key, byte alpha, uint what);
    [DllImport("user32")] static extern int GetSystemMetrics(int i);
    /// <summary>Whether the main mouse button is down, also for people who swapped the two.</summary>
    public static bool LeftDown => GetAsyncKeyState(GetSystemMetrics(23) != 0 ? 2 : 1) < 0;
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern int GetPackagesByPackageFamily(string family, ref uint count, char** names, ref uint size, char* text);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern int GetPackagePathByFullName(string name, ref uint size, char* path);
    /// <summary>Where the versions of a Store app are that this person has.</summary>
    public static List<string> StoreFolders(string family)
    {
        uint n = 0, size = 0; var l = new List<string>(); if (GetPackagesByPackageFamily(family, ref n, null, ref size, null) != 122 || n == 0) return l; // 122: this much room is needed
        var names = stackalloc char*[(int)n]; var text = new char[size];
        fixed (char* t = text)
        {
            if (GetPackagesByPackageFamily(family, ref n, names, ref size, t) != 0) return l;
            for (int i = 0; i < n; i++) { uint k = 1024; var p = new char[k]; fixed (char* c = p) if (GetPackagePathByFullName(new string(names[i]), ref k, c) == 0) l.Add(new string(c)); }
        }
        return l;
    }
    [DllImport("user32")] public static extern uint GetClipboardSequenceNumber();
    [DllImport("kernel32")] public static extern nint GlobalAlloc(uint f, nuint n);
    [DllImport("kernel32")] public static extern nint GlobalLock(nint h);
    [DllImport("kernel32")] public static extern bool GlobalUnlock(nint h);

    [DllImport("kernel32")] public static extern nint OpenProcess(uint a, bool inherit, uint pid);
    [DllImport("kernel32")] public static extern bool CloseHandle(nint h);
    [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageNameW(nint h, uint f, StringBuilder s, ref uint n);
    [DllImport("iphlpapi")] public static extern uint GetExtendedTcpTable(byte* t, ref uint size, bool order, uint af, int cls, uint res);
    [DllImport("user32", CharSet = CharSet.Unicode)] public static extern uint PrivateExtractIconsW(string f, int i, int w, int h, out nint icon, out uint id, uint n, uint flags);
    [DllImport("user32")] public static extern bool GetIconInfo(nint i, out IconInfo r);
    [DllImport("user32")] public static extern bool DestroyIcon(nint i);
    [DllImport("gdi32")] public static extern bool DeleteObject(nint o);
    [DllImport("user32")] public static extern nint GetDC(nint h);
    [DllImport("user32")] public static extern int ReleaseDC(nint h, nint dc);
    [DllImport("gdi32")] public static extern int GetDIBits(nint dc, nint bmp, uint start, uint lines, byte* bits, ref BitmapHeader h, uint use);

    public static string Title(nint h) { var s = new StringBuilder(256); GetWindowTextW(h, s, 256); return s.ToString(); }
    public static string Class(nint h) { var s = new StringBuilder(128); GetClassNameW(h, s, 128); return s.ToString(); }
    public static uint Pid(nint h) { GetWindowThreadProcessId(h, out var p); return p; }
    public static string? PathOf(uint pid) => Sys.PathOf(pid);
    /// <summary>The window as you see it, without the invisible border Windows adds around it.</summary>
    public static Box Frame(nint h) { if (DwmGetWindowAttribute(h, 9, out Box r, sizeof(Box)) == 0 && r.Width > 0) return r; GetWindowRect(h, out r); return r; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct MonitorNamed { public int Size; public Box Monitor, Work; public uint Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name; }
    [DllImport("user32", CharSet = CharSet.Unicode, EntryPoint = "GetMonitorInfoW")] static extern bool GetMonitorNamed(nint m, ref MonitorNamed i);
    public static string ScreenName(nint m) { var i = new MonitorNamed { Size = Marshal.SizeOf<MonitorNamed>(), Name = "" }; return GetMonitorNamed(m, ref i) ? i.Name : ""; }
    public static MonitorInfo Monitor(nint m) { var i = new MonitorInfo { Size = sizeof(MonitorInfo) }; GetMonitorInfoW(m, ref i); return i; }
}

/// <summary>The clipboard: text, and a copy of everything on it for a moment.</summary>
static unsafe class Clip
{
    static bool Open() { for (int i = 0; i < 10; i++) { if (Win.OpenClipboard(Input.Window)) return true; Thread.Sleep(15); } return false; }
    public static bool HasSomething => Win.CountClipboardFormats() > 0;
    const int Most = 100_000_000;
    /// <summary>Whether this kind can be kept as plain memory. Windows makes the old kinds of pictures again from the new ones.</summary>
    internal static bool Keeps(uint f, string name) => f is not (2 or 3 or 9 or 14) and not (>= 0x80 and <= 0x8F) and not (>= 0x200 and <= 0x3FF) && name is not ("DataObject" or "Ole Private Data");
    /// <summary>Everything on it, to be put back later. Null when that isn't possible: files that aren't on this PC yet, or far too much.</summary>
    public static List<(uint Kind, byte[] Data)>? Save()
    {
        var l = new List<(uint, byte[])>(); if (!HasSomething) return l; if (!Open()) return null;
        try
        {
            long sum = 0; bool lost = false;
            for (uint f = Win.EnumClipboardFormats(0); f != 0; f = Win.EnumClipboardFormats(f))
            {
                var name = Win.FormatName(f); if (name == "FileContents") return null; if (!Keeps(f, name)) { lost |= f is 3 or 14; continue; }
                var h = Win.GetClipboardData(f); if (h == 0) continue; long n = (long)Win.GlobalSize(h); if (n == 0) continue; if ((sum += n) > Most) return null;
                var p = Win.GlobalLock(h); if (p == 0) continue; try { l.Add((f, new Span<byte>((void*)p, (int)n).ToArray())); } finally { Win.GlobalUnlock(h); }
            }
            return lost && l.Count == 0 ? null : l;
        }
        finally { Win.CloseClipboard(); }
    }
    public static void Restore(List<(uint Kind, byte[] Data)> l)
    {
        if (!Open()) return;
        try { Win.EmptyClipboard(); foreach (var (f, d) in l) Put(f, d); } finally { Win.CloseClipboard(); }
    }
    static bool Put(uint f, ReadOnlySpan<byte> d)
    {
        var h = Win.GlobalAlloc(2, (nuint)d.Length); if (h == 0) return false; var p = Win.GlobalLock(h); if (p == 0) { Win.GlobalFree(h); return false; }
        d.CopyTo(new Span<byte>((void*)p, d.Length)); Win.GlobalUnlock(h); if (Win.SetClipboardData(f, h) != 0) return true; // from here on it is Windows'
        Program.Log("Clipboard: " + Marshal.GetLastWin32Error()); Win.GlobalFree(h); return false;
    }
    public static string? Text()
    {
        if (!Win.IsClipboardFormatAvailable(13) || !Open()) return null;
        try { var h = Win.GetClipboardData(13); if (h == 0) return null; var p = Win.GlobalLock(h); try { return Marshal.PtrToStringUni(p); } finally { Win.GlobalUnlock(h); } } finally { Win.CloseClipboard(); }
    }
    public static bool Set(string t)
    {
        if (!Open()) return false;
        try { Win.EmptyClipboard(); return Put(13, MemoryMarshal.AsBytes((t + "\0").AsSpan())); } finally { Win.CloseClipboard(); }
    }
}

static class Keyboard
{
    static Win.Input K(ushort vk, ushort scan, uint flags) => new() { Type = 1, Key = new() { Vk = vk, Scan = scan, Flags = flags } };
    static void Send(List<Win.Input> l) { if (l.Count > 0) Win.SendInput((uint)l.Count, l.ToArray(), Marshal.SizeOf<Win.Input>()); }
    public static void Ctrl(char letter) => Send([K(0x11, 0, 0), K(letter, 0, 0), K(letter, 0, 2), K(0x11, 0, 2)]);
    /// <summary>Types text over the selection, without touching the clipboard.</summary>
    public static void Type(string t)
    {
        var l = new List<Win.Input>();
        foreach (var c in t.Replace("\r\n", "\n"))
            if (c is '\n' or '\r') { l.Add(K(0x0D, 0, 0)); l.Add(K(0x0D, 0, 2)); } else { l.Add(K(0, c, 4)); l.Add(K(0, c, 6)); }
        Send(l);
    }
}
