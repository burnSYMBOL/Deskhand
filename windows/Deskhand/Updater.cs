using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Deskhand;

/// <summary>A version of Deskhand on GitHub.</summary>
public sealed partial record Release(string Version, string Page, string File, long Size, string Sha)
{
    public const string Home = "https://github.com/burnSYMBOL/Deskhand/releases/";
    [GeneratedRegex(@"^\d+(\.\d+){1,3}$")] private static partial Regex Number();
    public static bool Newer(string a, string b)
    {
        static int[] N(string s) { var l = s.Split('.').Select(x => int.TryParse(x, out int n) ? n : 0).ToList(); while (l.Count < 4) l.Add(0); return [.. l]; }
        var (x, y) = (N(a), N(b)); for (int i = 0; i < 4; i++) if (x[i] != y[i]) return x[i] > y[i]; return false;
    }
    /// <summary>What GitHub says about the latest one. Only takes a file from Deskhand's own page there, and only with its fingerprint.</summary>
    public static Release? Read(string json, string end)
    {
        try
        {
            using var d = JsonDocument.Parse(json); var tag = d.RootElement.GetProperty("tag_name").GetString()!; var v = tag.StartsWith('v') ? tag[1..] : tag;
            var a = d.RootElement.GetProperty("assets").EnumerateArray().FirstOrDefault(x => x.GetProperty("name").GetString()!.EndsWith(end, StringComparison.Ordinal)); if (a.ValueKind != JsonValueKind.Object) return null;
            string u = a.GetProperty("browser_download_url").GetString()!, sha = a.GetProperty("digest").GetString()!; long size = a.GetProperty("size").GetInt64();
            return Number().IsMatch(v) && u.StartsWith(Home + "download/", StringComparison.Ordinal) && sha.StartsWith("sha256:", StringComparison.Ordinal) && sha.Length == 71 && size is > 0 and < 1_000_000_000 ? new(v, Home + "tag/" + tag, u, size, sha[7..].ToLowerInvariant()) : null;
        }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or InvalidOperationException or NullReferenceException) { return null; }
    }
}

/// <summary>Looks for a new version when the user asks, and only then. Lives in the window, so none of it is in memory at other times.</summary>
public static class Updater
{
    public enum Step { Idle, Looking, Newest, Found, Loading, Placing, Failed }
    public static Step Now { get; internal set; }
    public static Release? New { get; internal set; }
    public static string Trouble { get; internal set; } = "";
    public static double Part { get; internal set; }
    public static event Action? Changed;
    static void Be(Step s, string trouble = "") { Now = s; Trouble = trouble; Changed?.Invoke(); }
    public static bool Busy => Now is Step.Looking or Step.Loading or Step.Placing;
    static string End => RuntimeInformation.OSArchitecture == Architecture.Arm64 ? "-windows-arm64.exe" : "-windows-x64.exe";
    static HttpClient Net() { var c = new HttpClient(); c.DefaultRequestHeaders.UserAgent.ParseAdd("Deskhand"); return c; }

    public static async Task Look()
    {
        if (Busy) return; New = null; Be(Step.Looking);
        try
        {
            using var c = Net(); c.Timeout = TimeSpan.FromSeconds(20); using var a = await c.GetAsync("https://api.github.com/repos/burnSYMBOL/Deskhand/releases/latest");
            if (!a.IsSuccessStatusCode || Release.Read(await a.Content.ReadAsStringAsync(), End) is not { } r) { Be(Step.Failed, "GitHub gave no usable answer. Try again later."); return; }
            New = r; Be(Release.Newer(r.Version, Program.Version) ? Step.Found : Step.Newest);
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { Be(Step.Failed, "GitHub can't be reached. Is this PC online?"); }
    }
    public static async Task Get()
    {
        if (Busy || New is not { } r) return; Part = 0; Be(Step.Loading); var me = Environment.ProcessPath!;
        try
        {
            using (var c = Net())
            {
                using var a = await c.GetAsync(r.File, HttpCompletionOption.ResponseHeadersRead); a.EnsureSuccessStatusCode(); await using var from = await a.Content.ReadAsStreamAsync();
                await Fetch(from, r, me + ".new", p => { if (p - Part < .01) return; Part = p; Changed?.Invoke(); });
            }
            Be(Step.Placing); Swap(me); WindowSide.Send("restart");
        }
        catch (Problem e) { Be(Step.Failed, e.Message); }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException) { Be(Step.Failed, "The download stopped halfway."); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Program.Log("Update: " + e.Message); Be(Step.Failed, "Deskhand may not change the folder it is in. Download the new version and put it there yourself."); }
        finally { if (Now == Step.Failed) try { File.Delete(me + ".new"); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } }
    }
    public sealed class Problem(string m) : Exception(m);
    /// <summary>Saves the download and compares its fingerprint with the one GitHub gave.</summary>
    internal static async Task Fetch(Stream from, Release r, string to, Action<double> part)
    {
        using var sha = IncrementalHash.CreateHash(HashAlgorithmName.SHA256); long n = 0;
        await using (var f = File.Create(to))
        {
            var b = new byte[1 << 17]; int k;
            while ((k = await from.ReadAsync(b)) > 0) { n += k; if (n > r.Size) break; sha.AppendData(b, 0, k); await f.WriteAsync(b.AsMemory(0, k)); part((double)n / r.Size); }
        }
        if (n != r.Size || Convert.ToHexString(sha.GetHashAndReset()).ToLowerInvariant() != r.Sha) { File.Delete(to); throw new Problem("The download was damaged on its way, so it wasn't used."); }
    }
    /// <summary>A program that is running can't be overwritten, but it can be renamed. Whatever goes wrong, a working one stays where it was.</summary>
    internal static void Swap(string me)
    {
        File.Move(me, me + ".old", true);
        try { File.Move(me + ".new", me); } catch { File.Move(me + ".old", me); throw; }
    }
    /// <summary>Starts the new one, which waits until this one has ended.</summary>
    public static void StartAgain() { try { using var _ = Process.Start(new ProcessStartInfo(Environment.ProcessPath!) { ArgumentList = { "--after", Environment.ProcessId.ToString() }, UseShellExecute = false }); } catch (Exception e) { Program.Log("Starting again: " + e.Message); } }
    public static void After(string pid) { if (int.TryParse(pid, out int n)) try { using var p = Process.GetProcessById(n); p.WaitForExit(20_000); } catch (Exception e) when (e is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception) { } }
    /// <summary>The old one can only be deleted once its window has ended too.</summary>
    public static void Clean()
    {
        var old = Environment.ProcessPath + ".old"; if (!File.Exists(old)) return;
        Task.Run(async () => { for (int i = 0; i < 20; i++) { try { File.Delete(old); return; } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { await Task.Delay(500); } } });
    }
}
