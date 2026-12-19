using System;
using System.IO;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using Microsoft.Win32.SafeHandles;
using Inventory = Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed class ManagedSourceObservation {
            internal readonly string Path, Sha256;
            internal readonly long Length;
            internal readonly bool Missing;
            internal ManagedSourceObservation(string path,string sha,long length,bool missing) {
                Path=path; Sha256=sha; Length=length; Missing=missing;
            }
        }

        // An observation, not a stage receipt. No OS paths or native handles
        // escape. Re-probe from pinned source when opening a cache/apply lease.
        internal sealed class ManagedTransferSelection {
            internal readonly Inventory.TransferCatalog Catalog;
            private readonly ManagedSourceObservation[] live;
            private readonly Inventory.Blob[] needed;
            internal ManagedTransferSelection(Inventory.TransferCatalog catalog,ManagedSourceObservation[] observations,Inventory.Blob[] downloads) {
                Catalog=catalog;
                live=(ManagedSourceObservation[])observations.Clone();
                needed=(Inventory.Blob[])downloads.Clone();
            }
            internal Version SourceVersion { get { return new Version(1,5,0,5); } }
            internal ManagedSourceObservation LiveAt(int index) { return live[index]; }
            internal int NeededCount { get { return needed.Length; } }
            internal Inventory.Blob NeededAt(int index) { return needed[index]; }
        }

        // First v2 transition only. Native host supplies protected borrowed
        // install/EXE/lease handles and independently observed latest version.
        // No arbitrary path, installed version, caller inventory or cache data.
        internal static ManagedTransferSelection SelectTransferFromBridge(SafeFileHandle nativeInstallRoot,
                SafeFileHandle nativeInstalledImage,SafeFileHandle nativeOwnedLease,
                byte[] predecessorRaw,byte[] predecessorSignature,byte[] targetRaw,byte[] targetSignature,Version checkedLatest) {
            if(Environment.OSVersion.Platform!=PlatformID.Win32NT)
                throw new PlatformNotSupportedException("Managed source observation requires Windows and NTFS");
            var source=Inventory.ReadSignedBridge05(predecessorRaw,predecessorSignature);
            var expected=Inventory.ReadSignedManagedTransferCatalog(targetRaw,targetSignature,checkedLatest);
            if(source.Sha256==expected.Target.At(0).Sha256)
                throw new IOException("Compatible forward release must change the embedded executable");

            var all=new List<SafeFileHandle>();
            try {
                var root=Retain(all,nativeInstallRoot);
                var installed=Retain(all,nativeInstalledImage);
                var lease=Retain(all,nativeOwnedLease);
                var rootIdentity=Inspect(root,true);
                var canonicalRoot=rootIdentity.Path.TrimEnd('\\');
                var installedObservation=Inspect(installed,false);
                var installExe=PathFor(canonicalRoot,Inventory.App);
                var leaseName=canonicalRoot+"\\owner.lease";
                var leaseObservation=Inspect(lease,false);
                if(installedObservation.Path!=installExe || leaseObservation.Path!=leaseName ||
                        installedObservation.Volume!=rootIdentity.Volume || leaseObservation.Volume!=rootIdentity.Volume)
                    throw new IOException("Managed source and lease are not the exact anchored install objects");
                RequireOnlyUnnamedSourceStream(lease);
                RequireExclusive(leaseName);
                return SelectTransferAgainstPins(all,root,installed,source,expected);
            } finally { Close(all); }
        }

        private static ManagedTransferSelection SelectTransferAgainstPins(List<SafeFileHandle> all,SafeFileHandle root,
                SafeFileHandle installed,Inventory.Row source,Inventory.TransferCatalog expected) {
            var rootIdentity=Inspect(root,true);
            var canonicalRoot=rootIdentity.Path.TrimEnd('\\');
            var installedObservation=Inspect(installed,false);
            var installExe=PathFor(canonicalRoot,Inventory.App);
            if(installedObservation.Path!=installExe || installedObservation.Volume!=rootIdentity.Volume)
                throw new IOException("Managed source is not exact anchored predecessor");
            RequireSelectionDrive(root);
            var rootFence=KeepAt(all,canonicalRoot,true);
            if(!Inspect(rootFence,true).Same(rootIdentity))
                throw new IOException("Managed source root identity changed");
            RequireSourceDirectory(rootFence,rootIdentity.Volume);
            var protectedInstalled=KeepAt(all,installExe,false);
            var protectedObservation=Inspect(protectedInstalled,false);
            if(!protectedObservation.Same(installedObservation) || protectedObservation.Length<=0 ||
                    protectedObservation.Length>256L*1024*1024)
                throw new IOException("Managed source executable is not the bounded pinned bridge image");
            RequireOnlyUnnamedSourceStream(protectedInstalled);
            RequireContent(protectedInstalled,protectedObservation,source);
            RequirePeVersion(DosPath(protectedInstalled),new Version(1,5,0,5));

            // A missing managed parent is an unsupported layout, not a
            // missing file. Parent directory pins deny writes/deletion.
            var api=KeepAt(all,canonicalRoot+"\\api",true);
            var computer=KeepAt(all,canonicalRoot+"\\computer",true);
            RequireSourceDirectory(api,rootIdentity.Volume);
            RequireSourceDirectory(computer,rootIdentity.Volume);
            var observations=new [] {
                new ManagedSourceObservation(Inventory.App,source.Sha256,source.Length,false),
                ObserveOptionalManagedLeaf(all,canonicalRoot,Inventory.Api,rootIdentity.Volume),
                ObserveOptionalManagedLeaf(all,canonicalRoot,Inventory.Computer,rootIdentity.Volume)
            };
            var liveByDigest=new Dictionary<string,long>(StringComparer.Ordinal);
            foreach(var have in observations)
                if(!have.Missing) liveByDigest[have.Sha256]=have.Length;
            var needed=new List<Inventory.Blob>();
            var distinct=new HashSet<string>(StringComparer.Ordinal);
            for(int i=0;i<observations.Length;i++) {
                var want=expected.Target.At(i);
                if(liveByDigest.TryGetValue(want.Sha256,out var length) && length==want.Length) continue;
                if(!distinct.Add(want.Sha256)) continue;
                if(!expected.TryGet(want.Sha256,out var blob) || blob.Length!=want.Length)
                    throw new IOException("Managed catalog selection mismatch");
                needed.Add(blob);
            }
            needed.Sort((a,b)=>StringComparer.Ordinal.Compare(a.Sha256,b.Sha256));
            return new ManagedTransferSelection(expected,observations,needed.ToArray());
        }

        private static void RequireSelectionDrive(SafeFileHandle handle) {
            var dos=DosPath(handle);
            var drive=new DriveInfo(dos.Substring(4,3));
            if(drive.DriveType!=DriveType.Fixed || drive.DriveFormat!="NTFS")
                throw new IOException("Managed source must be local fixed NTFS");
        }

        private static void RequireSourceDirectory(SafeFileHandle handle,uint volume) {
            SourceIoStatus status; uint flags;
            if(Inspect(handle,true).Volume!=volume || NtQuerySourceInfo(handle,out status,out flags,4,71)!=0 ||
                    status.Information.ToUInt64()!=4 || flags!=0)
                throw new IOException("Managed source directory is not same-volume ordinary case-insensitive NTFS");
        }

        private static void RequireOnlyUnnamedSourceStream(SafeFileHandle handle) {
            IntPtr data=Marshal.AllocHGlobal(4096);
            try {
                if(!ReadSourceInfo(handle,7,data,4096) || Marshal.ReadInt32(data,0)!=0 ||
                        Marshal.ReadInt32(data,4)!=14 || Marshal.PtrToStringUni(IntPtr.Add(data,24),7)!="::$DATA")
                    throw new IOException("Managed source has untrusted or unreadable streams");
            } finally { Marshal.FreeHGlobal(data); }
        }

        private static ManagedSourceObservation ObserveOptionalManagedLeaf(List<SafeFileHandle> all,string root,string relative,uint volume) {
            var path=PathFor(root,relative);
            SafeFileHandle handle;
            try { handle=Open(path,false); }
            catch(Win32Exception error) {
                if(error.NativeErrorCode!=2) throw;
                return new ManagedSourceObservation(relative,null,0,true);
            }
            all.Add(handle);
            var before=Inspect(handle,false);
            if(before.Path!=path || before.Volume!=volume || before.Length<0 || before.Length>8L*1024*1024)
                throw new IOException("Managed source auxiliary path, volume or size is untrusted");
            RequireOnlyUnnamedSourceStream(handle);
            string sha;
            using(var borrowed=new SafeFileHandle(handle.DangerousGetHandle(),false))
            using(var stream=new FileStream(borrowed,FileAccess.Read))
            using(var hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256)) {
                stream.Position=0;
                long left=before.Length;
                var buffer=new byte[128*1024];
                while(left>0) {
                    var n=stream.Read(buffer,0,(int)Math.Min(left,buffer.Length));
                    if(n<=0) throw new IOException("Managed source auxiliary ended before observed length");
                    hash.AppendData(buffer,0,n);
                    left-=n;
                }
                if(stream.ReadByte()!=-1 || !before.Same(Inspect(handle,false)))
                    throw new IOException("Managed source auxiliary changed during read");
                sha=Inventory.Hex(hash.GetHashAndReset());
            }
            return new ManagedSourceObservation(relative,sha,before.Length,false);
        }

        [StructLayout(LayoutKind.Sequential)] private struct SourceIoStatus {
            public IntPtr Status; public UIntPtr Information;
        }
        [DllImport("ntdll.dll",EntryPoint="NtQueryInformationFile")]
        private static extern int NtQuerySourceInfo(SafeFileHandle handle,out SourceIoStatus status,out uint flags,uint length,int informationClass);
        [DllImport("kernel32.dll",EntryPoint="GetFileInformationByHandleEx",SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool ReadSourceInfo(SafeFileHandle handle,int informationClass,IntPtr data,uint size);
    }
}
