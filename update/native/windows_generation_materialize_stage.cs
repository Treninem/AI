// The in-root topology intentionally blocks stock predecessor restart.
// This implementation is compiled only by the disposable native smoke.
#if TRENVOQ_INROOT_FIXTURE_ONLY
using System;
using System.IO;
using System.Collections.Generic;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        // Only the first authenticated bridge. Cache sealing alone never
        // confers staging rights: signed current source + target are reopened.
        // On interruption an unreferenced private incomplete slot may remain;
        // it cannot acquire a pending checkpoint or active pointer.
        internal static WindowsGenerationStagedAdmission MaterializeFirstFromBridge(SafeFileHandle nativeInstallRoot,
                SafeFileHandle nativeInstalledImage,SafeFileHandle nativeOwnerLease,SafeFileHandle privateCacheAnchor,
                SafeFileHandle freshGeneration,byte[] previous,byte[] previousSig,byte[] raw,byte[] sig,
                string expectedDigest,Version checkedLatest) {
            var selection=SelectTransferFromBridge(nativeInstallRoot,nativeInstalledImage,nativeOwnerLease,
                previous,previousSig,raw,sig,checkedLatest);
            var expected=selection.Catalog.Target;
            if(expected.ManifestSha256!=expectedDigest)
                throw new IOException("Fresh signed target identity differs from requested stage");

            var all=new List<SafeFileHandle>();
            try {
                var root=Retain(all,nativeInstallRoot);
                var lease=Retain(all,nativeOwnerLease);
                var givenStage=Retain(all,freshGeneration);
                var pinnedRoot=Inspect(root,true);
                var rootPath=pinnedRoot.Path;
                var stageId=Inspect(givenStage,true);
                var stagePath=stageId.Path;
                var generationName=stagePath.Substring(stagePath.LastIndexOf('\\')+1);
                var generations=rootPath+"\\.tq-generations";
                if(!ValidName(generationName) || stagePath!=generations+"\\"+generationName ||
                        stageId.Volume!=pinnedRoot.Volume || Inspect(lease,false).Path!=rootPath+"\\owner.lease")
                    throw new IOException("Fresh stage is not the exact anchored install generation");
                RequireExclusive(rootPath+"\\owner.lease");
                KeepPrivateStageDirectory(all,generations,pinnedRoot.Volume);
                var stage=KeepPrivateStageDirectory(all,stagePath,pinnedRoot.Volume);
                if(!stageId.SameDirectoryAnchor(Inspect(stage,true))) throw new IOException("Fresh stage handle changed");
                using(var existing=Directory.EnumerateFileSystemEntries(stagePath).GetEnumerator()) {
                    if(existing.MoveNext()) throw new IOException("Stage slot was not new and empty");
                }
                using(var pending=OptionalPlain(generations+"\\"+PendingFile))
                using(var active=OptionalPlain(rootPath+"\\active")) {
                    if(pending!=null || active!=null)
                        throw new IOException("Existing pending or active generation must be recovered first");
                }

                // Reopen and hold all local copy witnesses before writing.
                // A missing file can appear between scans; it is never used as
                // a witness, and copy bytes are checked against signed target.
                RequireSourceDirectory(KeepAt(all,rootPath+"\\api",true),pinnedRoot.Volume);
                RequireSourceDirectory(KeepAt(all,rootPath+"\\computer",true),pinnedRoot.Volume);
                var local=new SafeFileHandle[3];
                var before=new FileIdentity[3];
                for(int i=0;i<local.Length;i++) {
                    var have=selection.LiveAt(i);
                    if(have.Missing) continue;
                    local[i]=KeepAt(all,PathFor(rootPath,have.Path),false);
                    before[i]=Inspect(local[i],false);
                    if(before[i].Volume!=pinnedRoot.Volume)
                        throw new IOException("Managed copy witness changed volume");
                    RequireOnlyUnnamedSourceStream(local[i]);
                    RequireContent(local[i],before[i],new Inventory.Row(have.Path,have.Length,have.Sha256));
                }

                using(var cache=new WindowsManagedCacheStorage(privateCacheAnchor)) {
                    // Verify needed cache before any stage file is created.
                    for(int i=0;i<selection.NeededCount;i++) cache.VerifyWhole(selection.NeededAt(i));
                    WindowsManagedCacheStorage.CreatePrivateStageFolder(stage,"api");
                    WindowsManagedCacheStorage.CreatePrivateStageFolder(stage,"computer");
                    var api=KeepPrivateStageDirectory(all,stagePath+"\\api",pinnedRoot.Volume);
                    var computer=KeepPrivateStageDirectory(all,stagePath+"\\computer",pinnedRoot.Volume);
                    for(int i=0;i<3;i++) {
                        var want=expected.At(i);
                        var parent=i==0?stage:(i==1?api:computer);
                        var leaf=i==0?Inventory.App:(i==1?"install_api.ps1":"install_computer.ps1");
                        using(var output=WindowsManagedCacheStorage.CreatePrivateStageLeaf(parent,leaf))
                        using(var view=new SafeFileHandle(output.DangerousGetHandle(),false))
                        using(var stream=new FileStream(view,FileAccess.Write)) {
                            int copy=-1;
                            for(int j=0;j<local.Length;j++) {
                                var have=selection.LiveAt(j);
                                if(local[j]!=null && have.Length==want.Length && have.Sha256==want.Sha256) { copy=j; break; }
                            }
                            if(copy>=0) CopyExactStageWitness(local[copy],before[copy],want,stream);
                            else {
                                if(!selection.Catalog.TryGet(want.Sha256,out var blob) || blob.Length!=want.Length)
                                    throw new IOException("Missing signed sealed blob for exact stage output");
                                cache.VerifyWhole(blob,stream);
                            }
                            stream.Flush(true);
                            RequireOnlyUnnamedSourceStream(output);
                            RequireContent(output,Inspect(output,false),want);
                        }
                    }
                }
                // Independent re-open validates exact tree, signed contents
                // and embedded PE. Recheck stage identity before journaling;
                // all ancestor pins above remain held across this handoff.
                var admitted=OpenFirstFromBridge(root,nativeInstalledImage,lease,generationName,
                    previous,previousSig,raw,sig,checkedLatest);
                try {
                    if(admitted.SignedManifestSha256!=expectedDigest || admitted.SignedTargetCommit!=expected.Commit ||
                            !stageId.SameDirectoryAnchor(Inspect(admitted.heldDirectory,true)))
                        throw new IOException("Materialized staged admission changed directory identity");
                    admitted.CheckpointInertPending();
                    return admitted;
                } catch { admitted.Dispose(); throw; }
            } finally { Close(all); }
        }

        private static SafeFileHandle KeepPrivateStageDirectory(List<SafeFileHandle> all,string path,uint volume) {
            // Need READ_CONTROL to audit protected owner/SYSTEM ACL, in
            // addition to reading attributes and denying external rename.
            var dir=CreateFileW(path,0x20080,1,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
            if(dir.IsInvalid) {
                var error=Win32();
                dir.Dispose();
                throw error;
            }
            all.Add(dir);
            var id=Inspect(dir,true);
            if(id.Path!=path || id.Volume!=volume) throw new IOException("Private generation path alias or volume change");
            WindowsManagedCacheStorage.RequirePrivateStageParent(dir);
            return dir;
        }

        private static void CopyExactStageWitness(SafeFileHandle source,FileIdentity before,Inventory.Row want,Stream targetStream) {
            using(var borrowed=new SafeFileHandle(source.DangerousGetHandle(),false))
            using(var data=new FileStream(borrowed,FileAccess.Read)) {
                data.Position=0;
                long left=want.Length;
                var buffer=new byte[128*1024];
                while(left>0) {
                    var n=data.Read(buffer,0,(int)Math.Min(left,buffer.Length));
                    if(n<=0) throw new IOException("Managed local witness ended before copied length");
                    targetStream.Write(buffer,0,n);
                    left-=n;
                }
                if(data.ReadByte()!=-1 || !before.Same(Inspect(source,false)))
                    throw new IOException("Managed local witness changed while copied");
            }
        }
    }
}
#endif
