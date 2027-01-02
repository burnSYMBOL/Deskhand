using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Deskhand;

public enum Spot { Full, Almost, Left, Right, Top, Bottom, TopLeft, TopRight, BottomLeft, BottomRight, LeftThird, MiddleThird, RightThird, LeftTwoThirds, RightTwoThirds, Center, Restore, NextScreen, Pair, Minimize }

[StructLayout(LayoutKind.Sequential)]
public record struct Box(int Left, int Top, int Right, int Bottom)
{
    public readonly int Width => Right - Left;
    public readonly int Height => Bottom - Top;
    public readonly bool Has(int x, int y) => x >= Left && x < Right && y >= Top && y < Bottom;
    public readonly bool Near(Box o, int by = 3) => Math.Abs(Left - o.Left) <= by && Math.Abs(Top - o.Top) <= by && Math.Abs(Right - o.Right) <= by && Math.Abs(Bottom - o.Bottom) <= by;
}

public static class Places
{
    public static string Label(this Spot s) => s switch
    {
        Spot.Full => "Maximize", Spot.Almost => "Almost maximize", Spot.Left => "Left half", Spot.Right => "Right half", Spot.Top => "Top half", Spot.Bottom => "Bottom half",
        Spot.TopLeft => "Top left", Spot.TopRight => "Top right", Spot.BottomLeft => "Bottom left", Spot.BottomRight => "Bottom right",
        Spot.LeftThird => "Left third", Spot.MiddleThird => "Middle third", Spot.RightThird => "Right third", Spot.LeftTwoThirds => "Left two thirds", Spot.RightTwoThirds => "Right two thirds",
        Spot.Center => "Center", Spot.Restore => "Put back", Spot.NextScreen => "Next display", Spot.Pair => "Last two side by side", _ => "Minimize",
    };

    /// <summary>The part of the screen a place takes, in fractions. Null for actions that aren't a place.</summary>
    public static (double X, double Y, double W, double H)? Part(this Spot s)
    {
        const double t = 1 / 3.0;
        return s switch
        {
            Spot.Full => (0, 0, 1, 1), Spot.Almost => (.05, .05, .9, .9), Spot.Left => (0, 0, .5, 1), Spot.Right => (.5, 0, .5, 1), Spot.Top => (0, 0, 1, .5), Spot.Bottom => (0, .5, 1, .5),
            Spot.TopLeft => (0, 0, .5, .5), Spot.TopRight => (.5, 0, .5, .5), Spot.BottomLeft => (0, .5, .5, .5), Spot.BottomRight => (.5, .5, .5, .5),
            Spot.LeftThird => (0, 0, t, 1), Spot.MiddleThird => (t, 0, t, 1), Spot.RightThird => (2 * t, 0, t, 1), Spot.LeftTwoThirds => (0, 0, 2 * t, 1), Spot.RightTwoThirds => (t, 0, 2 * t, 1),
            _ => null,
        };
    }

    /// <summary>The place in <paramref name="a"/>, with the same gap around windows and between two neighbors.</summary>
    public static Box? In(this Spot s, Box a, double gap)
    {
        if (s.Part() is not { } p) return null;
        double w = a.Width - gap, h = a.Height - gap, x = a.Left + gap / 2, y = a.Top + gap / 2;
        return new((int)Math.Round(x + w * p.X + gap / 2), (int)Math.Round(y + h * p.Y + gap / 2), (int)Math.Round(x + w * (p.X + p.W) - gap / 2), (int)Math.Round(y + h * (p.Y + p.H) - gap / 2));
    }

    /// <summary>Which way two fingers went. Distances are parts of the touchpad's width.</summary>
    public static Spot? Swipe(double right, double up, bool downMinimizes)
    {
        if (Math.Sqrt(right * right + up * up) < 0.07) return null;
        double a = Math.Atan2(up, right) * 180 / Math.PI;
        return a switch
        {
            >= 60 and <= 120 => Spot.Full,
            >= -120 and <= -60 => downMinimizes ? Spot.Minimize : Spot.Restore,
            >= -30 and <= 30 => Spot.Right,
            >= 150 or <= -150 => Spot.Left,
            > 30 and < 60 => Spot.TopRight, > 120 => Spot.TopLeft, > -60 and < 0 => Spot.BottomRight, _ => Spot.BottomLeft,
        };
    }
}

/// <summary>Follows fingers on a touchpad and reports two-finger swipes. Knows nothing about Windows, so it can be tested anywhere.</summary>
public sealed class SwipeTracker(Func<bool> onTitleBar, Action<double, double> moved, Action<double, double> done, Action cancelled)
{
    bool _two, _active; double _x, _y, _dx, _dy;
    public bool Active => _active;
    /// <summary>A mouse button went down: the fingers are clicking or dragging, not swiping.</summary>
    public void Cancel() { if (_active) { _active = false; cancelled(); } }

