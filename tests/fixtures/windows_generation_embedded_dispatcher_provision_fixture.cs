using System;
using System.Buffers.Binary;
using System.ComponentModel;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using Trenvoq.Update.Native;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;
using Layout=Trenvoq.Update.Native.WindowsGenerationStagedAdmission.SiblingPreparation.PreparedLayout;

public static partial class TrenvoqExternalDispatcherFixture {
    // Portable test of the actual bounded numeric PE resource lookup core;
    // not Windows extraction/rename evidence.
    public static void CheckEmbeddedDirectoryAnchor() => Layout.CheckEmbeddedDirectoryAnchorFixture();

    public static void CheckEmbeddedResource() {
        const int Rva=4096;
        byte[] table=new byte[96];
        byte[] payload=new byte[]{8,4,0,9};
        void Word(int at,uint value) => BinaryPrimitives.WriteUInt32LittleEndian(table.AsSpan(at,4),value);
        // Three directories: RCDATA type, exact product ID, exact language.
        table[14]=1; Word(16,10); Word(20,0x80000018);
        table[38]=1; Word(40,21585); Word(44,0x80000030);
        table[62]=1; Word(64,0x409); Word(68,72);
        Word(72,Rva+88); Word(76,(uint)payload.Length);
        Array.Copy(payload,0,table,88,payload.Length);
        if(!Layout.ReadOwnedDispatcherResource(table,Rva,payload.Length,Hash(payload)).SequenceEqual(payload))
            throw new IOException("Wrong exact PE resource byte selection");
        Expect(()=>Layout.ReadOwnedDispatcherResource(table,Rva,payload.Length,new string('0',64)),"content does not match");
        Expect(()=>Layout.ReadOwnedDispatcherResource(table.AsSpan(0,89),Rva,payload.Length,Hash(payload)),"range/size disagrees");
        Word(64,0x410);
        Expect(()=>Layout.ReadOwnedDispatcherResource(table,Rva,payload.Length,Hash(payload)),"exact signed dispatcher resource ID/language");
        Word(64,0x409); table[62]=2; Word(72,0x409); Word(76,80);
        Expect(()=>Layout.ReadOwnedDispatcherResource(table,Rva,payload.Length,Hash(payload)),"Ambiguous dispatcher resource identity");
    }

