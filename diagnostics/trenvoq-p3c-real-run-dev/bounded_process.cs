using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading.Tasks;

// Internal fixed runner orchestration only. No shell for transfers or
// engine invocation; no inherited environment or arbitrary process lookup.
public sealed class P3RunResult {
    public int ExitCode;
    public string Stdout;
    public string Stderr;
}
public static class P3BoundedProcess {
    private static async Task<string> Capture(StreamReader reader,int cap) {
        var builder=new StringBuilder();var buffer=new char[4096];
        for (;;) {
            int n=await reader.ReadAsync(buffer,0,buffer.Length).ConfigureAwait(false);
            if(n==0)return builder.ToString();
            if(n>cap-builder.Length)throw new IOException("bounded output exceeded");
            builder.Append(buffer,0,n);
        }
    }
    public static P3RunResult Run(string exe,string[] args,Dictionary<string,string> env,string work,
                                  int timeoutMs,int cap,string monitoredFile,long maxBytes,long minFree) {
        if(timeoutMs<1||timeoutMs>900000||cap<1||cap>65536)throw new ArgumentException("invalid bound");
        var psi=new ProcessStartInfo(exe) {
            UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=work,
            RedirectStandardOutput=true,RedirectStandardError=true
        };
        psi.Environment.Clear();
        foreach(var pair in env)psi.Environment[pair.Key]=pair.Value;
        foreach(string arg in args)psi.ArgumentList.Add(arg);
        using(var proc=new Process {StartInfo=psi}) {
            if(!proc.Start())throw new IOException("exact process start");
            var clock=Stopwatch.StartNew();
            var output=Capture(proc.StandardOutput,cap);var err=Capture(proc.StandardError,cap);
            try {
                for (;;) {
                    if(output.IsFaulted||err.IsFaulted)throw new IOException("bounded output fault");
                    if(clock.ElapsedMilliseconds>=timeoutMs)throw new TimeoutException("exact native process timeout");
                    if(!String.IsNullOrEmpty(monitoredFile)&&File.Exists(monitoredFile)) {
                        if(new FileInfo(monitoredFile).Length>maxBytes)throw new IOException("asset file cap");
                    }
                    if(minFree>0&&new DriveInfo(Path.GetPathRoot(work)).AvailableFreeSpace<minFree)
                        throw new IOException("disk reserve exhausted");
                    if(proc.WaitForExit(200))break;
                }
                if(!Task.WaitAll(new Task[]{output,err},5000))throw new TimeoutException("process output drain timeout");
                if(!String.IsNullOrEmpty(monitoredFile)&&File.Exists(monitoredFile)&&new FileInfo(monitoredFile).Length>maxBytes)
                    throw new IOException("final asset cap");
                if(minFree>0&&new DriveInfo(Path.GetPathRoot(work)).AvailableFreeSpace<minFree)
                    throw new IOException("final disk reserve exhausted");
                return new P3RunResult {ExitCode=proc.ExitCode,Stdout=output.Result,Stderr=err.Result};
            } finally {
                // Only exact Process object created here; no tree/name/PID
                // lookup. Fixture-owned job closes on process termination.
                if(!proc.HasExited){proc.Kill();proc.WaitForExit(5000);}
            }
        }
    }
}
