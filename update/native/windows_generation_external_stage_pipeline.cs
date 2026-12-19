using System;
using System.IO;
using System.Collections.Generic;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                readonly object phaseGate=new object();
                bool materializeAttempted;
                FileIdentity[] materializedBinding;

                private void CheckExternalPhase(string expectedManifest) {
                    if(expectedManifest!=Catalog.Target.ManifestSha256 || exclusiveLease.IsClosed || slot.IsClosed ||
                            workspace.IsClosed || installRoot.IsClosed || installedImage.IsClosed)
                        throw new IOException("Current authenticated sibling layout is not held");
                    var sibling=Inspect(workspace,true);
                    var root=Inspect(installRoot,true);
                    RequireBootableLegacyNames(root.Path);
                    if(!DisjointSiblingRoots(root.Path,sibling.Path) || root.Volume!=sibling.Volume ||
                            Inspect(exclusiveLease,false).Path!=sibling.Path+"\\owner.lease" ||
                            Inspect(generations,true).Path!=sibling.Path+"\\.tq-generations" ||
                            Inspect(slot,true).Path!=sibling.Path+"\\.tq-generations\\"+GenerationName)
                        throw new IOException("Sibling preparation binding changed");
                    RequireExclusive(sibling.Path+"\\owner.lease");
                    using(var pointer=OptionalPlain(sibling.Path+"\\active"))
                    using(var pending=OptionalPlain(sibling.Path+"\\.tq-generations\\pending.v2")) {
                        if(pointer!=null || pending!=null)
                            throw new IOException("Sibling preparation refuses concurrent pending/active authority");
                    }
                }

                internal ManagedTransferSelection SelectForTransfer(string expectedManifest) {
                    lock(phaseGate) {
                        CheckExternalPhase(expectedManifest);
                        var pinsNow=new List<SafeFileHandle>();
                        try { return SelectTransferAgainstPins(pinsNow,installRoot,installedImage,predecessor,Catalog); }
                        finally { Close(pinsNow); }
                    }
                }

                // Reopens cache and predecessor; cache Close(true) or an
                // earlier selection is never treated as authority. Only the
                // already allocated private sibling slot receives writes.
                // No pending or active record is created on this edge.
                internal void MaterializeSealed(string expectedManifest) {
                    lock(phaseGate) {
                        CheckExternalPhase(expectedManifest);
                        if(materializeAttempted) throw new IOException("Sibling stage was already used");
                        if((cachePort!=null && !cachePort.VerifiedClosed) || (cacheWireOwned && !cacheWireSettled))
                            throw new IOException("Sibling staging requires retained cache port verified closed");
                        var dir=Inspect(slot,true);
                        using(var entries=Directory.EnumerateFileSystemEntries(dir.Path).GetEnumerator()) {
                            if(entries.MoveNext()) throw new IOException("Sibling slot is not fresh and empty");
                        }
                        var all=new List<SafeFileHandle>();
                        try {
                            var current=SelectTransferAgainstPins(all,installRoot,installedImage,predecessor,Catalog);
                            var root=Inspect(installRoot,true);
                            var local=new SafeFileHandle[3];
                            var seen=new FileIdentity[3];
                            for(int i=0;i<local.Length;i++) {
                                var have=current.LiveAt(i);
                                if(have.Missing) continue;
                                local[i]=KeepAt(all,PathFor(root.Path,have.Path),false);
                                seen[i]=Inspect(local[i],false);
                                if(seen[i].Volume!=root.Volume) throw new IOException("Managed copy witness changed volume");
                                RequireOnlyUnnamedSourceStream(local[i]);
                                RequireContent(local[i],seen[i],new Inventory.Row(have.Path,have.Length,have.Sha256));
                            }
                            using(var cache=new WindowsManagedCacheStorage(workspace)) {
                                // Missing/corrupt cache must fail before the
                                // first write to the newly allocated slot.
                                for(int i=0;i<current.NeededCount;i++) cache.VerifyWhole(current.NeededAt(i));
                                materializeAttempted=true;
                                var api=BoundChild(all,slot,dir,"api",true,true);
                                var computer=BoundChild(all,slot,dir,"computer",true,true);
                                var identity=new FileIdentity[3];
                                for(int i=0;i<3;i++) {
                                    var want=Catalog.Target.At(i);
                                    var parent=i==0?slot:(i==1?api:computer);
                                    var leaf=i==0?Inventory.App:(i==1?"install_api.ps1":"install_computer.ps1");
                                    using(var output=WindowsManagedCacheStorage.CreatePrivateStageLeaf(parent,leaf))
                                    using(var view=new SafeFileHandle(output.DangerousGetHandle(),false))
                                    using(var stream=new FileStream(view,FileAccess.Write)) {
                                        int copy=-1;
                                        for(int j=0;j<local.Length;j++) {
                                            var have=current.LiveAt(j);
                                            if(local[j]!=null && have.Length==want.Length && have.Sha256==want.Sha256) {copy=j; break;}
                                        }
                                        if(copy>=0) CopySiblingWitness(local[copy],seen[copy],want.Length,stream);
                                        else {
                                            if(!Catalog.TryGet(want.Sha256,out var blob) || blob.Length!=want.Length)
                                                throw new IOException("Signed cache blob is missing for sibling stage");
                                            cache.VerifyWhole(blob,stream);
                                        }
                                        stream.Flush(true);
                                        RequireOnlyUnnamedSourceStream(output);
                                        identity[i]=Inspect(output,false);
                                        RequireContent(output,identity[i],want);
                                    }
                                }

                                // Reopen each exact path after all writes,
                                // retain pins through whole-tree + PE checks.
                                VerifyEntrySet(dir.Path);
                                for(int i=0;i<identity.Length;i++) {
                                    var want=Catalog.Target.At(i);
                                    var held=KeepAt(all,PathFor(dir.Path,want.Path),false);
                                    if(!identity[i].Same(Inspect(held,false)))
                                        throw new IOException("Sibling output identity changed after copy");
                                    RequireOnlyUnnamedSourceStream(held);
                                    RequireContent(held,identity[i],want);
                                    if(i==0) RequirePeVersion(DosPath(held),Catalog.Target.Version);
                                }
                                VerifyEntrySet(dir.Path);
                                CheckExternalPhase(expectedManifest);
                                materializedBinding=(FileIdentity[])identity.Clone();
                                // No return of staged admission, no journal
                                // checkpoint, no startup permit or pointer.
                            }
                        } finally { Close(all); }
                    }
                }

                private static void CopySiblingWitness(SafeFileHandle source,FileIdentity before,long length,Stream dest) {
                    using(var borrowed=new SafeFileHandle(source.DangerousGetHandle(),false))
                    using(var data=new FileStream(borrowed,FileAccess.Read)) {
                        data.Position=0;
                        var buffer=new byte[128*1024];
                        while(length>0) {
                            int count=data.Read(buffer,0,(int)Math.Min(length,buffer.Length));
                            if(count<=0) throw new IOException("Sibling local witness ended before verified length");
                            dest.Write(buffer,0,count);
                            length-=count;
                        }
                        if(data.ReadByte()!=-1 || !before.Same(Inspect(source,false)))
                            throw new IOException("Sibling local witness changed while copied");
                    }
                }
            }
        }
    }
}
