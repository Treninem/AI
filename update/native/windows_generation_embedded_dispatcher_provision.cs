using System;
using System.Buffers.Binary;
using System.ComponentModel;
using System.IO;
using System.Reflection.PortableExecutable;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;
using Inventory = Trenvoq.Update.Native.WindowsGenerationSignedInventory;

namespace Trenvoq.Update.Native {
    internal sealed partial class WindowsGenerationStagedAdmission {
        internal sealed partial class SiblingPreparation {
            internal sealed partial class PreparedLayout {
                private const string DispatcherFolder = ".tq-dispatcher";
                private const string DispatcherScratch = ".tq-dispatcher-scratch";
                private const string DispatcherIncoming = ".dispatcher-incoming";
                private const int RtRcData = 10, DispatcherResource = 21585, ResourceLanguage = 0x0409;
                private const int ResourceLimit = 48 * 1024 * 1024;

                // Uses only the fixed resource in the already-signed old PE
                // and the typed external workspace. No caller path/blob,
                // extraction fallback, live writes, launch, or ready result.
                internal void ProvisionEmbeddedDispatcher(byte[] bridgeRaw,byte[] bridgeSignature,
                        byte[] targetRaw,byte[] targetSignature,byte[] bundleRaw,byte[] bundleSignature) {
                    if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
                    lock (phaseGate) {
                        var old = Inventory.ReadSignedBridge05(bridgeRaw,bridgeSignature);
                        var target = Inventory.ReadSignedManagedTransferCatalog(targetRaw,targetSignature,Catalog.Target.Version).Target;
                        var helper = Inventory.ReadSignedExternalDispatcherBundle(bundleRaw,bundleSignature,old,target);
                        if (old.Sha256!=predecessor.Sha256 || old.Length!=predecessor.Length || old.Path!=predecessor.Path ||
                                target.Commit!=Catalog.Target.Commit || target.ManifestSha256!=Catalog.Target.ManifestSha256)
                            throw new IOException("Embedded dispatcher does not match prepared bridge/target");
                        CheckExternalPhase(target.ManifestSha256);
                        var prior=Inspect(installRoot,true);
                        var source=Inspect(installedImage,false);
                        var home=Inspect(workspace,true);
                        if (source.Path!=prior.Path+"\\"+Inventory.App || source.Volume!=prior.Volume ||
                                home.Volume!=prior.Volume || !DisjointSiblingRoots(prior.Path,home.Path))
                            throw new IOException("Embedded dispatcher source/workspace is not anchored");
                        WindowsManagedCacheStorage.RequirePrivateStageParent(workspace);
                        WindowsManagedCacheStorage.RequirePrivatePreparationLease(exclusiveLease);

                        using(var read=WindowsGenerationStagedAdmission.Open(source.Path,false))
                        using(var peer=OpenDispatcherProtectedPeer(Path.GetDirectoryName(home.Path))) {
                            var peerPin=Inspect(peer,true);
                            if(!source.Same(Inspect(read,false)) || peerPin.Volume!=home.Volume ||
                                    peerPin.Path+"\\"+Path.GetFileName(home.Path)!=home.Path ||
                                    !DisjointSiblingRoots(prior.Path,peerPin.Path))
                                throw new IOException("Embedded dispatcher changed pinned prior/private ancestry");
                            WindowsManagedCacheStorage.RequirePrivateStageParent(peer);
                            RequireOnlyUnnamedSourceStream(read);
                            RequireContent(read,source,old);
                            RequirePeVersion(DosPath(read),new Version(1,5,0,5));
                            byte[] bytes=ReadEmbeddedPayload(read,helper);
                            CheckExternalPhase(target.ManifestSha256);

                            // No actual write until both signatures, exact resource,
                            // expected hash and old/global lease have passed.
                            RequireAbsentDispatcherDirectory(workspace,DispatcherFolder);
                            RequireAbsentDispatcherDirectory(workspace,DispatcherScratch);
                            using(var dir=CreateDispatcherDirectory(workspace,home,DispatcherFolder))
                            using(var scratch=CreateDispatcherDirectory(workspace,home,DispatcherScratch)) {
                                var dirPin=Inspect(dir,true);
                                RequireExactEntries(dirPin.Path);
                                RequireExactEntries(Inspect(scratch,true).Path);
                                var published=WriteEmbeddedDispatcher(dir,dirPin,bytes,helper);
                                try {
                                    RequireExactEntries(dirPin.Path,Inventory.DispatcherLeaf);
                                    RequireExactEntries(Inspect(scratch,true).Path);
                                    CheckExternalPhase(target.ManifestSha256);
                                    var homeNow=Inspect(workspace,true);
                                    var peerNow=Inspect(peer,true);
                                    bool homeStable=SameDispatcherDirectory(home,homeNow);
                                    bool peerStable=SameDispatcherDirectory(peerPin,peerNow);
                                    bool bridgeStable=source.Same(Inspect(read,false)) && source.Same(Inspect(installedImage,false));
                                    if(!homeStable || !peerStable || !bridgeStable)
                                        throw new IOException($"Embedded dispatcher lost protected ancestry: workspace={homeStable}, peer={peerStable}, bridge={bridgeStable}");
                                } finally { published.Dispose(); }
                            }
                        }
                    }
                }

