using System;
using System.IO;
using System.Collections.Generic;
using System.Globalization;
using System.ComponentModel;
using System.Security.Cryptography;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            // Caller cannot construct PreparedLayout or provide any paths,
            // files, sizes, digests or slot names to its provisioning edge.
            internal PreparedLayout OpenPreparationLayout(byte[] raw,byte[] signature,Version checkedLatest) {
                return PreparedLayout.Open(this,raw,signature,checkedLatest);
            }

            internal sealed partial class PreparedLayout : IDisposable {
                readonly List<SafeFileHandle> pins;
                readonly SafeFileHandle workspace, exclusiveLease, generations, slot, installRoot, installedImage;
                readonly Inventory.Row predecessor;
                internal readonly string GenerationName;
                internal readonly Inventory.TransferCatalog Catalog;

                private PreparedLayout(List<SafeFileHandle> owned,SafeFileHandle home,SafeFileHandle writer,
                        SafeFileHandle store,SafeFileHandle generation,string name,Inventory.TransferCatalog target,
                        SafeFileHandle root,SafeFileHandle image,Inventory.Row prior) {
                    pins=owned; workspace=home; exclusiveLease=writer; generations=store; slot=generation;
                    Catalog=target; GenerationName=name; installRoot=root; installedImage=image; predecessor=prior;
                }

                internal static PreparedLayout Open(SiblingPreparation parent,byte[] raw,byte[] signature,Version checkedLatest) {
                    if(parent==null || parent.workspace.IsClosed) throw new IOException("Verified sibling preparation capability required");
                    var target=Inventory.ReadSignedManagedTransferCatalog(raw,signature,checkedLatest);
                    if(target.Target.At(0).Sha256==parent.predecessor.Sha256)
                        throw new IOException("Compatible forward release must change the embedded executable");

                    var all=new List<SafeFileHandle>();
                    try {
                        var sourceRoot=Retain(all,parent.sourceRoot);
                        var sourceImage=Retain(all,parent.sourceImage);
                        RequireBootableLegacyNames(Inspect(sourceRoot,true).Path);
                        var workspace=Retain(all,parent.workspace);
                        var root=Inspect(workspace,true);
                        RequireSourceDirectory(workspace,root.Volume);
                        WindowsManagedCacheStorage.RequirePrivateStageParent(workspace);
                        if(Path.GetFileName(root.Path)!=parent.InstallNamespace)
                            throw new IOException("Verified sibling workspace changed namespace");

                        var lease=BoundChild(all,workspace,root,"owner.lease",false,false);
                        RequireExclusive(root.Path+"\\owner.lease");
                        using(var active=OptionalPlain(root.Path+"\\active")) {
                            if(active!=null) throw new IOException("Sibling preparation cannot replace active state");
                        }
                        var dirs=BoundChild(all,workspace,root,".tq-generations",true,false);
                        var gens=Inspect(dirs,true);
                        using(var pending=OptionalPlain(gens.Path+"\\pending.v2")) {
                            if(pending!=null) throw new IOException("Existing sibling pending stage must be recovered first");
                        }
                        BoundChild(all,workspace,root,"managed-cache",true,false);
                        var random=new byte[8];
                        RandomNumberGenerator.Fill(random);
                        ulong sequence=1+BitConverter.ToUInt64(random,0)%9999999999999999UL;
                        var name="generation-"+sequence.ToString("D16",CultureInfo.InvariantCulture);
                        if(!ValidName(name)) throw new IOException("Invalid allocated sibling generation name");
                        var slot=BoundChild(all,dirs,gens,name,true,true);
                        using(var contains=Directory.EnumerateFileSystemEntries(Inspect(slot,true).Path).GetEnumerator()) {
                            if(contains.MoveNext()) throw new IOException("Fresh sibling stage contains unexpected bytes");
                        }

                        var result=new PreparedLayout(all,workspace,lease,dirs,slot,name,target,sourceRoot,sourceImage,parent.predecessor);
                        all=null;
                        return result;
                    } finally { if(all!=null) Close(all); }
                }

                // Handles are usable by other trusted native leaves, not a
                // staging/install grant or a Godot singleton.
                internal SafeFileHandle DuplicateWorkspacePin() { return DuplicateWhileOwned(workspace); }
                internal SafeFileHandle DuplicateSlotPin() { return DuplicateWhileOwned(slot); }
                internal SafeFileHandle DuplicateLeasePin() { return DuplicateWhileOwned(exclusiveLease); }

                private SafeFileHandle DuplicateWhileOwned(SafeFileHandle h) {
                    if(exclusiveLease.IsClosed || generations.IsClosed || slot.IsClosed)
                        throw new IOException("Sibling preparation lease no longer held");
                    return Retain(new List<SafeFileHandle>(),h);
                }

                private static SafeFileHandle BoundChild(List<SafeFileHandle> all,SafeFileHandle parent,FileIdentity anchor,
                        string name,bool directory,bool fresh) {
                    if(directory?(name!=".tq-generations" && name!="managed-cache" && name!="api" && name!="computer" && !ValidName(name) && !ValidExternalScratchName(name)):name!="owner.lease")
                        throw new IOException("Unexpected sibling preparation child name");
                    int status;
                    SafeFileHandle handle=null;
                    if(!fresh) {
                        handle=OpenPreparationChild(parent,name,false,directory,out status);
                        if(handle==null && status!=unchecked((int)0xc0000034))
                            throw new Win32Exception((int)SiblingNtToDos(status),"Cannot prove absent sibling preparation object");
                    }
                    if(handle==null) {
                        handle=OpenPreparationChild(parent,name,true,directory,out status);
                        if(handle==null)
                            throw new Win32Exception((int)SiblingNtToDos(status),"Create-only sibling preparation object refused");
                    }
                    all.Add(handle);
                    var id=Inspect(handle,directory);
                    var parentNow=Inspect(parent,true);
                    bool childPath=id.Path==anchor.Path+"\\"+name, childVolume=id.Volume==anchor.Volume;
                    bool sameParent=anchor.SameDirectoryAnchor(parentNow);
                    if(!childVolume || !childPath || !sameParent)
                        throw new IOException($"Sibling preparation object resolved to a noncanonical child: directory={directory}, child_path={childPath}, child_volume={childVolume}, parent_anchor={sameParent}, parent_length_stable={anchor.Length==parentNow.Length}");
                    if(directory) {
                        RequireSourceDirectory(handle,anchor.Volume);
                        WindowsManagedCacheStorage.RequirePrivateStageParent(handle);
                    } else {
                        WindowsManagedCacheStorage.RequirePrivatePreparationLease(handle);
                        RequireExclusive(id.Path);
                    }
                    return handle;
                }

                private static bool ValidExternalScratchName(string name) {
                    const string suffix="-inert-profile";
                    return name.EndsWith(suffix,StringComparison.Ordinal) && ValidName(name.Substring(0,name.Length-suffix.Length));
                }

                public void Dispose() {
                    lock(phaseGate) {
                        try {
                            if(cacheEndpoint!=null) cacheEndpoint.Dispose();
                            else cachePort?.Dispose();
                        }
                        finally { Close(pins); }
                    }
                }
            }
        }
    }
}