    /// <param name="fingers">Where each finger is: x and y as parts of the touchpad's width, y counted downward.</param>
    public void Frame(IReadOnlyList<(int Id, double X, double Y)> fingers)
    {
        if (fingers.Count == 2)
        {
            double x = (fingers[0].X + fingers[1].X) / 2, y = (fingers[0].Y + fingers[1].Y) / 2;
            if (!_two) { _two = true; (_x, _y) = (x, y); (_dx, _dy) = (0, 0); _active = onTitleBar(); return; }
            if (!_active) return;
            (_dx, _dy) = (x - _x, _y - y);
            moved(_dx, _dy);
        }
        else if (fingers.Count > 2) { if (_active) cancelled(); _active = false; _two = true; } // three fingers are Windows' own gestures
        else
        {
            if (_active) { _active = false; done(_dx, _dy); }
            if (fingers.Count == 0) _two = false; // one finger left behind doesn't start a new swipe
        }
    }
}

public enum Act { Cut, Copy, Paste, Link, Url, Speak, Upper, Lower, Title }

public sealed class BarButton
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");
    public Act Kind { get; set; } = Act.Url;
    public string Name { get; set; } = "";
    public string Icon { get; set; } = "star";
    /// <summary>The web address, with {text} where the selection goes.</summary>
    public string Value { get; set; } = "";
    public bool On { get; set; } = true;
    public bool Custom { get; set; }

    public static List<BarButton> BuiltIn() =>
    [
        new() { Id = "cut", Kind = Act.Cut, Name = "Cut", Icon = "scissors" },
        new() { Id = "copy", Kind = Act.Copy, Name = "Copy", Icon = "copy" },
        new() { Id = "paste", Kind = Act.Paste, Name = "Paste", Icon = "clipboard" },
        new() { Id = "link", Kind = Act.Link, Name = "Open link", Icon = "link" },
        new() { Id = "search", Name = "Search the web", Icon = "search", Value = "https://www.google.com/search?q={text}" },
        new() { Id = "translate", Name = "Translate", Icon = "translate", Value = "https://translate.google.com/?sl=auto&tl=en&op=translate&text={text}" },
        new() { Id = "define", Name = "Look up the meaning", Icon = "book", Value = "https://www.google.com/search?q=define+{text}", On = false },
        new() { Id = "speak", Kind = Act.Speak, Name = "Read aloud", Icon = "speaker", On = false },
        new() { Id = "maps", Name = "Show on a map", Icon = "map", Value = "https://www.google.com/maps/search/{text}", On = false },
        new() { Id = "wiki", Name = "Wikipedia", Icon = "globe", Value = "https://en.wikipedia.org/w/index.php?search={text}", On = false },
        new() { Id = "upper", Kind = Act.Upper, Name = "UPPER CASE", Icon = "upper", On = false },
        new() { Id = "lower", Kind = Act.Lower, Name = "lower case", Icon = "lower", On = false },
        new() { Id = "title", Kind = Act.Title, Name = "Title Case", Icon = "title", On = false },
    ];
}

public sealed record AppRef(string Name, string Path)
{
    [JsonIgnore] public string Id => Path.ToLowerInvariant();
    public bool Same(AppRef o) => Id == o.Id;
    /// <summary>Whether this program is the app. Some apps move to a new folder with every update, so the same file name in the same app counts too.</summary>
    public bool Is(string? exe) => exe != null && (Sys.Same(Path, exe) || Sys.Same(Sys.FileOf(Path), Sys.FileOf(exe)) && Programs.Key(Path) == Programs.Key(exe));
}

