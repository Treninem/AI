using System;
using System.IO;
using System.Text;
using System.Globalization;
using System.Collections.Generic;
using System.ComponentModel;
using System.Security.Cryptography;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        // Diagnostic native-only preparation topology. Cannot authorize
        // downloads, a stage, a trial, or a startup decision.
        internal sealed partial class SiblingPreparation : IDisposable {
            readonly List<SafeFileHandle> owned;
            readonly SafeFileHandle workspace;
            internal readonly string InstallNamespace;
            internal readonly bool Created;
            readonly Inventory.Row predecessor;
            readonly SafeFileHandle sourceRoot,sourceImage;
            private SiblingPreparation(List<SafeFileHandle> handles,SafeFileHandle dir,string name,bool created,Inventory.Row previous,SafeFileHandle install,SafeFileHandle image) {
                owned=handles; workspace=dir; InstallNamespace=name; Created=created; predecessor=previous; sourceRoot=install; sourceImage=image;
            }
            internal SafeFileHandle DuplicateWorkspacePin() {
                if(workspace.IsClosed) throw new IOException("Sibling preparation pin is closed");
                return Retain(new List<SafeFileHandle>(),workspace);
            }
            public void Dispose() { Close(owned); }

            internal static SiblingPreparation OpenTrusted(SafeFileHandle nativeInstallRoot,
                    SafeFileHandle nativeInstalledImage,SafeFileHandle nativeProvisionedPrivatePeer,
                    byte[] predecessorRaw,byte[] predecessorSignature, bool existingOnly=false) {
                if(Environment.OSVersion.Platform!=PlatformID.Win32NT)
                    throw new PlatformNotSupportedException("Sibling preparation requires Windows NTFS");
                return OpenAuthenticatedSibling(nativeInstallRoot,nativeInstalledImage,nativeProvisionedPrivatePeer,
                    Inventory.ReadSignedBridge05(predecessorRaw,predecessorSignature),
                    existingOnly?SiblingScope.ExistingReview:SiblingScope.Writable,null);
            }

            // Only the ordinary, officially authenticated role may take the
            // read-share-compatible observation path. No directory-add or
            // permission to materialize is issued here.
            internal static SiblingPreparation OpenExistingRetainedCache(
                    SafeFileHandle nativeInstallRoot,SafeFileHandle nativeInstalledImage,
                    SafeFileHandle nativeProvisionedPrivatePeer,SafeFileHandle nativeHeldWorkspace,
                    Inventory.RetainedCacheLaunchDescriptor role) {
                if(!OperatingSystem.IsWindows()||role==null||nativeHeldWorkspace==null||
                        nativeHeldWorkspace.IsInvalid||nativeHeldWorkspace.IsClosed)
                    throw new IOException("Missing verified retained-cache workspace witness");
                return OpenAuthenticatedSibling(nativeInstallRoot,nativeInstalledImage,nativeProvisionedPrivatePeer,
                    role.Owner,SiblingScope.ExistingRetainedCache,nativeHeldWorkspace);
            }

            enum SiblingScope { Writable, ExistingReview, ExistingRetainedCache }

            private static SiblingPreparation OpenAuthenticatedSibling(SafeFileHandle nativeInstallRoot,
                    SafeFileHandle nativeInstalledImage,SafeFileHandle nativeProvisionedPrivatePeer,
                    Inventory.Row previous,SiblingScope scope,SafeFileHandle nativeHeldWorkspace) {
                bool retainedReadOnly=scope==SiblingScope.ExistingRetainedCache;
                var all=new List<SafeFileHandle>();
                try {
                    var givenInstall=Retain(all,nativeInstallRoot);
                    var givenImage=Retain(all,nativeInstalledImage);
                    var givenPeer=Retain(all,nativeProvisionedPrivatePeer);
                    var src=Inspect(givenInstall,true);
                    var peerId=Inspect(givenPeer,true);
                    var executable=PathFor(src.Path,Inventory.App);
                    var originalImage=Inspect(givenImage,false);
                    if(src.Volume==0 || src.Volume!=peerId.Volume || originalImage.Volume!=src.Volume ||
                            originalImage.Path!=executable || !DisjointSiblingRoots(src.Path,peerId.Path))
                        throw new IOException("Preparation peer must be disjoint and same-volume with the pinned install");
                    var ownedInstall=KeepAt(all,src.Path,true);
                    var installed=KeepAt(all,executable,false);
                    if(!src.SameDirectoryAnchor(Inspect(ownedInstall,true)) || !originalImage.Same(Inspect(installed,false)) ||
                            originalImage.Length<=0 || originalImage.Length>256L*1024*1024)
                        throw new IOException("Pinned predecessor changed or exceeds managed bounds");
                    RequireSelectionDrive(ownedInstall);
                    RequireSourceDirectory(ownedInstall,src.Volume);
                    RequireOnlyUnnamedSourceStream(installed);
                    RequireContent(installed,originalImage,previous);
                    RequirePeVersion(DosPath(installed),new Version(1,5,0,5));
                    RequireBootableLegacyNames(src.Path);

                    // This ordinary role arrives with the native read-share
                    // peer already pinned. Do not reopen it with add rights.
                    SafeFileHandle peer=givenPeer;
                    if(retainedReadOnly) {
                        RequireRetainedDirectoryReadGrant(peer,false);
                    } else {
                        // Existing review/creation behavior is unchanged.
                        peer=CreateFileW(peerId.Path,0x200A4,3,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
                        if(peer.IsInvalid) {
                            var err=Win32(); peer.Dispose(); throw err;
                        }
                        all.Add(peer);
                    }
                    if(!peerId.SameDirectoryAnchor(Inspect(peer,true))) throw new IOException("Preparation peer pin changed");
                    RequireSelectionDrive(peer);
                    RequireSourceDirectory(peer,src.Volume);
                    WindowsManagedCacheStorage.RequirePrivateStageParent(peer);

                    var nameKey=SiblingNamespace(src,previous.Sha256);
                    bool created=false;
                    // The native launcher must transfer a reduced-access
                    // duplicate of the original workspace object, not its
                    // own writable directory handle.
                    if(retainedReadOnly)RequireRetainedDirectoryReadGrant(nativeHeldWorkspace,true);
                    var originalWorkspace=retainedReadOnly?Inspect(nativeHeldWorkspace,true):null;
                    var workspace=OpenSiblingChild(peer,nameKey,false,out var status,retainedReadOnly);
                    if(workspace==null) {
                        if(status!=unchecked((int)0xc0000034))
                            throw new Win32Exception((int)SiblingNtToDos(status),"Cannot prove absent sibling workspace");
                        if(scope!=SiblingScope.Writable) throw new IOException("Received owner must not allocate a missing workspace");
                        workspace=OpenSiblingChild(peer,nameKey,true,out status);
                        if(workspace==null)
                            throw new Win32Exception((int)SiblingNtToDos(status),"Create-only sibling workspace refused");
                        created=true;
                    }
                    all.Add(workspace);
                    var observed=Inspect(workspace,true);
                    var parentNow=Inspect(peer,true);
                    var expectedWorkspace=peerId.Path+"\\"+nameKey;
                    bool childPath=observed.Path==expectedWorkspace, childVolume=observed.Volume==src.Volume;
                    if(!peerId.SameDirectoryAnchor(parentNow) || !childPath || !childVolume) {
                        bool sameCaseFold=observed.Path.Equals(expectedWorkspace,StringComparison.OrdinalIgnoreCase);
                        bool parentPath=peerId.Path==parentNow.Path, parentVolume=peerId.Volume==parentNow.Volume;
                        bool parentId=peerId.IdHigh==parentNow.IdHigh && peerId.IdLow==parentNow.IdLow;
                        bool parentLengthStable=peerId.Length==parentNow.Length;
                        throw new IOException($"Sibling workspace resolved to a noncanonical child: child_path={childPath}, child_case_only={!childPath && sameCaseFold}, child_volume={childVolume}, parent_path={parentPath}, parent_volume={parentVolume}, parent_id={parentId}, parent_length_stable={parentLengthStable}");
                    }
                    if(retainedReadOnly) {
                        if(!originalWorkspace.SameDirectoryAnchor(observed)||
                                !originalWorkspace.SameDirectoryAnchor(Inspect(nativeHeldWorkspace,true)))
                            throw new IOException("Retained cache workspace is not the original native object");
                        RequireRetainedDirectoryReadGrant(workspace,true);
                    }
                    RequireSourceDirectory(workspace,src.Volume);
                    WindowsManagedCacheStorage.RequirePrivateStageParent(workspace);
                    var result=new SiblingPreparation(all,workspace,nameKey,created,previous,ownedInstall,installed);
                    all=null;
                    return result;
                } finally { if(all!=null) Close(all); }
            }
        }

        // Two independently acquired native pins: protected install identity
        // and a private peer ancestor NOT within the bootable legacy root.
        // An ordinary/default shared Programs parent is not implicitly trusted.
        internal static SiblingPreparation OpenSiblingPreparation(SafeFileHandle nativeInstallRoot,
                SafeFileHandle nativeInstalledImage,SafeFileHandle nativeProvisionedPrivatePeer,
                byte[] predecessorRaw,byte[] predecessorSignature) {
            return SiblingPreparation.OpenTrusted(nativeInstallRoot,nativeInstalledImage,nativeProvisionedPrivatePeer,
                predecessorRaw,predecessorSignature);
        }

        private static void RequireBootableLegacyNames(string root) {
            int visited=0;
            foreach(var entry in Directory.EnumerateFileSystemEntries(root)) {
                if(++visited>4096) throw new IOException("Legacy install root enumeration is unbounded");
                var leaf=Path.GetFileName(entry);
                if(String.Equals(leaf,".tq-generations",StringComparison.OrdinalIgnoreCase) ||
                        String.Equals(leaf,"active",StringComparison.OrdinalIgnoreCase) ||
                        String.Equals(leaf,"owner.lease",StringComparison.OrdinalIgnoreCase))
                    throw new IOException("Legacy install already contains reserved startup state");
            }
        }

        private static bool DisjointSiblingRoots(string install,string peer) {
            return !install.Equals(peer,StringComparison.OrdinalIgnoreCase) &&
                !install.StartsWith(peer+"\\",StringComparison.OrdinalIgnoreCase) &&
                !peer.StartsWith(install+"\\",StringComparison.OrdinalIgnoreCase);
        }

        private static string SiblingNamespace(FileIdentity id,string sha) {
            var scope="trenvoq-private-sibling-v2\n"+id.Path+"\n"+
                id.Volume.ToString("x8",CultureInfo.InvariantCulture)+":"+id.IdHigh.ToString("x8",CultureInfo.InvariantCulture)+
                id.IdLow.ToString("x8",CultureInfo.InvariantCulture)+"\n"+sha+"\n";
            return "tq-prep-"+Inventory.Hex(SHA256.HashData(Encoding.UTF8.GetBytes(scope)));
        }

        private const uint RetainedDirectoryRequiredRead=0x000200A0u; // READ_CONTROL|READ_ATTR|TRAVERSE
        private const uint RetainedDirectoryReadSync=0x00100000u;
        private const uint RetainedWorkspaceAccess=RetainedDirectoryRequiredRead|RetainedDirectoryReadSync;

        internal static bool IsRetainedDirectoryReadGrant(uint granted,bool workspace) {
            uint required=workspace?RetainedWorkspaceAccess:RetainedDirectoryRequiredRead;
            uint allowed=workspace?RetainedWorkspaceAccess:RetainedDirectoryRequiredRead|RetainedDirectoryReadSync;
            return (granted&required)==required&&(granted&~allowed)==0;
        }

        private static void RequireRetainedDirectoryReadGrant(SafeFileHandle directory,bool workspace) {
            if(NtQuerySourceInfo(directory,out var io,out uint granted,4,8)!=0||
                    io.Information.ToUInt64()!=4||!IsRetainedDirectoryReadGrant(granted,workspace))
                throw new IOException("Retained-cache directory did not hold the exact read-only rights");
        }

        private static SafeFileHandle OpenSiblingChild(SafeFileHandle parent,string name,bool create,out int status,
                bool retainedReadOnly=false) {
            // Fixed names only (computed above, not caller text). Relative
            // RootDirectory, OBJ_CASE_INSENSITIVE so case-alias existing
            // names are opened and then rejected by exact canonical path.
            if(name.Length!=72 || !name.StartsWith("tq-prep-",StringComparison.Ordinal))
                throw new IOException("Unexpected sibling namespace");
            foreach(char c in name.Substring(8))
                if(!(c>='0'&&c<='9') && !(c>='a'&&c<='f')) throw new IOException("Malformed sibling namespace");
            return OpenPreparationChild(parent,name,create,true,out status,retainedReadOnly:retainedReadOnly);
        }

        private static SafeFileHandle OpenPreparationChild(SafeFileHandle parent,string name,bool create,bool directory,
                out int status,bool deleteCreatedReviewSlot=false,bool retainedReadOnly=false) {
            if(retainedReadOnly&&(!directory||create||deleteCreatedReviewSlot))
                throw new IOException("Retained-cache directory may only open an existing child");
            if(deleteCreatedReviewSlot && (!create || !directory || !name.EndsWith("-review-hold",StringComparison.Ordinal)))
                throw new IOException("Review cleanup access requires a fresh quarantined directory");
            if(String.IsNullOrEmpty(name) || name.Length>72 || name.IndexOfAny(new [] {'/','\\',':','\0'})>=0)
                throw new IOException("Malformed relative preparation name");
            var nameBuffer=IntPtr.Zero;
            var stringPointer=IntPtr.Zero;
            var descriptor=IntPtr.Zero;
            try {
                nameBuffer=Marshal.StringToHGlobalUni(name);
                var u=new SiblingUnicodeString {Length=(ushort)(name.Length*2),MaximumLength=(ushort)((name.Length+1)*2),
                    Buffer=nameBuffer};
                stringPointer=Marshal.AllocHGlobal(Marshal.SizeOf<SiblingUnicodeString>());
                Marshal.StructureToPtr(u,stringPointer,false);
                if(create) descriptor=WindowsManagedCacheStorage.AllocatePrivateWorkspaceDescriptor(directory);
                var attributes=new SiblingObjectAttributes {Length=Marshal.SizeOf<SiblingObjectAttributes>(),
                    RootDirectory=parent.DangerousGetHandle(), ObjectName=stringPointer, Attributes=0x40, SecurityDescriptor=descriptor};
                // Open existing without FILE_DIRECTORY_FILE to allow an
                // explicit no-follow leaf inspection; use FILE_DIRECTORY_FILE
                // only with create-only, which never follows an existing leaf.
                // Same workspace share R/W (never delete) as the already
                // held native writer; the new descriptor gets no write bits.
                uint rights=retainedReadOnly?RetainedWorkspaceAccess:directory?0x001200A7u:0xc0120000u;
                if(deleteCreatedReviewSlot) rights|=0x00010000u; // DELETE only for the fresh review quarantine handle.
                status=CreateSiblingObject(out var handle,rights,ref attributes,out var io,
                    IntPtr.Zero,0,directory?3u:0u,create?2u:1u,create?(directory?0x21u:0x60u):0x00200020u,IntPtr.Zero,0);
                if(status!=0 || handle==null || handle.IsInvalid) {
                    if(handle!=null) handle.Dispose();
                    if(status==0) throw new IOException("Sibling object was not returned by NTFS");
                    return null;
                }
                if(io.Information.ToUInt64()!=(create?2UL:1UL)) {
                    handle.Dispose();
                    throw new IOException("Unexpected sibling create/open result");
                }
                return handle;
            } finally {
                if(descriptor!=IntPtr.Zero) WindowsManagedCacheStorage.FreePrivateWorkspaceDescriptor(descriptor);
                if(stringPointer!=IntPtr.Zero) Marshal.FreeHGlobal(stringPointer);
                if(nameBuffer!=IntPtr.Zero) Marshal.FreeHGlobal(nameBuffer);
            }
        }

        [StructLayout(LayoutKind.Sequential)] private struct SiblingUnicodeString {
            public ushort Length,MaximumLength;
            public IntPtr Buffer;
        }
        [StructLayout(LayoutKind.Sequential)] private struct SiblingObjectAttributes {
            public int Length;
            public IntPtr RootDirectory,ObjectName;
            public uint Attributes;
            public IntPtr SecurityDescriptor,SecurityQualityOfService;
        }
        [DllImport("ntdll.dll",EntryPoint="NtCreateFile")]
        private static extern int CreateSiblingObject(out SafeFileHandle handle,uint access,ref SiblingObjectAttributes attributes,
                out SourceIoStatus status,IntPtr allocation,uint flags,uint share,uint disposition,uint options,IntPtr ea,uint eaLength);
        [DllImport("ntdll.dll",EntryPoint="RtlNtStatusToDosError")]
        private static extern uint SiblingNtToDos(int status);
    }
}
