// Link only into the isolated external Windows test/controller, never the product.
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationTrialContainment {
        internal sealed class ExternalCustodyJobsFixture : IDisposable {
            WindowsGenerationTrialContainment owner, verifier;
            readonly SafeFileHandle originalLease;
            int sent;
            bool attemptedStart;
            ExternalCustodyJobsFixture(WindowsGenerationTrialContainment owner,
                    WindowsGenerationTrialContainment verifier, SafeFileHandle originalLease) {
                this.owner=owner;this.verifier=verifier;this.originalLease=originalLease;
            }

            // Images must be native-held, previously signed and verified by the
            // fixture provider. Start uses exact held image and validates kernel
            // object identity before resuming; no arbitrary commands are accepted.
            internal static ExternalCustodyJobsFixture Create(SafeFileHandle ownerImage,
                    string ownerPath,SafeFileHandle verifierImage,string verifierPath,SafeFileHandle lease,
                    string privateOwnerEnvironment,string privateVerifierEnvironment) {
                if(!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
                var retainedLease=DuplicateLocal(lease,0,2);
                WindowsGenerationTrialContainment o=null,v=null;
                try {
                    CheckPlain(retainedLease,false);
                    o=LaunchSuspended(ownerImage,ownerPath,"AuroraFox.exe",privateOwnerEnvironment);
                    v=LaunchSuspended(verifierImage,verifierPath,"TrenvoqManagedDispatcher.exe",privateVerifierEnvironment);
                    if(o.ProcessId==v.ProcessId||o.CanonicalImage==v.CanonicalImage||
                            !IsProcessInJob(o.process,v.job,out bool oInV)||oInV||
                            !IsProcessInJob(v.process,o.job,out bool vInO)||vInO)
                        throw new IOException("Fixture jobs or processes are not distinct");
                    var result=new ExternalCustodyJobsFixture(o,v,retainedLease);
                    o=null;v=null;retainedLease=null;
                    return result;
                } finally {
                    try { o?.Dispose(); } finally { try { v?.Dispose(); } finally { retainedLease?.Dispose(); } }
                }
            }

            private static WindowsGenerationTrialContainment LaunchSuspended(SafeFileHandle image,string path,
                    string leaf,string environment) {
                if(image==null||image.IsInvalid||image.IsClosed||
                        string.IsNullOrEmpty(path)||path.Contains('"')||
                        !Path.IsPathFullyQualified(path)||Path.GetFileName(path)!=leaf||
                        string.IsNullOrEmpty(environment)||environment.Length>32768||
                        !environment.EndsWith("\0\0",StringComparison.Ordinal))
                    throw new IOException("Incomplete owned fixture process configuration");
                var pin=DuplicateLocal(image,0,2);
                try {
                    var identity=CheckPlain(pin,false);
                    var canonical=FinalPath(pin);
                    using(var reopened=Reopen(path)) Match(pin,identity,canonical,reopened);
                    // Existing job-at-creation, one PID, exact image verifier.
                    // route=null means no command switch; test images implement
                    // only their own isolated built-in fixture handshake.
                    var child=CreateOwned(path,new[]{pin},identity,canonical,null,environment);
                    pin=null;
                    return child;
                } finally { pin?.Dispose(); }
            }

            internal uint OwnerPid=>owner.ProcessId;
            internal ulong OwnerBirth=>checked((ulong)owner.CreationFileTime);
            internal uint VerifierPid=>verifier.ProcessId;

            // Typed fixed order for test wire. The original lease above,
            // not a reopened file, is the only lease that can be transferred.
            internal ulong[] GiveHeldPinsToExactVerifierOnce(SafeFileHandle install,SafeFileHandle installed,
                    SafeFileHandle peer,SafeFileHandle exactHelper) {
                if(attemptedStart||Interlocked.Exchange(ref sent,1)!=0||
                        WaitForSingleObject(verifier.process,0)!=WaitTimeout)
                    throw new IOException("Fixture original lease transfer state refused");
                var caps=new[]{install,installed,peer,originalLease,exactHelper};
                var result=new ulong[caps.Length];
                for(int i=0;i<caps.Length;i++) {
                    if(caps[i]==null||caps[i].IsClosed||caps[i].IsInvalid||
                            !DuplicateFixtureLease(GetCurrentProcess(),caps[i],verifier.process,out var remote,0,false,2))
                        throw new IOException("Cannot transfer fixed fixture capability");
                    result[i]=unchecked((ulong)remote.ToInt64());
                }
                // Failed partial transfer is terminal; caller must close the verifier Job.
                return result;
            }

            internal void Start() {
                if(attemptedStart||Volatile.Read(ref sent)!=1)
                    throw new IOException("Original custody must be transferred before starting fixture peers");
                attemptedStart=true;
                Resume(verifier);
                Resume(owner);
            }

            private static void Resume(WindowsGenerationTrialContainment child) {
                if(child.primary==null||child.primary.IsClosed||WaitForSingleObject(child.process,0)!=WaitTimeout||
                        !IsProcessInJob(child.process,child.job,out bool inside)||!inside||
                        GetThreadId(child.primary)!=child.primaryId||GetProcessIdOfThread(child.primary)!=child.ProcessId||
                        ResumeThread(child.primary)!=1)
                    throw new IOException("Fixture exact owned primary did not start");
                child.primary.Dispose();
            }

            // Only after the independent verifier reports live checks, close
            // the owner's exact Job (never an arbitrary PID). Its own handle
            // is retained for exit proof; the verifier Job must stay alive.
            internal void StopOwnerWhileVerifierRemains() {
                if(!attemptedStart||owner==null||WaitForSingleObject(verifier.process,0)!=WaitTimeout)
                    throw new IOException("No live independent verifier before owner stop");
                var stopped=owner;
                using var ownerWait=stopped.DuplicateWaitHandle();
                owner=null;
                stopped.Dispose();
                if(!WaitForExit(ownerWait,0)||WaitForSingleObject(verifier.process,0)!=WaitTimeout)
                    throw new IOException("Owner exit or separate verifier lifetime not established");
            }

            internal async Task RunBoundedAsync(Func<CancellationToken,Task> awaitVerifiedLiveAndStale,
                    Func<CancellationToken,Task> awaitVerifiedStopped, CancellationToken caller) {
                using var bound=CancellationTokenSource.CreateLinkedTokenSource(caller);
                bound.CancelAfter(TimeSpan.FromSeconds(15));
                try {
                    Start();
                    await awaitVerifiedLiveAndStale(bound.Token).WaitAsync(bound.Token).ConfigureAwait(false);
                    StopOwnerWhileVerifierRemains();
                    await awaitVerifiedStopped(bound.Token).WaitAsync(bound.Token).ConfigureAwait(false);
                } finally { Dispose(); }
            }

            public void Dispose() {
                try { owner?.Dispose(); } finally { try { verifier?.Dispose(); } finally { originalLease.Dispose(); } }
            }

            [DllImport("kernel32.dll", EntryPoint="DuplicateHandle",ExactSpelling=true,SetLastError=true)]
            [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool DuplicateFixtureLease(IntPtr here,SafeFileHandle source,SafeFileHandle remote,
                    out IntPtr duplicate,uint desired,[MarshalAs(UnmanagedType.Bool)] bool inherit,uint flags);
        }
    }
}