public sealed class Prefs
{
    public bool SnapOn { get; set; } = true;
    public bool SwipeOn { get; set; } = true;
    public bool WheelOnBar { get; set; }
    public bool HotkeysOn { get; set; } = true;
    /// <summary>The keys that start every shortcut, and the shortcuts the user changed. These lists are replaced, never changed in place: the input thread reads them too.</summary>
    public uint Lead { get; set; } = Shortcuts.FirstLead;
    public Dictionary<Spot, Combo> Keys { get; set; } = [];
    public HeldKey SeamKey { get; set; } = HeldKey.Alt;
    /// <summary>Apps whose windows are left alone.</summary>
    public List<AppRef> SnapSkips { get; set; } = [];
    /// <summary>Apps that always open in the same place. Replaced as a whole, never changed in place.</summary>
    public List<Home> Homes { get; set; } = [];
    public bool PickerOn { get; set; } = true;
    public bool SeamOn { get; set; } = true;
    public double Gap { get; set; } = 6;
    public bool DownMinimizes { get; set; }
    public bool MouseOn { get; set; } = true;
    public bool SmoothOn { get; set; }
    public bool BarOn { get; set; } = true;
    public bool BarSpell { get; set; } = true;
    public List<BarButton> Buttons { get; set; } = BarButton.BuiltIn();
    public List<AppRef> BarSkips { get; set; } = [];
    /// <summary>For how long to keep awake, 0 until it is turned off. Whether it is on is kept apart from the settings, see Awake.Remember.</summary>
    public int AwakeMinutes { get; set; }
    public bool AwakeScreen { get; set; } = true;
    /// <summary>Awake while one of these is open.</summary>
    public List<AppRef> AwakeApps { get; set; } = [];
    /// <summary>Saved places of windows. Also replaced as a whole, never changed in place.</summary>
    public List<Layout> Layouts { get; set; } = [];
    public bool LayoutsOpen { get; set; } = true; // open apps that are closed
    public bool NetOn { get; set; } = true;
    public bool NetNames { get; set; } = true;
    public bool NetList { get; set; }
    public bool NetWaiting { get; set; }
    public bool NetLog { get; set; } // the page shows the log
    /// <summary>Hold a new program back until the user says yes, and the ones that were answered for or were here before.</summary>
    public bool AskOn { get; set; }
    public List<string> AskKnown { get; set; } = [];
    public bool LogOn { get; set; }
    public bool StartNews { get; set; } = true; // say when something new starts by itself
    public bool BatteryUse { get; set; } // keep track of what works while on battery, on this PC only
    public List<AppRef> Blocked { get; set; } = [];
    /// <summary>Blocked apps that may go online for a while. They end when Deskhand closes.</summary>
    public List<Pass> Passes { get; set; } = [];
    public Pass? PassOf(AppRef a) => Passes.FirstOrDefault(p => p.App == a.Id);
    public bool IsCut(AppRef a) => Blocked.Any(b => b.Same(a)) && PassOf(a) == null;
    public void Block(AppRef a) { Passes = [.. Passes.Where(p => p.App != a.Id)]; if (!Blocked.Any(b => b.Same(a))) Blocked = [.. Blocked, a]; }
    public void Free(AppRef a) { Passes = [.. Passes.Where(p => p.App != a.Id)]; Blocked = [.. Blocked.Where(b => !b.Same(a))]; if (AskOn && Newcomer.Key(a.Path) is var k && !AskKnown.Contains(k)) AskKnown = [.. AskKnown, k]; } // that is a yes, so nobody has to ask any more
    /// <summary>A new program that is held back until there is an answer.</summary>
    public bool Waits(AppRef a) => AskOn && NetOn && !Blocked.Any(b => b.Same(a)) && Programs.Counts(a.Path, Sys.Windows, Environment.ProcessPath) && !AskKnown.Contains(Newcomer.Key(a.Path));
    /// <summary>Points the lists to where updated apps are now. True when something changed.</summary>
    public bool Follow(Func<string, string> now)
    {
        var was = Text(); AppRef A(AppRef a) => now(a.Path) is var p && p == a.Path ? a : a with { Path = p }; List<AppRef> L(List<AppRef> l) => [.. l.Select(A).DistinctBy(a => a.Id)];
        Blocked = L(Blocked); SnapSkips = L(SnapSkips); BarSkips = L(BarSkips); AwakeApps = L(AwakeApps); Homes = [.. Homes.Select(h => h with { App = A(h.App) }).DistinctBy(h => h.App.Id)];
        Layouts = [.. Layouts.Select(l => l with { Places = [.. l.Places.Select(s => s with { App = A(s.App) })] })]; return Text() != was;
    }
    public void Let(Pass p) => Passes = [.. Passes.Where(x => x.App != p.App), p];
    public string Accent { get; set; } = Deskhand.Accent.First;
    /// <summary>What shows by the clock. Any of the three together; without one it is Deskhand's own icon.</summary>
    public bool FaceHand { get; set; } = true;
    public bool FaceDay { get; set; }
    public bool FaceBattery { get; set; }
    public bool Portable { get; set; } // leave it where it was opened, don't offer to install it
    public bool CloseQuits { get; set; } // closing the window ends Deskhand too
    public bool IconTold { get; set; } // where Deskhand goes when its window closes was said once
    public bool HogOn { get; set; }
    /// <summary>The energy saver below a percentage, whether it was switched on (1) or off (2) until the charger comes, and the user's own number meanwhile (-1: Windows has it).</summary>
    public bool LowOn { get; set; }
    public int LowAt { get; set; } = 30;
    public int SaverForce { get; set; }
    public int SaverOwn { get; set; } = -1;
    public bool NightOn { get; set; }
    public double NightStrong { get; set; } = .5;
    public double NightColor { get; set; } = .3;
    public bool NightTimed { get; set; }
    public int NightFrom { get; set; } = 21 * 60; // minutes after midnight
    public int NightTo { get; set; } = 7 * 60;
    public Combo? NightKeys { get; set; }
    public bool SpyOn { get; set; }
    public bool NetData { get; set; } // the page shows how much each app used
    public int DataDays { get; set; } = 1;
    public bool Welcomed { get; set; }

