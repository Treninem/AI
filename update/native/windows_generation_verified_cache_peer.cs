// Guarded native-owned observation only. No CLI, update activation, or cache endpoint.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed class VerifiedRetainedCachePeer : IDisposable {
            readonly SafePipeHandle server;
            readonly AuthenticatedLiveOwnerPipe owner;
            readonly SiblingPreparation.PreparedLayout.ReceivedOwnerLease heldExclusive;
            readonly List<SafeFileHandle> pins;
            readonly SafeFileHandle workspace, helperParent, helper;
            readonly SiblingPreparation issuer;
            WindowsGenerationRetainedMetadataIntake.ExactCatalog admittedOrdinary;
            int ordinaryLayoutAttempted;
            NamedPipeClientStream ordinaryCacheInput;
            readonly FileIdentity workspaceId, helperParentId, helperId;
            readonly IntPtr initialLeaseLocator; // anti-alias only, never authority
            readonly string manifest;
            int nativeIssueAttempted;
            bool issueAccepted,disposed;
            VerifiedRetainedCachePeer(SafePipeHandle server,AuthenticatedLiveOwnerPipe owner,
                    SiblingPreparation.PreparedLayout.ReceivedOwnerLease heldExclusive,
                    List<SafeFileHandle> pins,SafeFileHandle workspace,SafeFileHandle helperParent,SafeFileHandle helper,
                    FileIdentity workspaceId,FileIdentity helperParentId,FileIdentity helperId,IntPtr initialLeaseLocator,string manifest,
                    SiblingPreparation issuer) {
                this.server=server;this.owner=owner;this.heldExclusive=heldExclusive;this.pins=pins;
                this.workspace=workspace;this.helperParent=helperParent;this.helper=helper;
                this.workspaceId=workspaceId;this.helperParentId=helperParentId;this.helperId=helperId;
                this.initialLeaseLocator=initialLeaseLocator;this.manifest=manifest;this.issuer=issuer;
            }

            // All handles come from an internal native-owned route. This
            // observation still cannot establish original FILE_OBJECT issuance
            // by the installed app; no stage grant is exposed even if it passes.
            internal static VerifiedRetainedCachePeer Observe(SafePipeHandle ownedServer,uint observedPid,ulong observedBirth,
                    SafeFileHandle install,SafeFileHandle image,SafeFileHandle privatePeer,SafeFileHandle originalWorkspace,
                    SafeFileHandle helperParentPin,SafeFileHandle helperPin,SafeFileHandle receivedLease,
                    byte[] bridge,byte[] bridgeSignature,byte[] target,byte[] targetSignature,Version checkedLatest,
                    byte[] helperDescriptor,byte[] descriptorSignature) {
                // Refuse unknown/v1/v2 role and invalid signatures before any
                // Windows action; the exact public trust root is unchanged.
                bridge=Snapshot(bridge,2,8*1024*1024);
                bridgeSignature=Snapshot(bridgeSignature,512,512);
                target=Snapshot(target,2,8*1024*1024);
                targetSignature=Snapshot(targetSignature,512,512);
                helperDescriptor=Snapshot(helperDescriptor,2,16384);
                descriptorSignature=Snapshot(descriptorSignature,512,512);
                var role=Inventory.RetainedCacheLaunchDescriptor.Read(bridge,bridgeSignature,target,targetSignature,
                    checkedLatest,helperDescriptor,descriptorSignature);
                if(!OperatingSystem.IsWindows()||ownedServer==null||ownedServer.IsClosed||ownedServer.IsInvalid)
                    throw new IOException("Windows native owner endpoint required");
                var pins=new List<SafeFileHandle>();
                SafePipeHandle pipe=null;
                AuthenticatedLiveOwnerPipe owner=null;
                SiblingPreparation.PreparedLayout.ReceivedOwnerLease lease=null;
                SiblingPreparation layout=null;
                try {
                    // Duplicate rather than transfer caller handles; every
                    // retained object remains private/non-inheritable.
                    var process=GetCurrentProcess();
                    if(!DuplicateRetainedCachePipe(process,ownedServer,process,out pipe,0,false,2))
                        throw Win32();
                    layout=SiblingPreparation.OpenExistingRetainedCache(
                        install,image,privatePeer,originalWorkspace,role);
                    var workspace=layout.DuplicateWorkspacePin();
                    pins.Add(workspace);
                    var workspaceId=Inspect(workspace,true);
                    var parent=Retain(pins,helperParentPin);
                    var parentId=Inspect(parent,true);
                    WindowsManagedCacheStorage.RequirePrivateStageParent(parent);
                    if(parentId.Volume!=workspaceId.Volume||parentId.Path!=workspaceId.Path+"\\.tq-dispatcher")
                        throw new IOException("Signed helper is not from its fixed retained workspace");
                    var helper=Retain(pins,helperPin);
                    var helperId=Inspect(helper,false);
                    if(helperId.Volume!=parentId.Volume||helperId.Path!=PathFor(parentId.Path,Inventory.DispatcherLeaf))
                        throw new IOException("Signed helper image is not the fixed protected child");
                    var self=Environment.ProcessPath??throw new IOException("No current helper image");
                    if(!self.StartsWith(@"\\?\",StringComparison.Ordinal))self=@"\\?\"+self;
                    if(DosPath(helper)!=self)
                        throw new IOException("Running helper differs from the signed retained image");
                    var reopened=KeepAt(pins,helperId.Path,false);
                    if(!helperId.Same(Inspect(reopened,false)))
                        throw new IOException("Signed helper object changed");
                    RequireOnlyUnnamedSourceStream(reopened);
                    RequireContent(reopened,helperId,role.Helper);
                    owner=AuthenticatedLiveOwnerPipe.Verify(pipe,observedPid,observedBirth,install,image,role.Owner);
                    lease=SiblingPreparation.PreparedLayout.VerifyOriginalReceivedLease(layout,receivedLease);

                    var context=new VerifiedRetainedCachePeer(pipe,owner,lease,pins,workspace,parent,helper,
                        workspaceId,parentId,helperId,receivedLease.DangerousGetHandle(),role.Target.ManifestSha256,layout);
                    context.RequireStillLive();
                    pipe=null;owner=null;lease=null;pins=null;layout=null;
                    return context;
                } finally {
                    try { owner?.Dispose(); } finally {
                        try { lease?.Dispose(); } finally {
                            try { pipe?.Dispose(); } finally { try { layout?.Dispose(); } finally { if(pins!=null)Close(pins); } }
                        }
                    }
                }
            }

            // Prerequisite for the ordinary helper only. A provenance is
            // minted by the existing product verifier from independently
            // approved exact envelopes, never from PID, argv or a raw flag.
            internal sealed class ExpectedOrdinaryBootstrap {
                private readonly byte[][] envelopes, signatures;
                private WindowsGenerationRetainedMetadataIntake.ExactCatalog approvedCatalog;
                private bool approvedBeforeControl;
                internal Version Version { get; }
                internal string Commit { get; }
                internal string ManifestSha256 { get; }
                internal string OwnerSha256 { get; }
                internal string HelperSha256 { get; }
                private ExpectedOrdinaryBootstrap(byte[][] envelopes,byte[][] signatures,
                        Inventory.RetainedCacheLaunchDescriptor role) {
                    this.envelopes=envelopes; this.signatures=signatures;
                    Version=role.Target.Version; Commit=role.Target.Commit;
                    ManifestSha256=role.Target.ManifestSha256;
                    OwnerSha256=role.Owner.Sha256; HelperSha256=role.Helper.Sha256;
                }
                private static ExpectedOrdinaryBootstrap Verify(byte[] bridge,byte[] bridgeSignature,
                        byte[] target,byte[] targetSignature,Version independentlyApprovedVersion,
                        byte[] role,byte[] roleSignature) {
                    var envelopes=new[] {Snapshot(bridge,2,8*1024*1024),Snapshot(target,2,8*1024*1024),
                        Snapshot(role,2,16384)};
                    var signatures=new[] {Snapshot(bridgeSignature,512,512),Snapshot(targetSignature,512,512),
                        Snapshot(roleSignature,512,512)};
                    if(independentlyApprovedVersion==null)
                        throw new IOException("Missing independently approved ordinary release version");
                    var verified=Inventory.RetainedCacheLaunchDescriptor.Read(envelopes[0],signatures[0],
                        envelopes[1],signatures[1],independentlyApprovedVersion,envelopes[2],signatures[2]);
                    return new ExpectedOrdinaryBootstrap(envelopes,signatures,verified);
                }
                // Inputs are independently reviewed native owner values, not
                // the version/digest asserted by the received TQB3 frame.
                // Re-authenticate immutable copies from the metadata adapter.
                internal static ExpectedOrdinaryBootstrap BindApprovedCatalog(
                        WindowsGenerationRetainedMetadataIntake.ExactCatalog catalog,
                        Version approvedVersion,string approvedCommit,string approvedManifestSha) {
                    if(catalog==null||approvedVersion==null||approvedVersion!=catalog.TargetVersion||
                            !string.Equals(approvedCommit,catalog.TargetCommit,StringComparison.Ordinal)||
                            !string.Equals(approvedManifestSha,catalog.TargetManifestSha256,StringComparison.Ordinal))
                        throw new IOException("Missing independently approved ordinary release identity");
                    var fields=catalog.SnapshotEnvelopes();
                    var expected=Verify(fields[0],fields[1],fields[2],fields[3],approvedVersion,fields[4],fields[5]);
                    if(expected.Commit!=approvedCommit||expected.ManifestSha256!=approvedManifestSha)
                        throw new IOException("Ordinary release identity changed after verification");
                    expected.approvedCatalog=catalog;
                    expected.approvedBeforeControl=true;
                    return expected;
                }

                internal static ExpectedOrdinaryBootstrap FromAuthenticatedProposal(
                        WindowsGenerationRetainedMetadataIntake.ExactCatalog catalog) {
                    if(catalog==null)throw new IOException("Missing authenticated bootstrap proposal");
                    var fields=catalog.SnapshotEnvelopes();
                    var proposed=Verify(fields[0],fields[1],fields[2],fields[3],catalog.TargetVersion,fields[4],fields[5]);
                    proposed.approvedCatalog=catalog;
                    return proposed;
                }

                internal WindowsGenerationRetainedMetadataIntake.ExactCatalog VerifiedCatalog => approvedCatalog;

                internal bool IsApprovalBound => approvedBeforeControl&&approvedCatalog!=null;

                internal void RequireIndependentApproval(ReadOnlySpan<byte> approval) {
                    if(approvedCatalog==null)throw new IOException("Missing independently approved ordinary catalog");
                    WindowsGenerationOrdinaryApprovalSeal.RequireMatches(approval,approvedCatalog);
                }

                internal void RequireExact(OwnedCacheBootstrapWire frame) {
                    if(frame==null) throw new IOException("Missing sealed ordinary control frame");
                    for(int i=0;i<envelopes.Length;i++) {
                        if(!CryptographicOperations.FixedTimeEquals(envelopes[i],frame.Envelopes[i]) ||
                           !CryptographicOperations.FixedTimeEquals(signatures[i],frame.Signatures[i]))
                            throw new IOException("Ordinary control frame differs from approved release provenance");
                    }
                }
            }

            // No activation, no fallback, no readiness claim. Not called by
            // Main until a native owner supplies independently approved input.
            internal static Task<VerifiedRetainedCachePeer> CompleteOrdinarySealedBootstrap(
                    Stream privateControl,ExpectedOrdinaryBootstrap expected,CancellationToken cancel) {
                if(expected==null||!expected.IsApprovalBound) throw new IOException("No sealed ordinary release provenance");
                return CompleteCheckedBootstrap(privateControl,expected,cancel);
            }

            // Non-diagnostic ordinary apphost entry. Initially stdin is
            // only a bounded input, never release approval. Its kernel client
            // must match both later reciprocal connections and the real
            // signed installed owner. Only that owner can issue TQEP.
            internal static async Task<VerifiedRetainedCachePeer> CompleteOrdinaryInheritedInput(
                    SafePipeHandle inheritedStdin,Stream parentOnlyAcknowledgement,CancellationToken cancel) {
                cancel.ThrowIfCancellationRequested();
                if(!OperatingSystem.IsWindows()||IntPtr.Size!=8||inheritedStdin==null||
                        inheritedStdin.IsInvalid||inheritedStdin.IsClosed||
                        !GetBootstrapPipeInfo(inheritedStdin,out uint flags,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero)||
                        (flags&1u)==0||!GetBootstrapClientPid(inheritedStdin,out uint connector)||connector==0)
                    throw new IOException("Missing connected ordinary owner control input");
                if(parentOnlyAcknowledgement==null||!parentOnlyAcknowledgement.CanWrite)
                    throw new IOException("Missing private ordinary staging response");
                using var timeout=CancellationTokenSource.CreateLinkedTokenSource(cancel);
                timeout.CancelAfter(TimeSpan.FromSeconds(10));
                // Ordinary native creator opens the server end overlapped.
                // This standard handle is borrowed; never expose or route it.
                using var stream=new NamedPipeServerStream(PipeDirection.In,true,true,inheritedStdin);
                // Parent keeps its input client open until this short
                // staging acknowledgement. Otherwise small valid controls
                // could reach EOF before we ever observe kernel client PID.
                await parentOnlyAcknowledgement.WriteAsync("TQBS"u8.ToArray(),timeout.Token).ConfigureAwait(false);
                await parentOnlyAcknowledgement.FlushAsync(timeout.Token).ConfigureAwait(false);
                var frame=await OwnedCacheBootstrapWire.ReadOne(stream,timeout.Token).ConfigureAwait(false);
                if(frame.OwnerPid!=connector)
                    throw new IOException("Ordinary control descriptor PID is not the kernel connector");
                var proposed=Inventory.ReadSignedRetainedBootstrapTargetVersion(frame.Envelopes[1],frame.Signatures[1]);
                var catalog=WindowsGenerationRetainedMetadataIntake.Bind(proposed.ToString(),
                    frame.Envelopes[1],frame.Signatures[1],frame.Envelopes[0],frame.Signatures[0],
                    frame.Envelopes[2],frame.Signatures[2]);
                // Staged expectation only: validated signed bytes, but not
                // authorization. The native parent's independent TQE3
                // must match before the duplicate lease can be issued.
                var candidate=ExpectedOrdinaryBootstrap.FromAuthenticatedProposal(catalog);
                candidate.RequireExact(frame);
                using var proofServer=CreateBootstrapProofServer(frame.IssuanceLeaf);
                await proofServer.WaitForConnectionAsync(timeout.Token).ConfigureAwait(false);
                return await AdoptOwnedBootstrapFrame(frame,proofServer,proposed,candidate,timeout.Token,retainForCache:true).ConfigureAwait(false);
            }
            [DllImport("kernel32.dll",EntryPoint="GetNamedPipeInfo",ExactSpelling=true,SetLastError=true)]
            [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetBootstrapPipeInfo(SafePipeHandle pipe,out uint flags,IntPtr write,
                    IntPtr read,IntPtr maximum);

            // Internal post-rendezvous adapter: never close an unverified
            // inherited/duplicated slot. The exact launcher owns cleanup of
            // child-side originals via its single-process Job. Observe keeps
            // separately verified duplicates only, under its own lifetime.
#if TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF
            internal static Task<VerifiedRetainedCachePeer> CompleteOwnedBootstrapFromControl(
                    Stream privateControl,CancellationToken cancel) =>
                CompleteCheckedBootstrap(privateControl,null,cancel);
#endif

            private static async Task<VerifiedRetainedCachePeer> CompleteCheckedBootstrap(
                    Stream privateControl,ExpectedOrdinaryBootstrap expected,CancellationToken cancel) {
                cancel.ThrowIfCancellationRequested();
                if(!OperatingSystem.IsWindows()||IntPtr.Size!=8)
                    throw new IOException("Missing Windows owned bootstrap");
                using var timeout=CancellationTokenSource.CreateLinkedTokenSource(cancel);
                timeout.CancelAfter(TimeSpan.FromSeconds(10));
#if !TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF
                if(expected==null)throw new IOException("Missing sealed ordinary release provenance");
#endif
                var frame=await OwnedCacheBootstrapWire.ReadOne(privateControl,timeout.Token).ConfigureAwait(false);
#if TRENVOQ_NATIVE_ORDINARY_BOOTSTRAP_PROOF
                expected?.RequireExact(frame);
                var checkedLatest=expected?.Version ??
                    Inventory.ReadSignedRetainedBootstrapTargetVersion(frame.Envelopes[1],frame.Signatures[1]);
#else
                expected.RequireExact(frame);
                var checkedLatest=expected.Version;
#endif
                // Reject unsigned or wrong-purpose envelopes before creating an
                // OS endpoint. Observe reauthenticates them with the live pins.
                _=Inventory.RetainedCacheLaunchDescriptor.Read(frame.Envelopes[0],frame.Signatures[0],
                    frame.Envelopes[1],frame.Signatures[1],checkedLatest,frame.Envelopes[2],frame.Signatures[2]);
                using var proofServer=CreateBootstrapProofServer(frame.IssuanceLeaf);
                await proofServer.WaitForConnectionAsync(timeout.Token).ConfigureAwait(false);
                return await AdoptOwnedBootstrapFrame(frame,proofServer,checkedLatest,expected,timeout.Token).ConfigureAwait(false);
            }

            private static async Task<VerifiedRetainedCachePeer> AdoptOwnedBootstrapFrame(
                    OwnedCacheBootstrapWire frame,NamedPipeServerStream proofServer,Version checkedLatest,
                    ExpectedOrdinaryBootstrap expected,CancellationToken cancel,bool retainForCache=false) {
                // Match the OS-observed connector before borrowing any slots.
                // This is a precheck, not authentication: Observe independently
                // verifies live process birth, retained signed image and lease.
                if(!GetBootstrapClientPid(proofServer.SafePipeHandle,out uint pid)||pid!=frame.OwnerPid)
                    throw new IOException("Bootstrap control owner is not proof pipe client");
                SafeFileHandle Borrow(OwnedCacheBootstrapWire.Slot slot) =>
                    new SafeFileHandle(new IntPtr(checked((long)frame.Locators[(int)slot])),ownsHandle:false);
                using var install=Borrow(OwnedCacheBootstrapWire.Slot.Install);
                using var image=Borrow(OwnedCacheBootstrapWire.Slot.Image);
                using var peer=Borrow(OwnedCacheBootstrapWire.Slot.Peer);
                using var workspace=Borrow(OwnedCacheBootstrapWire.Slot.ReadOnlyWorkspace);
                using var helperParent=Borrow(OwnedCacheBootstrapWire.Slot.HelperParent);
                using var helper=Borrow(OwnedCacheBootstrapWire.Slot.HelperImage);
                using var lease=Borrow(OwnedCacheBootstrapWire.Slot.OriginalLease);
                return await CompleteOwnedBootstrap(proofServer,pid,frame.OwnerBirth,
                    install,image,peer,workspace,helperParent,helper,lease,
                    frame.Envelopes[0],frame.Signatures[0],frame.Envelopes[1],frame.Signatures[1],checkedLatest,
                    frame.Envelopes[2],frame.Signatures[2],frame.IssuanceLeaf,expected,cancel,retainForCache).ConfigureAwait(false);
            }

            private static NamedPipeServerStream CreateBootstrapProofServer(string issuanceLeaf) {
                if(!IsOwnedIssuanceLeaf(issuanceLeaf))throw new IOException("Invalid locally derived proof route");
                const uint inboundOverlappedFirst=0x40080001u, byteModeRejectRemote=0x08u;
                var nonce=issuanceLeaf.Substring("trenvoq-owned-cache-".Length);
                IntPtr descriptor=WindowsManagedCacheStorage.AllocatePrivateWorkspaceDescriptor(false);
                SafePipeHandle pipe=null;
                try {
                    var security=new BootstrapPipeSecurity {
                        Length=Marshal.SizeOf<BootstrapPipeSecurity>(),Descriptor=descriptor,Inherit=0
                    };
                    pipe=CreateBootstrapPipe(@"\\.\pipe\trenvoq-owner-proof-"+nonce,
                        inboundOverlappedFirst,byteModeRejectRemote,1,4096,4096,0,ref security);
                    if(pipe.IsInvalid)throw new IOException("Cannot create protected local owner proof pipe");
                    var owned=new NamedPipeServerStream(PipeDirection.In,true,false,pipe);
                    pipe=null;
                    return owned;
                } finally {
                    pipe?.Dispose();
                    WindowsManagedCacheStorage.FreePrivateWorkspaceDescriptor(descriptor);
                }
            }

            [StructLayout(LayoutKind.Sequential)] private struct BootstrapPipeSecurity {
                internal int Length;
                internal IntPtr Descriptor;
                internal int Inherit;
            }
            [DllImport("kernel32.dll",EntryPoint="CreateNamedPipeW",CharSet=CharSet.Unicode,SetLastError=true,ExactSpelling=true)]
            private static extern SafePipeHandle CreateBootstrapPipe(string name,uint flags,uint mode,uint max,
                    uint outSize,uint inSize,uint timeout,ref BootstrapPipeSecurity security);

            [DllImport("kernel32.dll",EntryPoint="GetNamedPipeClientProcessId",ExactSpelling=true,SetLastError=true)]
            [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool GetBootstrapClientPid(SafePipeHandle server,out uint pid);

            // The helper owns and listens on proofServer; the retained app
            // process connects to it itself. This is intentionally distinct
            // from the second pipe, on which the helper is the kernel client.
            // Private routing leaf alone cannot open a session or authorize
            // received handles. No address argument reaches this from CLI.
            private static async Task<VerifiedRetainedCachePeer> CompleteOwnedBootstrap(
                    NamedPipeServerStream proofServer,uint observedPid,ulong observedBirth,
                    SafeFileHandle install,SafeFileHandle image,SafeFileHandle privatePeer,SafeFileHandle originalWorkspace,
                    SafeFileHandle helperParentPin,SafeFileHandle helperPin,SafeFileHandle receivedLease,
                    byte[] bridge,byte[] bridgeSignature,byte[] target,byte[] targetSignature,Version checkedLatest,
                    byte[] helperDescriptor,byte[] descriptorSignature,string issuanceLeaf,ExpectedOrdinaryBootstrap expected,CancellationToken cancel,bool retainForCache=false) {
                cancel.ThrowIfCancellationRequested();
                if(!OperatingSystem.IsWindows()||proofServer==null||!proofServer.IsConnected||
                        !IsOwnedIssuanceLeaf(issuanceLeaf))
                    throw new IOException("Missing connected owner proof or bounded issuance endpoint");
                var verified=Observe(proofServer.SafePipeHandle,observedPid,observedBirth,install,image,
                    privatePeer,originalWorkspace,helperParentPin,helperPin,receivedLease,
                    bridge,bridgeSignature,target,targetSignature,checkedLatest,helperDescriptor,descriptorSignature);
                NamedPipeClientStream issuance=null;
                try {
                    using var timeout=CancellationTokenSource.CreateLinkedTokenSource(cancel);
                    timeout.CancelAfter(TimeSpan.FromSeconds(10));
                    // Use the local computer and exact generated leaf, never
                    // a caller-selected computer, namespace or resource path.
                    issuance=new NamedPipeClientStream(".",issuanceLeaf,PipeDirection.InOut,
                        PipeOptions.Asynchronous,System.Security.Principal.TokenImpersonationLevel.Identification);
                    await issuance.ConnectAsync(timeout.Token).ConfigureAwait(false);
                    // Accept checks exact server PID/birth BEFORE sending the
                    // nonce and again before adopting the duplicate lease.
                    await verified.AcceptAppIssuedLeaseOnce(issuance,expected,timeout.Token).ConfigureAwait(false);
                    timeout.Token.ThrowIfCancellationRequested();
                    verified.RequireIssuedAndStillLive();
                    if(retainForCache) {
                        if(verified.admittedOrdinary==null)throw new IOException("Missing ordinary cache issuer");
                        verified.owner.RequireSameOwnerServer(issuance.SafePipeHandle);
                        verified.ordinaryCacheInput=issuance;
                        issuance=null;
                    }
                    return verified;
                } catch {
                    verified.Dispose();
                    throw;
                } finally { issuance?.Dispose(); }
            }

            internal static bool IsOwnedIssuanceLeaf(string value) {
                const string prefix="trenvoq-owned-cache-";
                if(value==null||value.Length!=prefix.Length+32||!value.StartsWith(prefix,StringComparison.Ordinal))
                    return false;
                foreach(char ch in value.AsSpan(prefix.Length))
                    if(!(ch>='0'&&ch<='9')&&!(ch>='a'&&ch<='f'))return false;
                return true;
            }

            private static byte[] Snapshot(byte[] value,int minimum,int maximum) {
                if(value==null||value.Length<minimum||value.Length>maximum)
                    throw new IOException("Missing bounded signed cache peer input");
                return (byte[])value.Clone();
            }

            // Dedicated connected private input, distinct from the original
            // proof server. Never called by diagnostic TQP2, a locator supplied
            // by GDScript or a fixture. The app issuer must independently
            // verify our exact process/image/Job before responding.
            private async Task AcceptAppIssuedLeaseOnce(NamedPipeClientStream dedicatedInput,
                    ExpectedOrdinaryBootstrap expected,CancellationToken cancel) {
                if(Interlocked.Exchange(ref nativeIssueAttempted,1)!=0||dedicatedInput==null||!dedicatedInput.IsConnected)
                    throw new IOException("Missing unused authenticated cache lease input");
                using var timeout=CancellationTokenSource.CreateLinkedTokenSource(cancel);
                timeout.CancelAfter(TimeSpan.FromSeconds(10));
                try {
                    RequireStillLive();
                    owner.RequireSameOwnerServer(dedicatedInput.SafePipeHandle);
                    var nonce=RandomNumberGenerator.GetBytes(RetainedCacheHandoffWire.NonceBytes);
                    await dedicatedInput.WriteAsync(nonce,timeout.Token).ConfigureAwait(false);
                    await dedicatedInput.FlushAsync(timeout.Token).ConfigureAwait(false);
                    if(expected!=null) {
                        var approvalFrame=new byte[WindowsGenerationOrdinaryApprovalSeal.ExchangeBytes];
                        await dedicatedInput.ReadExactlyAsync(approvalFrame,timeout.Token).ConfigureAwait(false);
                        owner.RequireSameOwnerServer(dedicatedInput.SafePipeHandle);
                        var approval=WindowsGenerationOrdinaryApprovalSeal.ReadAuthenticatedFrame(approvalFrame,nonce);
                        expected.RequireIndependentApproval(approval);
                        await dedicatedInput.WriteAsync(WindowsGenerationOrdinaryApprovalSeal.Confirmation(approval,nonce),timeout.Token).ConfigureAwait(false);
                        await dedicatedInput.FlushAsync(timeout.Token).ConfigureAwait(false);
                    }
                    var frame=new byte[RetainedCacheHandoffWire.FrameBytes];
                    await dedicatedInput.ReadExactlyAsync(frame,timeout.Token).ConfigureAwait(false);
                    owner.RequireSameOwnerServer(dedicatedInput.SafePipeHandle);
                    byte[] target=Convert.FromHexString(manifest);
                    var candidate=(IntPtr)checked((long)RetainedCacheHandoffWire.Decode(frame,nonce,target));
                    if(candidate==initialLeaseLocator)
                        throw new IOException("Native cache receipt mirrored the intake handle");
                    // Never close an unverified numeric candidate. The actual
                    // job owner tears down any failed transfer. Once both
                    // independent kernel comparisons pass this is our new
                    // duplicate and can be dropped, retaining the witness.
                    using(var borrowed=new SafeFileHandle(candidate,false)) heldExclusive.VerifyIssuedDuplicate(borrowed);
                    using(var owned=new SafeFileHandle(candidate,true)) {
                        heldExclusive.VerifyIssuedDuplicate(owned);
                        RequireStillLive();
                        timeout.Token.ThrowIfCancellationRequested();
                    }
                    await dedicatedInput.WriteAsync(RetainedCacheHandoffWire.Ack(nonce,target),timeout.Token).ConfigureAwait(false);
                    await dedicatedInput.FlushAsync(timeout.Token).ConfigureAwait(false);
                    RequireStillLive();
                    admittedOrdinary=expected?.VerifiedCatalog;
                    Volatile.Write(ref issueAccepted,true);
                } catch {
                    Dispose();
                    throw;
                }
            }

            // The ordinary verifier supplies the exact signed target after
            // reciprocal approval and original kernel FILE_OBJECT proof.
            // No reopening the owner lease and no writable workspace reopen.
#if TRENVOQ_NATIVE_ORDINARY_CACHE
            internal SiblingPreparation.PreparedLayout PrepareOrdinaryCacheLayout() {
                RequireIssuedAndStillLive();
                var catalog=admittedOrdinary;
                if(catalog==null||catalog.TargetManifestSha256!=manifest)
                    throw new IOException("Missing admitted ordinary cache target");
                var envelopes=catalog.SnapshotEnvelopes();
                return SiblingPreparation.PreparedLayout.OpenFromRetainedOrdinaryPeer(
                    issuer,envelopes[2],envelopes[3],catalog.TargetVersion,this);
            }

            internal SafeFileHandle ConsumeOrdinaryLease(List<SafeFileHandle> pins,
                    SiblingPreparation parent,SafeFileHandle anchoredWorkspace,string target) {
                RequireIssuedAndStillLive();
                if(admittedOrdinary==null||target!=manifest||target!=admittedOrdinary.TargetManifestSha256||
                        !ReferenceEquals(issuer,parent)||Interlocked.Exchange(ref ordinaryLayoutAttempted,1)!=0)
                    throw new IOException("Ordinary original lease was not admitted for this layout");
                return heldExclusive.RetainForVerifiedOrdinaryPeer(pins,parent,anchoredWorkspace,target);
            }

            // The input can only come from CompleteOrdinaryInheritedInput.
            // Reuse stdout for replies so closing the parent's issuance
            // server produces actual request EOF without losing the reply.
            internal async Task<bool> ServeOrdinaryCacheOnce(Stream reply,CancellationToken cancel) {
                using var input=Interlocked.Exchange(ref ordinaryCacheInput,null);
                if(input==null||reply==null||!reply.CanWrite)
                    throw new IOException("Missing live ordinary-owned cache transport");
                RequireIssuedAndStillLive();
                owner.RequireSameOwnerServer(input.SafePipeHandle);
                // The native owner must explicitly acknowledge the next
                // phase after TQHA, or leave no cache/stage filesystem writes.
                var start=new byte[4];
                using(var startDeadline=CancellationTokenSource.CreateLinkedTokenSource(cancel)) {
                    startDeadline.CancelAfter(TimeSpan.FromSeconds(10));
                    await input.ReadExactlyAsync(start,startDeadline.Token).ConfigureAwait(false);
                }
                if(!start.AsSpan().SequenceEqual("TQCS"u8))return false;
                owner.RequireSameOwnerServer(input.SafePipeHandle);
                RequireIssuedAndStillLive();
                using var layout=PrepareOrdinaryCacheLayout();
                using var endpoint=layout.OpenRetainedCacheEndpoint();
                await reply.WriteAsync(endpoint.CopyNonce(),cancel).ConfigureAwait(false);
                await reply.FlushAsync(cancel).ConfigureAwait(false);
                return await endpoint.ServeAsync(input,reply,cancel).ConfigureAwait(false);
            }

#endif

            // A necessary native gate, not a stage or public update grant.
            internal void RequireIssuedAndStillLive() {
                if(!Volatile.Read(ref issueAccepted))throw new IOException("No verified application-issued original lease");
                RequireStillLive();
            }

            internal void RequireStillLive() {
                if(disposed||!workspaceId.SameDirectoryAnchor(Inspect(workspace,true))||
                        !helperParentId.SameDirectoryAnchor(Inspect(helperParent,true))||!helperId.Same(Inspect(helper,false)))
                    throw new IOException("Verified cache session pins no longer match");
                owner.RequireAlive();
                heldExclusive.RequireStillHeld();
            }

            public void Dispose() {
                if(disposed)return;
                disposed=true;
                try { Interlocked.Exchange(ref ordinaryCacheInput,null)?.Dispose(); }
                finally { DisposeVerifiedOwner(); }
            }

            private void DisposeVerifiedOwner() {
                try { owner.Dispose(); } finally {
                    try { heldExclusive.Dispose(); } finally {
                        try { server.Dispose(); } finally { try { issuer.Dispose(); } finally { Close(pins); } }
                    }
                }
            }

            [DllImport("kernel32.dll",EntryPoint="DuplicateHandle",ExactSpelling=true,SetLastError=true)]
            [return:MarshalAs(UnmanagedType.Bool)]
            static extern bool DuplicateRetainedCachePipe(IntPtr source,SafePipeHandle handle,IntPtr target,
                    out SafePipeHandle duplicate,uint desired,[MarshalAs(UnmanagedType.Bool)] bool inherit,uint flags);
        }
    }
}
