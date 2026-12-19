// Compiled ONLY by the opt-in disposable fixture host.
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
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
            RSA mainKey,Action<string,bool> firewall,int mode,OpenFixtureSidebarBlob openSidebarBlob=null,PrepareFixtureSidebarFeed openFeed=null) {
        if(disposableMainKey!=null || mainKey==null || mainKey.KeySize!=4096 || firewall==null || mode<0 || mode>3)
            throw new IOException("Missing unique disposable Main fixture authority");
        disposableMainKey=mainKey; disposableMainFirewall=firewall; disposableMainMode=mode;
        try { CheckExternalStagePipeline(root,first,next,privatePeer,fixtureKey,true,true,openSidebarBlob,openFeed); }
        finally { disposableMainKey=null; disposableMainFirewall=null; disposableMainMode=0; }
    }

    public static void CheckDisposableMainPointerComparison() =>
        WindowsGenerationTrialContainment.CheckDisposableMainPointerComparison();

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
                            using(var scratch=OpenPreparationChild(workspace,name,true,true,out int status))
                            using(var pointerDir=OpenPreparationChild(workspace,name+"-pointer",true,true,out int pointerStatus)) {
                                if(scratch==null) throw new Win32Exception((int)SiblingNtToDos(status));
                                if(pointerDir==null) throw new Win32Exception((int)SiblingNtToDos(pointerStatus));
                                var pointerPin=Inspect(pointerDir,true);
                                if(pointerPin.Volume!=parent.Volume || pointerPin.Path!=parent.Path+"\\"+name+"-pointer")
                                    throw new IOException("Fixture pointer directory escaped owned workspace");
                                WindowsManagedCacheStorage.RequirePrivateStageParent(pointerDir);
                                RequireExactEntries(pointerPin.Path);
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
                                        scratchDos,profileSlash,owner.Catalog.Target.At(0).Sha256,observation.ReleaseVersion,fixtureKey,mode,
                                        pointerDir,owner.predecessor.Sha256,owner.GenerationName,observation.ManifestSha256,RequireStillOwned);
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
        internal static void CheckDisposableMainPointerComparison() => MainFixturePointer.CheckComparisonForFixture();

        internal static void RunDisposableMainFixture(SafeFileHandle image,SafeFileHandle parent,SafeFileHandle lease,
                string path,string scratch,string profile,string signedHash,Version version,RSA signer,int mode,
                SafeFileHandle pointerDirectory,string priorHash,string generation,string manifestSha,Action verifyHeldOwnership) {
            var pointer=new MainFixturePointer(pointerDirectory,lease,priorHash,generation,manifestSha,signedHash,verifyHeldOwnership);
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
                            if(mode==0 || mode==3) {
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
                                    // This is the only mutable pointer fixture entry:
                                    // after the exact authenticated, live MAIN_READY.
                                    Action heldMain=()=>{ FixtureTimeLeft(watch); CheckFixturePeer(child,peer,version); };
                                    if(mode==3) {
                                        child.Dispose();
                                        pointer.ExpectStaleChildRejected(heldMain);
                                        Console.WriteLine("TRENVOQ_MAIN_POINTER_PREVIOUS_OK reason=stale_owned_child");
                                    } else {
                                        pointer.ExerciseFailedAndCommit(heldMain);
                                        Console.WriteLine("TRENVOQ_MAIN_POINTER_COMMIT_OK evidence=actual_main_ready same_external_lease=true private_fixture_only=true");
                                        child.Dispose();
                                        pointer.RollbackAfterStoppedChild();
                                        Console.WriteLine("TRENVOQ_MAIN_POINTER_ROLLBACK_OK exact_previous=true private_fixture_only=true");
                                    }
                                } catch(Exception failure) when(failure is IOException || failure is TimeoutException) {
                                    throw new IOException("Disposable Main did not become ready; last exact peer phase="+last,failure);
                                }
                            } else {
                                var denied=ReadFixtureLine(wire,watch);
                                if(denied!="TQFM_MAIN_DENIED_V1|"+child.ProcessId.ToString(CultureInfo.InvariantCulture)+"|"+HashFixtureString(claim))
                                    throw new IOException("Missing proof-bound denial or unexpected Main evidence");
                                if(child.WaitForInertExit((uint)FixtureTimeLeft(watch))!=78)
                                    throw new IOException("No or wrong proof must exit at the disposable HOLD gate");
                                pointer.ExpectUnchanged();
                                Console.WriteLine("TRENVOQ_MAIN_POINTER_PREVIOUS_OK reason="+(mode==1?"no_grant":"wrong_grant"));
                            }
                        }
                    }
                } // kill-on-close after verified disposable Main, leave no active state
            } finally { listener.Stop(); }
        }

        // Derived from the pending-journal's flushed, same-volume native
        // write-through CAS pattern. It cannot reach a real active pointer;
        // it holds the fixture's already-owned external lease, never creates one.
        private sealed class MainFixturePointer {
            private const string CurrentName="fixture-current";
            private readonly SafeFileHandle home, writerLease;
            private readonly string homePath, leasePath, current, previous, next;
            private readonly FileInfo homeId, leaseId;
            private readonly Action verifyOwnership;
            private readonly Snapshot initial;
            private Snapshot committed;

            private sealed class Snapshot {
                internal readonly FileInfo Id;
                internal readonly string Value;
                internal Snapshot(FileInfo id,string value) { Id=id; Value=value; }
                internal bool Same(Snapshot other) => SameId(Id,other.Id) && Value==other.Value;
            }

            internal static void CheckComparisonForFixture() {
                var old=new FileInfo {Volume=5, IndexHigh=11, IndexLow=31};
                var current=new Snapshot(old,"test_previous");
                var changed=old; changed.IndexLow++;
                var otherVolume=old; otherVolume.Volume++;
                if(!current.Same(new Snapshot(old,"test_previous")) ||
                        current.Same(new Snapshot(old,"test_next")) ||
                        current.Same(new Snapshot(changed,"test_previous")) ||
                        current.Same(new Snapshot(otherVolume,"test_previous")))
                    throw new IOException("Fixture CAS comparison must bind both bytes and native object identity");
            }

            internal MainFixturePointer(SafeFileHandle dir,SafeFileHandle lease,string prior,string generation,
                    string manifest,string image,Action verify) {
                home=dir; writerLease=lease; verifyOwnership=verify;
                homeId=CheckPlain(home,true); leaseId=CheckPlain(writerLease,false);
                homePath=FinalPath(home); leasePath=FinalPath(writerLease);
                string owner=Path.GetDirectoryName(homePath);
                if(owner==null || !Path.GetFileName(homePath).StartsWith("tq-main-scratch-",StringComparison.Ordinal) ||
                        !Path.GetFileName(homePath).EndsWith("-pointer",StringComparison.Ordinal) ||
                        leasePath!=owner+"\\owner.lease" || homeId.Volume!=leaseId.Volume ||
                        !IsGenerationName(generation) || !Digest(prior) || !Digest(manifest) || !Digest(image))
                    throw new IOException("Private Main fixture pointer/lease not bound");
                current=homePath+"\\"+CurrentName;
                previous="TQFX_CURRENT_V1 previous "+prior+"\n";
                next="TQFX_CURRENT_V1 "+generation+" "+manifest+" "+image+"\n";
                RequireOwned();
                WriteNew(current,previous);
                initial=Read(current);
            }

            private static bool Digest(string value) {
                if(value==null || value.Length!=64) return false;
                foreach(var c in value) if(!(c>='0'&&c<='9') && !(c>='a'&&c<='f')) return false;
                return true;
            }

            private static bool SameId(FileInfo a,FileInfo b) =>
                a.Volume==b.Volume && a.IndexHigh==b.IndexHigh && a.IndexLow==b.IndexLow;

            private void RequireOwned() {
                verifyOwnership();
                if(FinalPath(home)!=homePath || FinalPath(writerLease)!=leasePath ||
                        !SameId(homeId,CheckPlain(home,true)) || !SameId(leaseId,CheckPlain(writerLease,false)))
                    throw new IOException("Private fixture pointer lost its original external ownership");
            }

            private void WriteNew(string path,string value) {
                var bytes=Encoding.ASCII.GetBytes(value);
                using(var data=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None)) {
                    data.Write(bytes,0,bytes.Length);
                    data.Flush(true);
                }
            }

            private Snapshot Read(string path) {
                using(var handle=CreateFileW(path,0x80000000u,FileShareRead,IntPtr.Zero,OpenExisting,OpenReparsePoint,IntPtr.Zero)) {
                    if(handle.IsInvalid) ThrowLast();
                    var pin=CheckPlain(handle,false);
                    if(FinalPath(handle)!=path || pin.Volume!=homeId.Volume || pin.SizeHigh!=0 ||
                            pin.SizeLow==0 || pin.SizeLow>256)
                        throw new IOException("Private fixture pointer is not a bounded canonical file");
                    var bytes=new byte[(int)pin.SizeLow];
                    using(var alias=new SafeFileHandle(handle.DangerousGetHandle(),false))
                    using(var stream=new FileStream(alias,FileAccess.Read)) {
                        stream.ReadExactly(bytes);
                        if(stream.ReadByte()!=-1) throw new IOException("Fixture pointer grew while reading");
                    }
                    var text=Encoding.ASCII.GetString(bytes);
                    if(text!=previous && text!=next) throw new IOException("Unknown fixture pointer value");
                    return new Snapshot(pin,text);
                }
            }

            private Snapshot CompareReplace(Snapshot expected,string target,Action verifyMain,bool interruptBeforeReveal) {
                RequireOwned();
                // Comparing the held old pointer precedes all candidate writes.
                if(!Read(current).Same(expected)) return null;
                if(verifyMain!=null) verifyMain();
                var temporary=homePath+"\\fixture-stage-"+Guid.NewGuid().ToString("N");
                WriteNew(temporary,target);
                var staged=Read(temporary);
                if(staged.Value!=target) throw new IOException("Flushed fixture pointer payload disagrees");
                if(interruptBeforeReveal) return null; // orphan is never a selector
                RequireOwned();
                if(!Read(current).Same(expected)) throw new IOException("Fixture pointer changed before write-through CAS");
                if(verifyMain!=null) verifyMain();
                if(!MoveFixturePointer(temporary,current,9)) ThrowLast(); // REPLACE_EXISTING | WRITE_THROUGH
                var observed=Read(current);
                if(!staged.Same(observed)) throw new IOException("Pointer replacement lost exact sealed bytes or NTFS identity");
                return observed;
            }

            internal void ExpectUnchanged() {
                RequireOwned();
                if(!initial.Same(Read(current))) throw new IOException("Fixture pointer did not remain at exact previous record");
            }

            internal void ExpectStaleChildRejected(Action heldMain) {
                try { CompareReplace(initial,next,heldMain,false); }
                catch(IOException e) {
                    if(e.Message!="Foreign or stopped generation trial") throw;
                    ExpectUnchanged();
                    return;
                }
                throw new IOException("Stale actual Main observation was not rejected by live process identity");
            }

            internal void ExerciseFailedAndCommit(Action heldMain) {
                if(CompareReplace(new Snapshot(initial.Id,next),next,heldMain,false)!=null)
                    throw new IOException("Stale fixture compare unexpectedly replaced current");
                ExpectUnchanged();
                if(CompareReplace(initial,next,heldMain,true)!=null)
                    throw new IOException("Interrupted private pointer became visible");
                ExpectUnchanged();
                Console.WriteLine("TRENVOQ_MAIN_POINTER_PREVIOUS_OK reason=stale_compare_and_interrupted_reveal");
                committed=CompareReplace(initial,next,heldMain,false);
                if(committed==null || !committed.Same(Read(current)) || committed.Value!=next)
                    throw new IOException("Exact Main-ready did not commit private fixture pointer");
            }

            internal void RollbackAfterStoppedChild() {
                if(committed==null) throw new IOException("No exact private trial pointer to roll back");
                var restored=CompareReplace(committed,previous,null,false);
                if(restored==null || restored.Value!=previous || !restored.Same(Read(current)))
                    throw new IOException("Fail-safe fixture previous-pointer readback failed");
            }

            [DllImport("kernel32.dll",EntryPoint="MoveFileExW",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
            private static extern bool MoveFixturePointer(string source,string destination,uint flags);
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
