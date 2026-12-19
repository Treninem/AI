// Compiled ONLY by the opt-in disposable fixture host.
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;
using Trenvoq.Update.Native;
using Inventory=Trenvoq.Update.Native.WindowsGenerationSignedInventory;

public static partial class TrenvoqSignedAdmissionFixture {
    private static RSA disposableMainKey;
    private static Action<string,bool> disposableMainFirewall;
    private static int disposableMainMode;
    public static void CheckDisposableMainTrial(string root,string first,string next,string privatePeer,RSA fixtureKey,
            RSA mainKey,Action<string,bool> firewall,int mode) {
        if(disposableMainKey!=null || mainKey==null || mainKey.KeySize!=4096 || firewall==null || mode<0 || mode>2)
            throw new IOException("Missing unique disposable Main fixture authority");
        disposableMainKey=mainKey; disposableMainFirewall=firewall; disposableMainMode=mode;
        try { CheckExternalStagePipeline(root,first,next,privatePeer,fixtureKey,true,true); }
        finally { disposableMainKey=null; disposableMainFirewall=null; disposableMainMode=0; }
    }

    private static void RunDisposableMainIfRequested(
            WindowsGenerationStagedAdmission.SiblingPreparation.PreparedLayout.PostInertOwnership handoff) {
        if(disposableMainKey!=null) handoff.RunDisposableMainFixture(disposableMainKey,disposableMainFirewall,disposableMainMode);
    }
}

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                internal sealed partial class PostInertOwnership {
                    private bool mainFixtureAttempted;
                    internal void RunDisposableMainFixture(RSA fixtureKey,Action<string,bool> firewall,int mode) {
                        lock(owner.phaseGate) {
                            if(!OperatingSystem.IsWindows() || mainFixtureAttempted)
                                throw new IOException("No unused disposable Windows Main trial");
                            RequireStillOwned();
                            mainFixtureAttempted=true;
                            var parent=Inspect(workspace,true);
                            var name="tq-main-scratch-"+Guid.NewGuid().ToString("N");
                            using(var scratch=OpenPreparationChild(workspace,name,true,true,out int status)) {
                                if(scratch==null) throw new Win32Exception((int)SiblingNtToDos(status));
                                var pin=Inspect(scratch,true);
                                if(pin.Volume!=parent.Volume || pin.Path!=parent.Path+"\\"+name)
                                    throw new IOException("Main fixture scratch escaped owned workspace");
                                WindowsManagedCacheStorage.RequirePrivateStageParent(scratch);
                                RequireExactEntries(pin.Path);
                                var scratchDos=DosPath(scratch).Substring(4);
                                var executable=DosPath(images[0]).Substring(4);
                                var profile=Path.Combine(scratchDos,"Godot","app_userdata","AuroraFox");
                                Directory.CreateDirectory(profile);
                                File.WriteAllText(Path.Combine(profile,"aurora_update_settings.json"),"{\"auto_check\":false}");
                                var profileSlash=profile.Replace('\\','/')+"/";
                                try {
                                    firewall(executable,true); // fail closed; launcher test-owned image only
                                    WindowsGenerationTrialContainment.RunDisposableMainFixture(images[0],stage,lease,executable,
                                        scratchDos,profileSlash,owner.Catalog.Target.At(0).Sha256,observation.ReleaseVersion,fixtureKey,mode);
                                } finally { firewall(executable,false); }
                                if(pin.Path!=Inspect(scratch,true).Path)
                                    throw new IOException("Disposable Main scratch identity changed");
                            }
                            RequireStillOwned();
                        }
                    }
                }
            }
        }
    }

    internal sealed partial class WindowsGenerationTrialContainment {
        internal static void RunDisposableMainFixture(SafeFileHandle image,SafeFileHandle parent,SafeFileHandle lease,
                string path,string scratch,string profile,string signedHash,Version version,RSA signer,int mode) {
            var listener=new TcpListener(IPAddress.Loopback,0) { ExclusiveAddressUse=true };
            listener.Start(1);
            try {
                int port=((IPEndPoint)listener.LocalEndpoint).Port;
                var args=new StringBuilder("\""+path+"\" --headless --disable-crash-handler -- --trenvoq-fixture-main-port "+
                    port.ToString(CultureInfo.InvariantCulture));
                string windows=Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                if(path.Contains('"') || string.IsNullOrEmpty(windows) || !Path.IsPathFullyQualified(windows))
                    throw new IOException("Invalid disposable Windows Main environment");
                string environment="APPDATA="+scratch+"\0LOCALAPPDATA="+scratch+"\0PATH="+Path.Combine(windows,"System32")+
                    "\0SystemRoot="+windows+"\0TEMP="+scratch+"\0TMP="+scratch+"\0USERPROFILE="+scratch+"\0WINDIR="+windows+"\0\0";
                var pins=new SafeFileHandle[3];
                WindowsGenerationTrialContainment child;
                try {
                    pins[0]=DuplicateLocal(image,0,2);
                    pins[1]=DuplicateLocal(parent,0,2);
                    pins[2]=DuplicateLocal(lease,0,2);
                    child=CreateOwned(path,pins,CheckPlain(pins[0],false),FinalPath(pins[0]),null,environment,args);
                } catch { DisposePins(pins); throw; }
                using(child) {
                    if(child.primary==null || child.primary.IsClosed || GetThreadId(child.primary)!=child.primaryId ||
                            GetProcessIdOfThread(child.primary)!=child.ProcessId)
                        throw new IOException("Disposable Main trial thread is not held");
                    child.ReverifyInertObservation(child.ProcessId,child.CreationFileTime,version);
                    child.resumeAttempted=true;
                    if(ResumeThread(child.primary)!=1) throw new IOException("Expected one disposable Main resume");
                    child.primary.Dispose();
                    var watch=Stopwatch.StartNew();
                    while(!listener.Pending()) {
                        if(watch.ElapsedMilliseconds>=15000)
                            throw new TimeoutException("No same-image IPv4 loopback while exact outbound Block Any remains active");
                        Thread.Sleep(20);
                    }
                    using(var peer=listener.AcceptTcpClient()) {
                        CheckFixturePeer(child,peer,version);
                        using(var wire=peer.GetStream()) {
                            var challenge=ReadFixtureLine(wire,watch);
                            var prefix="TQFM_CHALLENGE_V1|"+child.ProcessId.ToString(CultureInfo.InvariantCulture)+"|"+version+"|"+
                                signedHash+"|"+HashFixtureString(profile)+"|";
                            if(!challenge.StartsWith(prefix,StringComparison.Ordinal) || challenge.Length!=prefix.Length+64) {
                                var fields=challenge.Split('|');
                                bool shape=fields.Length==6 && fields[0]=="TQFM_CHALLENGE_V1";
                                bool pid=shape && fields[1]==child.ProcessId.ToString(CultureInfo.InvariantCulture);
                                bool ver=shape && fields[2]==version.ToString();
                                bool exe=shape && fields[3]==signedHash;
                                bool data=shape && fields[4]==HashFixtureString(profile);
                                bool nonce=shape && fields[5].Length==64;
                                throw new IOException($"Disposable Main challenge binding denied: shape={shape}, pid={pid}, version={ver}, image={exe}, profile={data}, nonce_size={nonce}");
                            }
                            foreach(var c in challenge.Substring(prefix.Length))
                                if(!(c>='0'&&c<='9') && !(c>='a'&&c<='f')) throw new IOException("Invalid disposable challenge");
                            CheckFixturePeer(child,peer,version);
                            var claim="TQFM_GRANT_V1|"+challenge.Substring("TQFM_CHALLENGE_V1|".Length);
                            if(mode!=1) {
                                // Test mode 2 signs the wrong transcript with
                                // the right key; not a valid grant for this child.
                                var signed=mode==2?claim+"|wrong":claim;
                                var signature=signer.SignData(Encoding.UTF8.GetBytes(signed),HashAlgorithmName.SHA256,RSASignaturePadding.Pkcs1);
                                var message=Encoding.ASCII.GetBytes("TQFM_SIGNED_V1|"+Convert.ToBase64String(signature)+"\n");
                                wire.WriteTimeout=FixtureTimeLeft(watch);
                                wire.Write(message,0,message.Length);
                            }
                            if(mode==0) {
                                var claimBinding=child.ProcessId.ToString(CultureInfo.InvariantCulture)+"|"+HashFixtureString(claim);
                                var phasePrefix="TQFM_PHASE_V1|"+claimBinding+"|";
                                var last="grant_sent";
                                try {
                                    foreach(var expected in new[]{"grant_verified","switch_requested","main_current"}) {
                                        var phase=ReadFixtureLine(wire,watch);
                                        CheckFixturePeer(child,peer,version);
                                        if(phase==phasePrefix+"switch_failed" || phase==phasePrefix+"main_observation_failed")
                                            throw new IOException("Owned child reported a fixture scene-transition failure");
                                        if(phase!=phasePrefix+expected)
                                            throw new IOException("Unexpected owned child phase");
                                        last=expected;
                                        Console.WriteLine("TRENVOQ_DISPOSABLE_MAIN_PHASE phase="+last+" exact_peer=true");
                                    }
                                    var ready=ReadFixtureLine(wire,watch);
                                    CheckFixturePeer(child,peer,version);
                                    if(ready!="TQFM_MAIN_READY_V1|"+claimBinding)
                                        throw new IOException("Not the actual held Main-ready on the authorized connection");
                                } catch(Exception failure) when(failure is IOException || failure is TimeoutException) {
                                    throw new IOException("Disposable Main did not become ready; last exact peer phase="+last,failure);
                                }
                            } else {
                                var denied=ReadFixtureLine(wire,watch);
                                if(denied!="TQFM_MAIN_DENIED_V1|"+child.ProcessId.ToString(CultureInfo.InvariantCulture)+"|"+HashFixtureString(claim))
                                    throw new IOException("Missing proof-bound denial or unexpected Main evidence");
                                if(child.WaitForInertExit((uint)FixtureTimeLeft(watch))!=78)
                                    throw new IOException("No or wrong proof must exit at the disposable HOLD gate");
                            }
                        }
                    }
                } // kill-on-close after verified disposable Main, leave no active state
            } finally { listener.Stop(); }
        }

        private static void CheckFixturePeer(WindowsGenerationTrialContainment child,TcpClient peer,Version version) {
            child.ReverifyInertObservation(child.ProcessId,child.CreationFileTime,version);
            if(WindowsGenerationInertPreflight.NativePeerOwner((IPEndPoint)peer.Client.LocalEndPoint,
                    (IPEndPoint)peer.Client.RemoteEndPoint)!=child.ProcessId)
                throw new IOException("TCP tuple is not owned by the exact Main fixture child");
        }

        private static string ReadFixtureLine(NetworkStream wire,Stopwatch watch) {
            var value=new StringBuilder();
            while(value.Length<512) {
                wire.ReadTimeout=FixtureTimeLeft(watch);
                int b=wire.ReadByte();
                if(b==10) return value.ToString();
                if(b<32 || b>126) throw new IOException("Invalid bounded Main fixture frame");
                value.Append((char)b);
            }
            throw new IOException("Oversized Main fixture frame");
        }

        private static string HashFixtureString(string value) =>
            Inventory.Hex(SHA256.HashData(Encoding.UTF8.GetBytes(value)));
        private static int FixtureTimeLeft(Stopwatch watch) {
            int left=15000-(int)watch.ElapsedMilliseconds;
            if(left<=0) throw new TimeoutException("Disposable Main fixture deadline exceeded");
            return left;
        }
    }
}
