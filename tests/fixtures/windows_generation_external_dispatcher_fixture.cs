using System;
using System.Buffers.Binary;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Linq;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using Microsoft.Win32.SafeHandles;
using Trenvoq.Update.Native;
using Inventory = Trenvoq.Update.Native.WindowsGenerationSignedInventory;

public static partial class TrenvoqExternalDispatcherFixture {
    static readonly Version V = new Version(1,5,0,9);
    static string Hash(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
    static byte[] Sign(RSA key,byte[] bytes) => key.SignData(bytes,HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1);
    static object Row(string p,byte[] b) => new {path=p,size=b.Length,sha256=Hash(b)};
    static byte[] Bridge(byte[] old) => JsonSerializer.SerializeToUtf8Bytes(new {
        version="1.5.0.5",channel="stable",windows_components=new {descriptor=new {
            schema="trenvoq.windows.components.v1",base_version="1.5.0.4",target_version="1.5.0.5",files=new [] {Row(Inventory.App,old)}
        }}
    });
    static byte[] Target() {
        var values=new[] {new byte[]{7,8},new byte[]{2,1},new byte[]{9,4}};
        var names=new[] {Inventory.App,Inventory.Api,Inventory.Computer};
        var blobs=new Dictionary<string,object>();
        for(int i=0;i<values.Length;++i) {
            var digest=Hash(values[i]);
            var leaf="tq-v2-"+digest+".part-000";
            blobs.Add(digest,new {release_ref="v1.5.0.9",parts=new[] {
                new {name=leaf,url="https://github.com/Treninem/AI/releases/download/v1.5.0.9/"+leaf,size=values[i].Length,sha256=digest}
            }});
        }
        return JsonSerializer.SerializeToUtf8Bytes(new {schema_version=2,version=V.ToString(),channel="stable",
            windows_managed=new {schema="trenvoq.windows.managed.v2",layout="trenvoq.windows.managed-core.v1",
                target_version=V.ToString(),min_compatible_version="1.5.0.5",target_commit=new string('a',40),
                managed_files=names.Select((p,i)=>Row(p,values[i])).ToArray(),blobs=blobs}
            });
    }
    static byte[] Bundle(byte[] old,byte[] target,byte[] helper) => JsonSerializer.SerializeToUtf8Bytes(new {
        schema="trenvoq.windows.dispatcher.bundle.v2",channel="stable",bridge_version="1.5.0.5",bridge_sha256=Hash(old),
        target_version=V.ToString(),target_manifest_sha256=Hash(target),helper=Row(Inventory.DispatcherLeaf,helper)
    });
    static void Expect(Action body,string detail) {
        try { body(); }
        catch(IOException e) { if(e.Message.Contains(detail,StringComparison.Ordinal)) return; throw; }
        throw new IOException("Expected external dispatcher denial: "+detail);
    }

    public static void CheckAuthenticatedDispatcherFrame(RSA fixture) {
        var raw=Target(); var signature=Sign(fixture,raw);
        var selected=Inventory.ReadSignedManagedTransferCatalog(raw,signature,V).Target;
        var wire=WindowsGenerationTrialContainment.EncodePreparedInventoryDiagnostic(raw,signature,selected);
        uint Word(int at) => BinaryPrimitives.ReadUInt32LittleEndian(wire.AsSpan(at,4));
        if(wire.Length!=32+raw.Length+512 || Encoding.ASCII.GetString(wire,0,4)!="TQD1" ||
                Word(4)!=2 || Word(8)!=raw.Length || Word(12)!=512 ||
                Word(16)!=1 || Word(20)!=5 || Word(24)!=0 || Word(28)!=9 ||
                !wire.AsSpan(32,raw.Length).SequenceEqual(raw) || !wire.AsSpan(32+raw.Length).SequenceEqual(signature))
            throw new IOException("Owned frame did not encode the exact selected target");
        var reformatted=Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(raw)+"\\n");
        Expect(()=>WindowsGenerationTrialContainment.EncodePreparedInventoryDiagnostic(reformatted,
            Sign(fixture,reformatted),selected),"differs from the authenticated inventory");
    }