    public static Prefs Now { get; private set; } = new();
    public static event Action? Changed;
    /// <summary>Where settings are kept. Null keeps them in memory only, for checks.</summary>
    public static string? File { get; set; } = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Deskhand", "settings.json");
    static readonly JsonSerializerOptions Json = new() { WriteIndented = true, Converters = { new JsonStringEnumConverter() } };

    public void Own(Owner o, Combo? c)
    {
        if (o == Owner.Night) { NightKeys = c is { Empty: false } ? c : null; return; }
        if (o.Spot is not { } s) { Layouts = [.. Layouts.Select(l => l.Id == o.Layout ? l with { Keys = c is { Empty: false } ? c : null } : l)]; return; }
        var k = new Dictionary<Spot, Combo>(Keys); if (c is { } v) k[s] = v; else k.Remove(s); Keys = k;
    }
    public static bool Lists(List<AppRef> list, string? exe) => exe != null && list.Count > 0 && list.Any(a => a.Is(exe));

    static readonly JsonSerializerOptions OneLine = new(Json) { WriteIndented = false };
    public string Text() => JsonSerializer.Serialize(this, OneLine);
    /// <summary>Uses these settings from now on.</summary>
    public static void Take(Prefs p) { Now = p; Set(_ => { }); }

    public static Prefs Parse(string s)
    {
        var p = JsonSerializer.Deserialize<Prefs>(s, Json) ?? new();
        foreach (var b in BarButton.BuiltIn()) if (!p.Buttons.Any(x => x.Id == b.Id)) p.Buttons.Add(b); // new in this version
        return p;
    }
    public static void Load()
    {
        try { if (System.IO.File.Exists(File)) Now = Parse(System.IO.File.ReadAllText(File)); }
        catch (Exception e) { Program.Log("Settings could not be read, starting fresh: " + e.Message); try { System.IO.File.Copy(File!, File + ".broken", true); } catch { } }
    }
    public static void Set(Action<Prefs> change)
    {
        change(Now);
        if (File is { } f)
            try
            {
                Directory.CreateDirectory(System.IO.Path.GetDirectoryName(f)!);
                System.IO.File.WriteAllText(f + ".new", JsonSerializer.Serialize(Now, Json));
                System.IO.File.Move(f + ".new", f, true); // never leaves a half-written file behind
            }
            catch (Exception e) { Program.Log("Settings could not be saved: " + e.Message); }
        Changed?.Invoke();
    }
}

/// <summary>What is selected, where (screen pixels), and whether it can be changed. Text is null when the app won't say.</summary>
public sealed record Selected(string? Text, Box Where, bool Editable)
{
    public Uri? Link
    {
        get
        {
            var t = Text?.Trim();
            if (string.IsNullOrEmpty(t) || t.Length > 2000 || t.Any(char.IsWhiteSpace)) return null;
            if (Regex.IsMatch(t, @"^https?://\S+\.\S+", RegexOptions.IgnoreCase) && Uri.TryCreate(t, UriKind.Absolute, out var u)) return u;
            return Regex.IsMatch(t, @"^(www\.)?[a-z0-9-]+(\.[a-z0-9-]+)*\.(com|org|net|edu|gov|io|dev|app|co|uk|ca|de|fr|me|info|tv|ai)(/\S*)?$", RegexOptions.IgnoreCase) && Uri.TryCreate("https://" + t, UriKind.Absolute, out u) ? u : null;
        }
    }
}

public static class Bar
{
    public static List<BarButton> For(Selected s, IEnumerable<BarButton> all, bool canPaste) => all.Where(b => b.On && b.Kind switch
    {
        Act.Cut or Act.Upper or Act.Lower or Act.Title => s.Editable,
        Act.Paste => s.Editable && canPaste,
        Act.Link => s.Link != null,
        _ => true,
    }).ToList();

    public static Uri? Address(string template, string text)
    {
        var t = template.Trim();
        if (t.Length == 0) return null;
        if (!t.Contains("://")) t = "https://" + t;
        text = text.Trim(); if (text.Length > 4000) text = text[..4000];
        // Only web pages: a button must never be able to start a program.
        return Uri.TryCreate(t.Replace("{text}", Uri.EscapeDataString(text)), UriKind.Absolute, out var u) && u.Scheme is ("http" or "https") ? u : null;
    }

    public static string Recase(string t, Act k) => k switch
    {
        Act.Upper => t.ToUpper(), Act.Lower => t.ToLower(),
        Act.Title => System.Globalization.CultureInfo.CurrentCulture.TextInfo.ToTitleCase(t.ToLower()), _ => t,
    };
}
