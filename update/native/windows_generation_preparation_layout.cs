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
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                readonly VerifiedRetainedCachePeer ordinaryPeer;
#endif
                private void RequireOrdinaryPeerLive() {
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                    ordinaryPeer?.RequireIssuedAndStillLive();
#endif
                }
                internal readonly string GenerationName;
                internal readonly Inventory.TransferCatalog Catalog;

                private PreparedLayout(List<SafeFileHandle> owned,SafeFileHandle home,SafeFileHandle writer,
                        SafeFileHandle store,SafeFileHandle generation,string name,Inventory.TransferCatalog target,
                        SafeFileHandle root,SafeFileHandle image,Inventory.Row prior
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                        ,VerifiedRetainedCachePeer ordinaryPeer
#endif
                        ) {
                    pins=owned; workspace=home; exclusiveLease=writer; generations=store; slot=generation;
                    Catalog=target; GenerationName=name; installRoot=root; installedImage=image; predecessor=prior;
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                    this.ordinaryPeer=ordinaryPeer;
#endif
                }

                internal static PreparedLayout Open(SiblingPreparation parent,byte[] raw,byte[] signature,Version checkedLatest) {
                    return OpenCore(parent,raw,signature,checkedLatest
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                            ,null
#endif
#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
                            ,null,false
#endif
                    );
                }

#if TRENVOQ_NATIVE_ORDINARY_CACHE
                internal static PreparedLayout OpenFromRetainedOrdinaryPeer(SiblingPreparation parent,
                        byte[] raw,byte[] signature,Version checkedLatest,VerifiedRetainedCachePeer peer) {
                    if(peer==null) throw new IOException("Missing verified ordinary cache peer");
                    return OpenCore(parent,raw,signature,checkedLatest,peer
#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
                            ,null,false
#endif
                    );
                }

#endif

#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
                internal static PreparedLayout OpenFromReceivedOriginalForReview(SiblingPreparation parent,
                        byte[] raw,byte[] signature,Version checkedLatest,ReceivedOwnerLease.ReviewOrigin origin,bool canonicalMaterialization=false) {
                    if(origin==null) throw new IOException("Missing review original owner provenance");
                    return OpenCore(parent,raw,signature,checkedLatest
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                            ,null
#endif
                            ,origin,canonicalMaterialization);
                }
