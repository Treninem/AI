using System;
using System.Buffers.Binary;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Reflection.PortableExecutable;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace Trenvoq.Packaging {
    // Ordinary build tool only. Never invokes the embedded PE or touches a live install.
    public static class OrdinaryBridgeResource {
        const int RCDATA = 10, DispatcherId = 21585, LANG_EN_US = 0x0409;
        const int RtRcData=RCDATA, DispatcherResource=DispatcherId, ResourceLanguage=LANG_EN_US;
        const int ResourceLimit=48*1024*1024;
        public static Version ExpectedVersion { get; } = new Version(1,6,0,2);
        static uint Word(ReadOnlySpan<byte> table,int offset) => BinaryPrimitives.ReadUInt32LittleEndian(table.Slice(offset,4));
                internal static byte[] ReadOwnedDispatcherResource(ReadOnlySpan<byte> table,int tableRva,
                        long expectedLength,string expectedDigest) {
                    if(table.Length<16 || table.Length>ResourceLimit || tableRva<=0 ||
                            expectedLength<1 || expectedLength>32*1024*1024L)
                        throw new IOException("Invalid dispatcher resource bound");
                    int type=ResourceEntry(table,0,RtRcData,true);
                    int names=ResourceEntry(table,type,DispatcherResource,true);
                    int data=ResourceEntry(table,names,ResourceLanguage,false);
                    if(data>table.Length-16) throw new IOException("Truncated dispatcher data entry");
                    long relative=(long)Word(table,data)-tableRva;
                    uint count=Word(table,data+4);
                    if(count!=expectedLength || relative<0 || relative>table.Length-count || Word(table,data+12)!=0)
                        throw new IOException("Embedded dispatcher resource range/size disagrees with signed envelope");
                    var payload=table.Slice((int)relative,(int)count);
                    if(Hex(SHA256.HashData(payload))!=expectedDigest)
                        throw new IOException("Embedded dispatcher content does not match signed helper");
                    return payload.ToArray();
                }

                private static int ResourceEntry(ReadOnlySpan<byte> table,int offset,int wanted,bool directory) {
                    if(offset<0 || offset>table.Length-16) throw new IOException("Truncated dispatcher resource directory");
                    int named=BinaryPrimitives.ReadUInt16LittleEndian(table.Slice(offset+12,2));
                    int numeric=BinaryPrimitives.ReadUInt16LittleEndian(table.Slice(offset+14,2));
                    if(named+numeric>4096 || (long)offset+16L+(named+numeric)*8L>table.Length)
                        throw new IOException("Unbounded dispatcher resource directory");
                    int result=-1;
                    for(int i=0;i<named+numeric;++i) {
                        int row=offset+16+i*8;
                        if(Word(table,row)!=(uint)wanted) continue;
                        uint entry=Word(table,row+4);
                        if(result!=-1 || ((entry&0x80000000u)!=0)!=directory)
                            throw new IOException("Ambiguous dispatcher resource identity");
                        result=(int)(entry&0x7fffffffu);
                    }
                    if(result<0) throw new IOException("Missing exact signed dispatcher resource ID/language");
                    return result;
                }
        public static byte[] ReadPinnedHelper(string builtPath,string expectedHash) {
            if(Path.GetFileName(builtPath)!="TrenvoqManagedDispatcher.exe")
                throw new IOException("Unexpected ordinary pinned artifact filename");
            using(var h=File.Open(builtPath,FileMode.Open,FileAccess.Read,FileShare.Read)) {
                if(h.Length<=0 || h.Length>32L*1024*1024)
                    throw new IOException("Ordinary diagnostic artifact outside bounds");
                using(var pe=new PEReader(h,PEStreamOptions.LeaveOpen)) {
                    if(!pe.PEHeaders.IsExe || pe.PEHeaders.CoffHeader.Machine!=Machine.Amd64 ||
                            pe.PEHeaders.PEHeader?.Magic!=PEMagic.PE32Plus)
                        throw new IOException("Expected exact diagnostic Windows x64 executable PE");
                }
                h.Position=0;
                var bytes=new byte[checked((int)h.Length)];
                h.ReadExactly(bytes);
                if(Hex(SHA256.HashData(bytes))!=expectedHash)
                    throw new IOException("Ordinary diagnostic artifact hash disagrees with supplied pin");
                return bytes;
            }
        }

        public static void EmbedBeforeExport(string ownedCopy,byte[] helper,string expectedHash) {
            if(Path.GetFileName(ownedCopy)!="ordinary-linked-template.exe" || helper==null ||
                    helper.Length<=0 || helper.Length>32*1024*1024 || Hex(SHA256.HashData(helper))!=expectedHash)
                throw new IOException("Unexpected owned static resource input");
            using(var h=File.Open(ownedCopy,FileMode.Open,FileAccess.Read,FileShare.Read)) {
                try {
                    // Refuse to overwrite any existing fixed resource.
                    ReadResource(h,helper.Length,expectedHash);
                    throw new IOException("Owned copy already contains an embedded dispatcher");
                } catch(IOException e) when(e.Message=="Missing exact signed dispatcher resource ID/language") { }
            }
            // Only the fresh private template copy is modified, and always
            // before Godot appends the PCK. No default-template mutation.
            var update=BeginUpdateResourceW(ownedCopy,false);
            if(update==IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
            try {
                byte[] version=FixedVersion1602();
                NativeUpdate(update,RCDATA,DispatcherId,LANG_EN_US,helper);
                // Native 1.6.0.2 fixed version, not an engine string or managed attribute.
                NativeUpdate(update,16,1,0,version);
                NativeUpdate(update,16,1,LANG_EN_US,version);
            } catch {
                EndUpdateResourceW(update,true);
                throw;
            }
            if(!EndUpdateResourceW(update,false)) throw new Win32Exception(Marshal.GetLastWin32Error());
            AssertExactResourceAndVersion(ownedCopy,helper.Length,expectedHash);
        }

        public static void AssertExactResourceAndVersion(string image,int length,string expectedHash) {
            using(var h=File.Open(image,FileMode.Open,FileAccess.Read,FileShare.Read)) {
                ReadResource(h,length,expectedHash);
                var native=FileVersionInfo.GetVersionInfo(image);
                var actual=new Version(native.FileMajorPart,native.FileMinorPart,native.FileBuildPart,native.FilePrivatePart);
                var product=new Version(native.ProductMajorPart,native.ProductMinorPart,native.ProductBuildPart,native.ProductPrivatePart);
                if(actual!=ExpectedVersion || product!=ExpectedVersion)
                    throw new IOException("Ordinary embedded image fixed FileVersion/ProductVersion differs: "+actual+"/"+product);
            }
        }

        static void NativeUpdate(IntPtr h,int type,int name,ushort lang,byte[] data) {
            if(!UpdateResourceW(h,new IntPtr(type),new IntPtr(name),lang,data,(uint)data.Length))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        }

        static void ReadResource(Stream h,int n,string digest) {
            using(var pe=new PEReader(h,PEStreamOptions.LeaveOpen)) {
                if(!pe.PEHeaders.IsExe || pe.PEHeaders.CoffHeader.Machine!=Machine.Amd64 || pe.PEHeaders.PEHeader==null)
                    throw new IOException("Expected private x64 PE in RCDATA proof");
                var resource=pe.PEHeaders.PEHeader.ResourceTableDirectory;
                if(resource.RelativeVirtualAddress<=0 || resource.Size<16 || resource.Size>48*1024*1024)
                    throw new IOException("Missing bounded existing PE resource directory");
                var area=pe.GetSectionData(resource.RelativeVirtualAddress);
                if(area.Length<resource.Size) throw new IOException("Truncated PE resource directory");
                // Reuse the production reader's exact numeric RCDATA path and digest check.
                ReadOwnedDispatcherResource(area.GetContent(0,resource.Size).AsSpan(),resource.RelativeVirtualAddress,n,digest);
            }
        }

        public static byte[] FixedVersion1602() {
            // Fixed VS_VERSION_INFO, aligned to DWORD, no transient string metadata.
            var data=new byte[92];
            BinaryPrimitives.WriteUInt16LittleEndian(data.AsSpan(0,2),(ushort)data.Length);
            BinaryPrimitives.WriteUInt16LittleEndian(data.AsSpan(2,2),52);
            Encoding.Unicode.GetBytes("VS_VERSION_INFO\0").CopyTo(data,6);
            uint versionMS=((uint)ExpectedVersion.Major<<16)|(uint)ExpectedVersion.Minor;
            uint versionLS=((uint)ExpectedVersion.Build<<16)|(uint)ExpectedVersion.Revision;
            uint[] fields={0xFEEF04BD,0x00010000,versionMS,versionLS,versionMS,versionLS,
                0x3f,0,0x00040004,1,0,0,0};
            for(int i=0;i<fields.Length;++i)
                BinaryPrimitives.WriteUInt32LittleEndian(data.AsSpan(40+i*4,4),fields[i]);
            return data;
        }

        static string Hex(byte[] value) => Convert.ToHexString(value).ToLowerInvariant();
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
        static extern IntPtr BeginUpdateResourceW(string image,bool deleteExisting);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
        static extern bool UpdateResourceW(IntPtr handle,IntPtr type,IntPtr name,ushort language,byte[] data,uint size);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
        static extern bool EndUpdateResourceW(IntPtr handle,bool discard);
    }
}