                private static byte[] ReadEmbeddedPayload(SafeFileHandle source,Inventory.Row helper) {
                    using(var view=new SafeFileHandle(source.DangerousGetHandle(),false))
                    using(var stream=new FileStream(view,FileAccess.Read)) {
                        stream.Position=0;
                        using(var pe=new PEReader(stream,PEStreamOptions.LeaveOpen)) {
                            if(!pe.PEHeaders.IsExe || pe.PEHeaders.PEHeader==null)
                                throw new IOException("Signed bridge image is not an executable PE");
                            var baseTable=pe.PEHeaders.PEHeader.ResourceTableDirectory;
                            if(baseTable.RelativeVirtualAddress<=0 || baseTable.Size<16 || baseTable.Size>ResourceLimit)
                                throw new IOException("Missing bounded signed bridge resource table");
                            var section=pe.GetSectionData(baseTable.RelativeVirtualAddress);
                            if(section.Length<baseTable.Size) throw new IOException("Truncated signed bridge resource table");
                            var bytes=ReadOwnedDispatcherResource(section.GetContent(0,baseTable.Size).AsSpan(),
                                baseTable.RelativeVirtualAddress,helper.Length,helper.Sha256);
                            using(var child=new PEReader(new MemoryStream(bytes,false))) {
                                if(!child.PEHeaders.IsExe || child.PEHeaders.PEHeader==null ||
                                        child.PEHeaders.CoffHeader.Machine!=Machine.Amd64 ||
                                        child.PEHeaders.PEHeader.Magic!=PEMagic.PE32Plus)
                                    throw new IOException("Signed embedded dispatcher is not an x64 executable PE");
                            }
                            return bytes;
                        }
                    }
                }

                // PE resource layout is public; use only the fixed numeric
                // RCDATA/type, resource ID and language, no other generic walk.
                internal static byte[] ReadOwnedDispatcherResource(ReadOnlySpan<byte> table,int tableRva,
                        long expectedLength,string expectedDigest) {
                    if(table.Length<16 || table.Length>ResourceLimit || tableRva<=0 ||
                            expectedLength<1 || expectedLength>32*1024*1024L)
                        throw new IOException("Invalid dispatcher resource bound");
                    int type=ResourceEntry(table,0,RtRcData,true);
                    int names=ResourceEntry(table,type,DispatcherResource,true);
                    int data=ResourceEntry(table,names,ResourceLanguage,false);
                    if(data>table.Length-16) throw new IOException("Truncated dispatcher data entry");
                    long relative=(long)Word(table,data)-tableRva;
                    uint count=Word(table,data+4);
                    if(count!=expectedLength || relative<0 || relative>table.Length-count || Word(table,data+12)!=0)
                        throw new IOException("Embedded dispatcher resource range/size disagrees with signed envelope");
                    var payload=table.Slice((int)relative,(int)count);
                    if(Inventory.Hex(SHA256.HashData(payload))!=expectedDigest)
                        throw new IOException("Embedded dispatcher content does not match signed helper");
                    return payload.ToArray();
                }

