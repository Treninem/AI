using System;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Collections.Generic;
using System.Security.Cryptography;

namespace Trenvoq.Update.Native {
    // Internal product trust anchor, byte-for-byte SPKI from update/release_public.pub.
    // No caller-supplied key, external key path, test fallback or custom crypto.
    internal static class WindowsGenerationSignedInventory {
        private const string ReleaseDerBase64 = "MIICIjANBgkqhkiG9w0BAQEFAAOCAg8AMIICCgKCAgEAzSvge0quLizzl7Vy58VBZcpWX6VEjVXGTsHvBKTsiw/wNI9xTBEse10jxmXV+ZxLwp5fEqjVczK7aHbFnPKYm9wnmuKBlczauGyj2/se+2DDRLLcZ0Zw+FWE7RcqJjL9+Cwx5v2ZMWdrQZsmJosQenIENL7DrGDurIS7vRAgDIxrkAKp3cFXZ4R3pA7EI/LQCUeRDeTE0HsWgLYHpnDs3Adf/jL5fKi39MF+K9PMOufgn6H/7g/J222zwWSluAvqOpHAFWDHR6sDXh/utfXnUmbDmfZkudEMuo7uXDIfPsOqcbP+q8xQLXcnoevs4cESEyruSI8kRsESXQk9HRNXZbrOPn3lz1Hh7hL5jWPPDAxA+sTyr3MzNXs7S+S+dD6NVetZBtL4v1l0i8Raqu54kGfwC19R6iEaAP0sZb1AqppD12r9rkAh86xHeUbgnYS3VCiO+6dnk7d6vIhmgN78Gt0gLri/9IYPX4/MyzDd9ueE/D5hnVVRT3e3Z01wrQ/sr2M5NTAxnlCD+Q5rzSj2MNi/cB8Kzd7TrelWJKS3MFlKISk14UzNeX98BtbgIXkzBHKC57FIf92wp/85eQgMPlrxmrF5Lzd0kDOU0iwOjcrX562HmfAdMGFRrEwrGq+ZIiQnBE1zOR8HpijdwIYIDCUtHuApQ0sGRKRqbCQNo6sCAwEAAQ==";
        private const int ManifestLimit = 8 * 1024 * 1024;
        private const long TotalLimit = 272L * 1024 * 1024;
        internal const string App = "AuroraFox.exe";
        internal const string Api = "api/install_api.ps1";
        internal const string Computer = "computer/install_computer.ps1";

        internal sealed class Row {
            internal readonly string Path, Sha256;
            internal readonly long Length;
            internal Row(string path, long length, string sha256) { Path = path; Length = length; Sha256 = sha256; }
        }

        internal sealed class Target {
            internal readonly Version Version;
            internal readonly string ManifestSha256, Commit;
            // Keep canonical order private; only fixed index/length reads.
            private readonly Row[] files;
            internal Target(Version version, string digest, string commit, Row[] rows) {
                Version = version; ManifestSha256 = digest; Commit = commit; files = (Row[])rows.Clone();
            }
            internal Row At(int index) { return files[index]; }
        }

        internal static Row ReadSignedBridge05(byte[] raw, byte[] signature) {
            using (var doc = Authenticate(raw, signature, out _)) {
                var root = doc.RootElement;
                if (Text(root, "channel") != "stable" || Text(root, "version") != "1.5.0.5")
                    throw Reject("Not the signed stable 05 bootstrap");
                var wrapper = root.GetProperty("windows_components");
                var descriptor = wrapper.GetProperty("descriptor");
                if (Text(descriptor, "schema") != "trenvoq.windows.components.v1" ||
                        Text(descriptor, "base_version") != "1.5.0.4" || Text(descriptor, "target_version") != "1.5.0.5")
                    throw Reject("Not the exact signed 04-to-05 predecessor");
                var rows = descriptor.GetProperty("files");
                if (rows.ValueKind != JsonValueKind.Array || rows.GetArrayLength() > 16384)
                    throw Reject("Invalid bridge inventory");
                var paths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                Row exact = null;
                foreach (var row in rows.EnumerateArray()) {
                    var path = Text(row, "path");
                    if (!paths.Add(path)) throw Reject("Ambiguous bridge inventory path");
                    if (path == App) exact = ReadRow(row, App);
                }
                if (exact == null) throw Reject("No exact signed bridge root executable");
                return exact;
            }
        }

