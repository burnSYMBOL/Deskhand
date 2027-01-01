using System.Runtime.InteropServices;

namespace Deskhand;

/// <summary>One thread with a hidden window that hears the touchpad, the mouse and the keyboard shortcuts.</summary>
static unsafe class Input
{
    static nint _hwnd, _hook; internal static nint Window => _hwnd; static Thread? _thread;
    static readonly Win.Proc Proc = WndProc; static readonly Win.HookProc Hook = Mouse; static readonly Win.EventProc Front = (_, ev, w, _, _, _, _) => { SeamDrag.Changed(); try { if (ev == 3) { SetKeys(); AwakeApps.Front(); Homes.Front(w); Net.Front(w); } } catch (Exception e) { Program.Log("Shortcuts: " + e.Message); } }; // kept here so they are never collected
    static readonly Dictionary<nint, Pad?> Pads = [];
    static SwipeTracker? _swipe; static nint _target; static long _quietUntil, _lastFrame;
    public static bool HasTouchpad { get; private set; }
    /// <summary>Shortcuts Windows would not hand over, because something else has them.</summary>
    public static HashSet<Owner> Taken { get; private set; } = [];
    public static event Action? TakenChanged;
    public static void HeardTaken(HashSet<Owner> t) { if (!t.SetEquals(Taken)) { Taken = t; TakenChanged?.Invoke(); } }
    static volatile bool _paused;
    /// <summary>On while new keys are being chosen, so pressing them doesn't move a window.</summary>
    public static bool Paused { get => _paused; set { if (_paused == value) return; _paused = value; if (Program.Window) WindowSide.Send("paused", value ? "1" : "0"); else if (_thread != null) Win.PostMessageW(_hwnd, Win.WM_APP, 0, 0); } }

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
            if (Win.SetWinEventHook(3, 3, 0, Front, 0, 0, 0) == 0) Program.Log("Can't tell which app is in front."); // another window came to the front
            Win.SetWinEventHook(0x0A, 0x17, 0, Front, 0, 0, 0); // a window was moved, sized, put away or brought back
            while (Win.GetMessageW(out var m, 0, 0, 0) > 0) Win.DispatchMessageW(ref m);
        }
        catch (Exception e) { Program.Log("Input stopped: " + e); }
    }

    static nint WndProc(nint h, uint m, nint w, nint l)
    {
        try
        {
            if (m == Win.WM_INPUT) Raw(l);
            else if (m == Win.WM_HOTKEY && w >= 0 && w < _owners.Length) { if (_owners[w].Spot is { } spot) Mover.Do(spot); else if (_owners[w] == Owner.Night) Avalonia.Threading.Dispatcher.UIThread.Post(Night.Flip); else Layouts.Put(_owners[w].Layout!); }
            else if (m == Win.WM_APP) SetKeys();
        }
        catch (Exception e) { Program.Log("Input: " + e.Message); }
        return Win.DefWindowProcW(h, m, w, l);
    }

    static Owner[] _owners = []; static Combo?[] _keys = [];
    static void SetKeys()
    {
        var p = Prefs.Now;
        // An app that is left alone gets its keys back while it is in front.
        bool want = p.SnapOn && p.HotkeysOn && !_paused && !Mover.Skips(Win.GetForegroundWindow());
        var owners = Shortcuts.Owners(p).ToArray(); var next = owners.Select(o => want || o == Owner.Night && !_paused ? Shortcuts.For(o, p) : null).ToArray();
        if (next.SequenceEqual(_keys) && owners.SequenceEqual(_owners)) return;
        for (int i = 0; i < _keys.Length; i++) if (_keys[i] != null) Win.UnregisterHotKey(_hwnd, i);
        // On many keyboards Ctrl+Alt with a letter types a symbol (€, @), so there the letters Deskhand comes with are left out. The user's own choice counts.
        bool letters = ((int)Win.GetKeyboardLayout(0) & 0x3FF) == 9; var taken = new HashSet<Owner>();
        for (int i = 0; i < next.Length; i++)
            if (next[i] is { } c && (c.Key is >= 'A' and <= 'Z' && (c.Mods & 3) == 3 && !letters && owners[i].Spot is { } own && !p.Keys.ContainsKey(own) || !Win.RegisterHotKey(_hwnd, i, 0x4000u | c.Mods, c.Key))) taken.Add(owners[i]);
        _keys = next; _owners = owners;
        if (!want) taken.UnionWith(Taken.Where(o => o != Owner.Night));
        if (!_paused && !taken.SetEquals(Taken)) { Taken = taken; TakenChanged?.Invoke(); }
    }

    static bool StartSwipe()
    {
        if (!Prefs.Now.SnapOn || !Prefs.Now.SwipeOn) return false;
        if (Win.LeftDown) return false; // one finger holds the button while the other drags the window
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
            else if (m is Win.WM_LBUTTONDOWN or Win.WM_RBUTTONDOWN) { SeamDrag.Changed(); _swipe?.Cancel(); Smooth.Stop(); if (m == Win.WM_LBUTTONDOWN && SeamDrag.Down(e->Pt)) { TextBar.Hide(); return 1; } TextBar.Down(e->Pt.X, e->Pt.Y, e->Time); }
            else if (m == Win.WM_LBUTTONUP) { SeamDrag.Changed(); if (SeamDrag.Up()) return 1; TextBar.Up(e->Pt.X, e->Pt.Y, e->Time); }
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