                private static int ResourceEntry(ReadOnlySpan<byte> table,int offset,int wanted,bool directory) {
                    if(offset<0 || offset>table.Length-16) throw new IOException("Truncated dispatcher resource directory");
                    int named=BinaryPrimitives.ReadUInt16LittleEndian(table.Slice(offset+12,2));
                    int numeric=BinaryPrimitives.ReadUInt16LittleEndian(table.Slice(offset+14,2));
                    if(named+numeric>4096 || (long)offset+16L+(named+numeric)*8L>table.Length)
                        throw new IOException("Unbounded dispatcher resource directory");
                    int result=-1;
                    for(int i=0;i<named+numeric;++i) {
                        int row=offset+16+i*8;
                        if(Word(table,row)!=(uint)wanted) continue;
                        uint entry=Word(table,row+4);
                        if(result!=-1 || ((entry&0x80000000u)!=0)!=directory)
                            throw new IOException("Ambiguous dispatcher resource identity");
                        result=(int)(entry&0x7fffffffu);
                    }
                    if(result<0) throw new IOException("Missing exact signed dispatcher resource ID/language");
                    return result;
                }

                private static uint Word(ReadOnlySpan<byte> bytes,int at) =>
                    BinaryPrimitives.ReadUInt32LittleEndian(bytes.Slice(at,4));

                private static void RequireAbsentDispatcherDirectory(SafeFileHandle home,string name) {
                    try {
                        using(var existing=OpenReadOnlyDispatcherChild(home,name)) { }
                    } catch(Win32Exception error) when(error.NativeErrorCode==2 || error.NativeErrorCode==3) { return; }
                    throw new IOException("Dispatcher provision refuses preexisting or torn workspace");
                }

                // Only use for handles already admitted by Inspect(..., true).
                // NTFS object identity is canonical path + volume + file index;
                // adding a child may change directory metadata length. Regular
                // artifact pins continue to bind exact length and signed SHA.
                private static bool SameDispatcherDirectory(FileIdentity before,FileIdentity after) =>
                    before.Path==after.Path && before.Volume==after.Volume &&
                    before.IdHigh==after.IdHigh && before.IdLow==after.IdLow;

                private static SafeFileHandle CreateDispatcherDirectory(SafeFileHandle home,FileIdentity anchor,string name) {
                    if(name!=DispatcherFolder && name!=DispatcherScratch) throw new IOException("Unknown dispatcher directory");
                    var dir=OpenPreparationChild(home,name,true,true,out int status);
                    if(dir==null) throw new Win32Exception((int)SiblingNtToDos(status),"Create-only dispatcher directory refused");
                    try {
                        var pin=Inspect(dir,true);
                        var parentNow=Inspect(home,true);
                        string wanted=anchor.Path+"\\"+name;
                        bool childPath=pin.Path==wanted;
                        bool childVolume=pin.Volume==anchor.Volume;
                        if(!childPath || !childVolume || !SameDispatcherDirectory(anchor,parentNow)) {
                            bool childCaseOnly=!childPath && pin.Path.Equals(wanted,StringComparison.OrdinalIgnoreCase);
                            bool childLeaf=Path.GetFileName(pin.Path)==name;
                            bool childParent=Path.GetDirectoryName(pin.Path)==anchor.Path;
                            bool parentPath=anchor.Path==parentNow.Path, parentVolume=anchor.Volume==parentNow.Volume;
                            bool parentId=anchor.IdHigh==parentNow.IdHigh && anchor.IdLow==parentNow.IdLow;
                            bool parentSizeStable=anchor.Length==parentNow.Length;
                            throw new IOException($"Fresh dispatcher directory is not an anchored child: slot={name}, child_path={childPath}, child_case_only={childCaseOnly}, child_leaf={childLeaf}, child_parent={childParent}, child_volume={childVolume}, parent_path={parentPath}, parent_volume={parentVolume}, parent_id={parentId}, parent_size_stable={parentSizeStable}");
                        }
                        WindowsManagedCacheStorage.RequirePrivateStageParent(dir);
                        return dir;
                    } catch { dir.Dispose(); throw; }
                }