        internal const string DispatcherLeaf = "TrenvoqManagedDispatcher.exe";

        // Independent, purpose-bound descriptor for a single immutable helper.
        // No locator, command line, package key override, or activation authority.
        internal static Row ReadSignedDispatcherBundle(byte[] raw, byte[] signature, Row signedBridge) {
            if (signedBridge == null || raw == null || raw.Length > 16384)
                throw Reject("Missing bounded dispatcher bundle");
            using (var doc = Authenticate(raw, signature, out _)) {
                var j = doc.RootElement;
                Keys(j, "schema", "channel", "bridge_version", "bridge_sha256", "helper");
                if (Text(j,"schema") != "trenvoq.windows.dispatcher.bundle.v1" ||
                        Text(j,"channel") != "stable" || Text(j,"bridge_version") != "1.5.0.5" ||
                        Text(j,"bridge_sha256") != signedBridge.Sha256 || signedBridge.Path != App)
                    throw Reject("Dispatcher bundle is not bound to the exact bridge");
                var helper = j.GetProperty("helper");
                Keys(helper, "path", "size", "sha256");
                if (Text(helper,"path") != DispatcherLeaf ||
                        !helper.GetProperty("size").TryGetInt64(out long size) || size <= 0 || size > 32L * 1024 * 1024)
                    throw Reject("Unexpected dispatcher bundle image");
                string digest = Text(helper,"sha256");
                if (!LowerHex(digest,64)) throw Reject("Invalid dispatcher bundle digest");
                return new Row(DispatcherLeaf,size,digest);
            }
        }

        // A v1 diagnostic bundle is not interchangeable with this external
        // capability: the latter is bound to the exact signed target bytes.
        internal static Row ReadSignedExternalDispatcherBundle(byte[] raw, byte[] signature, Row signedBridge, Target signedTarget) {
            if (signedBridge == null || signedTarget == null || raw == null || raw.Length > 16384)
                throw Reject("Missing bounded external dispatcher bundle");
            using (var doc = Authenticate(raw, signature, out _)) {
                var j = doc.RootElement;
                Keys(j, "schema", "channel", "bridge_version", "bridge_sha256", "target_version", "target_manifest_sha256", "helper");
                if (Text(j,"schema") != "trenvoq.windows.dispatcher.bundle.v2" ||
                        Text(j,"channel") != "stable" || Text(j,"bridge_version") != "1.5.0.5" ||
                        Text(j,"bridge_sha256") != signedBridge.Sha256 || signedBridge.Path != App ||
                        Text(j,"target_version") != signedTarget.Version.ToString() ||
                        Text(j,"target_manifest_sha256") != signedTarget.ManifestSha256)
                    throw Reject("External dispatcher bundle is not bound to the exact bridge and signed target bytes");
                var helper = j.GetProperty("helper");
                Keys(helper, "path", "size", "sha256");
                if (Text(helper,"path") != DispatcherLeaf ||
                        !helper.GetProperty("size").TryGetInt64(out long size) || size <= 0 || size > 32L * 1024 * 1024)
                    throw Reject("Unexpected external dispatcher bundle image");
                string digest = Text(helper,"sha256");
                if (!LowerHex(digest,64)) throw Reject("Invalid external dispatcher bundle digest");
                return new Row(DispatcherLeaf,size,digest);
            }
        }

        // A separate detached production purpose. Neither v1 nor v2 can be
        // interpreted as this role, even for an otherwise valid helper.
        internal sealed class RetainedCacheLaunchDescriptor {
            internal readonly Row Owner,Helper;
            internal readonly Target Target;
            RetainedCacheLaunchDescriptor(Row owner,Row helper,Target target) {
                Owner=owner;Helper=helper;Target=target;
            }

