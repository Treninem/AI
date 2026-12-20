#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
using System;
using System.IO;
using System.Threading;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        // Only the exact authenticated helper-owned IPC may supply bytes.
        // Coordinates come from the layout's independently signed selection,
        // never from transport paths or a caller-provided patch list.
        internal delegate byte[] ReadReviewPart(string digest,int index,long offset,int count);
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                internal byte[] MaterializeAuthenticatedCanonicalReview(ReviewOwnerPipePeer owner,byte[] raw,
                        byte[] signature,ReadOnlySpan<byte> nativeNonce,ReadReviewPart readPart,CancellationToken cancel) {
                    if(owner==null||readPart==null||nativeNonce.Length!=32)
                        throw new IOException("Missing owned canonical review input");
                    bool noncePresent=false;
                    foreach(byte b in nativeNonce)noncePresent|=b!=0;
                    if(!noncePresent)throw new IOException("Missing native session binding");
                    lock(phaseGate) {
                        if(!ValidName(GenerationName)||materializeAttempted)
                            throw new IOException("No canonical unused review generation");
                        cancel.ThrowIfCancellationRequested();
                        owner.RequireAlive();
                        var manifest=Catalog.Target.ManifestSha256;
                        var selection=SelectForTransfer(manifest);
                        long requested=0;
                        using(var port=OpenRetainedCachePort()) {
                            port.BeginManagedCache(raw,signature,manifest,Catalog.Target.Version.ToString(4));
                            bool verified=false;
                            try {
                                for(int i=0;i<selection.NeededCount;i++) {
                                    var blob=selection.NeededAt(i);
                                    for(int partIndex=0;partIndex<blob.Count;partIndex++) {
                                        var part=blob.At(partIndex);
                                        cancel.ThrowIfCancellationRequested();
                                        owner.RequireAlive();
                                        long next=port.ManagedPartOffset(blob.Sha256,part.Index);
                                        if(next<0||next>part.Length)
                                            throw new IOException("Owned review cache resume outside signed part");
                                        while(next<part.Length) {
                                            cancel.ThrowIfCancellationRequested();
                                            owner.RequireAlive();
                                            int count=(int)Math.Min(65536,part.Length-next);
                                            requested=checked(requested+count);
                                            if(requested>272L*1024*1024)
                                                throw new IOException("Disposable owned review payload limit");
                                            byte[] supplied=readPart(blob.Sha256,part.Index,next,count);
                                            if(supplied==null||supplied.Length!=count)
                                                throw new IOException("Owned canonical part message not exact");
                                            port.AppendManagedPart(blob.Sha256,part.Index,next,supplied);
                                            next+=count;
                                        }
                                        port.FinishManagedPart(blob.Sha256,part.Index);
                                    }
                                }
                                cancel.ThrowIfCancellationRequested();
                                owner.RequireAlive();
                                if(!port.CloseManagedCache(true) || !port.VerifiedClosed)
                                    throw new IOException("Canonical review cache did not close verified");
                                verified=true;
                            } finally {
                                if(!verified)port.CloseManagedCache(false);
                            }
                        }
                        CheckExternalPhase(manifest);
                        cancel.ThrowIfCancellationRequested();
                        owner.RequireAlive();
                        // Independently re-selects original unchanged parts,
                        // verifies whole cached blobs before first slot write,
                        // and reopens exact PE+aux files after final validation.
                        MaterializeSealed(manifest);
                        cancel.ThrowIfCancellationRequested();
                        owner.RequireAlive();
                        // Cancellation/failure cannot publish. The private
                        // canonical slot is unreferenced and never recursively
                        // deleted by this helper (incomplete stages quarantine).
                        return IssueCanonicalReviewOffer(owner,nativeNonce);
                    }
                }
            }
        }
    }
}
#endif
