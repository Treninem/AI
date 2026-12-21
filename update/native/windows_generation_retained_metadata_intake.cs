using System;
using System.IO;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    // Metadata-only. No downloader, local paths, pipe address, launch or
    // activation. Transport keeps its existing repo/HTTPS/asset-ID policy
    // and may supply only bounded response bytes from these exact locators.
    internal static class WindowsGenerationRetainedMetadataIntake {
        const string Release="https://github.com/Treninem/AI/releases/download/v";
        const string RepoTags="https://api.github.com/repos/Treninem/AI/releases/tags/v";
        const string BridgeVersion="1.5.0.5";
        const string RoleName="windows-retained-cache.v3.json";
        const string RoleSignatureName="windows-retained-cache.v3.sig";
        const int CatalogLimit=8*1024*1024, RoleLimit=16384, SignatureBytes=512;

        internal sealed class LocationPlan {
            internal string BridgeReleaseApi => RepoTags+BridgeVersion;
            internal string BridgeManifest => Release+BridgeVersion+"/update.json";
            internal string BridgeSignature => Release+BridgeVersion+"/update.sig";
            internal string TargetReleaseApi => RepoTags+Version;
            internal string Role => Release+Version+"/"+RoleName;
            internal string RoleSignature => Release+Version+"/"+RoleSignatureName;
            internal Version Version { get; }
            // Does not provide a target manifest URI: authenticate the exact
            // original click bytes, never fetch a replacement for them here.
            internal LocationPlan(Version version) { Version=version; }
        }

        // A data-only result. A successfully signed release description does
        // not show which app is executing or whether the lease can be granted.
        internal sealed class ExactCatalog {
            private readonly byte[][] data;
            internal Version TargetVersion { get; }
            internal string TargetCommit { get; }
            internal string TargetManifestSha256 { get; }
            internal string BridgeSha256 { get; }
            internal string HelperSha256 { get; }
            internal long HelperSize { get; }
            internal ExactCatalog(byte[][] data,Inventory.RetainedCacheLaunchDescriptor role) {
                this.data=data;
                TargetVersion=role.Target.Version;
                TargetCommit=role.Target.Commit;
                TargetManifestSha256=role.Target.ManifestSha256;
                BridgeSha256=role.Owner.Sha256;
                HelperSha256=role.Helper.Sha256;
                HelperSize=role.Helper.Length;
            }
            // Caller only gets independent copies; never reserialize JSON.
            internal byte[][] SnapshotEnvelopes() {
                var copy=new byte[data.Length][];
                for(int i=0;i<copy.Length;i++)copy[i]=(byte[])data[i].Clone();
                return copy;
            }
        }

        internal static LocationPlan Plan(string independentlyConfirmedVersion) {
            if(independentlyConfirmedVersion==null||independentlyConfirmedVersion.Length>23||
                    !Version.TryParse(independentlyConfirmedVersion,out var version)||
                    version.Build<0||version.Revision<0||
                    version.Major>65535||version.Minor>65535||version.Build>65535||version.Revision>65535||
                    version<=new Version(1,5,0,5)||version.ToString()!=independentlyConfirmedVersion)
                throw new IOException("Missing independently confirmed exact successor version");
            return new LocationPlan(version);
        }

        internal static ExactCatalog Bind(
                string independentlyConfirmedVersion,byte[] clickTarget,byte[] clickTargetSignature,
                byte[] stock05Bridge,byte[] stock05BridgeSignature,byte[] bundle,byte[] bundleSignature) {
            var expected=Plan(independentlyConfirmedVersion).Version;
            var inputs=new[]{
                Snapshot(stock05Bridge,2,CatalogLimit),Snapshot(stock05BridgeSignature,SignatureBytes,SignatureBytes),
                Snapshot(clickTarget,2,CatalogLimit),Snapshot(clickTargetSignature,SignatureBytes,SignatureBytes),
                Snapshot(bundle,2,RoleLimit),Snapshot(bundleSignature,SignatureBytes,SignatureBytes),
            };
            var verified=Inventory.RetainedCacheLaunchDescriptor.Read(inputs[0],inputs[1],inputs[2],inputs[3],
                expected,inputs[4],inputs[5]);
            return new ExactCatalog(inputs,verified);
        }

        private static byte[] Snapshot(byte[] value,int minimum,int maximum) {
            if(value==null||value.Length<minimum||value.Length>maximum)
                throw new IOException("Missing or oversized detached metadata input");
            return (byte[])value.Clone();
        }
    }
}