            internal static RetainedCacheLaunchDescriptor Read(byte[] signedBridge,byte[] bridgeSignature,
                    byte[] signedTarget,byte[] targetSignature,Version checkedLatest,byte[] raw,byte[] signature) {
                if(raw==null||raw.Length>16384)throw Reject("Missing bounded managed-cache helper descriptor");
                using(var doc=Authenticate(raw,signature,out _)) {
                    var j=doc.RootElement;
                    Keys(j,"schema","purpose","channel","bridge_version","bridge_sha256","target_version","target_manifest_sha256","helper");
                    if(Text(j,"schema")!="trenvoq.windows.dispatcher.bundle.v3"||
                        Text(j,"purpose")!="managed-retained-cache"||Text(j,"channel")!="stable"||
                        Text(j,"bridge_version")!="1.5.0.5")
                        throw Reject("Not the signed managed-cache helper purpose");
                    var owner=ReadSignedBridge05(signedBridge,bridgeSignature);
                    var target=ReadSignedManagedTransferCatalog(signedTarget,targetSignature,checkedLatest).Target;
                    if(Text(j,"bridge_sha256")!=owner.Sha256||Text(j,"target_version")!=target.Version.ToString()||
                        Text(j,"target_manifest_sha256")!=target.ManifestSha256)
                        throw Reject("Managed-cache helper descriptor binding was substituted");
                    var row=j.GetProperty("helper");
                    Keys(row,"path","size","sha256");
                    var digest=Text(row,"sha256");
                    if(Text(row,"path")!=DispatcherLeaf||
                        !row.GetProperty("size").TryGetInt64(out long size)||size<=0||size>32L*1024*1024||
                        !LowerHex(digest,64))
                        throw Reject("Unexpected signed managed-cache helper image");
                    return new RetainedCacheLaunchDescriptor(owner,new Row(DispatcherLeaf,size,digest),target);
                }
            }
        }

        // A signed proposed version, not a discovery/latest assertion. The
        // admitted app owner and independently signed bundle bind this exact
        // version again before any fixture helper can observe custody.
        internal static Version ReadSignedRetainedBootstrapTargetVersion(byte[] raw,byte[] signature) {
            using var doc=Authenticate(raw,signature,out _);
            return PeVersion(Text(doc.RootElement,"version"));
        }

        internal static Target ReadSignedManagedTarget(byte[] raw, byte[] signature, Version checkedLatest) {
            using (var doc = Authenticate(raw, signature, out var digest))
                return ReadManagedTarget(doc.RootElement, digest, checkedLatest);
        }

        private static Target ReadManagedTarget(JsonElement root,string digest,Version checkedLatest) {
            var managed = root.GetProperty("windows_managed");
            Keys(managed, "schema", "target_version", "target_commit", "min_compatible_version", "layout", "managed_files", "blobs");
            var target = PeVersion(Text(root, "version"));
            var minimum = PeVersion(Text(managed, "min_compatible_version"));
            if (root.GetProperty("schema_version").GetInt32() != 2 || Text(root, "channel") != "stable" ||
                    Text(managed, "schema") != "trenvoq.windows.managed.v2" ||
                    Text(managed, "layout") != "trenvoq.windows.managed-core.v1" ||
                    Text(managed, "target_version") != target.ToString() || target != checkedLatest ||
                    minimum != new Version(1,5,0,5) || target <= minimum)
                throw Reject("Not the selected compatible stable managed release");
            var commit = Text(managed, "target_commit");
            if (!LowerHex(commit,40)) throw Reject("Malformed signed commit identity");
            var rawFiles = managed.GetProperty("managed_files");
            if (rawFiles.ValueKind != JsonValueKind.Array || rawFiles.GetArrayLength() != 3)
                throw Reject("Managed stage inventory must be complete");
            var files = new Dictionary<string,Row>(StringComparer.Ordinal);
            long total = 0;
            foreach (var value in rawFiles.EnumerateArray()) {
                var path = Text(value,"path");
                var row = ReadRow(value,path);
                if (files.ContainsKey(path)) throw Reject("Repeated managed stage inventory path");
                files.Add(path,row);
                total += row.Length;
            }
            if (total > TotalLimit) throw Reject("Managed stage exceeds total limit");
            var ordered = new [] {files[App],files[Api],files[Computer]};

            // The native consumer does not use network locators. It binds
            // transport catalog membership only; stage bytes below are read
            // from pinned files, never from paths or URLs in the envelope.
            var blobs = managed.GetProperty("blobs");
            if (blobs.ValueKind != JsonValueKind.Object) throw Reject("Missing managed blob catalog");
            var distinct = new Dictionary<string,long>(StringComparer.Ordinal);
            foreach (var item in ordered) {
                if (distinct.TryGetValue(item.Sha256,out var previous) && previous != item.Length)
                    throw Reject("Inconsistent managed blob length");
                distinct[item.Sha256] = item.Length;
            }
            int count = 0;
            foreach (var blob in blobs.EnumerateObject()) {
                if (!distinct.ContainsKey(blob.Name)) throw Reject("Unexpected managed blob");
                count++;
            }
            if (count != distinct.Count) throw Reject("Missing managed blob");
            return new Target(target,digest,commit,ordered);
        }

