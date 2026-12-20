#if TRENVOQ_NATIVE_REVIEW_ORIGINAL_LEASE_JOIN
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;
namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationTrialContainment {
        internal sealed class ReviewMainFixturePointer {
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

            internal ReviewMainFixturePointer(SafeFileHandle dir,SafeFileHandle lease,string prior,string generation,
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

    }
}
#endif
