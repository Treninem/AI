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

public sealed class TrenvoqManagedCacheProof : IDisposable {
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
    readonly SecurityIdentifier owner, sys=new SecurityIdentifier("S-1-5-18");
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
    void RequirePrivateAcl(SafeFileHandle h,bool directory) {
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

    IntPtr NativeAttributes(bool directory,out IntPtr descriptor) {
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
            if(action==CreateNew) security=NativeAttributes(false,out descriptor);
            var h=Create(@"\\?\"+path,(directory?Attr|ReadControl:ReadWrite|ReadControl)|extraAccess,share,security,action,NoFollow|Backup,IntPtr.Zero);
            int err=Marshal.GetLastWin32Error();
            try {
                if(h.IsInvalid) throw new Win32Exception(err,"cannot open cache object");
                Info i=ReadInfo(h);
                Check((i.Attr&Reparse)==0 && ((i.Attr&Dir)!=0)==directory && (directory||i.Links==1),"linked or wrong-kind cache object");
                Check(String.Equals(path,FullName(h),StringComparison.Ordinal),"cache path alias");
                if(volume!=0) Check(i.Volume==volume,"different cache volume");
                RequirePrivateAcl(h,directory);
                if(directory) RequireDirectoryCaseMode(h); else RequireNoAds(h);
                return h;
            } catch {h.Dispose();throw;}
        } finally {
            if(security!=IntPtr.Zero) Marshal.FreeHGlobal(security);
            if(descriptor!=IntPtr.Zero) LocalFree(descriptor);
        }
    }

    public TrenvoqManagedCacheProof(string canonicalRoot,SafeFileHandle pinnedAnchor) {
        Check(pinnedAnchor!=null && !pinnedAnchor.IsClosed && !pinnedAnchor.IsInvalid,"missing held cache anchor");
        heldAnchor=pinnedAnchor;
        string anchor=FullName(pinnedAnchor);
        root=Path.Combine(anchor,"managed-cache");
        Check(String.Equals(root,canonicalRoot,StringComparison.Ordinal),"cache path is not a fixed child of its held anchor");
        using(var user=WindowsIdentity.GetCurrent()) owner=user.User;
        volume=ReadInfo(pinnedAnchor).Volume;
        Check(volume!=0 && new DriveInfo(Path.GetPathRoot(root)).DriveType==DriveType.Fixed &&
            new DriveInfo(Path.GetPathRoot(root)).DriveFormat=="NTFS","expected fixed NTFS");
        pinnedRoot=OpenHeld(root,true,ReadShare|WriteShare,Open);
        try { writer=OpenOrCreatePrivate(Path.Combine(root,"writer.lock"),true); }
        catch { pinnedRoot.Dispose(); throw; }
    }

    SafeFileHandle OpenOrCreatePrivate(string path,bool create,uint extraAccess=0) {
        try { return OpenHeld(path,false,0,Open,extraAccess); }
        catch(Win32Exception error) {
            if(!create||error.NativeErrorCode!=2) throw;
            // Do not race-open an unexpected existing object. CREATE_NEW fails if it appears.
            return OpenHeld(path,false,0,CreateNew,extraAccess);
        }
    }

    public long AppendFixture(string digest,int index,long offset,byte[] fixture) {
        Check(writer!=null && !writer.IsClosed && !heldAnchor.IsClosed && Hash.IsMatch(digest??"") && index>=0&&index<16 &&
            fixture!=null&&fixture.Length<=PartLimit && offset>=0&&offset<=PartLimit-fixture.Length,"cache append bounds or lease failure");
        var d=Path.Combine(root,digest);
        // Fixture creates content directories separately using the existing protected ACL routine.
        using(var content=OpenHeld(d,true,ReadShare|WriteShare,Open))
        using(var file=OpenOrCreatePrivate(Path.Combine(d,"p-"+index.ToString("000",System.Globalization.CultureInfo.InvariantCulture)+".partial"),offset==0)) {
            Info i=ReadInfo(file);
            Check((((long)i.High<<32)|i.Low)==offset,"cache partial length differs from explicitly resumed offset");
            using(var stream=new FileStream(file,FileAccess.ReadWrite,4096,false)) {
                stream.Position=offset;
                stream.Write(fixture,0,fixture.Length);
                stream.Flush(true);
                return stream.Length;
            }
        }
    }

    // Test-only: copies synthetic bytes; neither HTTP nor a path-based write callback.
    public long StreamVerifyPromoteFixture(string digest,int index,long offset,long expected,
            string expectedSha,Stream syntheticSource) {
        Check(writer!=null && !writer.IsClosed && !heldAnchor.IsClosed && Hash.IsMatch(digest??"") &&
            Hash.IsMatch(expectedSha??"") && index>=0&&index<16 && expected>0&&expected<=PartLimit &&
            offset>=0&&offset<=expected && syntheticSource!=null&&syntheticSource.CanRead,
            "cache stream bounds or lease failure");
        var d=Path.Combine(root,digest);
        var stem="p-"+index.ToString("000",System.Globalization.CultureInfo.InvariantCulture);
        var partial=Path.Combine(d,stem+".partial");
        // Now also request directory add/traverse rights for relative rename.
        using(var directory=OpenHeld(d,true,ReadShare|WriteShare,Open,0x22))
        using(var file=OpenOrCreatePrivate(partial,offset==0,0x10000)) {
            Info before=ReadInfo(file);
            Check((((long)before.High<<32)|before.Low)==offset,"cache prefix length differs from exact offset");
            using(var target=new FileStream(file,FileAccess.ReadWrite,4096,false)) {
                target.Position=offset;
                var buffer=new byte[65536];
                long left=expected-offset;
                while(left>0) {
                    int take=(int)Math.Min(left,buffer.Length);
                    int n=syntheticSource.Read(buffer,0,take);
                    Check(n>0&&n<=take,"short or invalid synthetic part stream");
                    target.Write(buffer,0,n);
                    left-=n;
                }
                Check(syntheticSource.ReadByte()==-1,"synthetic part stream exceeded declared length");
                target.Flush(true);
                Check(target.Length==expected,"cache part length did not match");
                target.Position=0;
                using(var sha=SHA256.Create()) {
                    var digestHex=BitConverter.ToString(sha.ComputeHash(target)).Replace("-","").ToLowerInvariant();
                    Check(String.Equals(digestHex,expectedSha,StringComparison.Ordinal),"cache part hash did not match");
                }
                Info after=ReadInfo(file);
                Check(after.Volume==before.Volume&&after.I0==before.I0&&after.I1==before.I1 &&
                    after.Links==1 && (after.Attr&(Dir|Reparse))==0 &&
                    String.Equals(FullName(file),partial,StringComparison.Ordinal),"held cache identity changed");
                RequireNoAds(file);
                PromoteHeldNoOverwrite(file,directory,stem+".ok");
                Check(String.Equals(FullName(file),Path.Combine(d,stem+".ok"),StringComparison.Ordinal),"promoted handle name did not match");
                return target.Length;
            }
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
        readonly TrenvoqManagedCacheProof cache;
        readonly SafeFileHandle directory,file;
        readonly string partial,final,sha;
        readonly long expected;
        readonly Info initial;
        FileStream stream;
        bool promoted;
        internal IncrementalPart(TrenvoqManagedCacheProof owner,SafeFileHandle parent,SafeFileHandle leaf,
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
    }
}

/// Synthetic source used to exercise another file opener while the destination is held.
public sealed class TrenvoqCacheFixtureReadStream : MemoryStream {
    Action probe;
    public TrenvoqCacheFixtureReadStream(byte[] data,Action duringFirstRead) : base(data,false) { probe=duringFirstRead; }
    public override int Read(byte[] data,int offset,int count) {
        Action action=probe;
        if(action!=null) { probe=null; action(); }
        return base.Read(data,offset,count);
    }
}
