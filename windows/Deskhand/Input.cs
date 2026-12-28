using System.Runtime.InteropServices;

namespace Deskhand;

/// <summary>One thread with a hidden window that hears the touchpad, the mouse and the keyboard shortcuts.</summary>
static unsafe class Input
{
    static nint _hwnd, _hook; static Thread? _thread;
    static readonly Win.Proc Proc = WndProc; static readonly Win.HookProc Hook = Mouse; // kept here so they are never collected
    static readonly Dictionary<nint, Pad?> Pads = [];
    static SwipeTracker? _swipe; static nint _target; static long _quietUntil, _lastFrame;
    public static bool HasTouchpad { get; private set; }
    public static HashSet<Spot> Taken { get; } = [];

    public record Shortcut(Spot Spot, uint Key, string Label, bool Shift = false);
    public static readonly Shortcut[] Shortcuts =
    [
        new(Spot.Full, 0x0D, "Enter"), new(Spot.Almost, 'A', "A"), new(Spot.Left, 0x25, "←"), new(Spot.Right, 0x27, "→"), new(Spot.Top, 0x26, "↑"), new(Spot.Bottom, 0x28, "↓"),
        new(Spot.TopLeft, 'U', "U"), new(Spot.TopRight, 'I', "I"), new(Spot.BottomLeft, 'J', "J"), new(Spot.BottomRight, 'K', "K"),
        new(Spot.LeftThird, 'D', "D"), new(Spot.MiddleThird, 'F', "F"), new(Spot.RightThird, 'G', "G"), new(Spot.LeftTwoThirds, 'E', "E"), new(Spot.RightTwoThirds, 'T', "T"),
        new(Spot.Center, 'C', "C"), new(Spot.Restore, 0x08, "Backspace"), new(Spot.Pair, 'S', "S"), new(Spot.NextScreen, 0x27, "→", true),
    ];
    public static string Keys(Spot s) => Shortcuts.FirstOrDefault(k => k.Spot == s) is { } k ? "Ctrl Alt " + (k.Shift ? "Shift " : "") + k.Label : "";

    public static void Start()
    {
        if (_thread != null) return;
        _thread = new Thread(Run) { IsBackground = true, Name = "input", Priority = ThreadPriority.AboveNormal };
        _thread.Start();
        Prefs.Changed += () => Win.PostMessageW(_hwnd, Win.WM_APP, 0, 0);
    }

    static void Run()
    {
        try
        {
            var inst = Win.GetModuleHandleW(null);
            var c = new Win.WndClass { Size = (uint)Marshal.SizeOf<Win.WndClass>(), Proc = Marshal.GetFunctionPointerForDelegate(Proc), Instance = inst, Name = "DeskhandInput" };
            Win.RegisterClassExW(ref c);
            _hwnd = Win.CreateWindowExW(0, "DeskhandInput", "", 0, 0, 0, 0, 0, -3, 0, inst, 0); // -3: a window only for messages
            _swipe = new SwipeTracker(StartSwipe, (r, u) => Ghost.Show(Places.Swipe(r, u, Prefs.Now.DownMinimizes), _target), EndSwipe, () => Ghost.Show(null, 0));
            var pad = new[] { new Win.RawDevice { Page = 0x0D, Usage = 0x05, Flags = 0x100, Target = _hwnd } }; // 0x100: also while another app is in front
            if (!Win.RegisterRawInputDevices(pad, 1, (uint)sizeof(Win.RawDevice))) Program.Log("Touchpad input is not available: " + Marshal.GetLastWin32Error());
            _hook = Win.SetWindowsHookExW(14, Hook, inst, 0);
            if (_hook == 0) Program.Log("Mouse input is not available: " + Marshal.GetLastWin32Error());
            SetKeys();
            while (Win.GetMessageW(out var m, 0, 0, 0) > 0) Win.DispatchMessageW(ref m);
        }
        catch (Exception e) { Program.Log("Input stopped: " + e); }
    }

    static nint WndProc(nint h, uint m, nint w, nint l)
    {
        try
        {
            if (m == Win.WM_INPUT) Raw(l);
            else if (m == Win.WM_HOTKEY && w >= 0 && w < Shortcuts.Length) Mover.Do(Shortcuts[w].Spot);
            else if (m == Win.WM_APP) SetKeys();
        }
        catch (Exception e) { Program.Log("Input: " + e.Message); }
        return Win.DefWindowProcW(h, m, w, l);
    }

