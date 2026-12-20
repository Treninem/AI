#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using Microsoft.Win32.SafeHandles;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                bool canonicalReviewOfferIssued;
                // Called only by the authenticated review coordinator. The
                // original signed release target is the authority for all
                // rows; helper never signs or promotes a generation.
                internal byte[] IssueCanonicalReviewOffer(ReviewOwnerPipePeer liveOwner,ReadOnlySpan<byte> nativeNonce) {
                    lock(phaseGate) {
                        if(canonicalReviewOfferIssued||liveOwner==null||nativeNonce.Length!=32||
                            !ValidName(GenerationName)||!materializeAttempted||
                            materializedBinding==null||materializedBinding.Length!=3)
                            throw new IOException("No unused canonical sealed review stage");
                        canonicalReviewOfferIssued=true;
                        bool nonzero=false;
                        foreach(byte b in nativeNonce) nonzero|=b!=0;
                        if(!nonzero) throw new IOException("Missing owned coordinator nonce");
                        liveOwner.RequireAlive();
                        var manifest=Catalog.Target.ManifestSha256;
                        CheckExternalPhase(manifest);
                        var dir=Inspect(slot,true);
                        var current=new List<SafeFileHandle>();
                        try {
                            VerifyEntrySet(dir.Path);
                            for(int i=0;i<3;i++) {
                                var row=Catalog.Target.At(i);
                                var pin=KeepAt(current,PathFor(dir.Path,row.Path),false);
                                var exact=Inspect(pin,false);
                                if(!exact.Same(materializedBinding[i])||exact.Volume!=dir.Volume)
                                    throw new IOException("Canonical review stage file identity changed");
                                RequireOnlyUnnamedSourceStream(pin);
                                RequireContent(pin,exact,row);
                                if(i==0)RequirePeVersion(DosPath(pin),Catalog.Target.Version);
                            }
                            VerifyEntrySet(dir.Path);
                            CheckExternalPhase(manifest);
                            liveOwner.RequireAlive();
                            var lease=Inspect(exclusiveLease,false);
                            byte[] frame=new byte[96];
                            "TQSO"u8.CopyTo(frame);
                            for(int i=0;i<16;i++)frame[4+i]=(byte)GenerationName[11+i];
                            BinaryPrimitives.WriteUInt32LittleEndian(frame.AsSpan(20,4),lease.Volume);
                            BinaryPrimitives.WriteUInt32LittleEndian(frame.AsSpan(24,4),lease.IdHigh);
                            BinaryPrimitives.WriteUInt32LittleEndian(frame.AsSpan(28,4),lease.IdLow);
                            Convert.FromHexString(manifest).CopyTo(frame,32);
                            nativeNonce.CopyTo(frame.AsSpan(64,32));
                            return frame; // locator only; independent parent must pin its own handles.
                        } finally { Close(current); }
                    }
                }
            }
        }
    }
}
#endif