    public static void NativeEmbeddedProvision(string ownedTemp,string versionedBridge,string ownedDiagnosticHelper,RSA fixture) {
        byte[] helper=File.ReadAllBytes(ownedDiagnosticHelper);
        string signedResourceSource=Path.Combine(ownedTemp,"versioned-bridge-with-resource.exe");
        File.Copy(versionedBridge,signedResourceSource);
        IntPtr update=BeginUpdateResourceW(signedResourceSource,false);
        if(update==IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
        try {
            if(!UpdateResourceW(update,new IntPtr(10),new IntPtr(21585),0x0409,helper,(uint)helper.Length))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        } catch { EndUpdateResourceW(update,true); throw; }
        if(!EndUpdateResourceW(update,false)) throw new Win32Exception(Marshal.GetLastWin32Error());
        // Signing happens after the resource is embedded: descriptor is
        // detached so the full bridge hash is never self-referential.
        CheckProvisionCase(ownedTemp,signedResourceSource,helper,fixture,false);
        CheckProvisionCase(ownedTemp,signedResourceSource,helper,fixture,true);
    }

    private static void CheckProvisionCase(string ownedTemp,string bridgeWithPayload,byte[] helper,RSA fixture,bool torn) {
        var label=torn?"torn":"fresh";
        var prior=Path.Combine(ownedTemp,"embed-prior-"+label);
        var peer=Path.Combine(ownedTemp,"embed-peer-"+label);
        Directory.CreateDirectory(prior);
        MakePrivateDirectory(peer);
        var rootExe=Path.Combine(prior,Inventory.App);
        File.Copy(bridgeWithPayload,rootExe);
        var old=File.ReadAllBytes(rootExe);
        var untouched=Path.Combine(prior,"test-model.gguf");
        var sentinel=new byte[]{4,1,1,9};
        File.WriteAllBytes(untouched,sentinel);
        byte[] bridge=Bridge(old), target=Target(), bundle=Bundle(old,target,helper);
        byte[] bridgeSig=Sign(fixture,bridge), targetSig=Sign(fixture,target), bundleSig=Sign(fixture,bundle);

        using(var blocker=new FileStream(untouched,FileMode.Open,FileAccess.Read,FileShare.None))
        using(var root=Open(prior,true,0x001200A1,3))
        using(var exe=Open(rootExe,false,0x80120080,1))
        using(var ancestor=Open(peer,true,0x001200A4,3))
        using(var prep=WindowsGenerationStagedAdmission.OpenSiblingPreparation(root,exe,ancestor,bridge,bridgeSig))
        using(var layout=prep.OpenPreparationLayout(target,targetSig,V)) {
            var home=Path.Combine(peer,prep.InstallNamespace);
            var depot=Path.Combine(home,".tq-dispatcher");
            var scratch=Path.Combine(home,".tq-dispatcher-scratch");
            var named=Path.Combine(depot,Inventory.DispatcherLeaf);
            var incoming=Path.Combine(depot,".dispatcher-incoming");
            Action provision=()=>layout.ProvisionEmbeddedDispatcher(bridge,bridgeSig,target,targetSig,bundle,bundleSig);
            if(torn) {
                MakePrivateDirectory(depot);
                MakePrivateDirectory(scratch);
                var partial=new byte[]{8,1,9};
                WritePrivateFixture(incoming,partial);
                Expect(provision,"preexisting or torn workspace");
                if(!File.ReadAllBytes(incoming).SequenceEqual(partial) || File.Exists(named))
                    throw new IOException("Torn embedded provisioning object was adopted, replaced, or cleaned");
            } else {
                var other=(byte[])helper.Clone(); other[0]^=1;
                byte[] wrong=Bundle(old,target,other);
                Expect(()=>layout.ProvisionEmbeddedDispatcher(bridge,bridgeSig,target,targetSig,wrong,Sign(fixture,wrong)),
                    "content does not match signed helper");
                if(Directory.Exists(depot)||Directory.Exists(scratch)) throw new IOException("Wrong signed helper digest caused writes");
                provision();
                if(!File.ReadAllBytes(named).SequenceEqual(helper) || File.Exists(incoming) ||
                        Directory.GetFileSystemEntries(scratch).Length!=0)
                    throw new IOException("Native dispatcher was not sealed byte-for-byte");
                Expect(provision,"preexisting or torn workspace");
                if(!File.ReadAllBytes(named).SequenceEqual(helper)) throw new IOException("Repeated provisioning changed sealed dispatcher");
            }
            if(Directory.GetFileSystemEntries(prior).Length!=2 ||
                    Directory.GetFileSystemEntries(Path.Combine(home,".tq-generations",layout.GenerationName)).Length!=0 ||
                    File.Exists(Path.Combine(home,"active")) || File.Exists(Path.Combine(home,".tq-generations","pending.v2")))
                throw new IOException("Provision touched live install or created activation authority");
        }
        if(!File.ReadAllBytes(untouched).SequenceEqual(sentinel)||!File.ReadAllBytes(rootExe).SequenceEqual(old))
            throw new IOException("Provision changed the protected legacy artifacts");
    }

    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    static extern IntPtr BeginUpdateResourceW(string image,bool deleteExisting);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    static extern bool UpdateResourceW(IntPtr handle,IntPtr type,IntPtr name,ushort language,byte[] data,uint size);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    static extern bool EndUpdateResourceW(IntPtr handle,bool discard);
}


// Test-only partial: proves directory identity and content pins stay distinct.
namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                internal static void CheckEmbeddedDirectoryAnchorFixture() {
                    string path=@"\\?\Volume{fixture}\Owned";
                    var exact=new FileIdentity(path,0,9,888,777);
                    var addedChild=new FileIdentity(path,4096,9,888,777);
                    if(!SameDispatcherDirectory(exact,addedChild) || exact.Same(addedChild) ||
                            SameDispatcherDirectory(exact,new FileIdentity(path+"-alias",0,9,888,777)) ||
                            SameDispatcherDirectory(exact,new FileIdentity(path.ToLowerInvariant(),0,9,888,777)) ||
                            SameDispatcherDirectory(exact,new FileIdentity(path,0,10,888,777)) ||
                            SameDispatcherDirectory(exact,new FileIdentity(path,0,9,889,777)) ||
                            SameDispatcherDirectory(exact,new FileIdentity(path,0,9,888,778)))
                        throw new IOException("Directory metadata changes must not alter, or weaken, object binding");
                }
            }
        }
    }
}