                private static SafeFileHandle WriteEmbeddedDispatcher(SafeFileHandle dir,FileIdentity directory,
                        byte[] bytes,Inventory.Row helper) {
                    FileIdentity sealedPin;
                    using(var writer=OpenProvisioningFile(dir,DispatcherIncoming,true,1)) {
                        var temporary=Inspect(writer,false);
                        if(temporary.Path!=directory.Path+"\\"+DispatcherIncoming || temporary.Volume!=directory.Volume || temporary.Length!=0)
                            throw new IOException("Dispatcher temporary is not the fresh fixed file");
                        WindowsManagedCacheStorage.RequirePrivatePreparationLease(writer);
                        using(var view=new SafeFileHandle(writer.DangerousGetHandle(),false))
                        using(var output=new FileStream(view,FileAccess.Write)) {
                            output.Write(bytes,0,bytes.Length);
                            output.Flush(true);
                        }
                        var written=Inspect(writer,false);
                        if(temporary.IdHigh!=written.IdHigh || temporary.IdLow!=written.IdLow ||
                                temporary.Path!=written.Path || temporary.Volume!=written.Volume)
                            throw new IOException("Provisioned helper identity changed during write");
                        RequireContent(writer,written,helper);
                        RequireExactEntries(directory.Path,DispatcherIncoming);
                        RenameDispatcherWithoutReplace(writer,dir);
                        if(!FlushDispatcherFileBuffers(writer)) throw Win32();
                        sealedPin=Inspect(writer,false);
                        if(sealedPin.Path!=directory.Path+"\\"+Inventory.DispatcherLeaf || written.Volume!=sealedPin.Volume ||
                                written.IdHigh!=sealedPin.IdHigh || written.IdLow!=sealedPin.IdLow || written.Length!=sealedPin.Length)
                            throw new IOException("Dispatcher no-replace rename changed the file identity");
                        // The observer must share write/delete to coexist with
                        // this writer; the writer itself allows only read sharing.
                        using(var observer=OpenProvisioningFile(dir,Inventory.DispatcherLeaf,false,7)) {
                            if(!sealedPin.Same(Inspect(observer,false))) throw new IOException("Named dispatcher differs from held writer");
                            RequireContent(observer,sealedPin,helper);
                        }
                    }
                    // Final share-read-only pin closes the writer transition.
                    // A swapped or subsequently altered file is independently refused.
                    var sealedRead=OpenReadOnlyDispatcherChild(dir,Inventory.DispatcherLeaf);
                    try {
                        bool fileStable=sealedPin.Same(Inspect(sealedRead,false));
                        bool dirStable=SameDispatcherDirectory(directory,Inspect(dir,true));
                        if(!fileStable || !dirStable)
                            throw new IOException($"Final dispatcher file is not the exact sealed NTFS object: file={fileStable}, directory={dirStable}");
                        WindowsManagedCacheStorage.RequirePrivatePreparationLease(sealedRead);
                        RequireContent(sealedRead,sealedPin,helper);
                        return sealedRead;
                    } catch { sealedRead.Dispose(); throw; }
                }

