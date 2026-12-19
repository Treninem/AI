using System;
using System.IO;
using System.Collections.Generic;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                bool inertTrialClaimed;

                // Only an already materialized typed sibling slot may run
                // a genuine owned inert trial. This returns neither the old
                // admission object nor anything that can admit Main.
                internal InertCompletion RunSiblingOwnedInert(byte[] predecessorBytes,byte[] predecessorSignature,
                        byte[] latestBytes,byte[] latestSignature,Version checkedLatest,int timeoutMs) {
                    lock(phaseGate) {
                        if(timeoutMs<1000 || timeoutMs>20000 || inertTrialClaimed || materializedBinding==null)
                            throw new IOException("No unused verified sibling stage for a bounded inert trial");
                        var prior=Inventory.ReadSignedBridge05(predecessorBytes,predecessorSignature);
                        var authenticated=Inventory.ReadSignedManagedTransferCatalog(latestBytes,latestSignature,checkedLatest);
                        var target=authenticated.Target;
                        if(prior.Path!=predecessor.Path || prior.Length!=predecessor.Length || prior.Sha256!=predecessor.Sha256 ||
                                target.ManifestSha256!=Catalog.Target.ManifestSha256 || target.Commit!=Catalog.Target.Commit ||
                                target.Version!=Catalog.Target.Version)
                            throw new IOException("Independently signed sibling inert plan disagrees with prepared layout");
                        CheckExternalPhase(target.ManifestSha256);

                        var pinsNow=new List<SafeFileHandle>();
                        try {
                            var root=Retain(pinsNow,installRoot);
                            var live=Retain(pinsNow,installedImage);
                            var writer=Retain(pinsNow,exclusiveLease);
                            var stage=Retain(pinsNow,slot);
                            var rootId=Inspect(root,true);
                            var liveId=Inspect(live,false);
                            var keptSource=KeepAt(pinsNow,PathFor(rootId.Path,Inventory.App),false);
                            if(!liveId.Same(Inspect(keptSource,false)))
                                throw new IOException("Sibling inert predecessor identity changed");
                            RequireOnlyUnnamedSourceStream(keptSource);
                            RequireContent(keptSource,liveId,prior);
                            RequirePeVersion(DosPath(keptSource),new Version(1,5,0,5));
                            var stageId=Inspect(stage,true);
                            RequireSourceDirectory(stage,stageId.Volume);
                            WindowsManagedCacheStorage.RequirePrivateStageParent(stage);
                            var api=KeepAt(pinsNow,stageId.Path+"\\api",true);
                            var computer=KeepAt(pinsNow,stageId.Path+"\\computer",true);
                            RequireSourceDirectory(api,stageId.Volume);
                            RequireSourceDirectory(computer,stageId.Volume);
                            VerifyEntrySet(stageId.Path);
                            var files=new SafeFileHandle[3];
                            var binding=new FileIdentity[3];
                            for(int i=0;i<files.Length;i++) {
                                var row=target.At(i);
                                files[i]=KeepAt(pinsNow,PathFor(stageId.Path,row.Path),false);
                                binding[i]=Inspect(files[i],false);
                                if(binding[i].Volume!=stageId.Volume || !materializedBinding[i].Same(binding[i]))
                                    throw new IOException("Sibling inert stage identity differs from verified materialization");
                                RequireOnlyUnnamedSourceStream(files[i]);
                                RequireContent(files[i],binding[i],row);
                            }
                            VerifyEntrySet(stageId.Path);
                            RequirePeVersion(DosPath(files[0]),target.Version);
                            CheckExternalPhase(target.ManifestSha256);
                            inertTrialClaimed=true; // no retry/replay on this capability
                            var scratch=BoundChild(pinsNow,generations,Inspect(generations,true),
                                GenerationName+"-inert-profile",true,true);
                            // The old authority remains private and is marked
                            // external-inert-only: its journal APIs cannot run.
                            using(var inert=new WindowsGenerationStagedAdmission(pinsNow,writer,stage,files,
                                    binding,stageId.Path,target,true)) {
                                pinsNow=null; // ownership moved to inert
                                var ready=inert.RunOwnedInert(scratch,timeoutMs);
                                CheckExternalPhase(target.ManifestSha256);
                                return ready;
                            }
                        } finally { if(pinsNow!=null) Close(pinsNow); }
                    }
                }
            }
        }
    }
}