        private const int TransferChunk = 16 * 1024 * 1024;
        private const string TransferRoot = "https://github.com/Treninem/AI/releases/download/";

        // Interprets authenticated metadata only. No path, URL or install
        // capability is exposed by this type; a native selector is separate.
        internal sealed class TransferCatalog {
            internal readonly Target Target;
            private readonly Dictionary<string,Blob> byDigest;
            internal TransferCatalog(Target target,Dictionary<string,Blob> files) {
                Target=target;
                byDigest=new Dictionary<string,Blob>(files,StringComparer.Ordinal);
            }
            internal int Count { get { return byDigest.Count; } }
            internal bool TryGet(string sha,out Blob blob) { return byDigest.TryGetValue(sha,out blob); }
        }

        internal sealed class Blob {
            internal readonly string Sha256;
            internal readonly long Length;
            internal readonly Version Release;
            private readonly TransferPart[] parts;
            internal Blob(string sha,long length,Version release,TransferPart[] source) {
                Sha256=sha; Length=length; Release=release; parts=(TransferPart[])source.Clone();
            }
            internal int Count { get { return parts.Length; } }
            internal TransferPart At(int index) { return parts[index]; }
        }

        internal sealed class TransferPart {
            internal readonly int Index, Length;
            internal readonly long Offset;
            internal readonly string Sha256;
            internal TransferPart(int index,long offset,int length,string sha) {
                Index=index; Offset=offset; Length=length; Sha256=sha;
            }
        }

        internal static TransferCatalog ReadSignedManagedTransferCatalog(byte[] raw,byte[] signature,Version checkedLatest) {
            // Authenticate once, then derive both inventories from the same
            // immutable snapshot and raw digest. No alternate trust port.
            using (var doc=Authenticate(raw,signature,out var digest)) {
                var root=doc.RootElement;
                var target=ReadManagedTarget(root,digest,checkedLatest);
                var catalog=root.GetProperty("windows_managed").GetProperty("blobs");
                var byDigest=new Dictionary<string,Blob>(StringComparer.Ordinal);
                var perChunkLength=new Dictionary<string,int>(StringComparer.Ordinal);
                long total=0;
                for(int f=0;f<3;f++) {
                    var whole=target.At(f);
                    perChunkLength[whole.Sha256]=checked((int)whole.Length);
                }
                for(int f=0;f<3;f++) {
                    var item=target.At(f);
                    if(byDigest.ContainsKey(item.Sha256)) continue; // same digest and length already checked
                    var metadata=catalog.GetProperty(item.Sha256);
                    Keys(metadata,"release_ref","parts");
                    var tag=Text(metadata,"release_ref");
                    if(!tag.StartsWith("v",StringComparison.Ordinal))
                        throw Reject("Invalid managed historical release");
                    var origin=PeVersion(tag.Substring(1));
                    if(origin>target.Version) throw Reject("Managed historical release follows target");
                    var input=metadata.GetProperty("parts");
                    int count=(int)((item.Length+TransferChunk-1)/TransferChunk);
                    if(count<1 || count>16 || input.ValueKind!=JsonValueKind.Array || input.GetArrayLength()!=count)
                        throw Reject("Invalid managed part count");
                    var parts=new TransferPart[count];
                    long offset=0;
                    for(int i=0;i<count;i++) {
                        var part=input[i];
                        Keys(part,"name","url","size","sha256");
                        var name="tq-v2-"+item.Sha256+".part-"+i.ToString("000",System.Globalization.CultureInfo.InvariantCulture);
                        if(Text(part,"name")!=name || Text(part,"url")!=TransferRoot+tag+"/"+name)
                            throw Reject("Noncanonical managed part asset identity");
                        int want=(int)Math.Min(TransferChunk,item.Length-offset);
                        if(!part.GetProperty("size").TryGetInt32(out var length) || length!=want)
                            throw Reject("Invalid managed part size");
                        var sha=Text(part,"sha256");
                        if(!LowerHex(sha,64) || (count==1 && sha!=item.Sha256))
                            throw Reject("Invalid managed part digest");
                        if(perChunkLength.TryGetValue(sha,out var prior) && prior!=length)
                            throw Reject("Inconsistent managed part digest length");
                        perChunkLength[sha]=length;
                        parts[i]=new TransferPart(i,offset,length,sha);
                        offset+=length;
                    }
                    if(offset!=item.Length) throw Reject("Managed part length sum mismatch");
                    total+=offset;
                    if(total>TotalLimit) throw Reject("Managed transfer exceeds total limit");
                    byDigest.Add(item.Sha256,new Blob(item.Sha256,item.Length,origin,parts));
                }
                return new TransferCatalog(target,byDigest);
            }
        }