    static bool _keysOn;
    static void SetKeys()
    {
        bool want = Prefs.Now.SnapOn && Prefs.Now.HotkeysOn;
        if (want == _keysOn) return;
        _keysOn = want; Taken.Clear();
        // On many keyboards Ctrl+Alt with a letter types a symbol (€, @), so letters are only used on English ones.
        bool letters = ((int)Win.GetKeyboardLayout(0) & 0x3FF) == 9;
        for (int i = 0; i < Shortcuts.Length; i++)
        {
            var k = Shortcuts[i];
            if (!want) { Win.UnregisterHotKey(_hwnd, i); continue; }
            if (k.Key is >= 'A' and <= 'Z' && !letters || !Win.RegisterHotKey(_hwnd, i, 0x4003u | (k.Shift ? 4u : 0), k.Key)) Taken.Add(k.Spot);
        }
    }

    static bool StartSwipe()
    {
        if (!Prefs.Now.SnapOn || !Prefs.Now.SwipeOn) return false;
        if (Win.GetAsyncKeyState(1) < 0) return false; // one finger holds the button while the other drags the window
        Win.GetCursorPos(out var p);
        _target = Mover.TitleBar(p);
        return _target != 0;
    }
    static void EndSwipe(double r, double u)
    {
        Ghost.Show(null, 0);
        _quietUntil = Environment.TickCount64 + 700; // scrolling keeps rolling for a moment after the fingers lift
        if (Places.Swipe(r, u, Prefs.Now.DownMinimizes) is { } s) Mover.Do(s, _target);
    }

    static nint Mouse(int code, nint w, nint l)
    {
        if (code >= 0)
        {
            int m = (int)w; var e = (Win.MouseHook*)l;
            if (e->Extra == Smooth.Mark) return Win.CallNextHookEx(0, code, w, l);
            if (m == Win.WM_MOUSEMOVE) SeamDrag.Move(e->Pt);
            if (m is Win.WM_MOUSEWHEEL or Win.WM_MOUSEHWHEEL)
            {
                // The title bar has the swipe; the page below it must not scroll too.
                if (_swipe?.Active == true && Environment.TickCount64 - _lastFrame < 1500 || Environment.TickCount64 < _quietUntil) return 1;
                if (m == Win.WM_MOUSEWHEEL && Prefs.Now is { SnapOn: true, WheelOnBar: true })
                {
                    var t = Mover.TitleBar(e->Pt);
                    if (t != 0) { _quietUntil = Environment.TickCount64 + 400; Mover.Do((short)(e->Data >> 16) > 0 ? Spot.Full : Prefs.Now.DownMinimizes ? Spot.Minimize : Spot.Restore, t); return 1; }
                }
                TextBar.Hide();
                if (Smooth.Scroll((short)(e->Data >> 16), m == Win.WM_MOUSEHWHEEL, (e->Flags & 3) != 0, e->Pt)) return 1;
            }
            else if (m is Win.WM_LBUTTONDOWN or Win.WM_RBUTTONDOWN) { _swipe?.Cancel(); Smooth.Stop(); if (m == Win.WM_LBUTTONDOWN && SeamDrag.Down(e->Pt)) { TextBar.Hide(); return 1; } TextBar.Down(e->Pt.X, e->Pt.Y, e->Time); }
            else if (m == Win.WM_LBUTTONUP) { if (SeamDrag.Up()) return 1; TextBar.Up(e->Pt.X, e->Pt.Y, e->Time); }
        }
        return Win.CallNextHookEx(0, code, w, l);
    }

    // ---- The touchpad ----

    /// <summary>How one touchpad describes its fingers.</summary>
    sealed class Pad
    {
        public required byte[] Pre;
        public List<(ushort Link, int XMin, int XMax, int YMin, int YMax, double Tall)> Fingers = [];
        public ushort CountLink;
        public List<(int, double, double)> Partial = []; public int Left;
    }

