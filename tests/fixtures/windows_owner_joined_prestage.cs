using System;
using System.IO;
using Microsoft.Win32.SafeHandles;
using Trenvoq.Update.Native;

// Compiled into the disposable Add-Type unit only. This method never spawns.
public static partial class TrenvoqExternalDispatcherFixture {
    public static string PrepareExactOwnedAppForResume(string install,string peer,
            byte[] bridge,byte[] bridgeSig,byte[] target,byte[] targetSig,byte[] bundle,byte[] bundleSig) {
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
        } // exact exclusive setup lease released before return; app can only reacquire.
        return home;
    }
}
