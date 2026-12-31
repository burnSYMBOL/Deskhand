using System.Collections.Concurrent;
using System.Diagnostics;
using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Threading;
using Interop.UIAutomationClient;

namespace Deskhand;

/// <summary>The little bar that appears next to selected text.</summary>
static class TextBar
{
    static readonly BlockingCollection<Action> Work = [];
    static readonly Thread Worker;
    static int _downX, _downY, _lastX, _lastY, _ticket; static uint _lastUp; static Floating? _w; static Box _at; static Selected? _now;

    static TextBar()
    {
        Worker = new Thread(() => { foreach (var a in Work.GetConsumingEnumerable()) try { a(); } catch (Exception e) { Program.Log("Text bar: " + e.Message); } }) { IsBackground = true, Name = "text" };
        if (OperatingSystem.IsWindows()) Worker.SetApartmentState(ApartmentState.MTA);
        Worker.Start();
        if (OperatingSystem.IsWindows()) Work.Add(Reader.Warm); // the first time takes a while, so not when a bar is waiting for it
    }

    // These two run inside the mouse hook, so they only take notes.
    public static void Down(int x, int y, uint time) { (_downX, _downY) = (x, y); if (_w == null || !_at.Has(x, y)) Hide(); }
    public static void Up(int x, int y, uint time)
    {
        if (!Prefs.Now.BarOn || _w != null && _at.Has(x, y)) return;
        bool dragged = Math.Abs(x - _downX) + Math.Abs(y - _downY) > 6, twice = time - _lastUp < 500 && Math.Abs(x - _lastX) + Math.Abs(y - _lastY) < 8;
        (_lastUp, _lastX, _lastY) = (time, x, y);
        if (!dragged && !twice) return;
        int mine = ++_ticket;
        Work.Add(() =>
        {
            bool beam = OnText(); // looked at right away, before the cursor moves on
            var f = Win.GetForegroundWindow(); var pid = Win.Pid(f);
            if (pid == Environment.ProcessId || pid == Side.Pid || Prefs.Lists(Prefs.Now.BarSkips, Win.PathOf(pid))) return;
            var kind = Win.Class(f);
            if (Settle(last => Reader.Read(x, y, beam && last, kind), () => mine != _ticket, Thread.Sleep) is not { } s || mine != _ticket) return;
            bool paste = Clip.HasSomething;
            List<string> words = [];
            if (s is { Text: { } t, Editable: true } && Prefs.Now.BarSpell) try { words = Spelling.Ideas(t, f); } catch (Exception e) when (e is System.Runtime.InteropServices.COMException or InvalidCastException or NotSupportedException) { Program.Log("Spelling: " + e.Message); } // the bar still shows
            Dispatcher.UIThread.Post(() => { if (mine == _ticket) Show(s, paste, words); });
        });
    }
    /// <summary>An app needs a moment to select the text, some more than others. Takes the answer once it is the same twice, and after 130 ms whatever there is.</summary>
    internal static Selected? Settle(Func<bool, Selected?> read, Func<bool> dropped, Action<int> sleep)
    {
        Selected? before = null; long began = Stopwatch.GetTimestamp(); int waited = 0;
        while (true)
        {
            sleep(16); waited += 16;
            if (dropped()) return null;
            bool last = waited >= 128 || Stopwatch.GetElapsedTime(began).TotalMilliseconds >= 130;
            var s = read(last);
            if (last || s?.Text != null && s == before) return s;
            before = s;
        }
    }
    static unsafe bool OnText() { var i = new Win.CursorInfo { Size = sizeof(Win.CursorInfo) }; return Win.GetCursorInfo(ref i) && i.Cursor == Win.LoadCursorW(0, 32513); }

    public static void Hide() { _ticket++; /* also one that is still on its way */ if (_w == null) return; Dispatcher.UIThread.Post(() => { _w?.Close(); _w = null; _now = null; }); }

    static void Show(Selected s, bool paste, List<string> words)
    {
        var list = Bar.For(s, Prefs.Now.Buttons, paste);
        if (list.Count == 0 && words.Count == 0) return;
        _w?.Close(); _now = s;
        var m = Win.Monitor(Win.MonitorFromPoint(new Win.Point { X = s.Where.Left, Y = s.Where.Top }, 2)).Work;
        int room = words.Count > 0 && list.Count > 0 ? 105 : 70; bool above = s.Where.Top - room > m.Top;
        var view = View(list, Run, above, out var tip, words, Correct);
        var w = _w = new Floating(true) { Content = view, SizeToContent = SizeToContent.WidthAndHeight, Position = new PixelPoint(s.Where.Left, Math.Max(m.Top, s.Where.Top - room)) };
        w.Opacity = 0; w.Show();
        view.Measure(Size.Infinity); double k = w.RenderScaling; int bw = (int)Math.Ceiling(view.DesiredSize.Width * k), bh = (int)Math.Ceiling(view.DesiredSize.Height * k);
        int want = (s.Where.Left + s.Where.Right - bw) / 2, x = Math.Clamp(want, m.Left + 4, Math.Max(m.Left + 4, m.Right - bw - 4)), y = above ? s.Where.Top - bh + (int)(6 * k) : s.Where.Bottom - (int)(6 * k);
        tip.RenderTransform = new TranslateTransform((want - x) / k, 0);
        w.Position = new PixelPoint(x, y); _at = new(x, y, x + bw, y + bh); w.Opacity = 1;
        Watch(w);
    }