    static Pad? Describe(nint dev)
    {
        uint n = 0;
        Win.GetRawInputDeviceInfoW(dev, 0x20000005, null, ref n);
        if (n == 0) return null;
        var pre = new byte[n]; byte* caps = stackalloc byte[64];
        fixed (byte* p = pre)
        {
            if (Win.GetRawInputDeviceInfoW(dev, 0x20000005, p, ref n) == uint.MaxValue || Win.HidP_GetCaps(p, caps) != 0x110000) return null;
            ushort k = *(ushort*)(caps + 48);
            if (k == 0) return null;
            var v = new byte[k * 72]; var pad = new Pad { Pre = pre };
            fixed (byte* q = v)
            {
                if (Win.HidP_GetValueCaps(0, q, ref k, p) != 0x110000) return null;
                var xs = new Dictionary<ushort, (int, int, int)>(); var ys = new Dictionary<ushort, (int, int, int)>();
                for (int i = 0; i < k; i++)
                {
                    byte* c = q + i * 72; ushort page = *(ushort*)c, link = *(ushort*)(c + 6), usage = *(ushort*)(c + 56);
                    var range = (*(int*)(c + 40), *(int*)(c + 44), *(int*)(c + 52) - *(int*)(c + 48));
                    if (page == 1 && usage == 0x30) xs[link] = range; else if (page == 1 && usage == 0x31) ys[link] = range; else if (page == 0x0D && usage == 0x54) pad.CountLink = link;
                }
                foreach (var (link, x) in xs.OrderBy(a => a.Key)) // fingers fill the slots in this order
                    if (ys.TryGetValue(link, out var y) && x.Item2 > x.Item1 && y.Item2 > y.Item1)
                        pad.Fingers.Add((link, x.Item1, x.Item2, y.Item1, y.Item2, x.Item3 > 0 && y.Item3 > 0 ? (double)y.Item3 / x.Item3 : (double)(y.Item2 - y.Item1) / (x.Item2 - x.Item1)));
            }
            return pad.Fingers.Count > 0 ? pad : null;
        }
    }

    static byte[] _buffer = new byte[1024];
    static void Raw(nint handle)
    {
        uint size = 0; int head = 8 + 2 * nint.Size;
        Win.GetRawInputData(handle, 0x10000003, null, ref size, (uint)head);
        if (size == 0 || size > 65536) return;
        if (_buffer.Length < size) _buffer = new byte[size];
        fixed (byte* b = _buffer)
        {
            if (Win.GetRawInputData(handle, 0x10000003, b, ref size, (uint)head) == uint.MaxValue || *(uint*)b != 2) return;
            nint dev = *(nint*)(b + 8);
            if (!Pads.TryGetValue(dev, out var pad)) { Pads[dev] = pad = Describe(dev); if (pad != null) HasTouchpad = true; }
            if (pad == null) return;
            uint each = *(uint*)(b + head), many = *(uint*)(b + head + 4);
            for (uint i = 0; i < many; i++) Report(pad, b + head + 8 + i * each, each);
        }
    }

    static void Report(Pad pad, byte* r, uint len)
    {
        ushort* on = stackalloc ushort[16];
        fixed (byte* pre = pad.Pre)
        {
            // One picture of the fingers can come in several parts; only the first says how many fingers there are.
            if (Win.HidP_GetUsageValue(0, 0x0D, pad.CountLink, 0x54, out var count, pre, r, len) != 0x110000) return; // some other kind of report
            if (count > 0 || pad.Left <= 0) { pad.Partial.Clear(); pad.Left = (int)count; }
            foreach (var f in pad.Fingers)
            {
                if (pad.Left <= 0) break;
                pad.Left--;
                uint n = 16; bool down = false;
                if (Win.HidP_GetUsages(0, 0x0D, f.Link, on, ref n, pre, r, len) == 0x110000) for (int i = 0; i < n; i++) down |= on[i] == 0x42;
                if (!down) continue;
                if (Win.HidP_GetUsageValue(0, 1, f.Link, 0x30, out var x, pre, r, len) != 0x110000 || Win.HidP_GetUsageValue(0, 1, f.Link, 0x31, out var y, pre, r, len) != 0x110000) continue;
                Win.HidP_GetUsageValue(0, 0x0D, f.Link, 0x51, out var id, pre, r, len);
                pad.Partial.Add(((int)id, (double)((int)x - f.XMin) / (f.XMax - f.XMin), (double)((int)y - f.YMin) / (f.YMax - f.YMin) * f.Tall));
            }
            if (pad.Left > 0) return;
            _lastFrame = Environment.TickCount64; _swipe!.Frame(pad.Partial);
        }
    }
}
