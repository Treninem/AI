using System;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Security.Cryptography;
using System.Collections.Generic;
using Trenvoq.Update.Native;
using Identity = TrenvoqGenerationImageFixtureNative;

public static class TrenvoqSignedAdmissionFixture {
    private static readonly Version Checked = new Version(1,5,0,9);
    private const string Slot = "generation-0000000000000009";
    private static readonly string[] Paths = { "AuroraFox.exe", "api/install_api.ps1", "computer/install_computer.ps1" };

    private static string Sha(byte[] b) { return Convert.ToHexString(SHA256.HashData(b)).ToLowerInvariant(); }
    private static byte[] Sign(RSA key,byte[] b) { return key.SignData(b,HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1); }
    private static object Row(string p,byte[] b) { return new {path=p,size=b.Length,sha256=Sha(b)}; }
    private static byte[] Bridge(byte[] oldBytes) {
        return JsonSerializer.SerializeToUtf8Bytes(new {
            version="1.5.0.5",channel="stable", windows_components = new {
                descriptor = new { schema="trenvoq.windows.components.v1",base_version="1.5.0.4",target_version="1.5.0.5",
                    files = new [] {Row(Paths[0],oldBytes)} }
            }
        });
    }
    private static byte[] Latest(byte[][] bytes,bool addModel=false) {
        var rows = new List<object>();
        var catalogs = new Dictionary<string,object>();
        for (int i=0;i<3;i++) {
            rows.Add(Row(Paths[i],bytes[i]));
            catalogs[Sha(bytes[i])] = new { release_ref="v1.5.0.9", parts=new object[0] };
        }
        if (addModel) rows.Add(Row("core_runtime/engine/aurorafox-core.gguf",new byte[] {1}));
        return JsonSerializer.SerializeToUtf8Bytes(new {
            schema_version=2,version="1.5.0.9",channel="stable",windows_managed=new {
                schema="trenvoq.windows.managed.v2",layout="trenvoq.windows.managed-core.v1",target_version="1.5.0.9",
                min_compatible_version="1.5.0.5",target_commit=new string('a',40),managed_files=rows,blobs=catalogs
            }
        });
    }

    private static void Reject(Action action, string reason) {
        try { action(); } catch(IOException e) { if(e.Message == reason) return; throw; }
        throw new IOException("Unexpected signed admission success: " + reason);
    }

    private const string CaseOnlyWorkspacePolicy =
        "Sibling workspace resolved to a noncanonical child: child_path=False, child_case_only=True, child_volume=True, parent_path=True, parent_volume=True, parent_id=True, parent_length_stable=";

    private static bool IsExpectedWorkspaceCaseAlias(string detail) =>
        detail==CaseOnlyWorkspacePolicy+"True" || detail==CaseOnlyWorkspacePolicy+"False";

    private static void RejectWorkspaceCaseAlias(Action action) {
        try { action(); }
        catch(IOException e) { if(IsExpectedWorkspaceCaseAlias(e.Message)) return; throw; }
        throw new IOException("Unexpected canonical workspace acceptance after a case-only rename");
    }

    public static void CheckDirectoryAnchor() {
        WindowsGenerationStagedAdmission.CheckDirectoryAnchorFixture();
        RejectWorkspaceCaseAlias(()=>{ throw new IOException(CaseOnlyWorkspacePolicy+"True"); });
        if(!IsExpectedWorkspaceCaseAlias(CaseOnlyWorkspacePolicy+"False") ||
                IsExpectedWorkspaceCaseAlias(CaseOnlyWorkspacePolicy.Replace("parent_id=True","parent_id=False")+"True") ||
                IsExpectedWorkspaceCaseAlias(CaseOnlyWorkspacePolicy.Replace("child_volume=True","child_volume=False")+"True") ||
                IsExpectedWorkspaceCaseAlias(CaseOnlyWorkspacePolicy.Replace("child_case_only=True","child_case_only=False")+"True") ||
                IsExpectedWorkspaceCaseAlias("Sibling workspace resolved to a noncanonical child"))
            throw new IOException("Case-only negative fixture must not swallow a different admission failure");
    }

    public static void CheckEnvelope(RSA fixtureKey) {
        var bytes = new [] { new byte[] {1,2,3},new byte[] {4},new byte[] {5} };
        var body = Latest(bytes);
        var sig = Sign(fixtureKey,body);
        var bridge = Bridge(new byte[] {9});
        var old = WindowsGenerationSignedInventory.ReadSignedBridge05(bridge,Sign(fixtureKey,bridge));
        if (old.Sha256 != Sha(new byte[] {9})) throw new IOException("Wrong signed bridge pin");
        var target = WindowsGenerationSignedInventory.ReadSignedManagedTarget(body,sig,Checked);
        if (target.Version != Checked || target.ManifestSha256 != Sha(body) || target.At(0).Sha256 != Sha(bytes[0]))
            throw new IOException("Wrong signed target pin");
        Reject(delegate { WindowsGenerationSignedInventory.ReadSignedManagedTarget(body,sig,new Version(1,5,0,10)); },
            "Not the selected compatible stable managed release");
        var differentSchema = Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(body)
            .Replace("trenvoq.windows.managed.v2","trenvoq.windows.managed.v1"));
        Reject(delegate { WindowsGenerationSignedInventory.ReadSignedManagedTarget(differentSchema,sig,Checked); },
            "Invalid release signature");
        var duplicate = Encoding.UTF8.GetBytes("{\"Version\":\"1.0.0.0\"," + Encoding.UTF8.GetString(body).Substring(1));
        Reject(delegate { WindowsGenerationSignedInventory.ReadSignedManagedTarget(duplicate,Sign(fixtureKey,duplicate),Checked); },
            "Duplicate or case-conflicting signed key");
        var extra = Latest(bytes,true);
        Reject(delegate { WindowsGenerationSignedInventory.ReadSignedManagedTarget(extra,Sign(fixtureKey,extra),Checked); },
            "Managed stage inventory must be complete");

