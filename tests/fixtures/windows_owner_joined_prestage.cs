using System;
using System.IO;
using Microsoft.Win32.SafeHandles;
using Trenvoq.Update.Native;

// Compiled into the disposable Add-Type unit only. This method never spawns.
public static partial class TrenvoqExternalDispatcherFixture {
    public static string PrepareExactOwnedAppForResume(string install,string peer,
            byte[] bridge,byte[] bridgeSig,byte[] target,byte[] targetSig,byte[] bundle,byte[] bundleSig) {
        return PrepareExactOwned(install,peer,bridge,bridgeSig,target,targetSig,bundle,bundleSig,false,out _);
    }

    public sealed class RetainedSetupReservation {
        readonly Action verify;
        public string Workspace { get; }
        public string Name { get; }
        internal RetainedSetupReservation(string workspace,string name,Action verify) {
            Workspace=workspace;Name=name;this.verify=verify;
        }
        public void VerifyExactEmptySlot() => verify();
    }

    public static RetainedSetupReservation PrepareExactOwnedRetainedReservation(string install,string peer,
            byte[] bridge,byte[] bridgeSig,byte[] target,byte[] targetSig,byte[] bundle,byte[] bundleSig) {
        PrepareExactOwned(install,peer,bridge,bridgeSig,target,targetSig,bundle,bundleSig,true,out var reservation);
        return reservation;
    }

    private static string PrepareExactOwned(string install,string peer,byte[] bridge,byte[] bridgeSig,
            byte[] target,byte[] targetSig,byte[] bundle,byte[] bundleSig,bool capture,out RetainedSetupReservation reservation) {
        reservation=null;
        if (!OperatingSystem.IsWindows() ||
                Environment.GetEnvironmentVariable("GITHUB_ACTIONS")!="true")
            throw new InvalidOperationException("Disposable Windows fixture only");
        var local=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        if (!String.Equals(Path.GetFullPath(install),Path.Combine(local,"Programs","AuroraFox"),StringComparison.Ordinal) ||
                !String.Equals(Path.GetFullPath(peer),Path.Combine(local,"TRENVOQ.ManagedUpdate"),StringComparison.Ordinal))
            throw new IOException("Wrong runner install/peer identity");
        using var root=Open(install,true,0x001200A1,3);
        using var image=Open(Path.Combine(install,"AuroraFox.exe"),false,0x80120080,1);
        using var ancestor=Open(peer,true,0x001200A4,3);
        using var prepared=WindowsGenerationStagedAdmission.OpenSiblingPreparation(root,image,ancestor,bridge,bridgeSig);
        var home=Path.Combine(peer,prepared.InstallNamespace);
        using (var layout=prepared.OpenPreparationLayout(target,targetSig,new Version(1,5,0,9))) {
            layout.ProvisionEmbeddedDispatcher(bridge,bridgeSig,target,targetSig,bundle,bundleSig);
            if(capture) {
                using var exact=layout.DuplicateSlotPin();
                var verify=WindowsGenerationStagedAdmission.CaptureFixtureOnlyRetainedReservation(exact,home,layout.GenerationName);
                reservation=new RetainedSetupReservation(home,layout.GenerationName,verify);
            }
        } // exact exclusive setup lease released before return; app can only reacquire.
        return home;
    }
}

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal static Action CaptureFixtureOnlyRetainedReservation(SafeFileHandle allocated,string home,string name) {
            var exact=Inspect(allocated,true);
            if(!GetFileInformationByHandle(allocated,out var first))throw Win32();
            string path=Path.Combine(home,".tq-generations",name);
            if(!System.Text.RegularExpressions.Regex.IsMatch(name,@"\Ageneration-[0-9]{16}\z"))
                throw new IOException("Unexpected pristine reservation name");
            void Verify() {
                using var current=Open(path,true);
                if(!GetFileInformationByHandle(current,out var now))throw Win32();
                if(!exact.SameDirectoryAnchor(Inspect(current,true))||
                        now.Created.dwLowDateTime!=first.Created.dwLowDateTime||
                        now.Created.dwHighDateTime!=first.Created.dwHighDateTime)
                    throw new IOException("Exact allocated retained reservation identity changed");
                using var children=Directory.EnumerateFileSystemEntries(path).GetEnumerator();
                if(children.MoveNext())throw new IOException("Allocated retained reservation is not empty");
            }
            // The caller already proved this still-open allocation pristine.
            // Reopen only after its write-capable layout and lease are released.
            return Verify;
        }
    }
}