        private static Row ReadRow(JsonElement row, string path) {
            Keys(row,"path","size","sha256");
            long limit;
            switch (path) {
                case App: limit = 256L * 1024 * 1024; break;
                case Api:
                case Computer: limit = 8L * 1024 * 1024; break;
                default: throw Reject("Unexpected managed path");
            }
            if (!row.GetProperty("size").TryGetInt64(out var length) || length <= 0 || length > limit)
                throw Reject("Invalid signed managed length");
            var hash = Text(row,"sha256");
            if (!LowerHex(hash,64)) throw Reject("Invalid signed managed SHA-256");
            return new Row(path,length,hash);
        }

        private static JsonDocument Authenticate(byte[] raw, byte[] signature, out string digest) {
            digest = "";
            if (raw == null || raw.Length < 2 || raw.Length > ManifestLimit || signature == null || signature.Length != 512)
                throw Reject("Signed update envelope bounds");
            var bytes = (byte[])raw.Clone();
            var sig = (byte[])signature.Clone();
            var anchor = Convert.FromBase64String(ReleaseDerBase64);
            using (var rsa = RSA.Create()) {
                rsa.ImportSubjectPublicKeyInfo(anchor,out var read);
                if (read != anchor.Length || rsa.KeySize != 4096 ||
                        !rsa.VerifyData(bytes,sig,HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1))
                    throw Reject("Invalid release signature");
            }

            // Sign/verify the exact original bytes; do not normalize JSON.
            digest = Hex(SHA256.HashData(bytes));
            var doc = JsonDocument.Parse(bytes,new JsonDocumentOptions { MaxDepth = 32 });
            try {
                Walk(doc.RootElement);
                return doc;
            } catch { doc.Dispose(); throw; }
        }

        private static void Walk(JsonElement node) {
            switch (node.ValueKind) {
                case JsonValueKind.Object:
                    var keys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    foreach (var pair in node.EnumerateObject()) {
                        if (!keys.Add(pair.Name)) throw Reject("Duplicate or case-conflicting signed key");
                        Walk(pair.Value);
                    }
                    break;
                case JsonValueKind.Array:
                    foreach (var item in node.EnumerateArray()) Walk(item);
                    break;
            }
        }

        private static Version PeVersion(string value) {
            if (value.Length > 23 || !Version.TryParse(value,out var v) || v.ToString() != value || v.Revision < 0 ||
                    v.Major > 65535 || v.Minor > 65535 || v.Build > 65535 || v.Revision > 65535)
                throw Reject("Invalid exact four-part PE version");
            return v;
        }

        private static string Text(JsonElement obj,string key) {
            var value = obj.GetProperty(key);
            if (value.ValueKind != JsonValueKind.String) throw Reject("Expected signed string: " + key);
            return value.GetString();
        }

        private static void Keys(JsonElement value,params string[] allowed) {
            if (value.ValueKind != JsonValueKind.Object) throw Reject("Expected signed object");
            var pool = new HashSet<string>(allowed,StringComparer.Ordinal);
            foreach (var kv in value.EnumerateObject()) if (!pool.Remove(kv.Name)) throw Reject("Unexpected signed object key");
            if (pool.Count != 0) throw Reject("Missing signed object key");
        }

        internal static string Hex(byte[] value) {
            return Convert.ToHexString(value).ToLowerInvariant();
        }
        private static bool LowerHex(string value,int length) {
            if (value.Length != length) return false;
            foreach (var c in value) if (!(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'f')) return false;
            return true;
        }
        private static IOException Reject(string reason) { return new IOException(reason); }
    }
}
