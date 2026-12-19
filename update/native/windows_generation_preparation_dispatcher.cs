using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using Inventory = Trenvoq.Update.Native.WindowsGenerationSignedInventory;
using Preparation = Trenvoq.Update.Native.WindowsGenerationStagedAdmission.SiblingPreparation.PreparedLayout;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationTrialContainment {
        // Diagnostic only. No raw install, lease, scratch or executable path
        // can be provided by the caller through this external-preparation edge.
        internal static uint RunAuthenticatedDispatcher(Preparation preparation,
                byte[] bridgeRaw, byte[] bridgeSignature, byte[] targetRaw, byte[] targetSignature,
                byte[] bundleRaw, byte[] bundleSignature, byte[] wireRequest, int deadlineMs) {
            if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
            if (preparation == null || deadlineMs < 250 || deadlineMs > 30000 || wireRequest == null ||
                    wireRequest.Length < 32 || wireRequest.Length > 32 + 8 * 1024 * 1024 + 512)
                throw new IOException("Missing authenticated dispatcher preparation or bounded request");
            var ownedWire = (byte[])wireRequest.Clone();
            var deadline = Stopwatch.StartNew();

            // Callback remains private to this operation and runs under the
            // actual preparation object's phase gate with all windows handles held.
            return preparation.WithReadOnlyDispatcherPins(bridgeRaw,bridgeSignature,targetRaw,targetSignature,
                bundleRaw,bundleSignature,(image, directory, isolated) => {
                    var imagePin = CheckPlain(image,false);
                    var directoryPin = CheckPlain(directory,true);
                    var scratchPin = CheckPlain(isolated,true);
                    var bundlePath = FinalPath(directory);
                    var canonical = FinalPath(image);
                    var scratchPath = FinalPath(isolated);
                    if (canonical != bundlePath + "\\" + Inventory.DispatcherLeaf ||
                            imagePin.Volume != directoryPin.Volume || imagePin.Volume != scratchPin.Volume)
                        throw new IOException("External dispatcher pins no longer agree");
                    return RoundTripOwnedDispatcher(image,imagePin,canonical,bundlePath,scratchPath,
                        DispatcherDosPath(isolated),ownedWire,deadline,deadlineMs);
                });
        }
    }

    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                bool dispatcherRoundTripAttempted;
                // Use the already-minted preparation capability, including its
                // actual held external lease. No state transition or create call.
                internal uint WithReadOnlyDispatcherPins(byte[] bridgeRaw,byte[] bridgeSignature,byte[] targetRaw,
                        byte[] targetSignature,byte[] bundleRaw,byte[] bundleSignature,
                        Func<SafeFileHandle,SafeFileHandle,SafeFileHandle,uint> visit) {
                    if (visit == null) throw new ArgumentNullException(nameof(visit));
                    lock (phaseGate) {
                        if (dispatcherRoundTripAttempted) throw new IOException("Prepared dispatcher operation already consumed");
                        var old = Inventory.ReadSignedBridge05(bridgeRaw,bridgeSignature);
                        var selected = Inventory.ReadSignedManagedTransferCatalog(targetRaw,targetSignature,Catalog.Target.Version).Target;
                        var helper = Inventory.ReadSignedExternalDispatcherBundle(bundleRaw,bundleSignature,old,selected);
                        if (old.Sha256 != predecessor.Sha256 || old.Length != predecessor.Length || old.Path != predecessor.Path ||
                                selected.ManifestSha256 != Catalog.Target.ManifestSha256 || selected.Commit != Catalog.Target.Commit)
                            throw new IOException("External dispatcher request does not match prepared bridge/target");
                        CheckExternalPhase(selected.ManifestSha256);
                        var home = Inspect(workspace,true);
                        var priorRoot = Inspect(installRoot,true);
                        var source = Inspect(installedImage,false);
                        WindowsManagedCacheStorage.RequirePrivateStageParent(workspace);
                        WindowsManagedCacheStorage.RequirePrivatePreparationLease(exclusiveLease);

                        // Source is read-only and has no updater state, including no in-root lease.
                        if (source.Path != priorRoot.Path+"\\"+Inventory.App || source.Volume != priorRoot.Volume)
                            throw new IOException("Prepared predecessor no longer has the exact native root");
                        using (var resolved = WindowsGenerationStagedAdmission.Open(source.Path,false)) {
                            if (!source.Same(Inspect(resolved,false)))
                                throw new IOException("Installed bridge differs from held preparation source");
                            RequireOnlyUnnamedSourceStream(resolved);
                            RequireContent(resolved,source,old);
                            RequirePeVersion(DosPath(resolved),new Version(1,5,0,5));
                        }

                        // Re-read and hold the private parent for the whole
                        // launch, not merely string-check an ancestor on input.
                        string peerPath = Path.GetDirectoryName(home.Path);
                        using (var peer = OpenDispatcherProtectedPeer(peerPath))
                        using (var dir = OpenReadOnlyDispatcherChild(workspace,".tq-dispatcher"))
                        using (var isolated = OpenReadOnlyDispatcherChild(workspace,".tq-dispatcher-scratch"))
                        using (var image = OpenReadOnlyDispatcherChild(dir,Inventory.DispatcherLeaf)) {
                            var peerPin = Inspect(peer,true);
                            if (peerPin.Path != peerPath || peerPin.Volume != home.Volume ||
                                    !DisjointSiblingRoots(priorRoot.Path,peerPin.Path) || !home.Same(Inspect(workspace,true)))
                                throw new IOException("Dispatcher workspace is not anchored under the protected sibling parent");
                            WindowsManagedCacheStorage.RequirePrivateStageParent(peer);
                            var bundle = Inspect(dir,true);
                            var empty = Inspect(isolated,true);
                            var app = Inspect(image,false);
                            if (bundle.Path != home.Path+"\\.tq-dispatcher" ||
                                    empty.Path != home.Path+"\\.tq-dispatcher-scratch" ||
                                    app.Path != bundle.Path+"\\"+Inventory.DispatcherLeaf ||
                                    app.Volume != home.Volume || bundle.Volume != home.Volume || empty.Volume != home.Volume)
                                throw new IOException("Dispatcher assets are not canonical children of protected workspace");
                            WindowsManagedCacheStorage.RequirePrivateStageParent(dir);
                            WindowsManagedCacheStorage.RequirePrivateStageParent(isolated);
                            // Same owner-only file ACL and no alternate streams as the lease.
                            WindowsManagedCacheStorage.RequirePrivatePreparationLease(image);
                            RequireExactEntries(bundle.Path,Inventory.DispatcherLeaf);
                            RequireExactEntries(empty.Path);
                            RequireContent(image,app,helper);
                            CheckExternalPhase(selected.ManifestSha256);

                            dispatcherRoundTripAttempted = true;
                            var result = visit(image,dir,isolated);
                            // The retained external lease, signed target and clean
                            // prior root must still be the same after diagnostics.
                            CheckExternalPhase(selected.ManifestSha256);
                            if (!app.Same(Inspect(image,false)) || !source.Same(Inspect(installedImage,false)) ||
                                    !peerPin.Same(Inspect(peer,true)) || !home.Same(Inspect(workspace,true)))
                                throw new IOException("Prepared dispatcher image identity changed");
                            return result;
                        }
                    }
                }

                private static SafeFileHandle OpenDispatcherProtectedPeer(string path) {
                    if (String.IsNullOrEmpty(path)) throw new IOException("Missing protected sibling ancestor");
                    // Read ACL and metadata, no delete sharing. Existing trusted
                    // preparation parent may already hold directory-add rights.
                    var held = CreateFileW(path,0x00120081u,3,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
                    if (held.IsInvalid) {
                        var error = Win32();
                        held.Dispose();
                        throw error;
                    }
                    return held;
                }

                // Open existing only, relative to a retained NTFS parent. Do
                // not reuse the create-capable/writable preparation opener.
                private static SafeFileHandle OpenReadOnlyDispatcherChild(SafeFileHandle parent,string leaf) {
                    if (leaf != ".tq-dispatcher" && leaf != ".tq-dispatcher-scratch" && leaf != Inventory.DispatcherLeaf)
                        throw new IOException("Unknown external dispatcher child");
                    var buffer = Marshal.StringToHGlobalUni(leaf);
                    IntPtr name = IntPtr.Zero;
                    try {
                        var u = new SiblingUnicodeString { Length=(ushort)(leaf.Length*2),
                            MaximumLength=(ushort)((leaf.Length+1)*2), Buffer=buffer };
                        name = Marshal.AllocHGlobal(Marshal.SizeOf<SiblingUnicodeString>());
                        Marshal.StructureToPtr(u,name,false);
                        var attr = new SiblingObjectAttributes { Length=Marshal.SizeOf<SiblingObjectAttributes>(),
                            RootDirectory=parent.DangerousGetHandle(), ObjectName=name, Attributes=0x40 };
                        // SYNCHRONIZE | READ_CONTROL | FILE_READ_ATTRIBUTES | FILE_READ_DATA/LIST_DIRECTORY.
                        // FILE_SHARE_READ / FILE_OPEN / OPEN_REPARSE_POINT + SYNCHRONOUS_IO_NONALERT.
                        int status = CreateSiblingObject(out var held,0x00120081u,ref attr,out _,IntPtr.Zero,
                            0,1,1,0x00200020u,IntPtr.Zero,0);
                        if (status != 0 || held == null || held.IsInvalid) {
                            if (held != null) held.Dispose();
                            if (status == 0) throw new IOException("External dispatcher child handle was not returned");
                            throw new Win32Exception((int)SiblingNtToDos(status),"Cannot open fixed protected dispatcher child");
                        }
                        return held;
                    } finally {
                        if (name != IntPtr.Zero) Marshal.FreeHGlobal(name);
                        Marshal.FreeHGlobal(buffer);
                    }
                }
            }
        }
    }
}
