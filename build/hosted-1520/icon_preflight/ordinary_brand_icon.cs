using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

namespace Trenvoq.Packaging {
    // Build-stage utility only, applied to the private linked tree before PCK export.
    public static class OrdinaryBrandIcon {
        const ushort Lang=0x0409;
        const int RtIcon=3,RtGroupIcon=14;
        const string Name="GODOT_ICON";
        const string AssetHash="f92f780cdd66ea8ab1aab9e48d5000eb9bdc966c960c7448665d0f7bcf197cc1";
        static readonly HashSet<int> Sizes=new HashSet<int>{16,24,32,48,64,128,256};
        static ushort U16(byte[] b,int o)=>BinaryPrimitives.ReadUInt16LittleEndian(b.AsSpan(o,2));
        static uint U32(byte[] b,int o)=>BinaryPrimitives.ReadUInt32LittleEndian(b.AsSpan(o,4));
        static string Hex(byte[] b)=>Convert.ToHexString(SHA256.HashData(b)).ToLowerInvariant();

        public static Tuple<byte[],byte[][]> BuildResourcePayloads(byte[] ico) {
            if(ico==null || ico.Length!=137109 || Hex(ico)!=AssetHash || U16(ico,0)!=0 || U16(ico,2)!=1 || U16(ico,4)!=7)
                throw new IOException("Exact owner-approved brand ICO required");
            var group=new byte[6+14*7];
            Buffer.BlockCopy(ico,0,group,0,6);
            var images=new byte[7][];
            var seen=new HashSet<int>();
            for(int i=0;i<7;i++){
                int off=6+i*16;
                int w=ico[off]==0?256:ico[off],h=ico[off+1]==0?256:ico[off+1];
                uint size=U32(ico,off+8),start=U32(ico,off+12);
                if(w!=h || !Sizes.Contains(w) || !seen.Add(w) || size==0 || start<118 || (long)start+size>ico.Length)
                    throw new IOException("Invalid/duplicate ICO image");
                var payload=new byte[(int)size];
                Buffer.BlockCopy(ico,(int)start,payload,0,payload.Length);
                images[i]=payload;
                int dst=6+i*14;
                Buffer.BlockCopy(ico,off,group,dst,12);
                BinaryPrimitives.WriteUInt16LittleEndian(group.AsSpan(dst+12,2),(ushort)(i+1));
            }
            return Tuple.Create(group,images);
        }

        public static void EmbedBeforeExport(string ownedCopy,string iconFile) {
            if(!String.Equals(Path.GetFileName(ownedCopy),"ordinary-linked-template.exe",StringComparison.Ordinal) ||
               !String.Equals(Path.GetFileName(iconFile),"trenvoq_windows.ico",StringComparison.Ordinal))
                throw new IOException("Only exact private linked template may be modified");
            var payload=BuildResourcePayloads(File.ReadAllBytes(iconFile));
            // Confirm that 1..6 are the existing stock group and 7 is unused.
            var h=LoadLibraryExW(ownedCopy,IntPtr.Zero,0x22); // data/image resources only
            if(h==IntPtr.Zero)throw new Win32Exception(Marshal.GetLastWin32Error());
            var name=Marshal.StringToHGlobalUni(Name);
            try{
                var prior=GetResource(h,RtGroupIcon,name,Lang);
                if(prior.Length!=90 || U16(prior,0)!=0 || U16(prior,2)!=1 || U16(prior,4)!=6)
                    throw new IOException("Unexpected template icon group, refusing mutation");
                for(int i=0;i<6;i++){
                    int o=6+14*i;
                    if(U16(prior,o+12)!=i+1 || GetResource(h,RtIcon,new IntPtr(i+1),Lang).Length!=U32(prior,o+8))
                        throw new IOException("Unexpected stock icon resource IDs");
                }
                if(FindResourceExW(h,new IntPtr(RtIcon),new IntPtr(7),Lang)!=IntPtr.Zero)
                    throw new IOException("Seventh icon ID already exists");
            }finally{Marshal.FreeHGlobal(name);FreeLibrary(h);}
            var update=BeginUpdateResourceW(ownedCopy,false);
            if(update==IntPtr.Zero)throw new Win32Exception(Marshal.GetLastWin32Error());
            name=Marshal.StringToHGlobalUni(Name);
            try{
                for(int i=0;i<payload.Item2.Length;i++)Put(update,RtIcon,new IntPtr(i+1),payload.Item2[i]);
                Put(update,RtGroupIcon,name,payload.Item1);
            }catch{
                EndUpdateResourceW(update,true);throw;
            }finally{Marshal.FreeHGlobal(name);}
            if(!EndUpdateResourceW(update,false))throw new Win32Exception(Marshal.GetLastWin32Error());
            AssertExact(ownedCopy,iconFile);
        }
        public static void AssertExact(string image,string iconFile){
            var payload=BuildResourcePayloads(File.ReadAllBytes(iconFile));
            var h=LoadLibraryExW(image,IntPtr.Zero,0x22);
            if(h==IntPtr.Zero)throw new Win32Exception(Marshal.GetLastWin32Error());
            var name=Marshal.StringToHGlobalUni(Name);
            try{
                if(Hex(GetResource(h,RtGroupIcon,name,Lang))!=Hex(payload.Item1))throw new IOException("Exported brand group differs");
                for(int i=0;i<payload.Item2.Length;i++)
                    if(Hex(GetResource(h,RtIcon,new IntPtr(i+1),Lang))!=Hex(payload.Item2[i]))
                        throw new IOException("Exported brand icon image differs: "+(i+1));
            }finally{Marshal.FreeHGlobal(name);FreeLibrary(h);}
        }
        static byte[] GetResource(IntPtr h,int type,IntPtr name,ushort language){
            var r=FindResourceExW(h,new IntPtr(type),name,language);
            if(r==IntPtr.Zero)throw new Win32Exception(Marshal.GetLastWin32Error());
            uint size=SizeofResource(h,r);
            if(size==0||size>4*1024*1024)throw new IOException("Icon resource out of bounds");
            var p=LockResource(LoadResource(h,r));
            if(p==IntPtr.Zero)throw new Win32Exception(Marshal.GetLastWin32Error());
            var b=new byte[(int)size];Marshal.Copy(p,b,0,b.Length);return b;
        }
        static void Put(IntPtr h,int type,IntPtr name,byte[] data){
            if(!UpdateResourceW(h,new IntPtr(type),name,Lang,data,(uint)data.Length))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]static extern IntPtr BeginUpdateResourceW(string p,bool delete);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]static extern bool UpdateResourceW(IntPtr h,IntPtr type,IntPtr name,ushort lang,byte[] data,uint size);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]static extern bool EndUpdateResourceW(IntPtr h,bool discard);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]static extern IntPtr LoadLibraryExW(string p,IntPtr file,uint opts);
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]static extern IntPtr FindResourceExW(IntPtr h,IntPtr type,IntPtr name,ushort lang);
        [DllImport("kernel32.dll",SetLastError=true)]static extern uint SizeofResource(IntPtr h,IntPtr r);
        [DllImport("kernel32.dll",SetLastError=true)]static extern IntPtr LoadResource(IntPtr h,IntPtr r);
        [DllImport("kernel32.dll",SetLastError=true)]static extern IntPtr LockResource(IntPtr h);
        [DllImport("kernel32.dll",SetLastError=true)]static extern bool FreeLibrary(IntPtr h);
    }
}
