using Avalonia.Input;

namespace Deskhand;

/// <summary>A key with the keys held down beside it: 1 Alt, 2 Ctrl, 4 Shift, 8 Windows. Key 0 means the shortcut was cleared.</summary>
public readonly record struct Combo(uint Key, uint Mods)
{
    public static readonly Combo Cleared = new(0, 0);
    [System.Text.Json.Serialization.JsonIgnore] public bool Empty => Key == 0;
    public static readonly (uint Mask, string Name)[] Order = [(2, "Ctrl"), (1, "Alt"), (4, "Shift"), (8, "Win")];
    public static string Signs(uint m) => string.Join(" ", Order.Where(o => (m & o.Mask) != 0).Select(o => o.Name));
    public static int Count(uint m) => System.Numerics.BitOperations.PopCount(m & 15);
    [System.Text.Json.Serialization.JsonIgnore] public string Label => Empty ? "" : (Signs(Mods) + " " + KeyName(Key)).Trim();
    [System.Text.Json.Serialization.JsonIgnore] public bool Function => Key is >= 0x70 and <= 0x87;

    static string KeyName(uint k) => k switch
    {
        >= '0' and <= '9' or >= 'A' and <= 'Z' => ((char)k).ToString(), >= 0x70 and <= 0x87 => "F" + (k - 0x6F), >= 0x60 and <= 0x69 => "Num " + (k - 0x60),
        0x0D => "Enter", 0x08 => "Backspace", 0x2E => "Delete", 0x2D => "Insert", 0x1B => "Esc", 0x09 => "Tab", 0x20 => "Space", 0x25 => "←", 0x26 => "↑", 0x27 => "→", 0x28 => "↓",
        0x24 => "Home", 0x23 => "End", 0x21 => "Page Up", 0x22 => "Page Down", 0x6A => "Num *", 0x6B => "Num +", 0x6D => "Num -", 0x6E => "Num .", 0x6F => "Num /",
        _ => OperatingSystem.IsWindows() && (Win.MapVirtualKeyW(k, 2) & 0xFFFF) is > 32 and var c ? ((char)c).ToString().ToUpper() : k switch { 0xBA => ";", 0xBB => "=", 0xBC => ",", 0xBD => "-", 0xBE => ".", 0xBF => "/", 0xC0 => "`", 0xDB => "[", 0xDC => "\\", 0xDD => "]", 0xDE => "'", _ => "Key " + k },
    };
    /// <summary>Windows' number for a key, 0 for keys that can't be used.</summary>
    public static uint Code(Key k) => k switch
    {
        >= Avalonia.Input.Key.A and <= Avalonia.Input.Key.Z => 'A' + (uint)(k - Avalonia.Input.Key.A), >= Avalonia.Input.Key.D0 and <= Avalonia.Input.Key.D9 => '0' + (uint)(k - Avalonia.Input.Key.D0),
        >= Avalonia.Input.Key.F1 and <= Avalonia.Input.Key.F24 => 0x70 + (uint)(k - Avalonia.Input.Key.F1), >= Avalonia.Input.Key.NumPad0 and <= Avalonia.Input.Key.NumPad9 => 0x60 + (uint)(k - Avalonia.Input.Key.NumPad0),
        Avalonia.Input.Key.Enter => 0x0D, Avalonia.Input.Key.Back => 0x08, Avalonia.Input.Key.Delete => 0x2E, Avalonia.Input.Key.Insert => 0x2D, Avalonia.Input.Key.Escape => 0x1B, Avalonia.Input.Key.Tab => 0x09, Avalonia.Input.Key.Space => 0x20,
        Avalonia.Input.Key.Left => 0x25, Avalonia.Input.Key.Up => 0x26, Avalonia.Input.Key.Right => 0x27, Avalonia.Input.Key.Down => 0x28, Avalonia.Input.Key.Home => 0x24, Avalonia.Input.Key.End => 0x23, Avalonia.Input.Key.PageUp => 0x21, Avalonia.Input.Key.PageDown => 0x22,
        Avalonia.Input.Key.Multiply => 0x6A, Avalonia.Input.Key.Add => 0x6B, Avalonia.Input.Key.Subtract => 0x6D, Avalonia.Input.Key.Decimal => 0x6E, Avalonia.Input.Key.Divide => 0x6F,
        Avalonia.Input.Key.OemSemicolon => 0xBA, Avalonia.Input.Key.OemPlus => 0xBB, Avalonia.Input.Key.OemComma => 0xBC, Avalonia.Input.Key.OemMinus => 0xBD, Avalonia.Input.Key.OemPeriod => 0xBE, Avalonia.Input.Key.OemQuestion => 0xBF, Avalonia.Input.Key.OemTilde => 0xC0,
        Avalonia.Input.Key.OemOpenBrackets => 0xDB, Avalonia.Input.Key.OemPipe => 0xDC, Avalonia.Input.Key.OemCloseBrackets => 0xDD, Avalonia.Input.Key.OemQuotes => 0xDE, _ => 0,
    };
    public static uint Held(KeyModifiers m) => (m.HasFlag(KeyModifiers.Alt) ? 1u : 0) | (m.HasFlag(KeyModifiers.Control) ? 2u : 0) | (m.HasFlag(KeyModifiers.Shift) ? 4u : 0) | (m.HasFlag(KeyModifiers.Meta) ? 8u : 0);
}

