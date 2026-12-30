namespace Deskhand
{
    static class Program
    {
        static int Main(string[] args)
        {
            Sys.Log = Note;
            return args.Length == 1 && args[0] == "--service" ? HelperService.Serve() : 87; // only Windows starts it
        }
        /// <summary>Next to the program, where only an administrator can write and everybody can read.</summary>
        static void Note(string line)
        {
            try { if (File.Exists(HelperService.Notes) && new FileInfo(HelperService.Notes).Length > 100_000) File.Delete(HelperService.Notes); File.AppendAllText(HelperService.Notes, $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {line}{Environment.NewLine}"); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }
}

namespace System.Runtime.CompilerServices { static class IsExternalInit { } } // records need it, and Windows' own .NET doesn't have it