    public static void CheckBundle(RSA fixture) {
        var bridge=new byte[]{2,4}; var helper=new byte[]{9,4}; var target=Target();
        var bridgeRaw=Bridge(bridge);
        var previous=Inventory.ReadSignedBridge05(bridgeRaw,Sign(fixture,bridgeRaw));
        var selected=Inventory.ReadSignedManagedTransferCatalog(target,Sign(fixture,target),V).Target;
        var bundle=Bundle(bridge,target,helper);
        var sig=Sign(fixture,bundle);
        var observed=Inventory.ReadSignedExternalDispatcherBundle(bundle,sig,previous,selected);
        if(observed.Sha256!=Hash(helper)||observed.Length!=helper.Length) throw new IOException("Wrong signed helper");
        var reformatted=Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(target)+"\n");
        var sameVersion=Inventory.ReadSignedManagedTransferCatalog(reformatted,Sign(fixture,reformatted),V).Target;
        Expect(()=>Inventory.ReadSignedExternalDispatcherBundle(bundle,sig,previous,sameVersion),
            "not bound to the exact bridge and signed target bytes");
        var contaminated=(byte[])sig.Clone(); contaminated[0]^=1;
        Expect(()=>Inventory.ReadSignedExternalDispatcherBundle(bundle,contaminated,previous,selected),"Invalid release signature");
    }

    public static void Native(string ownedTemp,string versionedBridge,string ownedDiagnosticHelper,RSA fixture) {
        var prior=Path.Combine(ownedTemp,"external-dispatcher-legacy");
        var peer=Path.Combine(ownedTemp,"external-dispatcher-private");
        Directory.CreateDirectory(prior);
        MakePrivateDirectory(peer);
        var rootExe=Path.Combine(prior,Inventory.App);
        File.Copy(versionedBridge,rootExe);
        var old=File.ReadAllBytes(rootExe); var helper=File.ReadAllBytes(ownedDiagnosticHelper);
        var sentinel=Path.Combine(prior,"test-unrelated-profile.json");
        var unchanged=new byte[]{1,8,2,8};
        File.WriteAllBytes(sentinel,unchanged);
        var bridge=Bridge(old); var bridgeSig=Sign(fixture,bridge);
        var target=Target(); var targetSig=Sign(fixture,target);
        var bundle=Bundle(old,target,helper); var bundleSig=Sign(fixture,bundle);
        var altered=Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(target)+"\n");
        var alteredBundle=Bundle(old,altered,helper);

        using(var blocker=new FileStream(sentinel,FileMode.Open,FileAccess.Read,FileShare.None))
        using(var source=Open(prior,true,0x001200A1,3))
        using(var exe=Open(rootExe,false,0x80120080,1))
        using(var ancestor=Open(peer,true,0x001200A4,3))
        using(var prep=WindowsGenerationStagedAdmission.OpenSiblingPreparation(source,exe,ancestor,bridge,bridgeSig))
        using(var layout=prep.OpenPreparationLayout(target,targetSig,V)) {
            var home=Path.Combine(peer,prep.InstallNamespace);
            var depot=Path.Combine(home,".tq-dispatcher");
            var scratch=Path.Combine(home,".tq-dispatcher-scratch");
            Func<WindowsGenerationTrialContainment.DispatcherInventoryDiagnostic> launch=()=>
                WindowsGenerationTrialContainment.RunAuthenticatedDispatcher(layout,bridge,bridgeSig,
                    target,targetSig,bundle,bundleSig,15000,persistentProbe:true);
            bool cancelled=false;
            try {
                WindowsGenerationTrialContainment.RunAuthenticatedDispatcher(layout,bridge,bridgeSig,
                    target,targetSig,bundle,bundleSig,15000,persistentProbe:true,
                    cancel:new System.Threading.CancellationToken(true));
            } catch(OperationCanceledException) { cancelled=true; }
            if(!cancelled) throw new IOException("Cancelled persistent helper attempted ownership");
            Expect(()=>WindowsGenerationTrialContainment.RunAuthenticatedDispatcher(layout,bridge,bridgeSig,
                altered,Sign(fixture,altered),alteredBundle,Sign(fixture,alteredBundle),15000),
                "does not match prepared bridge/target");
            bool missing=false;
            try { launch(); } catch(Win32Exception e) { missing=e.NativeErrorCode==2 || e.NativeErrorCode==3; }
            if(!missing || Directory.Exists(depot)) throw new IOException("Missing helper was not read-only denied");
            MakePrivateDirectory(depot);
            MakePrivateDirectory(scratch);
            WritePrivateFixture(Path.Combine(depot,Inventory.DispatcherLeaf),helper);
            if(launch()!=WindowsGenerationTrialContainment.DispatcherInventoryDiagnostic.Rejected)
                throw new IOException("Production helper should reject the exact ephemeral fixture-signed inventory");
            Expect(()=>launch(),"operation already consumed");
            var slot=Path.Combine(home,".tq-generations",layout.GenerationName);
            if(Directory.GetFileSystemEntries(scratch).Length!=0 || Directory.GetFileSystemEntries(slot).Length!=0 ||
                    File.Exists(Path.Combine(home,"active")) || File.Exists(Path.Combine(home,".tq-generations","pending.v2")) ||
                    Directory.GetFileSystemEntries(prior).Length!=2 ||
                    Directory.Exists(Path.Combine(prior,".tq-dispatcher")) || File.Exists(Path.Combine(prior,"owner.lease")))
                throw new IOException("Dispatcher touched prior installation or staged activation state");
        }
        if(!File.ReadAllBytes(sentinel).SequenceEqual(unchanged) || !File.ReadAllBytes(rootExe).SequenceEqual(old))
            throw new IOException("Original bridge or sentinel changed");
    }

    static SafeFileHandle Open(string path,bool dir,uint access,uint share) {
        var f=CreateFileW(path,access,share,IntPtr.Zero,3,dir?0x02200000u:0x00200000u,IntPtr.Zero);
        if(f.IsInvalid) {
            int error=Marshal.GetLastWin32Error(); f.Dispose(); throw new Win32Exception(error);
        }
        return f;
    }
    static void MakePrivateDirectory(string path) {
        var descriptor=WindowsManagedCacheStorage.AllocatePrivateWorkspaceDescriptor(true);
        try {
            var attrs=new Security {Length=(uint)Marshal.SizeOf<Security>(),Descriptor=descriptor};
            if(!CreateDirectoryW(path,ref attrs)) throw new Win32Exception(Marshal.GetLastWin32Error());
        } finally { WindowsManagedCacheStorage.FreePrivateWorkspaceDescriptor(descriptor); }
    }
    static void WritePrivateFixture(string path,byte[] bytes) {
        var descriptor=WindowsManagedCacheStorage.AllocatePrivateWorkspaceDescriptor(false);
        var memory=Marshal.AllocHGlobal(Marshal.SizeOf<Security>());
        try {
            Marshal.StructureToPtr(new Security {Length=(uint)Marshal.SizeOf<Security>(),Descriptor=descriptor},memory,false);
            using(var h=CreateFileW(path,0x40000000,0,memory,1,0x00200000,IntPtr.Zero)) {
                if(h.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                using(var stream=new FileStream(h,FileAccess.Write)) stream.Write(bytes,0,bytes.Length);
            }
        } finally { Marshal.FreeHGlobal(memory); WindowsManagedCacheStorage.FreePrivateWorkspaceDescriptor(descriptor); }
    }

    [StructLayout(LayoutKind.Sequential)] struct Security { public uint Length; public IntPtr Descriptor; public int Inherit; }
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr security,uint disposition,uint flags,IntPtr template);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    static extern bool CreateDirectoryW(string path,ref Security security);
}