        var wrongHash = (byte[])sig.Clone();
        wrongHash[wrongHash.Length/2] ^= 1;
        Reject(delegate { WindowsGenerationSignedInventory.ReadSignedManagedTarget(body,wrongHash,Checked); },
            "Invalid release signature");
    }

    public static void CheckTransferCatalog(RSA fixtureKey) {
        const int Chunk=16*1024*1024;
        const string NewRef="v1.5.0.9", OldRef="v1.5.0.6";
        const string Root="https://github.com/Treninem/AI/releases/download/";
        // Symbolic digests intentionally test signed shape, not bytes or network.
        var app=new string('a',64);
        var shared=new string('b',64);
        var first=new string('c',64);
        var last=new string('d',64);
        Func<string,int,string> name=(digest,index)=>"tq-v2-"+digest+".part-"+index.ToString("000",System.Globalization.CultureInfo.InvariantCulture);
        Func<string,int,string,int,string,object> part=(whole,index,tag,n,sha)=>new {
            name=name(whole,index), url=Root+tag+"/"+name(whole,index), size=n, sha256=sha
        };
        Func<object[],object[],string,byte[]> signedShape=(appParts,sharedParts,origin)=>JsonSerializer.SerializeToUtf8Bytes(new {
            schema_version=2,version="1.5.0.9",channel="stable",windows_managed=new {
                schema="trenvoq.windows.managed.v2",layout="trenvoq.windows.managed-core.v1",target_version="1.5.0.9",
                min_compatible_version="1.5.0.5",target_commit=new string('a',40),
                managed_files=new object[] {new {path=Paths[0],size=Chunk+1,sha256=app},
                    new {path=Paths[1],size=7,sha256=shared},new {path=Paths[2],size=7,sha256=shared}},
                blobs=new Dictionary<string,object> {
                    {app,new {release_ref=NewRef,parts=appParts}},
                    {shared,new {release_ref=origin,parts=sharedParts}}
                }
            }
        });
        var p0=part(app,0,NewRef,Chunk,first);
        var p1=part(app,1,NewRef,1,last);
        var history=part(shared,0,OldRef,7,shared);
        var ok=signedShape(new [] {p0,p1},new [] {history},OldRef);
        var signature=Sign(fixtureKey,ok);
        var cat=WindowsGenerationSignedInventory.ReadSignedManagedTransferCatalog(ok,signature,Checked);
        if(cat.Target.ManifestSha256!=Sha(ok) || cat.Count!=2 ||
                !cat.TryGet(app,out var a) || a.Count!=2 || a.Length!=Chunk+1 ||
                a.At(0).Index!=0 || a.At(0).Offset!=0 || a.At(0).Length!=Chunk || a.At(0).Sha256!=first ||
                a.At(1).Index!=1 || a.At(1).Offset!=Chunk || a.At(1).Length!=1 || a.At(1).Sha256!=last ||
                !cat.TryGet(shared,out var h) || h.Release!=new Version(1,5,0,6) ||
                h.Count!=1 || h.At(0).Sha256!=shared || h.At(0).Length!=7)
            throw new IOException("Wrong signed transfer catalog");
        Action<byte[],string> rejects=(body,why)=>Reject(delegate {
            WindowsGenerationSignedInventory.ReadSignedManagedTransferCatalog(body,Sign(fixtureKey,body),Checked);
        },why);
        rejects(signedShape(new [] {p1,p0},new [] {history},OldRef),"Noncanonical managed part asset identity");
        rejects(signedShape(new [] {p0,p0},new [] {history},OldRef),"Noncanonical managed part asset identity");
        rejects(signedShape(new [] {p0},new [] {history},OldRef),"Invalid managed part count");
        rejects(signedShape(new [] {p0,part(app,1,NewRef,2,last)},new [] {history},OldRef),"Invalid managed part size");
        rejects(signedShape(new [] {p0,part(app,1,NewRef,1,first)},new [] {history},OldRef),"Inconsistent managed part digest length");
        rejects(signedShape(new [] {p0,part(app,1,NewRef,1,shared)},new [] {history},OldRef),"Inconsistent managed part digest length");
        rejects(signedShape(new [] {p0,p1},new [] {part(shared,0,OldRef,7,last)},OldRef),"Invalid managed part digest");
        rejects(signedShape(new [] {p0,p1},new [] {part(shared,0,"v1.5.0.10",7,shared)},"v1.5.0.10"),"Managed historical release follows target");
        var traversal=Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(ok).Replace(Root+OldRef+"/",Root+OldRef+"/../"));
        rejects(traversal,"Noncanonical managed part asset identity");
        var outside=Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(ok).Replace(Root,"https://github.com/Other/AI/releases/download/"));
        rejects(outside,"Noncanonical managed part asset identity");
        var duplicate=Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(ok)
            .Replace("\"release_ref\":\""+OldRef+"\"", "\"release_ref\":\""+OldRef+"\",\"Release_Ref\":\""+OldRef+"\""));
        rejects(duplicate,"Duplicate or case-conflicting signed key");
        Reject(delegate { WindowsGenerationSignedInventory.ReadSignedManagedTransferCatalog(traversal,signature,Checked); },
            "Invalid release signature");
        Reject(delegate { WindowsGenerationSignedInventory.ReadSignedManagedTransferCatalog(ok,signature,new Version(1,5,0,10)); },
            "Not the selected compatible stable managed release");
    }

    public static void CheckNtfs(string root,string first,string next,RSA fixtureKey) {
        var stage = Path.Combine(root,".tq-generations",Slot);
        Directory.CreateDirectory(Path.Combine(stage,"api"));
        Directory.CreateDirectory(Path.Combine(stage,"computer"));
        var installed = Path.Combine(root,Paths[0]); var planned = Path.Combine(stage,Paths[0]);
        File.Copy(first,installed); File.Copy(next,planned);
        var oldBytes = File.ReadAllBytes(installed);
        var newBytes = File.ReadAllBytes(planned);
        var bytes = new [] {newBytes,new byte[] {11,12},new byte[] {13,14}};
        var bridge = Bridge(oldBytes); var oldSignature = Sign(fixtureKey,bridge);
        var release = Latest(bytes); var signature = Sign(fixtureKey,release);
        var a = Path.Combine(stage,Paths[1]); var b = Path.Combine(stage,Paths[2]);
        File.WriteAllBytes(a,bytes[1]); File.WriteAllBytes(b,bytes[2]);
        using (var anchored = Identity.Open(root,true,false))
        using (var live = Identity.Open(installed,false,true))
        using (var lease = new FileStream(Path.Combine(root,"owner.lease"),FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None)) {
            var extra = Path.Combine(stage,"not-managed.txt"); File.WriteAllText(extra,"unmanaged");
            Reject(delegate {
                using (var bad = WindowsGenerationStagedAdmission.OpenFirstFromBridge(anchored.Handle,live.Handle,
                        lease.SafeFileHandle,Slot,bridge,oldSignature,release,signature,Checked)) {}
            },"Unexpected file in staged generation");
            File.Delete(extra);

            File.WriteAllBytes(b,new byte[] {15,16}); // same length, changed bytes
            Reject(delegate {
                using (var bad = WindowsGenerationStagedAdmission.OpenFirstFromBridge(anchored.Handle,live.Handle,
                        lease.SafeFileHandle,Slot,bridge,oldSignature,release,signature,Checked)) {}
            },"Pinned artifact digest or identity disagrees with signed inventory");
            File.WriteAllBytes(b,bytes[2]);

            using (var accepted = WindowsGenerationStagedAdmission.OpenFirstFromBridge(anchored.Handle,live.Handle,
                    lease.SafeFileHandle,Slot,bridge,oldSignature,release,signature,Checked)) {
                if (accepted.TargetVersion != Checked || accepted.SignedManifestSha256 != Sha(release))
                    throw new IOException("Wrong verified native stage identity");
                bool denied = false;
                try { using (var rival = new FileStream(b,FileMode.Open,FileAccess.Write,FileShare.ReadWrite)) {} }
                catch(IOException) { denied = true; }
                if (!denied) throw new IOException("Native stage capability did not retain aux file write exclusion");

                using (var route = new WindowsGenerationInertPreflight())
                using (var suspended = accepted.PrepareInertTrial(route))
                using (var observed = suspended.DuplicateWaitHandle()) {
                    try {
                        route.Observe(accepted.TargetVersion,250);
                        throw new IOException("Signed but suspended child unexpectedly gave readiness");
                    } catch(TimeoutException) { }
                    accepted.Dispose();
                    if (!WindowsGenerationTrialContainment.WaitForExit(observed,5000))
                        throw new IOException("Staged capability closed pins before fencing its owned trial");
                }
            }
        }
    }
    private static byte[] LatestTransfer(byte[][] data) {
        const string Tag="v1.5.0.9";
        var rows=new List<object>();
        var catalogs=new Dictionary<string,object>(StringComparer.Ordinal);
        for(int i=0;i<3;i++) {
            var sha=Sha(data[i]);
            rows.Add(Row(Paths[i],data[i]));
            var chunks=new List<object>();
            for(int offset=0,index=0;offset<data[i].Length;index++) {
                int count=Math.Min(16*1024*1024,data[i].Length-offset);
                string partHash=Convert.ToHexString(SHA256.HashData(data[i].AsSpan(offset,count))).ToLowerInvariant();
                var leaf="tq-v2-"+sha+".part-"+index.ToString("D3",System.Globalization.CultureInfo.InvariantCulture);
                chunks.Add(new {name=leaf,url="https://github.com/Treninem/AI/releases/download/"+Tag+"/"+leaf,
                    size=count,sha256=partHash});
                offset+=count;
            }
            catalogs[sha]=new {release_ref=Tag,parts=chunks};
        }
        return JsonSerializer.SerializeToUtf8Bytes(new {
            schema_version=2,version="1.5.0.9",channel="stable",windows_managed=new {
                schema="trenvoq.windows.managed.v2",layout="trenvoq.windows.managed-core.v1",target_version="1.5.0.9",
                min_compatible_version="1.5.0.5",target_commit=new string('a',40),managed_files=rows,blobs=catalogs
            }
        });
    }

    private static bool Selected(WindowsGenerationStagedAdmission.ManagedTransferSelection selection,string sha) {
        for(int i=0;i<selection.NeededCount;i++)
            if(selection.NeededAt(i).Sha256==sha) return true;
        return false;
    }

    [System.Runtime.InteropServices.DllImport("kernel32.dll",EntryPoint="CreateHardLinkW",
        CharSet=System.Runtime.InteropServices.CharSet.Unicode,SetLastError=true)]
    [return: System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.Bool)]
    private static extern bool CreateTransferFixtureHardLink(string alias,string target,IntPtr security);

    public static void CheckTransferSource(string root,string first,string next,RSA key) {
        Directory.CreateDirectory(root);
        Directory.CreateDirectory(Path.Combine(root,"api"));
        Directory.CreateDirectory(Path.Combine(root,"computer"));
        Directory.CreateDirectory(Path.Combine(root,"core_runtime","engine"));
        var exe=Path.Combine(root,Paths[0]); var api=Path.Combine(root,Paths[1]); var computer=Path.Combine(root,Paths[2]);
        var model=Path.Combine(root,"core_runtime","engine","aurorafox-core.gguf");
        File.Copy(first,exe);
        var source=File.ReadAllBytes(exe);
        var target=new [] {File.ReadAllBytes(next),new byte[]{7,8},new byte[]{9,10}};
        var bridge=Bridge(source);
        var release=LatestTransfer(target);
        var bridgeSig=Sign(key,bridge);
        var releaseSig=Sign(key,release);
        var sentinel=new byte[] {1,8,2,8};
        File.WriteAllBytes(model,sentinel);
        File.WriteAllBytes(api,new byte[]{7,9});
        using(var modelFence=new FileStream(model,FileMode.Open,FileAccess.Read,FileShare.None))
        using(var pinned=Identity.Open(root,true,false))
        using(var live=Identity.Open(exe,false,true))
        using(var lease=new FileStream(Path.Combine(root,"owner.lease"),FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None)) {
            Func<WindowsGenerationStagedAdmission.ManagedTransferSelection> choose=()=>
                WindowsGenerationStagedAdmission.SelectTransferFromBridge(pinned.Handle,live.Handle,lease.SafeFileHandle,
                    bridge,bridgeSig,release,releaseSig,Checked);
            var all=choose();
            if(all.NeededCount!=3 || !all.LiveAt(2).Missing || all.LiveAt(1).Missing ||
                    all.LiveAt(1).Sha256!=Sha(new byte[]{7,9}) || !Selected(all,Sha(target[1])))
                throw new IOException("Missing leaf or same-size mismatched leaf was not selected");
            File.WriteAllBytes(api,new byte[0]);
            var empty=choose();
            if(empty.LiveAt(1).Missing || empty.LiveAt(1).Length!=0 || empty.LiveAt(1).Sha256!=Sha(new byte[0]))
                throw new IOException("Empty auxiliary was confused with missing");
            File.WriteAllBytes(computer,target[1]);
            var reuse=choose();
            if(reuse.NeededCount!=2 || Selected(reuse,Sha(target[1])) ||
                    !Selected(reuse,Sha(target[0])) || !Selected(reuse,Sha(target[2])))
                throw new IOException("Verified same-content live reuse or deduplicated transfer failed");
            File.WriteAllBytes(api,target[1]);
            File.WriteAllBytes(computer,target[2]);
            var minimal=choose();
            if(minimal.NeededCount!=1 || !Selected(minimal,Sha(target[0])))
                throw new IOException("Existing matching auxiliaries were selected");

            using(var denied=new FileStream(computer,FileMode.Open,FileAccess.ReadWrite,FileShare.None)) {
                bool blocked=false;
                try { choose(); } catch(System.ComponentModel.Win32Exception e) { blocked=e.NativeErrorCode==32; }
                if(!blocked) throw new IOException("Unreadable auxiliary was treated as absent");
            }
            File.Delete(computer);
            if(!CreateTransferFixtureHardLink(computer,api,IntPtr.Zero))
                throw new System.ComponentModel.Win32Exception(System.Runtime.InteropServices.Marshal.GetLastWin32Error());
            Reject(delegate { choose(); },"Reparse, multiply linked or wrong staged object type");
            File.Delete(computer);
            File.WriteAllBytes(computer,target[2]);
            File.WriteAllBytes(computer+":hidden",new byte[] {2});
            Reject(delegate { choose(); },"Managed source has untrusted or unreadable streams");
            File.Delete(computer);
            File.CreateSymbolicLink(computer,api);
            Reject(delegate { choose(); },"Reparse, multiply linked or wrong staged object type");
            File.Delete(computer);
            var wrong=Bridge(new byte[]{1,2,3});
            Reject(delegate {
                WindowsGenerationStagedAdmission.SelectTransferFromBridge(pinned.Handle,live.Handle,lease.SafeFileHandle,
                    wrong,Sign(key,wrong),release,releaseSig,Checked);
            },"Pinned artifact length disagrees with signed inventory");
        }
        if(Sha(File.ReadAllBytes(model))!=Sha(sentinel) || Sha(File.ReadAllBytes(exe))!=Sha(source))
            throw new IOException("Read-only selector changed protected data");
    }

    public static void CheckCacheSession(string root,string first,string next,string privateAnchor,RSA key) {
        Directory.CreateDirectory(root);
        Directory.CreateDirectory(Path.Combine(root,"api"));
        Directory.CreateDirectory(Path.Combine(root,"computer"));
        var exe=Path.Combine(root,Paths[0]); File.Copy(first,exe);
        var source=File.ReadAllBytes(exe);
        var target=new [] {File.ReadAllBytes(next),new byte[]{7,8},new byte[]{9,10}};
        File.WriteAllBytes(Path.Combine(root,Paths[1]),target[1]);
        File.WriteAllBytes(Path.Combine(root,Paths[2]),target[2]);
        var old=Bridge(source);
        var latest=LatestTransfer(target);
        var oldSig=Sign(key,old); var sig=Sign(key,latest);
        var digest=Sha(target[0]);
        var cached=Path.Combine(privateAnchor,"managed-cache",digest,"p-000.ok");
        using(var pins=Identity.Open(root,true,false))
        using(var live=Identity.Open(exe,false,true))
        using(var cachePins=Identity.Open(privateAnchor,true,false))
        using(var lease=new FileStream(Path.Combine(root,"owner.lease"),FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None)) {
            Func<WindowsGenerationStagedAdmission.ManagedCacheSession> begin=()=>
                WindowsGenerationStagedAdmission.ManagedCacheSession.Begin(pins.Handle,live.Handle,lease.SafeFileHandle,
                    cachePins.Handle,old,oldSig,latest,sig,Sha(latest),Checked);
            using(var rejected=begin()) {
                Reject(delegate { rejected.Offset(Sha(target[1]),0); },"Cache call does not name next independently selected part");
                if(rejected.Close(true)) throw new IOException("Nonselected digest opened writer session");
            }
            using(var paused=begin()) {
                if(paused.Offset(digest,0)!=0) throw new IOException("Fresh cache offset was not zero");
                paused.Append(digest,0,0,new [] {target[0][0],target[0][1]});
                if(paused.Close(false)) throw new IOException("Incomplete transfer sealed");
            }
            using(var resumed=begin()) {
                long offset=resumed.Offset(digest,0);
                if(offset!=2) throw new IOException("Cache writer did not resume two bytes");
                while(offset<target[0].Length) {
                    var take=(int)Math.Min(65536,target[0].Length-offset);
                    var block=new byte[take]; Array.Copy(target[0],offset,block,0,take);
                    resumed.Append(digest,0,offset,block); offset+=take;
                }
                resumed.Finish(digest,0);
                if(!resumed.Close(true)) throw new IOException("Verified cache did not seal");
            }
            using(var reuse=begin()) {
                if(reuse.Offset(digest,0)!=target[0].Length) throw new IOException("Sealed verified part was not reusable");
                reuse.Finish(digest,0);
                if(!reuse.Close(true)) throw new IOException("Reused cache did not reverify whole digest");
            }
            if(Sha(File.ReadAllBytes(cached))!=digest || Sha(File.ReadAllBytes(exe))!=Sha(source))
                throw new IOException("Cache session changed source, or sealed incorrect bytes");
            // Independently exercise storage whole hashing across two
            // already verified leaves; their concatenation is not the signed
            // whole. Tiny leaf lengths are fixture-only, not a catalog input.
            var wrongWhole=Sha(new byte[]{1,2,3,5});
            var a=new byte[]{1,2}; var b=new byte[]{3,4};
            var p0=new WindowsGenerationSignedInventory.TransferPart(0,0,a.Length,Sha(a));
            var p1=new WindowsGenerationSignedInventory.TransferPart(1,2,b.Length,Sha(b));
            var wrongBlob=new WindowsGenerationSignedInventory.Blob(wrongWhole,4,Checked,new [] {p0,p1});
            using(var storage=new WindowsManagedCacheStorage(cachePins.Handle)) {
                storage.EnsureContentDirectory(wrongWhole);
                using(var part=storage.OpenIncrementalPart(wrongWhole,0,p0.Length,p0.Sha256)) {
                    part.Append(0,a);
                    part.Finish();
                }
                using(var part=storage.OpenIncrementalPart(wrongWhole,1,p1.Length,p1.Sha256)) {
                    part.Append(0,b);
                    part.Finish();
                }
                try {
                    storage.VerifyWhole(wrongBlob);
                    throw new IOException("Bad whole cache unexpectedly sealed");
                } catch(InvalidDataException e) {
                    if(e.Message!="whole cache digest or length differs from signed asset") throw;
                }
            }
        }
    }

    public static void CheckMaterializeStage(string root,string first,string next,string privateAnchor,string voidStage,
            string generation,RSA key) {
        Directory.CreateDirectory(Path.Combine(root,"api"));
        Directory.CreateDirectory(Path.Combine(root,"computer"));
        Directory.CreateDirectory(Path.Combine(root,"core_runtime","engine"));
        Directory.CreateDirectory(Path.Combine(root,"profile"));
        var exe=Path.Combine(root,Paths[0]); File.Copy(first,exe);
        var source=File.ReadAllBytes(exe);
        var target=new [] {File.ReadAllBytes(next),new byte[]{7,8},new byte[]{9,10}};
        File.WriteAllBytes(Path.Combine(root,Paths[1]),target[1]);
        // Cross-file reuse: computer already holds target API bytes and
        // needs new bytes. Both profile and model are opened with share none.
        File.WriteAllBytes(Path.Combine(root,Paths[2]),target[1]);
        var profile=Path.Combine(root,"profile","chats.json");
        var model=Path.Combine(root,"core_runtime","engine","model.gguf");
        var sentinel=new byte[] {1,8,2,8};
        File.WriteAllBytes(model,sentinel);
        File.WriteAllBytes(profile,sentinel);
        var past=Bridge(source);
        var raw=LatestTransfer(target);
        var pastSig=Sign(key,past); var sig=Sign(key,raw);
        var manifest=Sha(raw);
        var digests=new [] {Sha(target[0]),Sha(target[2])};
        Array.Sort(digests,StringComparer.Ordinal);
        using(var roots=Identity.Open(root,true,false))
        using(var live=Identity.Open(exe,false,true))
        using(var cache=Identity.Open(privateAnchor,true,false))
        using(var owner=new FileStream(Path.Combine(root,"owner.lease"),FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None))
        using(var lockedModel=new FileStream(model,FileMode.Open,FileAccess.Read,FileShare.None))
        using(var lockedProfile=new FileStream(profile,FileMode.Open,FileAccess.Read,FileShare.None)) {
            Func<string,WindowsGenerationStagedAdmission> stage=path=>{
                using(var slot=Identity.Open(path,true,false))
                    return WindowsGenerationStagedAdmission.MaterializeFirstFromBridge(roots.Handle,live.Handle,owner.SafeFileHandle,
                        cache.Handle,slot.Handle,past,pastSig,raw,sig,manifest,Checked);
            };
            bool unavailable=false;
            try { using(var shouldFail=stage(voidStage)) {} }
            catch(System.ComponentModel.Win32Exception e) { unavailable=e.NativeErrorCode==2 || e.NativeErrorCode==3; }
            if(!unavailable || Directory.GetFileSystemEntries(voidStage).Length!=0 ||
                    File.Exists(Path.Combine(root,".tq-generations","pending.v2")))
                throw new IOException("Missing sealed cache wrote stage or checkpoint");
            using(var fetch=WindowsGenerationStagedAdmission.ManagedCacheSession.Begin(roots.Handle,live.Handle,owner.SafeFileHandle,
                    cache.Handle,past,pastSig,raw,sig,manifest,Checked)) {
                foreach(var sha in digests) {
                    var bytes=sha==Sha(target[0])?target[0]:target[2];
                    long offset=fetch.Offset(sha,0);
                    while(offset<bytes.Length) {
                        var take=(int)Math.Min(65536,bytes.Length-offset);
                        var block=new byte[take]; Array.Copy(bytes,offset,block,0,take);
                        fetch.Append(sha,0,offset,block); offset+=take;
                    }
                    fetch.Finish(sha,0);
                }
                if(!fetch.Close(true)) throw new IOException("Cannot seal staged fixture inputs");
            }
            using(var prepared=stage(generation)) {
                if(prepared.SignedManifestSha256!=manifest ||
                        prepared.RecoverInertPending()!=WindowsGenerationStagedAdmission.PendingRecovery.NeedsFreshInertRun)
                    throw new IOException("Materialized stage did not checkpoint bounded pending");
                for(int i=0;i<3;i++)
                    if(Sha(File.ReadAllBytes(Path.Combine(generation,Paths[i])))!=Sha(target[i]))
                        throw new IOException("Materialized fixed output differs");
            }
            Reject(delegate { using(var again=stage(generation)) {} },"Stage slot was not new and empty");
        }
        if(File.Exists(Path.Combine(root,"active")) || Sha(File.ReadAllBytes(model))!=Sha(sentinel) ||
                Sha(File.ReadAllBytes(profile))!=Sha(sentinel) || Sha(File.ReadAllBytes(exe))!=Sha(source))
            throw new IOException("Stage copy altered active state, source app, model or profile");
    }

    [System.Runtime.InteropServices.DllImport("kernel32.dll",EntryPoint="CreateFileW",
        CharSet=System.Runtime.InteropServices.CharSet.Unicode,SetLastError=true)]
    private static extern Microsoft.Win32.SafeHandles.SafeFileHandle OpenFixturePreparationPeer(string path,uint access,
        uint share,IntPtr security,uint disposition,uint flags,IntPtr template);

    public static void CheckSiblingPreparation(string install,string first,string privatePeer,string unknownAclPeer,RSA key) {
        Directory.CreateDirectory(install);
        var exe=Path.Combine(install,Paths[0]); File.Copy(first,exe);
        var pixels=new byte[] {1,8,2,8};
        var privateData=Path.Combine(install,"unrelated-model.gguf");
        File.WriteAllBytes(privateData,pixels);
        var bridge=Bridge(File.ReadAllBytes(exe)); var signature=Sign(key,bridge);
        string name;
        using(var root=Identity.Open(install,true,false))
        using(var live=Identity.Open(exe,false,true))
        using(var protectedData=new FileStream(privateData,FileMode.Open,FileAccess.Read,FileShare.None))
        using(var peer=OpenFixturePreparationPeer(privatePeer,0x200A4,3,IntPtr.Zero,3,0x02200000,IntPtr.Zero))
        using(var unknown=OpenFixturePreparationPeer(unknownAclPeer,0x200A4,3,IntPtr.Zero,3,0x02200000,IntPtr.Zero)) {
            if(peer.IsInvalid || unknown.IsInvalid) throw new IOException("Cannot open fixture preparation anchors");
            Func<WindowsGenerationStagedAdmission.SiblingPreparation> provision=()=>
                WindowsGenerationStagedAdmission.OpenSiblingPreparation(root.Handle,live.Handle,peer,bridge,signature);
            using(var firstUse=provision())
            using(var pin=firstUse.DuplicateWorkspacePin()) {
                name=firstUse.InstallNamespace;
                if(!firstUse.Created || pin.IsInvalid || !Directory.Exists(Path.Combine(privatePeer,name)))
                    throw new IOException("Fresh sibling workspace was not privately created");
            }
            using(var reopened=provision()) {
                if(reopened.Created || reopened.InstallNamespace!=name) throw new IOException("Sibling identity was not deterministic");
            }
            bool badAcl=false;
            try {
                using(var refused=WindowsGenerationStagedAdmission.OpenSiblingPreparation(root.Handle,live.Handle,unknown,bridge,signature)) {}
            } catch(InvalidDataException e) { badAcl=e.Message=="cache owner or private DACL mismatch"; }
            if(!badAcl || Directory.GetFileSystemEntries(unknownAclPeer).Length!=0)
                throw new IOException("Unknown peer ACL admitted preparation or received writes");
            Reject(delegate {
                using(var refused=WindowsGenerationStagedAdmission.OpenSiblingPreparation(root.Handle,live.Handle,root.Handle,bridge,signature)) {}
            },"Preparation peer must be disjoint and same-volume with the pinned install");
            var workspace=Path.Combine(privatePeer,name);
            var rename=Path.Combine(privatePeer,"fixture-sibling-rename");
            Directory.Move(workspace,rename);
            Directory.Move(rename,Path.Combine(privatePeer,name.ToUpperInvariant()));
            RejectWorkspaceCaseAlias(delegate { using(var refused=provision()) {} });
            Directory.Move(Path.Combine(privatePeer,name.ToUpperInvariant()),rename);
            Directory.Move(rename,workspace);
            using(var restored=provision()) {
                if(restored.Created || restored.InstallNamespace!=name)
                    throw new IOException("Restoring exact canonical case did not reopen the original workspace");
            }
            Directory.Delete(workspace);
            File.WriteAllBytes(workspace,new byte[] {1,7,9});
            Reject(delegate { using(var refused=provision()) {} },"Reparse, multiply linked or wrong staged object type");
            if(Sha(File.ReadAllBytes(workspace))!=Sha(new byte[]{1,7,9}))
                throw new IOException("Malformed existing workspace was overwritten");
            File.Delete(workspace);
            var target=Path.Combine(privatePeer,"unrelated-reparse-target");
            Directory.CreateDirectory(target);
            Directory.CreateSymbolicLink(workspace,target);
            Reject(delegate { using(var refused=provision()) {} },"Reparse, multiply linked or wrong staged object type");
            Directory.Delete(workspace);
            if(Directory.GetFileSystemEntries(target).Length!=0) throw new IOException("Provision wrote through a reparse point");
        }
        if(Directory.GetFileSystemEntries(install).Length!=2 ||
                Sha(File.ReadAllBytes(privateData))!=Sha(pixels))
            throw new IOException("Sibling preparation changed predecessor root or unrelated data");
    }

    public static void CheckSiblingLayout(string install,string first,string next,string privatePeer,RSA key) {
        Directory.CreateDirectory(install);
        var exe=Path.Combine(install,Paths[0]); File.Copy(first,exe);
        var oldBytes=File.ReadAllBytes(exe);
        var previous=Bridge(oldBytes); var oldSig=Sign(key,previous);
        var target=new [] {File.ReadAllBytes(next),new byte[]{7,8},new byte[]{9,10}};
        var raw=LatestTransfer(target); var sig=Sign(key,raw);
        var dontTouch=Path.Combine(install,"unrelated-profile.json");
        var sentinel=new byte[] {1,8,2,8};
        File.WriteAllBytes(dontTouch,sentinel);
        using(var roots=Identity.Open(install,true,false))
        using(var live=Identity.Open(exe,false,true))
        using(var profile=new FileStream(dontTouch,FileMode.Open,FileAccess.Read,FileShare.None))
        using(var peer=OpenFixturePreparationPeer(privatePeer,0x200A4,3,IntPtr.Zero,3,0x02200000,IntPtr.Zero))
        using(var prep=WindowsGenerationStagedAdmission.OpenSiblingPreparation(roots.Handle,live.Handle,peer,previous,oldSig)) {
            var sibling=Path.Combine(privatePeer,prep.InstallNamespace);
            var expectedLease=Path.Combine(sibling,"owner.lease");
            bool denied=false;
            try { using(var wrong=prep.OpenPreparationLayout(raw,oldSig,Checked)) {} }
            catch(IOException e) { denied=e.Message=="Invalid release signature"; }
            if(!denied || Directory.GetFileSystemEntries(sibling).Length!=0)
                throw new IOException("Unsigned preparation allocated sibling objects");
            string allocated;
            using(var layout=prep.OpenPreparationLayout(raw,sig,Checked))
            using(var owning=layout.DuplicateLeasePin())
            using(var hold=layout.DuplicateSlotPin())
            using(var cacheAnchor=layout.DuplicateWorkspacePin())
            using(var testCache=new WindowsManagedCacheStorage(cacheAnchor)) {
                allocated=layout.GenerationName;
                var stage=Path.Combine(sibling,".tq-generations",allocated);
                if(owning.IsInvalid || hold.IsInvalid || layout.Catalog.Target.ManifestSha256!=Sha(raw) ||
                    !Directory.Exists(stage) || Directory.GetFileSystemEntries(stage).Length!=0 ||
                    !File.Exists(expectedLease) || !Directory.Exists(Path.Combine(sibling,"managed-cache")))
                    throw new IOException("Owned sibling lease, generations and cache layout incomplete");
                bool rival=false;
                try { using(var competing=prep.OpenPreparationLayout(raw,sig,Checked)) {} }
                catch(System.ComponentModel.Win32Exception e) { rival=e.NativeErrorCode==32; }
                if(!rival || Directory.GetDirectories(Path.Combine(sibling,".tq-generations")).Length!=1)
                    throw new IOException("Sibling lease did not fence simultaneous allocation");
            }
            using(var later=prep.OpenPreparationLayout(raw,sig,Checked)) {
                if(later.GenerationName==allocated) throw new IOException("A closed sibling preparation reused a stage slot");
            }
            if(File.Exists(Path.Combine(sibling,"active")) || File.Exists(Path.Combine(sibling,".tq-generations","pending.v2")) ||
                Directory.GetFileSystemEntries(install).Length!=2 ||
                Directory.Exists(Path.Combine(install,".tq-generations")) || File.Exists(Path.Combine(install,"owner.lease")))
                throw new IOException("Preparation wrote live root or created stage/activation authority");
        }
        if(Sha(File.ReadAllBytes(exe))!=Sha(oldBytes) || Sha(File.ReadAllBytes(dontTouch))!=Sha(sentinel))
            throw new IOException("Preparation mutated previous app or profile");
    }

    // A future disposable sidebar host can pass a digest-addressed byte stream, not
    // a path and not a readiness claim. The native cache remains the verifier.
    public delegate OpenFixtureSidebarBlob PrepareFixtureSidebarFeed(
        byte[] raw, byte[] signature, string publicKey, byte[] proof, Dictionary<string,byte[]> parts);

    private static OpenFixtureSidebarBlob PrepareParentSidebar(
            PrepareFixtureSidebarFeed launch,RSA key,byte[] before,byte[][] target,byte[] raw,byte[] signature) {
        if(target[0].Length>128*1024*1024) throw new IOException("Joined sidebar PE exceeds fixture bound");
        var parts=new Dictionary<string,byte[]>(StringComparer.Ordinal);
        foreach(var bytes in new[]{target[0],target[2]}) {
            var sha=Sha(bytes);
            for(int offset=0,i=0;offset<bytes.Length;i++) {
                int count=Math.Min(16*1024*1024,bytes.Length-offset);
                var part=new byte[count]; Array.Copy(bytes,offset,part,0,count);
                parts.Add("tq-v2-"+sha+".part-"+i.ToString("D3",System.Globalization.CultureInfo.InvariantCulture),part);
                offset+=count;
            }
        }
        var proof=JsonSerializer.SerializeToUtf8Bytes(new {
            version="1.5.0.5",layout="trenvoq.windows.managed-core.v1",component_capable=true,reparse_free=true,
            files=new object[]{
                new{path=Paths[0],state="present",sha256=Sha(before),size=before.Length},
                new{path=Paths[1],state="missing"},
                new{path=Paths[2],state="present",sha256=Sha(target[1]),size=target[1].Length}
            }
        });
        return launch((byte[])raw.Clone(),(byte[])signature.Clone(),key.ExportSubjectPublicKeyInfoPem(),proof,parts)
               ?? throw new IOException("Joined sidebar did not return sealed input");
    }

    public delegate Stream OpenFixtureSidebarBlob(string digest, long signedLength);

    private static void CopyFixtureSidebarBlock(Stream source, byte[] block, int count) {
        int consumed=0;
        while(consumed<count) {
            var read=source.Read(block,consumed,count-consumed);
            if(read<=0 || read>count-consumed) throw new IOException("Incomplete fixture sidebar blob");
            consumed+=read;
        }
    }

    private static void RequireFixtureSidebarEnd(Stream source) {
        if(source.ReadByte()!=-1) throw new IOException("Oversized fixture sidebar blob");
    }

    public static void CheckSidebarIngressContract() {
        var block=new byte[3];
        using(var input=new MemoryStream(new byte[]{1,2,3},false)) {
            CopyFixtureSidebarBlock(input,block,3);
            RequireFixtureSidebarEnd(input);
        }
        if(block[0]!=1 || block[1]!=2 || block[2]!=3) throw new IOException("Wrong fixture sidebar bytes");
        using(var input=new MemoryStream(new byte[]{1,2},false))
            Reject(delegate { CopyFixtureSidebarBlock(input,block,3); },"Incomplete fixture sidebar blob");
        using(var input=new MemoryStream(new byte[]{1,2,3,4},false)) {
            CopyFixtureSidebarBlock(input,block,3);
            Reject(delegate { RequireFixtureSidebarEnd(input); },"Oversized fixture sidebar blob");
        }
    }

    public static void CheckRetainedCacheWire() {
        var nonce=new byte[32]; nonce[0]=1;
        byte[] Frame(uint seq,uint op,byte[] body) {
            var h=new byte[48+body.Length];
            Encoding.ASCII.GetBytes("TQW2").CopyTo(h,0);
            BitConverter.GetBytes(seq).CopyTo(h,4);
            BitConverter.GetBytes(op).CopyTo(h,8);
            BitConverter.GetBytes(body.Length).CopyTo(h,12);
            nonce.CopyTo(h,16);
            body.CopyTo(h,48);
            return h;
        }
        WindowsGenerationStagedAdmission.SiblingPreparation.PreparedLayout.CacheWireFrame Read(byte[] data,uint seq) {
            using(var src=new MemoryStream(data,false))
                return WindowsGenerationStagedAdmission.SiblingPreparation.PreparedLayout.CacheWireFrame.ReadAsync(src,nonce,seq,default).GetAwaiter().GetResult();
        }
        bool Eof(byte[] data) {
            using(var src=new MemoryStream(data,false))
                return WindowsGenerationStagedAdmission.SiblingPreparation.PreparedLayout.CacheWireFrame.AtEofAsync(src,default).GetAwaiter().GetResult();
        }
        var body=new byte[77];
        Encoding.ASCII.GetBytes(new string('a',64)).CopyTo(body,0);
        BitConverter.GetBytes(2).CopyTo(body,64);
        BitConverter.GetBytes(44L).CopyTo(body,68);
        body[76]=63;
        var valid=Read(Frame(2,3,body),2);
        if(valid==null || valid.Operation!=3 || valid.Index!=2 || valid.FileOffset!=44L || valid.Body[76]!=63)
            throw new IOException("Retained cache frame discarded exact append payload");
        if(Read(Frame(2,3,body),3)!=null || Read(Array.Empty<byte>(),1)!=null ||
                Read(Frame(1,10,Array.Empty<byte>()),1)!=null || Read(Frame(2,5,new byte[]{2}),2)!=null ||
                Read(Frame(2,5,new byte[]{1}),2)?.Operation!=5 || !Eof(Array.Empty<byte>()) || Eof(new byte[]{1}))
            throw new IOException("Retained cache frame accepted replay, unsupported record, malformed close or trailing EOF");
        var wrongNonce=Frame(2,3,body); wrongNonce[16]^=1;
        var oversized=Frame(1,1,new byte[518]); BitConverter.GetBytes(Int32.MaxValue).CopyTo(oversized,12);
        var badBegin=Frame(1,1,new byte[518]);
        var torn=Frame(2,3,body); Array.Resize(ref torn,torn.Length-1);
        body[0]=(byte)'/';
        if(Read(wrongNonce,2)!=null || Read(oversized,1)!=null || Read(badBegin,1)!=null ||
                Read(torn,2)!=null || Read(Frame(2,3,body),2)!=null)
            throw new IOException("Retained cache frame accepted foreign nonce, invalid size/path or torn content");
    }

    public static void CheckRetainedCacheRequest(RSA key) {
        var data=new [] {new byte[]{7,1},new byte[]{7,8},new byte[]{9,10}};
        var raw=LatestTransfer(data);
        var sig=Sign(key,raw);
        var digest=Sha(raw);
        WindowsGenerationStagedAdmission.VerifyExactManagedCacheRequest(raw,sig,digest,Checked.ToString(4),digest,Checked);
        Reject(delegate { WindowsGenerationStagedAdmission.VerifyExactManagedCacheRequest(raw,sig,new string('0',64),Checked.ToString(4),digest,Checked); },
            "Managed cache request differs from the native selected target");
        Reject(delegate { WindowsGenerationStagedAdmission.VerifyExactManagedCacheRequest(raw,sig,digest,"1.5.0.10",digest,Checked); },
            "Managed cache request differs from the native selected target");
        var bad=(byte[])sig.Clone(); bad[0]^=1;
        Reject(delegate { WindowsGenerationStagedAdmission.VerifyExactManagedCacheRequest(raw,bad,digest,Checked.ToString(4),digest,Checked); },
            "Invalid release signature");
        data[0][0]^=1;
        var other=LatestTransfer(data);
        Reject(delegate { WindowsGenerationStagedAdmission.VerifyExactManagedCacheRequest(other,Sign(key,other),digest,Checked.ToString(4),digest,Checked); },
            "Managed cache signed bytes differ from the native selected target");
    }

    public static void CheckExternalStagePipeline(string root,string first,string next,string privatePeer,RSA key,bool trial=false,bool expectBoot=false,
            OpenFixtureSidebarBlob openSidebarBlob=null,PrepareFixtureSidebarFeed openFeed=null) {
        Directory.CreateDirectory(Path.Combine(root,"api"));
        Directory.CreateDirectory(Path.Combine(root,"computer"));
        Directory.CreateDirectory(Path.Combine(root,"core_runtime","engine"));
        Directory.CreateDirectory(Path.Combine(root,"profile"));
        var exe=Path.Combine(root,Paths[0]); File.Copy(first,exe);
        var before=File.ReadAllBytes(exe);
        var target=new [] {File.ReadAllBytes(next),new byte[]{7,8},new byte[]{9,10}};
        File.WriteAllBytes(Path.Combine(root,Paths[2]),target[1]); // cross-path cache-free reuse
        var model=Path.Combine(root,"core_runtime","engine","model.gguf");
        var profile=Path.Combine(root,"profile","chats.json");
        var sentinel=new byte[] {1,8,2,8};
        File.WriteAllBytes(model,sentinel);
        File.WriteAllBytes(profile,sentinel);
        var bridge=Bridge(before); var bridgeSig=Sign(key,bridge);
        var latest=LatestTransfer(target); var sig=Sign(key,latest); var digest=Sha(latest);
        using(var roots=Identity.Open(root,true,false))
        using(var live=Identity.Open(exe,false,true))
        using(var m=new FileStream(model,FileMode.Open,FileAccess.Read,FileShare.None))
        using(var p=new FileStream(profile,FileMode.Open,FileAccess.Read,FileShare.None))
        using(var peer=OpenFixturePreparationPeer(privatePeer,0x200A4,3,IntPtr.Zero,3,0x02200000,IntPtr.Zero))
        using(var prep=WindowsGenerationStagedAdmission.OpenSiblingPreparation(roots.Handle,live.Handle,peer,bridge,bridgeSig))
        using(var layout=prep.OpenPreparationLayout(latest,sig,Checked)) {
            var sibling=Path.Combine(privatePeer,prep.InstallNamespace);
            var stage=Path.Combine(sibling,".tq-generations",layout.GenerationName);
            bool noCache=false;
            try { layout.MaterializeSealed(digest); }
            catch(System.ComponentModel.Win32Exception e) { noCache=e.NativeErrorCode==2 || e.NativeErrorCode==3; }
            if(!noCache || Directory.GetFileSystemEntries(stage).Length!=0)
                throw new IOException("Unsealed sibling cache unexpectedly materialized a slot");
            var received=layout.SelectForTransfer(digest);
            if(received.NeededCount!=2 || Selected(received,Sha(target[1])) ||
                    !Selected(received,Sha(target[0])) || !Selected(received,Sha(target[2])))
                throw new IOException("Sibling selector did not reuse local managed bytes");
            if(openFeed!=null) {
                if(openSidebarBlob!=null || !trial || !expectBoot) throw new IOException("Ambiguous joined fixture ingress");
                openSidebarBlob=PrepareParentSidebar(openFeed,key,before,target,latest,sig);
            }
            using(var fetch=layout.OpenRetainedCachePort()) {
                Reject(delegate { using(var replay=layout.OpenRetainedCachePort()) {} },
                    "Retained managed cache port already issued or stage started");
                if(!fetch.BeginManagedCache(latest,sig,digest,Checked.ToString(4)))
                    throw new IOException("Retained cache port did not begin");
                Reject(delegate { layout.MaterializeSealed(digest); },
                    "Sibling staging requires retained cache port verified closed");
                for(int i=0;i<received.NeededCount;i++) {
                    var requested=received.NeededAt(i);
                    var expected=requested.Sha256==Sha(target[0])?target[0]:target[2];
                    // Default mode is the existing in-memory fixture, not a click proof.
                    using(var source=openSidebarBlob==null ? new MemoryStream(expected,false) :
                            openSidebarBlob(requested.Sha256,expected.LongLength)) {
                        if(source==null || !source.CanRead) throw new IOException("Missing fixture sidebar blob");
                        long consumed=0;
                        var block=new byte[65536];
                        for(int chunk=0;chunk<requested.Count;chunk++) {
                            var part=requested.At(chunk);
                            long offset=fetch.ManagedPartOffset(requested.Sha256,chunk);
                            if(part.Offset!=consumed || offset<0 || offset>part.Length)
                                throw new IOException("Unexpected fixture sidebar part geometry");
                            long within=0;
                            while(within<part.Length) {
                                // Already persisted bytes are consumed but not accepted again:
                                // native Finish validates the complete cached part and Close its SHA.
                                bool resumePrefix=within<offset;
                                var count=(int)Math.Min(block.Length,(resumePrefix?offset:part.Length)-within);
                                CopyFixtureSidebarBlock(source,block,count);
                                if(!resumePrefix) {
                                    var exact=count==block.Length?block:new byte[count];
                                    if(!ReferenceEquals(exact,block)) Array.Copy(block,exact,count);
                                    fetch.AppendManagedPart(requested.Sha256,chunk,within,exact);
                                }
                                within+=count; consumed+=count;
                            }
                            fetch.FinishManagedPart(requested.Sha256,chunk);
                        }
                        if(consumed!=expected.LongLength) throw new IOException("Incomplete fixture sidebar part coverage");
                        RequireFixtureSidebarEnd(source);
                    }
                }
                if(!fetch.CloseManagedCache(true)) throw new IOException("Sibling cache did not seal");
                Reject(delegate { fetch.BeginManagedCache(latest,sig,digest,Checked.ToString(4)); },
                    "Retained managed cache begin is one-shot");
            }
            if(trial) {
                Reject(delegate { layout.MaterializeAndRunSiblingOwnedInert(bridge,bridgeSig,latest,bridgeSig,1000); },
                    "Invalid release signature");
                if(Directory.GetFileSystemEntries(stage).Length!=0)
                    throw new IOException("Joined operation wrote before rejecting invalid signature");
                Reject(delegate { using(var missing=layout.TakePostInertOwnership(null)) {} },"No unused exact joined inert observation");
                if(expectBoot) {
                    var proof=layout.MaterializeAndRunSiblingOwnedInert(bridge,bridgeSig,latest,sig,20000);
                    if(proof.ProcessId==0 || proof.CreationFileTime<=0 || proof.ManifestSha256!=digest ||
                            proof.ReleaseVersion!=Checked ||
                            !proof.CanonicalImage.EndsWith("\\AuroraFox.exe",StringComparison.Ordinal))
                        throw new IOException("Wrong owned sibling inert identity");
                    var handoff=layout.TakePostInertOwnership(proof);
                    using(handoff) {
                        handoff.RequireStillOwned();
                        bool writeFenced=false;
                        try { using(var outsideWriter=new FileStream(Path.Combine(stage,Paths[0]),FileMode.Open,FileAccess.Write,FileShare.Read)) {} }
                        catch(IOException e) { writeFenced=(e.HResult & 0xffff)==32; }
                        if(!writeFenced) throw new IOException("Retained native handoff did not fence an external stage writer");
                        Reject(delegate { using(var replay=layout.TakePostInertOwnership(proof)) {} },
                            "No unused exact joined inert observation");
                    }
                    Reject(delegate { handoff.RequireStillOwned(); },"Post-inert ownership is closed");
                } else {
                    bool denied=false;
                    try { layout.MaterializeAndRunSiblingOwnedInert(bridge,bridgeSig,latest,sig,3000); }
                    catch(TimeoutException) { denied=true; }
                    if(!denied) throw new IOException("Silent sibling executable was unexpectedly ready");
                }
                Reject(delegate { layout.MaterializeAndRunSiblingOwnedInert(bridge,bridgeSig,latest,sig,20000); },
                    "Joined sibling stage was already consumed");
            } else { layout.MaterializeSealed(digest); }
            for(int i=0;i<3;i++)
                if(Sha(File.ReadAllBytes(Path.Combine(stage,Paths[i])))!=Sha(target[i]))
                    throw new IOException("Incorrect exact sibling stage file");
            Reject(delegate { layout.MaterializeSealed(digest); },"Sibling stage was already used");

            if(File.Exists(Path.Combine(sibling,"active")) || File.Exists(Path.Combine(sibling,".tq-generations","pending.v2")) ||
                Directory.Exists(Path.Combine(root,".tq-generations")) || File.Exists(Path.Combine(root,"owner.lease")) ||
                File.Exists(Path.Combine(root,"active")) || File.Exists(Path.Combine(root,Paths[1])) ||
                Sha(File.ReadAllBytes(Path.Combine(root,Paths[2])))!=Sha(target[1]))
                throw new IOException("Sibling pipeline changed live locations or created promotion authority");
        }
        if(Sha(File.ReadAllBytes(exe))!=Sha(before) || Sha(File.ReadAllBytes(model))!=Sha(sentinel) ||
                Sha(File.ReadAllBytes(profile))!=Sha(sentinel))
            throw new IOException("Sibling pipeline touched prior app, model or profile");
    }

    public static void CheckInertRun(string root,string first,string next,RSA fixtureKey,bool expectActualBoot) {
        var stage = Path.Combine(root,".tq-generations",Slot);
        Directory.CreateDirectory(Path.Combine(stage,"api"));
        Directory.CreateDirectory(Path.Combine(stage,"computer"));
        var scoped = stage + "-inert-profile";
        var unrelated = stage + "-unrelated";
        Directory.CreateDirectory(scoped);
        Directory.CreateDirectory(unrelated);
        var installed = Path.Combine(root,Paths[0]); var planned = Path.Combine(stage,Paths[0]);
        File.Copy(first,installed); File.Copy(next,planned);
        var protectedName = Path.Combine(root,"old-root-protected");
        File.WriteAllText(protectedName,"old-fixture-pointer");
        var oldBytes = File.ReadAllBytes(installed);
        var candidate = new [] {File.ReadAllBytes(planned),new byte[] {11,12},new byte[] {13,14}};
        File.WriteAllBytes(Path.Combine(stage,Paths[1]),candidate[1]);
        File.WriteAllBytes(Path.Combine(stage,Paths[2]),candidate[2]);
        var old = Bridge(oldBytes); var oldSignature = Sign(fixtureKey,old);
        var latest = Latest(candidate); var latestSignature = Sign(fixtureKey,latest);

        using (var anchored = Identity.Open(root,true,false))
        using (var live = Identity.Open(installed,false,true))
        using (var scratch = Identity.Open(scoped,true,false))
        using (var foreignProfile = Identity.Open(unrelated,true,false))
        using (var lease = new FileStream(Path.Combine(root,"owner.lease"),FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None))
        using (var authorized = WindowsGenerationStagedAdmission.OpenFirstFromBridge(anchored.Handle,live.Handle,
                lease.SafeFileHandle,Slot,old,oldSignature,latest,latestSignature,Checked)) {
            Reject(delegate { authorized.RunOwnedInert(foreignProfile.Handle,2000); },
                "Trial scratch is not the selected private generation sibling");
            if (expectActualBoot) {
                var ready = authorized.RunInertJournaled(scratch.Handle,18000);
                if (ready.ProcessId == 0 || ready.CreationFileTime <= 0 ||
                        ready.ManifestSha256 != Sha(latest) || ready.ReleaseVersion != Checked ||
                        !ready.CanonicalImage.EndsWith(@"generation-0000000000000009\AuroraFox.exe",StringComparison.Ordinal))
                    throw new IOException("Actual signed inert completion did not retain the expected identity");
            } else {
                try {
                    authorized.RunInertJournaled(scratch.Handle,2200);
                    throw new IOException("Benign silent signed process gained readiness");
                } catch (TimeoutException) {
                    // Same production path did resume, but no actual peer proof,
                    // so only exact-child cleanup is allowed.
                }
            }
            if (authorized.RecoverInertPending() != WindowsGenerationStagedAdmission.PendingRecovery.NeedsFreshInertRun)
                throw new IOException("Durable inert outcome attempted to admit product startup");
            var pending = Path.Combine(root,".tq-generations","pending.v2");
            var suffix = expectActualBoot ? "\ninert-observed\n" : "\nprepared\n";
            if (!File.ReadAllText(pending).EndsWith(suffix,StringComparison.Ordinal))
                throw new IOException("Wrong durable outcome of owned inert run");
            if (File.Exists(Path.Combine(root,"active")))
                throw new IOException("First bridge wrote an active pointer");
            Reject(delegate { authorized.RunOwnedInert(scratch.Handle,2000); },
                "No unused signed inert run or bounded deadline");
            if (File.ReadAllText(protectedName) != "old-fixture-pointer")
                throw new IOException("Inert completion modified the fixture pointer");
            if (Directory.GetFiles(scoped,"*",SearchOption.AllDirectories).Length != 0)
                throw new IOException("Inert run created files in isolated profile");
        }
    }

    public static void CheckPendingRecovery(string root,string first,string next,RSA fixtureKey) {
        var store = Path.Combine(root,".tq-generations");
        var stage = Path.Combine(store,Slot);
        Directory.CreateDirectory(Path.Combine(stage,"api"));
        Directory.CreateDirectory(Path.Combine(stage,"computer"));
        var installed = Path.Combine(root,Paths[0]); var planned = Path.Combine(stage,Paths[0]);
        File.Copy(first,installed); File.Copy(next,planned);
        var candidate = new [] {File.ReadAllBytes(planned),new byte[] {11,12},new byte[] {13,14}};
        File.WriteAllBytes(Path.Combine(stage,Paths[1]),candidate[1]);
        File.WriteAllBytes(Path.Combine(stage,Paths[2]),candidate[2]);
        var old = Bridge(File.ReadAllBytes(installed)); var oldSig = Sign(fixtureKey,old);
        var latest = Latest(candidate); var latestSig = Sign(fixtureKey,latest);
        var pending = Path.Combine(store,"pending.v2");
        var leftover = Path.Combine(store,"pending-stage-interrupted");
        var pointer = Path.Combine(root,"active");
        File.WriteAllText(leftover,"partial stage file");
        using (var anchored = Identity.Open(root,true,false))
        using (var live = Identity.Open(installed,false,true))
        using (var lease = new FileStream(Path.Combine(root,"owner.lease"),FileMode.CreateNew,FileAccess.ReadWrite,FileShare.None)) {
            Func<WindowsGenerationStagedAdmission> open = () => WindowsGenerationStagedAdmission.OpenFirstFromBridge(
                anchored.Handle,live.Handle,lease.SafeFileHandle,Slot,old,oldSig,latest,latestSig,Checked);
            using (var before = open()) {
                if (before.RecoverInertPending() != WindowsGenerationStagedAdmission.PendingRecovery.NoPending)
                    throw new IOException("Recovery selected an interrupted uncommitted temp");
                before.CheckpointInertPending();
            }
            // Fresh signed admission uses actual persisted NTFS record, no
            // object reference from the previous in-process authority.
            var committedPending = File.ReadAllText(pending);
            using (var restarted = open()) {
                if (restarted.RecoverInertPending() != WindowsGenerationStagedAdmission.PendingRecovery.NeedsFreshInertRun)
                    throw new IOException("Valid pending intent did not require a fresh trial");
                File.WriteAllText(pending,committedPending.Replace("\nprepared\n","\ninert-observed\n"));
                if (restarted.RecoverInertPending() != WindowsGenerationStagedAdmission.PendingRecovery.NeedsFreshInertRun)
                    throw new IOException("An untrusted durable phase changed admission");
                File.WriteAllText(pending,"READY");
                if (restarted.RecoverInertPending() != WindowsGenerationStagedAdmission.PendingRecovery.Hold)
                    throw new IOException("Malformed pending record was not refused");
                File.WriteAllText(pending,committedPending);
                File.WriteAllText(pointer,"existing authoritative pointer must stay untouched");
                if (restarted.RecoverInertPending() != WindowsGenerationStagedAdmission.PendingRecovery.Hold)
                    throw new IOException("First bridge attempted to interpret existing active state");
                Reject(delegate { restarted.CheckpointInertPending(); },
                    "First-bridge pending journal cannot run with an active pointer");
                if (File.ReadAllText(pointer) != "existing authoritative pointer must stay untouched" ||
                        File.ReadAllText(pending) != committedPending)
                    throw new IOException("Hold branch mutated durable state");
                File.Delete(pointer);
                restarted.CheckpointInertPending(); // replacement case, new nonce
                if (File.ReadAllText(pending) == committedPending ||
                        restarted.RecoverInertPending() != WindowsGenerationStagedAdmission.PendingRecovery.NeedsFreshInertRun)
                    throw new IOException("Pending compare-and-replace did not write the new verified checkpoint");
            }
        }
        if (File.Exists(pointer) || File.ReadAllText(leftover) != "partial stage file")
            throw new IOException("Pending recovery promoted or adopted interrupted temporary content");
    }

}


namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal static void CheckDirectoryAnchorFixture() {
            const string dir=@"\\?\Volume{fixture}\PrivatePeer";
            var before=new FileIdentity(dir,0,9,888,777);
            var grown=new FileIdentity(dir,8192,9,888,777);
            if(!before.SameDirectoryAnchor(grown) || before.Same(grown) ||
                    before.SameDirectoryAnchor(new FileIdentity(dir.ToLowerInvariant(),0,9,888,777)) ||
                    before.SameDirectoryAnchor(new FileIdentity(dir+"-alias",0,9,888,777)) ||
                    before.SameDirectoryAnchor(new FileIdentity(dir,0,10,888,777)) ||
                    before.SameDirectoryAnchor(new FileIdentity(dir,0,9,889,777)) ||
                    before.SameDirectoryAnchor(new FileIdentity(dir,0,9,888,778)))
                throw new IOException("Growing directory and signed file length must use separate identity checks");
        }
    }
}
