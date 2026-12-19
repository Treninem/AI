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
}