                private static SafeFileHandle OpenProvisioningFile(SafeFileHandle dir,string name,bool create,uint share) {
                    if (create ? name!=DispatcherIncoming || share!=1 : name!=Inventory.DispatcherLeaf || share!=7)
                        throw new IOException("Unexpected provisioning file request");
                    var text=Marshal.StringToHGlobalUni(name);
                    var namePtr=IntPtr.Zero;
                    var descriptor=IntPtr.Zero;
                    try {
                        var u=new SiblingUnicodeString {Length=(ushort)(name.Length*2),
                            MaximumLength=(ushort)((name.Length+1)*2),Buffer=text};
                        namePtr=Marshal.AllocHGlobal(Marshal.SizeOf<SiblingUnicodeString>());
                        Marshal.StructureToPtr(u,namePtr,false);
                        if(create) descriptor=WindowsManagedCacheStorage.AllocatePrivateWorkspaceDescriptor(false);
                        var a=new SiblingObjectAttributes {Length=Marshal.SizeOf<SiblingObjectAttributes>(),
                            RootDirectory=dir.DangerousGetHandle(),ObjectName=namePtr,Attributes=0x40,SecurityDescriptor=descriptor};
                        // Create writer has DELETE for the later handle-bound rename.
                        // Observer is read-only and independently resolves the fixed final slot.
                        int status=CreateSiblingObject(out var h,create?0xc0130000u:0x00120081u,ref a,out var io,
                            IntPtr.Zero,0,share,create?2u:1u,create?0x00200062u:0x00200060u,IntPtr.Zero,0);
                        if(status!=0 || h==null || h.IsInvalid) {
                            if(h!=null)h.Dispose();
                            if(status==0) throw new IOException("Dispatcher provisioning file handle missing");
                            throw new Win32Exception((int)SiblingNtToDos(status),"Dispatcher provisioning file denied");
                        }
                        if(io.Information.ToUInt64()!=(create?2UL:1UL)) {
                            h.Dispose();
                            throw new IOException("Unexpected create/open result for dispatcher provisioning file");
                        }
                        return h;
                    } finally {
                        WindowsManagedCacheStorage.FreePrivateWorkspaceDescriptor(descriptor);
                        if(namePtr!=IntPtr.Zero) Marshal.FreeHGlobal(namePtr);
                        Marshal.FreeHGlobal(text);
                    }
                }

                [StructLayout(LayoutKind.Sequential)] private struct OwnedDispatcherRename {
                    internal uint Replace;
                    internal IntPtr Root;
                    internal uint NameBytes;
                    internal ushort FirstNameChar;
                }

                private static void RenameDispatcherWithoutReplace(SafeFileHandle file,SafeFileHandle directory) {
                    var bytes=Encoding.Unicode.GetBytes(Inventory.DispatcherLeaf);
                    int place=(int)Marshal.OffsetOf<OwnedDispatcherRename>(nameof(OwnedDispatcherRename.FirstNameChar));
                    int size=checked(place+bytes.Length+2);
                    var info=Marshal.AllocHGlobal(size);
                    try {
                        Marshal.Copy(new byte[size],0,info,size);
                        Marshal.WriteIntPtr(info,(int)Marshal.OffsetOf<OwnedDispatcherRename>(nameof(OwnedDispatcherRename.Root)),
                            directory.DangerousGetHandle());
                        Marshal.WriteInt32(info,(int)Marshal.OffsetOf<OwnedDispatcherRename>(nameof(OwnedDispatcherRename.NameBytes)),bytes.Length);
                        Marshal.Copy(bytes,0,IntPtr.Add(info,place),bytes.Length);
                        int status=SetDispatcherFileInformation(file,out _,info,(uint)size,10); // FileRenameInformation, Replace=false
                        if(status!=0) throw new Win32Exception((int)SiblingNtToDos(status),"Bound dispatcher no-replace rename denied");
                    } finally { Marshal.FreeHGlobal(info); }
                }

                [DllImport("ntdll.dll",EntryPoint="NtSetInformationFile",ExactSpelling=true)]
                private static extern int SetDispatcherFileInformation(SafeFileHandle file,out SourceIoStatus status,
                    IntPtr information,uint length,int informationClass);
                [DllImport("kernel32.dll",EntryPoint="FlushFileBuffers",ExactSpelling=true,SetLastError=true)]
                private static extern bool FlushDispatcherFileBuffers(SafeFileHandle file);
            }
        }
    }
}
