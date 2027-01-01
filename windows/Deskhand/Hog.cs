namespace Deskhand;

/// <summary>Tells when a program suddenly uses far more of the battery than it usually does. It looks at what BatteryUse just wrote down, so it never measures anything itself.</summary>
static class Hog
{
    /// <summary>Percent of a full battery in an hour where the PC measures energy, or else how busy it kept the processor in percent.</summary>
    public sealed record Find(AppRef App, double Now, double? Usual, bool Measured);
    /// <summary>The last quarter of an hour or more on battery, against the time before.</summary>
    public static Find? Look(List<Drain> all, long now, int cores)
    {
        long from = now; double seconds = 0;
        foreach (var d in Enumerable.Reverse(all)) if (d.Id == "") { if (now - d.At > 3600 || seconds >= 900) break; seconds += d.Seconds; from = d.At; }
        if (seconds < 600) return null;
        var recent = all.Where(d => d.At >= from).ToList(); var old = all.Where(d => d.At < from).ToList(); bool measured = recent.Any(d => d.Id == "" && d.Energy > 0);
        double least = measured ? 8 : 20, unknown = measured ? 15 : 40, hours = old.Where(d => d.Id == "").Sum(d => d.Seconds) / 3600;
        double Rate(IEnumerable<Drain> l, double s) => s <= 0 ? 0 : measured ? l.Sum(d => d.Energy) / (s / 3600) : l.Sum(d => d.Cpu) / s / cores * 100;
        foreach (var g in recent.Where(d => d.Path is { Length: > 0 }).GroupBy(d => d.Id).OrderByDescending(g => measured ? g.Sum(d => d.Energy) : g.Sum(d => d.Cpu)))
        {
            double rate = Rate(g, seconds); if (rate < least) return null; var app = new AppRef(g.First().Name!, g.First().Path!);
            var mine = old.Where(d => d.Id == g.Key && (!measured || d.Energy > 0)).ToList(); if (hours < 2 || mine.Count == 0) { if (rate >= unknown) return new(app, rate, null, measured); continue; }
            // What it usually takes counts only the stretches it was used in, or a program that is rarely open would always be news.
            var when = mine.Select(d => d.At).ToHashSet(); double usual = Rate(mine, old.Where(d => d.Id == "" && when.Contains(d.At)).Sum(d => d.Seconds)); if (rate >= usual * 3) return new(app, rate, usual, measured);
        }
        return null;
    }
    static readonly Dictionary<string, long> Told = [];
    /// <summary>Right after BatteryUse wrote.</summary>
    internal static void Look()
    {
        if (!Prefs.Now.HogOn || Look(BatteryUse.Load(), Journal.Clock, Environment.ProcessorCount) is not { } f) return;
        lock (Told) { if (Told.TryGetValue(f.App.Id, out long t) && Journal.Clock - t < 4 * 3600) return; Told[f.App.Id] = Journal.Clock; }
        Avalonia.Threading.Dispatcher.UIThread.Post(() => Notes.Show(Card(f), 20));
    }
    internal static Note Card(Find f)
    {
        static string P(double p) => Math.Round(p) + "%"; var usual = f.Usual is not { } u ? "" : u < .5 ? ". Usually it is next to nothing" : ". Usually it is " + P(u);
        return new("hog", f.App.Name + " is using a lot of battery", (f.Measured ? $"About {P(f.Now)} an hour" : $"It keeps the processor {P(f.Now)} busy") + usual + ".", Path: f.App.Path);
    }
}
