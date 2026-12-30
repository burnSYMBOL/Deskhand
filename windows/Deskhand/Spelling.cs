using System.Globalization;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;

namespace Deskhand;

/// <summary>Better spellings for one selected word. Everything happens on this PC: Windows' own checker first,
/// then a short list of common words for typing so tangled that the checker gives up on it.
/// Nothing is loaded before the first word is selected, and the list is let go again after each use.</summary>
public static class Spelling
{
    public const int Most = 3;

    /// <summary>The word in the selection and whatever is around it, or null when it isn't one single word.</summary>
    public static (string Before, string Word, string After)? WordIn(string t)
    {
        // A line break is never typed back: it could send a chat message.
        if (t.Length > 60 || t.AsSpan().ContainsAny('\n', '\r')) return null;
        int a = 0, z = t.Length - 1;
        while (a <= z && !char.IsLetter(t[a])) a++;
        while (z >= a && !char.IsLetter(t[z])) z--;
        if (z - a + 1 is < 3 or > 40) return null;
        var w = t[a..(z + 1)]; var around = t[..a] + t[(z + 1)..];
        if (!w.All(c => char.IsLetter(c) || c is '\'' or '’' or '-') || !around.All(c => (char.IsWhiteSpace(c) || char.IsPunctuation(c)) && !"@/\\_#".Contains(c))) return null;
        return (t[..a], w, t[(z + 1)..]);
    }

    /// <summary>Best first: what the checker is sure of, the closest common word, the checker's other ideas, then more common words.</summary>
    public static List<string> Pick(string w, IEnumerable<string> sure, IEnumerable<string> ideas, string[] list)
    {
        var near = Near(w, list); var o = new List<string>();
        foreach (var x in sure.Concat(near.Take(1)).Concat(ideas).Concat(near))
        {
            var y = Cased(x, w);
            if (y != w && !o.Contains(y, StringComparer.CurrentCultureIgnoreCase)) o.Add(y);
            if (o.Count == Most) break;
        }
        return o;
    }
    public static string Cased(string x, string w) => x != x.ToLower() || !char.IsUpper(w[0]) ? x : w == w.ToUpper() ? x.ToUpper() : char.ToUpper(x[0]) + x[1..];

    internal static string[] Common()
    {
        using var s = typeof(Spelling).Assembly.GetManifestResourceStream("words"); if (s == null) return [];
        using var r = new StreamReader(s, Encoding.UTF8); return r.ReadToEnd().Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
    }

    public static List<string> Near(string w, string[] list)
    {
        var t = w.ToLowerInvariant();
        if (t.Length < 4 || !t.All(c => c is >= 'a' and <= 'z')) return [];
        return list.Where(y => (y[0] == t[0] || y.Length > 1 && y[0] == t[1] && y[1] == t[0]) && Math.Abs(y.Length - t.Length) <= 4)
            .Select(y => (y, s: Cost(t, y) / y.Length)).Where(x => x.s <= .3).OrderBy(x => x.s).ThenBy(x => x.y, StringComparer.Ordinal).Take(Most).Select(x => x.y).ToList();
    }

    /// <summary>How far the typing is from the word. Left-out letters and swapped neighbors are the usual slips, so they count less,
    /// and a key that was hit again mostly stands for another letter ("evvvhing").</summary>
    public static double Cost(string t, string y)
    {
        double[] two = [], one = new double[y.Length + 1];
        for (int j = 0; j <= y.Length; j++) one[j] = j * .6;
        for (int i = 1; i <= t.Length; i++)
        {
            bool again = i > 1 && t[i - 1] == t[i - 2]; var row = new double[y.Length + 1]; row[0] = one[0] + (again ? .3 : 1);
            for (int j = 1; j <= y.Length; j++)
            {
                double c = Math.Min(Math.Min(one[j] + (again ? .3 : 1), row[j - 1] + .6), one[j - 1] + (t[i - 1] == y[j - 1] ? 0 : again ? .4 : 1));
                if (i > 1 && j > 1 && t[i - 1] == y[j - 2] && t[i - 2] == y[j - 1]) c = Math.Min(c, two[j - 2] + .5);
                row[j] = c;
            }
            two = one; one = row;
        }
        return one[y.Length];
    }