/// <summary>A key that changes what a drag does while it is held.</summary>
public enum HeldKey { Ctrl, Alt, Shift }

/// <summary>What a shortcut does: put a window somewhere, or put a whole layout back.</summary>
public readonly record struct Owner(Spot? Spot, string? Layout = null) { public static implicit operator Owner(Spot s) => new(s); /* the night light, which isn't about windows */ public static readonly Owner Night = new(null, "night light"); }

/// <summary>Which keys do what: the ones Deskhand comes with, and the user's own.</summary>
public static class Shortcuts
{
    /// <summary>Extra ones hold down one more key.</summary>
    public readonly record struct Start(Spot Spot, uint Key, bool Extra = false);
    public static readonly Start[] All =
    [
        new(Spot.Full, 0x0D), new(Spot.Almost, 'A'), new(Spot.Left, 0x25), new(Spot.Right, 0x27), new(Spot.Top, 0x26), new(Spot.Bottom, 0x28), new(Spot.TopLeft, 'U'), new(Spot.TopRight, 'I'), new(Spot.BottomLeft, 'J'), new(Spot.BottomRight, 'K'),
        new(Spot.LeftThird, 'D'), new(Spot.MiddleThird, 'F'), new(Spot.RightThird, 'G'), new(Spot.LeftTwoThirds, 'E'), new(Spot.RightTwoThirds, 'T'), new(Spot.Center, 'C'), new(Spot.Restore, 0x08), new(Spot.Pair, 'S'), new(Spot.NextScreen, 0x27, true), new(Spot.Minimize, 0),
    ];
    public const uint FirstLead = 3; // Ctrl and Alt
    public static bool GoodLead(uint m) => Combo.Count(m) is 2 or 3;

    /// <summary>The keys an action or a layout has now. Null when it has none.</summary>
    public static Combo? For(Owner o, Prefs p)
    {
        if (o == Owner.Night) return p.NightKeys;
        if (o.Spot is not { } s) return p.Layouts.FirstOrDefault(l => l.Id == o.Layout)?.Keys;
        if (p.Keys.TryGetValue(s, out var own)) return own.Empty ? null : own;
        var k = All.FirstOrDefault(x => x.Spot == s);
        if (k.Key == 0) return null;
        uint more = k.Extra ? new uint[] { 4, 1, 2, 8 }.First(m => (p.Lead & m) == 0) : 0;
        return new(k.Key, p.Lead | more);
    }
    /// <summary>Everything that can have keys: the places for windows, and the user's layouts.</summary>
    public static IEnumerable<Owner> Owners(Prefs p) => All.Select(k => (Owner)k.Spot).Concat(p.Layouts.Select(l => new Owner(null, l.Id))).Append(Owner.Night);
    public static string Name(Owner o, Prefs p) => o.Spot is { } s ? s.Label() : o == Owner.Night ? "Night light" : p.Layouts.FirstOrDefault(l => l.Id == o.Layout)?.Name ?? "";
    /// <summary>Something else with the same keys.</summary>
    public static Owner? Twin(Owner o, Combo c, Prefs p) { foreach (var k in Owners(p)) if (k != o && For(k, p) == c) return k; return null; }

    /// <summary>Why keys can't be used, in words for the user. Null when they are fine.</summary>
    public static string? Problem(Combo c)
    {
        if (c is { Key: 0x73, Mods: 1 }) return "Alt F4 closes windows. Choose other keys.";
        if (c.Function || (c.Mods & 8) != 0 || Combo.Count(c.Mods) >= 2) return null;
        return c.Mods is 0 or 4 ? $"{c.Label} alone would get in the way of typing. Hold two of Ctrl, Alt, Shift and Win too." : $"Apps use {c.Label} themselves. Hold one more of Ctrl, Alt, Shift or Win.";
    }
}