#endif

                private static PreparedLayout OpenCore(SiblingPreparation parent,byte[] raw,byte[] signature,Version checkedLatest
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                        ,VerifiedRetainedCachePeer peer
#endif
#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
                        ,ReceivedOwnerLease.ReviewOrigin origin,bool canonicalMaterialization
#endif
                        ) {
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

                        SafeFileHandle lease;
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                        bool retainedOrdinary=peer!=null;
                        if(retainedOrdinary) lease=peer.ConsumeOrdinaryLease(all,parent,workspace,target.Target.ManifestSha256);
                        else
#else
                        const bool retainedOrdinary=false;
#endif
#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
                        if(origin!=null) lease=origin.Consume(all,parent,workspace,target.Target.ManifestSha256);
                        else
#endif
                            lease=BoundChild(all,workspace,root,"owner.lease",false,false);
                        RequireExclusive(root.Path+"\\owner.lease");
                        using(var active=OptionalPlain(root.Path+"\\active")) {
                            if(active!=null) throw new IOException("Sibling preparation cannot replace active state");
                        }
                        var dirs=BoundChild(all,workspace,root,".tq-generations",true,false,mustExist:retainedOrdinary);
                        var gens=Inspect(dirs,true);
                        using(var pending=OptionalPlain(gens.Path+"\\pending.v2")) {
                            if(pending!=null) throw new IOException("Existing sibling pending stage must be recovered first");
                        }
                        BoundChild(all,workspace,root,"managed-cache",true,false,mustExist:retainedOrdinary);
                        var random=new byte[8];
                        RandomNumberGenerator.Fill(random);
                        ulong sequence=1+BitConverter.ToUInt64(random,0)%9999999999999999UL;
                        var name="generation-"+sequence.ToString("D16",CultureInfo.InvariantCulture);
                        if(!ValidName(name)) throw new IOException("Invalid allocated sibling generation name");
#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
                        bool reviewOnly=origin!=null && !canonicalMaterialization;
                        if(reviewOnly) name+="-review-hold"; // Never a legal activation/generation name.
                        var slot=BoundChild(all,dirs,gens,name,true,true,deleteReviewSlot:reviewOnly);
#else
                        var slot=BoundChild(all,dirs,gens,name,true,true);
#endif
                        using(var contains=Directory.EnumerateFileSystemEntries(Inspect(slot,true).Path).GetEnumerator()) {
                            if(contains.MoveNext()) throw new IOException("Fresh sibling stage contains unexpected bytes");
                        }

                        var result=new PreparedLayout(all,workspace,lease,dirs,slot,name,target,sourceRoot,sourceImage,parent.predecessor
#if TRENVOQ_NATIVE_ORDINARY_CACHE
                                ,peer
#endif
                        );
#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
                        if(reviewOnly) {
                            result.reviewSlotIdentity=Inspect(slot,true);
                            result.reviewSlotCreation=ReceivedCreation(slot);
                        }
#endif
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
                        string name,bool directory,bool fresh,bool deleteReviewSlot=false,bool mustExist=false) {
                    if(deleteReviewSlot && (!directory || !fresh || !ReviewQuarantineName(name)))
                        throw new IOException("Invalid owned review reservation");
                    if(directory?(name!=".tq-generations" && name!="managed-cache" && name!="api" && name!="computer" && !ValidName(name) && !ValidExternalScratchName(name) && !deleteReviewSlot):name!="owner.lease")
                        throw new IOException("Unexpected sibling preparation child name");
                    int status;
                    SafeFileHandle handle=null;
                    if(!fresh) {
                        handle=OpenPreparationChild(parent,name,false,directory,out status);
                        if(handle==null && status!=unchecked((int)0xc0000034))
                            throw new Win32Exception((int)SiblingNtToDos(status),"Cannot prove absent sibling preparation object");
                    }
                    if(handle==null) {
                        if(mustExist) throw new IOException("Ordinary cache requires already provisioned workspace children");
                        handle=OpenPreparationChild(parent,name,true,directory,out status,deleteReviewSlot);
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

                private static bool ReviewQuarantineName(string name) {
                    const string suffix="-review-hold";
                    return name.EndsWith(suffix,StringComparison.Ordinal) && ValidName(name.Substring(0,name.Length-suffix.Length));
                }

#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
                FileIdentity reviewSlotIdentity;
                long reviewSlotCreation;
                internal void ReapOwnedEmptyReviewSlot() {
                    lock(phaseGate) {
                        if(reviewSlotIdentity==null||!ReviewQuarantineName(GenerationName))
                            throw new IOException("Refuse to clean a non-review generation");
                        if(slot.IsClosed || exclusiveLease.IsClosed ||
                           !reviewSlotIdentity.SameDirectoryAnchor(Inspect(slot,true)) ||
                           reviewSlotCreation!=ReceivedCreation(slot))
                            throw new IOException("Review reservation identity changed; quarantine untouched");
                        WindowsManagedCacheStorage.RequirePrivateStageParent(slot);
                        RequireExclusive(Inspect(workspace,true).Path+"\\owner.lease");
                        using(var active=OptionalPlain(Inspect(workspace,true).Path+"\\active"))
                        using(var pending=OptionalPlain(Inspect(generations,true).Path+"\\pending.v2")) {
                            if(active!=null||pending!=null)
                                throw new IOException("Unexpected selector state; review reservation quarantined");
                        }
                        using(var listing=Directory.EnumerateFileSystemEntries(reviewSlotIdentity.Path).GetEnumerator()) {
                            if(listing.MoveNext()) throw new IOException("Nonempty review reservation quarantined");
                        }
                        byte remove=1;
                        // No path delete/reopen, no recursion. Windows itself
                        // refuses disposition of a nonempty directory.
                        if(!SetReviewSlotInformation(slot,4,ref remove,1)) throw Win32();
                        reviewSlotIdentity=null;
                    }
                }
                [System.Runtime.InteropServices.DllImport("kernel32.dll",EntryPoint="SetFileInformationByHandle",SetLastError=true,ExactSpelling=true)]
                [return:System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)]
                static extern bool SetReviewSlotInformation(SafeFileHandle h,int kind,ref byte info,uint len);
#endif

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