    // Windows' own checker, part of Windows since version 8.
    static ISpellCheckerFactory? _factory; static readonly Dictionary<string, ISpellChecker?> Checkers = [];

    /// <summary>Call from the text bar's thread only. Empty when the word is right, or nothing comes close.</summary>
    public static List<string> Ideas(string text, IntPtr window)
    {
        if (WordIn(text) is not { Word: var w }) return [];
        // The language of the keyboard in that window, then the ones Windows is set to. Right in any of them is right.
        string[] languages = [Tag((int)(Win.GetKeyboardLayout(Win.GetWindowThreadProcessId(window, out _)) & 0xFFFF)), CultureInfo.CurrentUICulture.Name, CultureInfo.CurrentCulture.Name];
        var used = languages.Where(l => l.Length > 0).Distinct(StringComparer.OrdinalIgnoreCase).Select(l => (l, c: Checker(l))).Where(x => x.c != null).ToList();
        if (used.Count == 0) return [];
        List<string> sure = [], ideas = [];
        foreach (var (_, c) in used)
        {
            if (c!.Check(w).Next(out var wrong) != 0 || wrong == null) return [];
            if (wrong.CorrectiveAction == 2 && wrong.Replacement is { Length: > 0 } r) sure.Add(r);
        }
        foreach (var (_, c) in used) ideas.AddRange(List(c!, w));
        return Pick(w, sure, ideas, used.Any(x => x.l.StartsWith("en", StringComparison.OrdinalIgnoreCase)) ? Common() : []);
    }
    static string Tag(int id) { try { return CultureInfo.GetCultureInfo(id).Name; } catch (CultureNotFoundException) { return ""; } }
    static ISpellChecker? Checker(string language)
    {
        if (Checkers.TryGetValue(language, out var c)) return c;
        _factory ??= (ISpellCheckerFactory)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("7AB36653-1796-484B-BDFA-E74F1DB7C1DC"))!)!;
        return Checkers[language] = _factory.IsSupported(language) ? _factory.CreateSpellChecker(language) : null;
    }
    static List<string> List(ISpellChecker c, string w)
    {
        var o = new List<string>(); var one = new string[1];
        var e = c.Suggest(w); while (o.Count < Most && e.Next(1, one, IntPtr.Zero) == 0) o.Add(one[0]);
        return o;
    }

    // As in Windows' spellcheck.h. Only the first functions of each are used, so the rest is left out.
    [ComImport, Guid("8E018A9D-2415-4677-BF08-794EA61F94BB"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISpellCheckerFactory
    {
        IEnumString SupportedLanguages { get; }
        [return: MarshalAs(UnmanagedType.Bool)] bool IsSupported([MarshalAs(UnmanagedType.LPWStr)] string language);
        ISpellChecker CreateSpellChecker([MarshalAs(UnmanagedType.LPWStr)] string language);
    }
    [ComImport, Guid("B6FD0B71-E2BC-4653-8D05-F197E412770B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISpellChecker
    {
        string LanguageTag { [return: MarshalAs(UnmanagedType.LPWStr)] get; }
        IEnumSpellingError Check([MarshalAs(UnmanagedType.LPWStr)] string text);
        IEnumString Suggest([MarshalAs(UnmanagedType.LPWStr)] string word);
    }
    [ComImport, Guid("803E3BD4-2828-4410-8290-418D1D73C762"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IEnumSpellingError { [PreserveSig] int Next(out ISpellingError? error); }
    [ComImport, Guid("B7C82D61-FBE8-4B47-9B27-6C0D2E0DE0A3"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISpellingError
    {
        uint StartIndex { get; }
        uint Length { get; }
        int CorrectiveAction { get; }
        string Replacement { [return: MarshalAs(UnmanagedType.LPWStr)] get; }
    }
}