    /// <summary>Takes the bar away when you type, switch apps or leave it alone. Only looks while the bar is showing; nothing is recorded.</summary>
    static void Watch(Floating w)
    {
        var front = Win.GetForegroundWindow(); long until = Environment.TickCount64 + 7000;
        var t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(50) };
        t.Tick += (_, _) =>
        {
            if (_w != w) { t.Stop(); return; }
            Win.GetCursorPos(out var p);
            if (_at.Has(p.X, p.Y)) until = Math.Max(until, Environment.TickCount64 + 2000);
            bool typed = false;
            for (int v = 8; v < 0xE0 && !typed; v++) typed = Win.GetAsyncKeyState(v) < 0;
            if (typed || Win.GetForegroundWindow() != front || Environment.TickCount64 > until) { t.Stop(); Hide(); }
        };
        t.Start();
    }

    static IBrush Fade(Color top, Color bottom) => new LinearGradientBrush { StartPoint = new(0, 0, RelativeUnit.Relative), EndPoint = new(0, 1, RelativeUnit.Relative), GradientStops = { new(top, 0), new(bottom, 1) } }.ToImmutable();
    /// <summary>Black glass, lit from above. The accent color shows only under the cursor.</summary>
    static readonly IBrush Glass = new LinearGradientBrush { StartPoint = new(0, 0, RelativeUnit.Relative), EndPoint = new(0, 1, RelativeUnit.Relative), GradientStops = { new(Color.Parse("#4A4D55"), 0), new(Color.Parse("#26282D"), .5), new(Color.Parse("#141519"), .5), new(Color.Parse("#0B0C0F"), 1) } }.ToImmutable();

    public static Control View(List<BarButton> list, Action<BarButton> run, bool above, out Control tip, List<string>? words = null, Action<string>? pick = null)
    {
        static StackPanel Row() => new() { Orientation = Avalonia.Layout.Orientation.Horizontal, HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Center };
        static void Add(StackPanel row, Control face, string name, Action act)
        {
            if (row.Children.Count > 0) row.Children.Add(new Border { Width = 1, Height = 18, Background = Ui.B(Colors.White, .16) });
            var c = Ui.Plain(face, name, act);
            c.Height = 34; c.Padding = new(12, 0); c.CornerRadius = new(0); ToolTip.SetTip(c, name); ToolTip.SetShowDelay(c, 500);
            c.PointerEntered += (_, _) => c.Background = Fade(Accent.Mix(Accent.Now.Fill, Colors.White, .16), Accent.Now.Fill); c.PointerExited += (_, _) => c.Background = Brushes.Transparent;
            row.Children.Add(c);
        }
        var row = Row(); var rows = Ui.Col(0);
        if (words is { Count: > 0 })
        {
            var top = Row(); foreach (var w in words) Add(top, Ui.T(w, 13.5, FontWeight.SemiBold, Brushes.White), $"Change to “{w}”", () => pick?.Invoke(w));
            rows.Children.Add(top); if (list.Count > 0) rows.Children.Add(new Border { Height = 1, Background = Ui.B(Colors.White, .16) });
        }
        rows.Children.Add(row);
        foreach (var b in list) Add(row, b.Kind is Act.Cut or Act.Copy or Act.Paste ? Ui.T(b.Name, 13, FontWeight.Medium, Brushes.White) : Ui.Icon(b.Icon, 16, Brushes.White), b.Name, () => run(b));
        var box = new Border { Background = Glass, CornerRadius = new(8), BorderThickness = new(1), BorderBrush = Fade(Color.FromArgb(102, 255, 255, 255), Color.FromArgb(36, 255, 255, 255)), ClipToBounds = true, HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Center, Child = rows, BoxShadow = BoxShadows.Parse("0 3 10 0 #60000000") };
        tip = new Avalonia.Controls.Shapes.Path { Data = Geometry.Parse(above ? "M0,0 L14,0 L7,6 Z" : "M0,6 L14,6 L7,0 Z"), Fill = Ui.B(above ? Color.Parse("#0B0C0F") : Color.Parse("#4A4D55")), HorizontalAlignment = Avalonia.Layout.HorizontalAlignment.Center };
        var all = above ? Ui.Col(0, box, tip) : Ui.Col(0, tip, box);
        all.Margin = new(12);
        return all;
    }

    /// <summary>Types the picked word over the wrong one, and leaves spaces and commas around it alone.</summary>
    static void Correct(string w)
    {
        if (_now?.Text is not { } t || Spelling.WordIn(t) is not { } old) return;
        Hide(); Work.Add(() => Keyboard.Type(old.Before + w + old.After));
    }
    static void Run(BarButton b)
    {
        if (_now is not { } s) return;
        Hide();
        switch (b.Kind)
        {
            case Act.Cut: Keyboard.Ctrl('X'); break;
            case Act.Copy: Keyboard.Ctrl('C'); break;
            case Act.Paste: Keyboard.Ctrl('V'); break;
            default: Work.Add(() => { if ((s.Text ?? CopyOut()) is { Length: > 0 } t) Use(b, t, s); }); break;
        }
    }
    static void Use(BarButton b, string t, Selected s)
    {
        switch (b.Kind)
        {
            case Act.Link: Open(s.Link); break;
            case Act.Url: Open(Bar.Address(b.Value, t)); break;
            case Act.Speak: Speak(t); break;
            case Act.Upper or Act.Lower or Act.Title:
                var n = Bar.Recase(t, b.Kind);
                // Typing a line break could send a chat message, so several lines are pasted instead.
                if (!n.Contains('\n') && !n.Contains('\r')) Keyboard.Type(n);
                else if (Clip.Save() is { } old) { if (Clip.Set(n)) { Keyboard.Ctrl('V'); Thread.Sleep(400); } Clip.Restore(old); }
                break;
        }
    }
    static void Open(Uri? u) { if (u != null) Process.Start(new ProcessStartInfo(u.AbsoluteUri) { UseShellExecute = true }); }
    static dynamic? _voice;
    static void Speak(string t)
    {
        _voice ??= Activator.CreateInstance(Type.GetTypeFromProgID("SAPI.SpVoice")!);
        _voice!.Speak(t, 3); // in the background, stopping whatever it was saying
    }
    /// <summary>Copies the selection for a moment and puts the clipboard back.</summary>
    static string? CopyOut()
    {
        if (Clip.Save() is not { } old) { Program.Log("What is on the clipboard couldn't be put back, so the text wasn't copied."); return null; }
        uint n = Win.GetClipboardSequenceNumber();
        Keyboard.Ctrl('C');
        for (int i = 0; i < 20 && Win.GetClipboardSequenceNumber() == n; i++) Thread.Sleep(30);
        if (Win.GetClipboardSequenceNumber() == n) return null;
        string? t = null; for (int i = 0; i < 10 && (t = Clip.Text()) == null; i++) Thread.Sleep(30); // many apps empty the clipboard first and fill it a moment later
        Clip.Restore(old);
        return t;
    }

    /// <summary>Asks the app in front what is selected.</summary>
    static class Reader
    {
        static CUIAutomation? _ui;
        static readonly string[] Consoles = ["ConsoleWindowClass", "CASCADIA_HOSTING_WINDOW_CLASS", "mintty", "PuTTY"];

        public static void Warm() => _ui ??= new CUIAutomation();
        public static Selected? Read(int x, int y, bool beam, string window)
        {
            bool knew = false;
            try
            {
                _ui ??= new CUIAutomation();
                var e = _ui.GetFocusedElement();
                if (e == null || e.CurrentIsPassword != 0) return null; // never touch passwords
                var up = _ui.ControlViewWalker;
                for (int i = 0; i < 5 && e != null; i++, e = up.GetParentElement(e))
                {
                    if (e.GetCurrentPattern(10014) is not IUIAutomationTextPattern p) continue;
                    knew = true;
                    var sel = p.GetSelection();
                    if (sel == null || sel.Length == 0) continue;
                    var r = sel.GetElement(0); var t = r.GetText(20000);
                    if (string.IsNullOrWhiteSpace(t)) continue;
                    bool edit = r.GetAttributeValue(40015) is false;
                    return Where(r, x, y, beam) is { } at ? new Selected(t, at, edit) : null;
                }
            }
            catch (Exception e) when (e is System.Runtime.InteropServices.COMException or InvalidCastException or TimeoutException or UnauthorizedAccessException) { }
            // The app gives nothing away. The text cursor means text was probably selected. In a terminal Ctrl+C stops programs, so not there.
            return !knew && beam && !Consoles.Contains(window) ? new Selected(null, new(x - 1, y - 12, x + 1, y + 12), true) : null;
        }
        /// <summary>Null when the selection is elsewhere: the mouse dragged something else, such as a scroll bar, while old text was still selected.</summary>
        static Box? Where(IUIAutomationTextRange r, int x, int y, bool beam)
        {
            var near = new Box(x - 1, y - 12, x + 1, y + 12);
            if (r.GetBoundingRectangles() is not double[] { Length: >= 4 } a) return beam ? near : null;
            double l = double.MaxValue, t = double.MaxValue, rr = double.MinValue, b = double.MinValue;
            for (int i = 0; i + 3 < a.Length; i += 4) { l = Math.Min(l, a[i]); t = Math.Min(t, a[i + 1]); rr = Math.Max(rr, a[i] + a[i + 2]); b = Math.Max(b, a[i + 1] + a[i + 3]); }
            var box = new Box((int)l, (int)t, (int)rr, (int)b);
            // Trust the position only when it is near where the mouse was, since some apps report nonsense.
            if (!new Box(box.Left - 80, box.Top - 80, box.Right + 80, box.Bottom + 80).Has(x, y)) return beam ? near : null;
            return box.Height > 200 ? new(box.Left, near.Top, box.Right, near.Bottom) : box; // a long selection can start or end off the screen
        }
    }
}
