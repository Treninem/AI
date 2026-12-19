// Intentionally tiny diagnostic executable. No UI, profile, model, or disk writes.
using System;
using System.IO.Pipes;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

internal static class GenerationReadyFixtureChild {
    private static int Main(string[] args) {
        if (args.Length != 3 || !Regex.IsMatch(args[0], "^trenvoq-ready-[0-9a-f]{32}$") ||
                !Regex.IsMatch(args[1], "^[0-9a-f]{32}$") || (args[2] != "ready" && args[2] != "silent"))
            return 2;
        if (args[2] == "ready") {
            using (var pipe = new NamedPipeClientStream(".", args[0], PipeDirection.Out)) {
                pipe.Connect(8000);
                var version = Assembly.GetExecutingAssembly().GetName().Version.ToString();
                var bytes = Encoding.ASCII.GetBytes("TQ_READY_1\n" + args[1] + "\n" + version + "\n");
                pipe.Write(bytes, 0, bytes.Length);
                pipe.Flush();
                // Keep this pipe instance connected while the parent verifies the OS peer.
                Thread.Sleep(20000);
                return 0;
            }
        }
        // Silent negative case: remain live without opening a channel.
        Thread.Sleep(20000);
        return 0;
    }
}
