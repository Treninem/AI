using System;
using System.IO;
using System.Text;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;

namespace Trenvoq.Update.Native {
internal sealed partial class WindowsManagedCacheStorage : IDisposable {
    const uint Attr=0x80, ReadControl=0x20000, ReadWrite=0xc0000000;
    const uint ReadShare=1, WriteShare=2, Open=3, CreateNew=1, NoFollow=0x200000, Backup=0x02000000;
    const uint Dir=0x10, Reparse=0x400;
    const int PartLimit=16*1024*1024;
    static readonly Regex Hash = new Regex(@"^[a-f0-9]{64}\z", RegexOptions.CultureInvariant);
    [StructLayout(LayoutKind.Sequential)] struct Info {
        public uint Attr,C0,C1,A0,A1,W0,W1,Volume,High,Low,Links,I0,I1;
    }
    [StructLayout(LayoutKind.Sequential)] struct SecurityAttributes {
        public int Length; public IntPtr Descriptor; public int Inherit;
    }
    [StructLayout(LayoutKind.Sequential)] struct IoStatus {
        public IntPtr Status; public UIntPtr Information;
    }
    [DllImport("kernel32.dll", EntryPoint="CreateFileW", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern SafeFileHandle Create(string path,uint access,uint share,IntPtr security,uint op,uint flags,IntPtr template);
    [DllImport("kernel32.dll", EntryPoint="CreateDirectoryW", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool CreateDirectoryPrivate(string path,ref SecurityAttributes security);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetFileInformationByHandle(SafeFileHandle h,out Info info);
    [DllImport("kernel32.dll")] static extern uint GetFileType(SafeFileHandle h);
    [DllImport("kernel32.dll",EntryPoint="GetFinalPathNameByHandleW",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern uint FinalName(SafeFileHandle h,StringBuilder name,uint size,uint flags);
    [DllImport("kernel32.dll", SetLastError=true)]
    static extern bool GetFileInformationByHandleEx(SafeFileHandle h,int cls,IntPtr data,uint size);
    [DllImport("ntdll.dll")]
    static extern int NtSetInformationFile(SafeFileHandle h,out IoStatus status,IntPtr data,uint size,int cls);
    [DllImport("ntdll.dll")]
    static extern uint RtlNtStatusToDosError(int status);
    [StructLayout(LayoutKind.Sequential)] struct RenameHeader {
        public uint Flags;
        public IntPtr Root;
        public uint NameLength;
    }
    [DllImport("ntdll.dll")]
    static extern int NtQueryInformationFile(SafeFileHandle h,out IoStatus status,out uint flags,uint length,int cls);
    [DllImport("advapi32.dll", EntryPoint="ConvertStringSecurityDescriptorToSecurityDescriptorW", CharSet=CharSet.Unicode, SetLastError=true)]
    static extern bool ParseSecurity(string s,uint revision,out IntPtr sd,out uint size);
    [DllImport("advapi32.dll")]
    static extern uint GetSecurityInfo(SafeFileHandle h,uint objectType,uint securityInfo,out IntPtr owner,
        out IntPtr group,out IntPtr dacl,out IntPtr sacl,out IntPtr descriptor);
    [DllImport("advapi32.dll")] static extern uint GetSecurityDescriptorLength(IntPtr descriptor);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr p);

    readonly string root;
    readonly SecurityIdentifier owner;
    static readonly SecurityIdentifier sys=new SecurityIdentifier("S-1-5-18");
    readonly SafeFileHandle pinnedRoot, heldAnchor;
    SafeFileHandle writer;
    uint volume;

    static void Check(bool yes,string reason) { if(!yes) throw new InvalidDataException(reason); }
    static string FullName(SafeFileHandle h) {
        var b=new StringBuilder(32768);
        uint n=FinalName(h,b,(uint)b.Capacity,0);
        Check(n>4&&n<(uint)b.Capacity&&b.ToString().StartsWith(@"\\?\",StringComparison.Ordinal),"cannot verify cache path");
        return b.ToString().Substring(4);
    }
    static Info ReadInfo(SafeFileHandle h) {
        Info info=new Info();
        Check(GetFileType(h)==1&&GetFileInformationByHandle(h,out info),"cache object is not fixed-disk data");
        return info;
    }
    static void RequireDirectoryCaseMode(SafeFileHandle h) {
        IoStatus status; uint flags;
        Check(NtQueryInformationFile(h,out status,out flags,4,71)==0 && status.Information.ToUInt64()==4 && flags==0,
            "cache directory is case sensitive or unverified");
    }
    static void RequireNoAds(SafeFileHandle h) {
        IntPtr data=Marshal.AllocHGlobal(4096);
        try {
            Check(GetFileInformationByHandleEx(h,7,data,4096) && Marshal.ReadInt32(data,0)==0 &&
                Marshal.ReadInt32(data,4)==14 && Marshal.PtrToStringUni(IntPtr.Add(data,24),7)=="::$DATA",
                "cache leaf streams untrusted");
        } finally { Marshal.FreeHGlobal(data); }
    }
    static void RequirePrivateAcl(SafeFileHandle h,bool directory,SecurityIdentifier owner) {
        IntPtr foundOwner,group,dacl,sacl,descriptor;
        uint result=GetSecurityInfo(h,1,5,out foundOwner,out group,out dacl,out sacl,out descriptor);
        if(result!=0) throw new Win32Exception((int)result,"cache handle security query failed");
        try {
            uint n=GetSecurityDescriptorLength(descriptor);
            Check(n>=20&&n<=65536,"cache security descriptor size");
            var bytes=new byte[(int)n];
            Marshal.Copy(descriptor,bytes,0,(int)n);
            var sd=new RawSecurityDescriptor(bytes,0);
            Check(owner.Equals(sd.Owner) && (sd.ControlFlags&ControlFlags.DiscretionaryAclProtected)!=0 &&
                sd.DiscretionaryAcl!=null && sd.DiscretionaryAcl.Count==2,"cache owner or private DACL mismatch");
            bool own=false,system=false;
            foreach(GenericAce entry in sd.DiscretionaryAcl) {
                var a=entry as CommonAce;
                var flags=directory?(AceFlags.ObjectInherit|AceFlags.ContainerInherit):AceFlags.None;
                Check(a!=null && a.AceQualifier==AceQualifier.AccessAllowed && !a.IsCallback &&
                    a.AceFlags==flags && a.AccessMask==0x1f01ff,"cache access entry not private");
                if(owner.Equals(a.SecurityIdentifier)) own=true;
                else if(sys.Equals(a.SecurityIdentifier)) system=true;
                else throw new InvalidDataException("foreign cache access entry");
            }
            Check(own&&system,"cache ACL missing required owner/SYSTEM entry");
        } finally { LocalFree(descriptor); }
    }

    // Only the native relative sibling creator consumes this descriptor.
    internal static IntPtr AllocatePrivateWorkspaceDescriptor(bool directory) {
        IntPtr descriptor;
        using(var user=WindowsIdentity.GetCurrent()) {
            var attributes=NativeAttributes(directory,user.User,out descriptor);
            Marshal.FreeHGlobal(attributes);
        }
        return descriptor;
    }

    internal static void RequirePrivatePreparationLease(SafeFileHandle handle) {
        using(var user=WindowsIdentity.GetCurrent())
            RequirePrivateAcl(handle,false,user.User);
        RequireNoAds(handle);
    }

    internal static void FreePrivateWorkspaceDescriptor(IntPtr descriptor) {
        if(descriptor!=IntPtr.Zero) LocalFree(descriptor);
    }

    static IntPtr NativeAttributes(bool directory,SecurityIdentifier owner,out IntPtr descriptor) {
        string inheritance=directory?"OICI":"";
        uint size;
        string s="O:"+owner.Value+"D:P(A;"+inheritance+";FA;;;"+owner.Value+")(A;"+inheritance+";FA;;;SY)";
        Check(ParseSecurity(s,1,out descriptor,out size),"cache descriptor creation failed");
        IntPtr memory=Marshal.AllocHGlobal(Marshal.SizeOf(typeof(SecurityAttributes)));
        Marshal.StructureToPtr(new SecurityAttributes {Length=Marshal.SizeOf(typeof(SecurityAttributes)),Descriptor=descriptor},memory,false);
        return memory;
    }
    SafeFileHandle OpenHeld(string path,bool directory,uint share,uint action,uint extraAccess=0) {
        IntPtr descriptor=IntPtr.Zero, security=IntPtr.Zero;
        try {
            if(action==CreateNew) security=NativeAttributes(false,owner,out descriptor);
            var h=Create(@"\\?\"+path,(directory?Attr|ReadControl:ReadWrite|ReadControl)|extraAccess,share,security,action,NoFollow|Backup,IntPtr.Zero);
            int err=Marshal.GetLastWin32Error();
            try {
                if(h.IsInvalid) throw new Win32Exception(err,"cannot open cache object");
                Info i=ReadInfo(h);
                Check((i.Attr&Reparse)==0 && ((i.Attr&Dir)!=0)==directory && (directory||i.Links==1),"linked or wrong-kind cache object");
                Check(String.Equals(path,FullName(h),StringComparison.Ordinal),"cache path alias");
                if(volume!=0) Check(i.Volume==volume,"different cache volume");
                RequirePrivateAcl(h,directory,owner);
                if(directory) RequireDirectoryCaseMode(h); else RequireNoAds(h);
                return h;
            } catch {h.Dispose();throw;}
        } finally {
            if(security!=IntPtr.Zero) Marshal.FreeHGlobal(security);
            if(descriptor!=IntPtr.Zero) LocalFree(descriptor);
        }
    }

    internal WindowsManagedCacheStorage(SafeFileHandle pinnedAnchor) {
        Check(pinnedAnchor!=null && !pinnedAnchor.IsClosed && !pinnedAnchor.IsInvalid,"missing held cache anchor");
        var anchor=FullName(pinnedAnchor);
        root=Path.Combine(anchor,"managed-cache");
        using(var user=WindowsIdentity.GetCurrent()) owner=user.User;
        var seen=ReadInfo(pinnedAnchor);
        volume=seen.Volume;
        Check(volume!=0 && new DriveInfo(Path.GetPathRoot(root)).DriveType==DriveType.Fixed &&
            new DriveInfo(Path.GetPathRoot(root)).DriveFormat=="NTFS","expected fixed NTFS");
        // Deny deletion on our own independent handle; a caller's borrowed
        // directory handle alone does not prove its share flags or lifetime.
        heldAnchor=OpenHeld(anchor,true,ReadShare|WriteShare,Open);
        try {
            var actual=ReadInfo(heldAnchor);
            Check(seen.Volume==actual.Volume && seen.I0==actual.I0 && seen.I1==actual.I1,"cache anchor identity changed");
            pinnedRoot=OpenHeld(root,true,ReadShare|WriteShare,Open);
            try { writer=OpenOrCreatePrivate(Path.Combine(root,"writer.lock"),true); }
            catch { pinnedRoot.Dispose(); throw; }
        } catch { heldAnchor.Dispose(); throw; }
    }


    internal void EnsureContentDirectory(string hash) {
        Check(writer!=null && !writer.IsClosed && Hash.IsMatch(hash??""),"unknown cache content identity");
        var path=Path.Combine(root,hash);
        try { using(var existing=OpenHeld(path,true,ReadShare|WriteShare,Open)) return; }
        catch(Win32Exception error) { if(error.NativeErrorCode!=2 && error.NativeErrorCode!=3) throw; }
        IntPtr descriptor=IntPtr.Zero, attribute=IntPtr.Zero;
        try {
            attribute=NativeAttributes(true,owner,out descriptor);
            var security=(SecurityAttributes)Marshal.PtrToStructure(attribute,typeof(SecurityAttributes));
            if(!CreateDirectoryPrivate(@"\\?\"+path,ref security))
                throw new Win32Exception(Marshal.GetLastWin32Error(),"private cache digest directory creation refused");
            using(var existing=OpenHeld(path,true,ReadShare|WriteShare,Open)) {}
        } finally {
            if(attribute!=IntPtr.Zero) Marshal.FreeHGlobal(attribute);
            if(descriptor!=IntPtr.Zero) LocalFree(descriptor);
        }
    }

    SafeFileHandle OpenOrCreatePrivate(string path,bool create,uint extraAccess=0) {
        try { return OpenHeld(path,false,0,Open,extraAccess); }
        catch(Win32Exception error) {
            if(!create||error.NativeErrorCode!=2) throw;
            // Do not race-open an unexpected existing object. CREATE_NEW fails if it appears.
            return OpenHeld(path,false,0,CreateNew,extraAccess);
        }
    }

    // Held, resumable byte sink. This is a storage primitive only: exact
    // descriptors must come from a trusted signed native selector, not JSON
    // received from Godot. This class has no stage/install authority.
    IncrementalPart activePart;
    public IncrementalPart OpenIncrementalPart(string digest,int index,long expected,string expectedSha) {
        Check(writer!=null && !writer.IsClosed && !heldAnchor.IsClosed && activePart==null &&
            Hash.IsMatch(digest??"") && Hash.IsMatch(expectedSha??"") && index>=0&&index<16 &&
            expected>0&&expected<=PartLimit,"incremental part bounds or lease failure");
        var d=Path.Combine(root,digest);
        var stem="p-"+index.ToString("000",System.Globalization.CultureInfo.InvariantCulture);
        var directory=OpenHeld(d,true,ReadShare|WriteShare,Open,0x22);
        SafeFileHandle file=null;
        try {
            var final=Path.Combine(d,stem+".ok");
            var partial=Path.Combine(d,stem+".partial");
            bool promoted=true;
            try { file=OpenHeld(final,false,0,Open); }
            catch(Win32Exception e) {
                if(e.NativeErrorCode!=2) throw;
                promoted=false;
                file=OpenOrCreatePrivate(partial,true,0x10000);
            }
            var part=new IncrementalPart(this,directory,file,partial,final,expected,expectedSha,promoted);
            activePart=part;
            return part;
        } catch {
            if(file!=null) file.Dispose();
            directory.Dispose();
            throw;
        }
    }

    public sealed class IncrementalPart : IDisposable {
        readonly WindowsManagedCacheStorage cache;
        readonly SafeFileHandle directory,file;
        readonly string partial,final,sha;
        readonly long expected;
        readonly Info initial;
        FileStream stream;
        bool promoted;
        internal IncrementalPart(WindowsManagedCacheStorage owner,SafeFileHandle parent,SafeFileHandle leaf,
                string pendingPath,string finalPath,long partBytes,string expectedSha,bool alreadyPromoted) {
            cache=owner; directory=parent; file=leaf; partial=pendingPath; final=finalPath;
            expected=partBytes; sha=expectedSha; promoted=alreadyPromoted;
            initial=ReadInfo(file);
            var fs=new FileStream(file,FileAccess.ReadWrite,4096,false);
            try {
                Check(fs.Length<=expected,"incremental partial exceeds trusted size");
                if(promoted) VerifyHeld(fs,final);
                stream=fs;
            } catch { fs.Dispose(); throw; }
        }

        void RequireLease() {
            Check(stream!=null && cache.activePart==this && cache.writer!=null&&
                !cache.writer.IsClosed&&!cache.heldAnchor.IsClosed,"incremental cache lease is closed");
        }

        void VerifyHeld(FileStream data,string path) {
            Check(data.Length==expected,"incremental part length did not match");
            data.Flush(true);
            data.Position=0;
            using(var h=SHA256.Create()) {
                string got=BitConverter.ToString(h.ComputeHash(data)).Replace("-","").ToLowerInvariant();
                Check(String.Equals(got,sha,StringComparison.Ordinal),"incremental part hash did not match");
            }
            Info now=ReadInfo(file);
            Check(now.Volume==initial.Volume && now.I0==initial.I0 && now.I1==initial.I1 &&
                (((long)now.High<<32)|now.Low)==expected && now.Links==1 && (now.Attr&(Dir|Reparse))==0 &&
                String.Equals(FullName(file),path,StringComparison.Ordinal),"incremental held part changed identity");
            RequireNoAds(file);
        }

        public long Offset() { RequireLease(); return stream.Length; }

        public void Append(long offset,byte[] block) {
            RequireLease();
            Check(!promoted && block!=null && block.Length>0&&block.Length<=65536 &&
                offset>=0 && offset==stream.Length && offset<=expected-block.Length,
                "incremental append outside trusted offset/length");
            stream.Position=offset;
            stream.Write(block,0,block.Length);
            stream.Flush(true);
            Check(stream.Length==offset+block.Length,"incremental write length changed");
        }

        public void Finish() {
            RequireLease();
            VerifyHeld(stream,promoted?final:partial);
            if(promoted) return;
            PromoteHeldNoOverwrite(file,directory,Path.GetFileName(final));
            Check(String.Equals(FullName(file),final,StringComparison.Ordinal),"incremental promotion name did not match");
            promoted=true;
        }

        public void Dispose() {
            if(stream==null) return;
            try { stream.Dispose(); }
            finally {
                stream=null;
                directory.Dispose();
                if(cache.activePart==this) cache.activePart=null;
            }
        }
    }

    internal static void RequirePrivateStageParent(SafeFileHandle handle) {
        using(var user=WindowsIdentity.GetCurrent())
            RequirePrivateAcl(handle,true,user.User);
        RequireDirectoryCaseMode(handle);
    }

    internal static void CreatePrivateStageFolder(SafeFileHandle parent,string name) {
        Check(name=="api" || name=="computer","invalid private stage subdirectory");
        RequirePrivateStageParent(parent);
        var path=Path.Combine(FullName(parent),name);
        IntPtr descriptor=IntPtr.Zero, attribute=IntPtr.Zero;
        try {
            using(var user=WindowsIdentity.GetCurrent()) attribute=NativeAttributes(true,user.User,out descriptor);
            var security=(SecurityAttributes)Marshal.PtrToStructure(attribute,typeof(SecurityAttributes));
            if(!CreateDirectoryPrivate(@"\\?\"+path,ref security))
                throw new Win32Exception(Marshal.GetLastWin32Error(),"private stage subdirectory creation refused");
        } finally {
            if(attribute!=IntPtr.Zero) Marshal.FreeHGlobal(attribute);
            if(descriptor!=IntPtr.Zero) LocalFree(descriptor);
        }
    }

    internal static SafeFileHandle CreatePrivateStageLeaf(SafeFileHandle parent,string leaf) {
        Check(leaf=="AuroraFox.exe" || leaf=="install_api.ps1" || leaf=="install_computer.ps1","invalid stage leaf");
        RequirePrivateStageParent(parent);
        var path=Path.Combine(FullName(parent),leaf);
        IntPtr descriptor=IntPtr.Zero, attribute=IntPtr.Zero;
        try {
            using(var user=WindowsIdentity.GetCurrent()) attribute=NativeAttributes(false,user.User,out descriptor);
            var h=Create(@"\\?\"+path,ReadWrite|ReadControl,0,attribute,CreateNew,NoFollow|Backup,IntPtr.Zero);
            int err=Marshal.GetLastWin32Error();
            try {
                if(h.IsInvalid) throw new Win32Exception(err,"private stage leaf creation refused");
                Info seen=ReadInfo(h);
                Check(seen.Volume==ReadInfo(parent).Volume && seen.Links==1 && (seen.Attr&(Dir|Reparse))==0 &&
                    String.Equals(FullName(h),path,StringComparison.Ordinal),"private stage leaf identity changed");
                using(var user=WindowsIdentity.GetCurrent()) RequirePrivateAcl(h,false,user.User);
                RequireNoAds(h);
                return h;
            } catch {h.Dispose();throw;}
        } finally {
            if(attribute!=IntPtr.Zero) Marshal.FreeHGlobal(attribute);
            if(descriptor!=IntPtr.Zero) LocalFree(descriptor);
        }
    }

    internal void VerifyWhole(WindowsGenerationSignedInventory.Blob blob,Stream exactStageDestination=null) {
        Check(blob!=null && activePart==null && writer!=null&&!writer.IsClosed,"whole cache requires idle exclusive lease");
        var d=Path.Combine(root,blob.Sha256);
        long total=0;
        var buffer=new byte[65536];
        using(var directory=OpenHeld(d,true,ReadShare|WriteShare,Open))
        using(var whole=IncrementalHash.CreateHash(HashAlgorithmName.SHA256)) {
            for(int i=0;i<blob.Count;i++) {
                var wanted=blob.At(i);
                Check(wanted.Index==i && wanted.Offset==total,"inconsistent cache offset order");
                var leaf=Path.Combine(d,"p-"+i.ToString("000",System.Globalization.CultureInfo.InvariantCulture)+".ok");
                using(var file=OpenHeld(leaf,false,0,Open))
                using(var stream=new FileStream(file,FileAccess.Read)) {
                    var before=ReadInfo(file);
                    Check(stream.Length==wanted.Length,"sealed part has wrong size");
                    using(var part=IncrementalHash.CreateHash(HashAlgorithmName.SHA256)) {
                        int remain=wanted.Length;
                        while(remain>0) {
                            int n=stream.Read(buffer,0,Math.Min(remain,buffer.Length));
                            Check(n>0,"sealed part ended early");
                            part.AppendData(buffer,0,n);
                            whole.AppendData(buffer,0,n);
                            if(exactStageDestination!=null) exactStageDestination.Write(buffer,0,n);
                            remain-=n; total+=n;
                        }
                        Check(stream.ReadByte()==-1 && WindowsGenerationSignedInventory.Hex(part.GetHashAndReset())==wanted.Sha256,
                            "sealed part digest changed");
                    }
                    var after=ReadInfo(file);
                    Check(before.Volume==after.Volume && before.I0==after.I0 && before.I1==after.I1 &&
                        after.Links==1 && (after.Attr&(Dir|Reparse))==0 &&
                        (((long)after.High<<32)|after.Low)==wanted.Length &&
                        String.Equals(FullName(file),leaf,StringComparison.Ordinal),"sealed part identity changed");
                    RequireNoAds(file);
                }
            }
            Check(total==blob.Length && WindowsGenerationSignedInventory.Hex(whole.GetHashAndReset())==blob.Sha256,
                "whole cache digest or length differs from signed asset");
        }
    }

    static void PromoteHeldNoOverwrite(SafeFileHandle file,SafeFileHandle directory,string leaf) {
        // FILE_RENAME_INFO uses a relative literal in a held destination directory.
        // Boolean ReplaceIfExists=FALSE and no preceding path-based delete.
        Check(Regex.IsMatch(leaf,@"^p-[0-9]{3}\.ok\z"),"invalid promotion leaf");
        byte[] name=Encoding.Unicode.GetBytes(leaf+"\0");
        var header=new RenameHeader { Flags=0, Root=directory.DangerousGetHandle(), NameLength=(uint)(name.Length-2) };
        int offset=Marshal.OffsetOf(typeof(RenameHeader),"NameLength").ToInt32()+4;
        int bytes=checked(Marshal.SizeOf(typeof(RenameHeader))+name.Length);
        IntPtr data=Marshal.AllocHGlobal(bytes);
        try {
            for(int i=0;i<bytes;i++) Marshal.WriteByte(data,i,0);
            Marshal.StructureToPtr(header,data,false);
            Marshal.Copy(name,0,IntPtr.Add(data,offset),name.Length);
            IoStatus io;
            int status=NtSetInformationFile(file,out io,data,(uint)bytes,10); // FileRenameInformation
            if(status!=0) {
                int code=(int)RtlNtStatusToDosError(status);
                throw new Win32Exception(code,"native no-overwrite cache promotion refused: ntstatus=0x"+unchecked((uint)status).ToString("x8")+" win32="+code);
            }
        } finally { Marshal.FreeHGlobal(data); }
    }

    public void Dispose() {
        if(activePart!=null) activePart.Dispose();
        if(writer!=null) {writer.Dispose();writer=null;}
        pinnedRoot.Dispose();
        heldAnchor.Dispose();
    }
}


}
