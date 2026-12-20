// Test-only controller entry. Invoke only from isolated disposable runner.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Threading;
using Microsoft.Win32.SafeHandles;
namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                internal static void RequireExternalScratchAccess(SafeFileHandle handle,uint required) {
                    const uint synchronize=0x00100000u;
                    int status=QueryReceivedAccess(handle,out var io,out uint granted,4,8);
                    if(status!=0||io.Information.ToUInt64()!=4||(granted&~synchronize)!=required)
                        throw new IOException("Fixture scratch has unexpected granted access");
                }

                internal static SafeFileHandle CreateExactExternalFixtureLease(SiblingPreparation parent) {
                    var all=new List<SafeFileHandle>();
                    try {
                        var root=Inspect(parent.workspace,true);
                        var lease=BoundChild(all,parent.workspace,root,"owner.lease",false,true);
                        all.Clear();
                        return lease;
                    } finally { Close(all); }
                }
            }
        }
        internal static void ExecuteExternalCustodyFixture(String install,String peer,String helper,String profile,
                byte[][] env,Version version) {
            if(!OperatingSystem.IsWindows())throw new PlatformNotSupportedException();
            var all=new List<SafeFileHandle>();
            try {
                var root=Open(install,true); all.Add(root);
                // Keep rename/delete excluded but permit trusted OpenTrusted's
                // independent directory-add access on this exact owned peer.
                var privatePeer=CreateFileW(peer,0x80u,3u,IntPtr.Zero,3u,0x02200000u,IntPtr.Zero);
                if(privatePeer.IsInvalid) {var error=Win32();privatePeer.Dispose();throw error;}
                all.Add(privatePeer);
                var helperPin=Open(helper,false); all.Add(helperPin);
                var profilePin=OpenExactExternalFixtureScratch(profile); all.Add(profilePin);
                var image=Open(Path.Combine(install,"AuroraFox.exe"),false); all.Add(image);
                using var prep=SiblingPreparation.OpenTrusted(root,image,privatePeer,env[0],env[1]);
                if(!prep.Created)throw new IOException("Fixture workspace must be fresh");
                using var pin=prep.DuplicateWorkspacePin();
                var workspace=Inspect(pin,true);
                using var lease=SiblingPreparation.PreparedLayout.CreateExactExternalFixtureLease(prep);
                string origin=DosPath(pin);
                if(!ExactlyLease(origin))throw new IOException("Fixture initial workspace has unexpected user state");
                using var limit=new CancellationTokenSource(TimeSpan.FromSeconds(20));
                ExerciseExternalCustodyFixture(root,image,privatePeer,lease,helperPin,profilePin,env,version,
                    limit.Token).GetAwaiter().GetResult();
                if(!workspace.SameDirectoryAnchor(Inspect(pin,true))||!ExactlyLease(origin))
                    throw new IOException("Fixture workspace changed or unexpectedly staged");
            } finally { Close(all); }
        }
        private static SafeFileHandle OpenExactExternalFixtureScratch(string path) {
            const uint fileReadAttributes=0x80u, readControl=0x00020000u;
            // Keep the attributes-only handle held as an independent same-object
            // witness; OWNER|DACL query on this exact object must be denied.
            using var attributesOnly=Open(path,true);
            var expected=Inspect(attributesOnly,true);
            SiblingPreparation.PreparedLayout.RequireExternalScratchAccess(attributesOnly,fileReadAttributes);
            bool accessDenied=false;
            try { WindowsManagedCacheStorage.RequirePrivateStageParent(attributesOnly); }
            catch(Win32Exception error) when(error.NativeErrorCode==5) {accessDenied=true;}
            if(!accessDenied) throw new IOException("Fixture owner/DACL query must require READ_CONTROL");

            // No other access or share rights change (no write/delete/sharing).
            const uint shareRead=1, openExisting=3, directoryNoFollow=0x02200000u;
            var checkedScratch=CreateFileW(path,fileReadAttributes|readControl,shareRead,IntPtr.Zero,
                openExisting,directoryNoFollow,IntPtr.Zero);
            if(checkedScratch.IsInvalid) {var error=Win32();checkedScratch.Dispose();throw error;}
            try {
                if(!expected.SameDirectoryAnchor(Inspect(checkedScratch,true)))
                    throw new IOException("Fixture read-control proof pinned a different scratch object");
                SiblingPreparation.PreparedLayout.RequireExternalScratchAccess(checkedScratch,fileReadAttributes|readControl);
                WindowsManagedCacheStorage.RequirePrivateStageParent(checkedScratch);
                Console.WriteLine("TRENVOQ_WINDOWS_FIXTURE_SCRATCH_ACL_PIN_OK attributes_only_denied=true read_control=true same_object=true writable=false");
                var owned=checkedScratch;
                checkedScratch=null;
                return owned;
            } finally {checkedScratch?.Dispose();}
        }

        private static bool ExactlyLease(string path) {
            var names=Directory.EnumerateFileSystemEntries(path).Take(2).Select(Path.GetFileName).ToArray();
            return names.Length==1&&names[0]=="owner.lease";
        }
    }

    public static class ExternalCustodyFixtureEntry {
        public static void Run(string install,string peer,string helper,string profile,byte[][] env,string exactVersion) {
            var runner=Environment.GetEnvironmentVariable("RUNNER_TEMP");
            if(!OperatingSystem.IsWindows()||Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true"||
                    String.IsNullOrEmpty(runner)||!Version.TryParse(exactVersion,out var version)||version.ToString()!=exactVersion)
                throw new IOException("External fixture only in configured Windows Actions");
            string parent=Path.GetDirectoryName(Path.GetFullPath(install));
            var leaf=Path.GetFileName(parent);
            if(!string.Equals(Path.GetDirectoryName(parent),Path.GetFullPath(runner).TrimEnd('\\'),StringComparison.OrdinalIgnoreCase)||
                    leaf==null||!System.Text.RegularExpressions.Regex.IsMatch(leaf,"^tq-custody-proof-[0-9a-f]{32}$")||
                    install!=Path.Combine(parent,"install")||peer!=Path.Combine(parent,"peer")||
                    helper!=Path.Combine(parent,"helper","TrenvoqManagedDispatcher.exe")||profile!=Path.Combine(parent,"scratch"))
                throw new IOException("Exact known fixture sibling paths required");
            WindowsGenerationStagedAdmission.ExecuteExternalCustodyFixture(install,peer,helper,profile,env,version);
        }
    }
}
