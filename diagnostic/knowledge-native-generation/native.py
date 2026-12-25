"""PROPOSAL ONLY: Win32 primitives for disposable cooperative Knowledge fixture.
Not imported by production, not run or qualified. No production authorization.
The P2 bridge must keep its existing explicit synthetic grant and CAS checks.
"""
from __future__ import annotations
import contextlib
import ctypes as C
from ctypes import wintypes as W
import os
from pathlib import Path, PureWindowsPath
import re
import time
import threading

VOID=C.c_void_p
DWORD=W.DWORD
HANDLE=W.HANDLE
BOOL=W.BOOL
PVOID=C.POINTER(VOID)
PDWORD=C.POINTER(DWORD)
INVALID_HANDLE=C.c_void_p(-1).value
GENERIC_READ=0x80000000
GENERIC_WRITE=0x40000000
READ_CONTROL=0x00020000
FILE_READ_ATTRIBUTES=0x80
FILE_SHARE_READ=1
FILE_SHARE_WRITE=2
FILE_SHARE_DELETE=4
CREATE_NEW=1
OPEN_EXISTING=3
FILE_ATTRIBUTE_DIRECTORY=0x10
FILE_ATTRIBUTE_REPARSE_POINT=0x400
FILE_FLAG_OPEN_REPARSE_POINT=0x00200000
FILE_FLAG_BACKUP_SEMANTICS=0x02000000
LOCKFILE_FAIL_IMMEDIATELY=1
LOCKFILE_EXCLUSIVE_LOCK=2
MOVEFILE_REPLACE_EXISTING=1
MOVEFILE_WRITE_THROUGH=8
ERROR_LOCK_VIOLATION=33
TOKEN_QUERY=8
TokenUser=1
SE_FILE_OBJECT=1
OWNER_SECURITY_INFORMATION=1
DACL_SECURITY_INFORMATION=4
SE_DACL_PROTECTED=0x1000
ACCESS_ALLOWED_ACE_TYPE=0
INHERIT_ONLY_ACE=0x08
FILE_ALL_ACCESS=0x001F01FF
AclSizeInformation=2
DRIVE_FIXED=3
SYSTEM_SID="S-1-5-18"
MAX_IO=1024*1024

class NativeError(RuntimeError):
    def __init__(self,reason,code=0):
        self.reason=reason
        self.code=code
        super().__init__(f"{reason}: Win32={code}")

def need(v,reason):
    if not v:raise NativeError(reason)

class BY_HANDLE_FILE_INFORMATION(C.Structure):
    _fields_=[("dwFileAttributes",DWORD),("ftCreationTime",W.FILETIME),
              ("ftLastAccessTime",W.FILETIME),("ftLastWriteTime",W.FILETIME),
              ("dwVolumeSerialNumber",DWORD),("nFileSizeHigh",DWORD),("nFileSizeLow",DWORD),
              ("nNumberOfLinks",DWORD),("nFileIndexHigh",DWORD),("nFileIndexLow",DWORD)]

class OVERLAPPED(C.Structure):
    # ULONG_PTR, ULONG_PTR, union { DWORD Offset, OffsetHigh; PVOID }, HANDLE
    _fields_=[("Internal",C.c_size_t),("InternalHigh",C.c_size_t),
              ("Offset",DWORD),("OffsetHigh",DWORD),("hEvent",HANDLE)]

class SECURITY_ATTRIBUTES(C.Structure):
    _fields_=[("nLength",DWORD),("lpSecurityDescriptor",VOID),("bInheritHandle",BOOL)]

class SID_AND_ATTRIBUTES(C.Structure):
    _fields_=[("Sid",VOID),("Attributes",DWORD)]

class TOKEN_USER(C.Structure):
    _fields_=[("User",SID_AND_ATTRIBUTES)]

class ACL_SIZE_INFORMATION(C.Structure):
    _fields_=[("AceCount",DWORD),("AclBytesInUse",DWORD),("AclBytesFree",DWORD)]

class ACE_HEADER(C.Structure):
    _fields_=[("AceType",W.BYTE),("AceFlags",W.BYTE),("AceSize",W.WORD)]

class ACCESS_ALLOWED_ACE(C.Structure):
    _fields_=[("Header",ACE_HEADER),("Mask",DWORD),("SidStart",DWORD)]

class WinApi:
    def __init__(self):
        need(os.name=="nt","windows_required")
        self.k=C.WinDLL("kernel32",use_last_error=True)
        self.a=C.WinDLL("advapi32",use_last_error=True)
        self._bind(self.k,"CreateFileW",[W.LPCWSTR,DWORD,DWORD,VOID,DWORD,DWORD,HANDLE],HANDLE)
        self._bind(self.k,"CloseHandle",[HANDLE],BOOL)
        self._bind(self.k,"ReadFile",[HANDLE,VOID,DWORD,PDWORD,VOID],BOOL)
        self._bind(self.k,"WriteFile",[HANDLE,VOID,DWORD,PDWORD,VOID],BOOL)
        self._bind(self.k,"FlushFileBuffers",[HANDLE],BOOL)
        self._bind(self.k,"GetFileInformationByHandle",[HANDLE,C.POINTER(BY_HANDLE_FILE_INFORMATION)],BOOL)
        self._bind(self.k,"GetFinalPathNameByHandleW",[HANDLE,W.LPWSTR,DWORD,DWORD],DWORD)
        self._bind(self.k,"GetDriveTypeW",[W.LPCWSTR],W.UINT)
        self._bind(self.k,"GetVolumeInformationW",[W.LPCWSTR,W.LPWSTR,DWORD,PDWORD,PDWORD,PDWORD,W.LPWSTR,DWORD],BOOL)
        self._bind(self.k,"CreateDirectoryW",[W.LPCWSTR,C.POINTER(SECURITY_ATTRIBUTES)],BOOL)
        self._bind(self.k,"MoveFileExW",[W.LPCWSTR,W.LPCWSTR,DWORD],BOOL)
        self._bind(self.k,"LockFileEx",[HANDLE,DWORD,DWORD,DWORD,DWORD,C.POINTER(OVERLAPPED)],BOOL)
        self._bind(self.k,"UnlockFileEx",[HANDLE,DWORD,DWORD,DWORD,C.POINTER(OVERLAPPED)],BOOL)
        self._bind(self.k,"GetCurrentProcess",[],HANDLE)
        self._bind(self.k,"LocalFree",[VOID],VOID)
        self._bind(self.a,"OpenProcessToken",[HANDLE,DWORD,C.POINTER(HANDLE)],BOOL)
        self._bind(self.a,"GetTokenInformation",[HANDLE,DWORD,VOID,DWORD,PDWORD],BOOL)
        # Returned SID string and security descriptor are LocalFree allocations.
        self._bind(self.a,"ConvertSidToStringSidW",[VOID,PVOID],BOOL)
        self._bind(self.a,"IsValidSid",[VOID],BOOL)
        self._bind(self.a,"GetLengthSid",[VOID],DWORD)
        self._bind(self.a,"ConvertStringSecurityDescriptorToSecurityDescriptorW",[W.LPCWSTR,DWORD,PVOID,PDWORD],BOOL)
        self._bind(self.a,"GetSecurityInfo",[HANDLE,DWORD,DWORD,PVOID,PVOID,PVOID,PVOID,PVOID],DWORD)
        self._bind(self.a,"GetSecurityDescriptorControl",[VOID,C.POINTER(W.WORD),PDWORD],BOOL)
        self._bind(self.a,"GetAclInformation",[VOID,VOID,DWORD,DWORD],BOOL)
        self._bind(self.a,"GetAce",[VOID,DWORD,PVOID],BOOL)

    @staticmethod
    def _bind(dll,name,args,result):
        f=getattr(dll,name);f.argtypes=args;f.restype=result

    @staticmethod
    def check(value,reason):
        if not value:raise NativeError(reason,C.get_last_error())
        return value

    def close(self,h):
        self.check(self.k.CloseHandle(h),"close_handle_failed")

    def sid_string(self,p):
        need(bool(p) and bool(self.a.IsValidSid(p)),"invalid_sid")
        out=VOID()
        self.check(self.a.ConvertSidToStringSidW(p,C.byref(out)),"sid_to_string_failed")
        try:return C.wstring_at(out.value)
        finally:self.k.LocalFree(out)

    def user_sid(self):
        token=HANDLE()
        self.check(self.a.OpenProcessToken(self.k.GetCurrentProcess(),TOKEN_QUERY,C.byref(token)),"open_token_failed")
        try:
            need_size=DWORD()
            # First call expected to report buffer size; check second call.
            self.a.GetTokenInformation(token,TokenUser,None,0,C.byref(need_size))
            need(0<need_size.value<=65536,"token_user_size")
            buf=C.create_string_buffer(need_size.value)
            self.check(self.a.GetTokenInformation(token,TokenUser,buf,need_size.value,C.byref(need_size)),"token_user_failed")
            user=C.cast(buf,C.POINTER(TOKEN_USER)).contents
            return self.sid_string(user.User.Sid)
        finally:self.close(token)

    def info(self,h):
        info=BY_HANDLE_FILE_INFORMATION()
        self.check(self.k.GetFileInformationByHandle(h,C.byref(info)),"file_info_failed")
        return info

    def final_path(self,h):
        buf=C.create_unicode_buffer(32768)
        n=self.k.GetFinalPathNameByHandleW(h,buf,len(buf),0)
        if not 0<n<len(buf):raise NativeError("final_path_failed",C.get_last_error())
        p=buf.value
        need(p.startswith("\\\\?\\") and not p.startswith("\\\\?\\UNC\\"),"nonlocal_final_path")
        return os.path.normcase(os.path.normpath(p[4:]))

    @contextlib.contextmanager
    def open(self,p,access,share,create=OPEN_EXISTING,directory=False,*,fresh_sid=None):
        flags=FILE_FLAG_OPEN_REPARSE_POINT|(FILE_FLAG_BACKUP_SEMANTICS if directory else 0)
        # A supplied descriptor is legal only for a new regular fixture file.
        need((create==CREATE_NEW and not directory and fresh_sid is not None) or
             (create==OPEN_EXISTING and fresh_sid is None),"fresh_descriptor_scope")
        if create==CREATE_NEW:
            with self.fresh_attributes(fresh_sid,directory=False) as sa:
                h=self.k.CreateFileW(str(p),access,share,C.byref(sa),create,flags,None)
                if h in (None,INVALID_HANDLE):raise NativeError("open_failed",C.get_last_error())
        else:
            h=self.k.CreateFileW(str(p),access,share,None,create,flags,None)
            if h in (None,INVALID_HANDLE):raise NativeError("open_failed",C.get_last_error())
        try:yield h
        finally:self.close(h)

    def check_acl(self,h,sid,root=False):
        owner,dacl,sd=VOID(),VOID(),VOID()
        result=self.a.GetSecurityInfo(h,SE_FILE_OBJECT,OWNER_SECURITY_INFORMATION|DACL_SECURITY_INFORMATION,C.byref(owner),None,C.byref(dacl),None,C.byref(sd))
        if result!=0:
            if sd.value:self.k.LocalFree(sd)
            raise NativeError("security_info_failed",result)
        try:
            need(owner.value and dacl.value and sd.value,"null_owner_or_dacl")
            need(self.sid_string(owner)==sid,"foreign_owner")
            control=W.WORD();rev=DWORD()
            self.check(self.a.GetSecurityDescriptorControl(sd,C.byref(control),C.byref(rev)),"security_control_failed")
            if root:need(control.value&SE_DACL_PROTECTED,"root_dacl_not_protected")
            info=ACL_SIZE_INFORMATION()
            self.check(self.a.GetAclInformation(dacl,C.byref(info),C.sizeof(info),AclSizeInformation),"acl_info_failed")
            need(1<=info.AceCount<=8,"acl_count")
            principals=set()
            for i in range(info.AceCount):
                ace=VOID()
                self.check(self.a.GetAce(dacl,i,C.byref(ace)),"ace_failed")
                need(ace.value,"ace_null")
                header=C.cast(ace,C.POINTER(ACE_HEADER)).contents
                need(header.AceType==ACCESS_ALLOWED_ACE_TYPE and header.AceSize>=C.sizeof(ACCESS_ALLOWED_ACE),"unsupported_ace")
                allow=C.cast(ace,C.POINTER(ACCESS_ALLOWED_ACE)).contents
                sid_offset=ACCESS_ALLOWED_ACE.SidStart.offset
                ace_sid=VOID(ace.value+sid_offset)
                need(header.AceSize>=sid_offset+8 and bool(self.a.IsValidSid(ace_sid)),"invalid_ace_sid")
                need(0<self.a.GetLengthSid(ace_sid)<=header.AceSize-sid_offset,"ace_sid_bound")
                principal=self.sid_string(ace_sid)
                need(principal in (sid,SYSTEM_SID) and allow.Mask==FILE_ALL_ACCESS,"foreign_or_unexpected_ace")
                if not (header.AceFlags&INHERIT_ONLY_ACE):principals.add(principal)
            need(principals=={sid,SYSTEM_SID},"acl_missing_required_principals")
        finally:
            if sd.value:self.k.LocalFree(sd)

    @contextlib.contextmanager
    def fresh_attributes(self,sid,*,directory):
        # TokenUser differs from TokenOwner on some Windows tokens. Never rely
        # on the default owner or edit the descriptor of an existing object.
        need(bool(re.fullmatch(r"S-1-[0-9]+(?:-[0-9]+)+",sid)) and sid!=SYSTEM_SID and sid==self.user_sid(),"fresh_owner_scope")
        inherit="OICI" if directory else ""
        sddl=f"O:{sid}D:P(A;{inherit};FA;;;{sid})(A;{inherit};FA;;;SY)"
        sd=VOID()
        self.check(self.a.ConvertStringSecurityDescriptorToSecurityDescriptorW(sddl,1,C.byref(sd),None),"sddl_parse_failed")
        try:
            yield SECURITY_ATTRIBUTES(C.sizeof(SECURITY_ATTRIBUTES),sd,False)
        finally:self.k.LocalFree(sd)

    def create_protected_directory(self,p,sid,reason):
        with self.fresh_attributes(sid,directory=True) as sa:
            self.check(self.k.CreateDirectoryW(str(p),C.byref(sa)),reason)

    def create_protected_root(self,p,sid):
        self.create_protected_directory(p,sid,"fresh_root_create_failed")

def identity(i):
    return (int(i.dwVolumeSerialNumber),int(i.nFileIndexHigh),int(i.nFileIndexLow))

def size(i):return (int(i.nFileSizeHigh)<<32)|int(i.nFileSizeLow)

def mtime(i):return (int(i.ftLastWriteTime.dwHighDateTime)<<32)|int(i.ftLastWriteTime.dwLowDateTime)

def canon(p):return os.path.normcase(os.path.normpath(str(p)))

class NativeFixture:
    """Controlled cooperative fixture only, NOT hostile filesystem broker."""
    def __init__(self,root,*,create=False,root_pin=None,lock_pin=None):
        need(os.name=="nt","windows_required")
        need(os.environ.get("TRENVOQ_KNOWLEDGE_WIN_FIXTURE")=="1","fixture_flag_required")
        nonce=os.environ.get("TRENVOQ_WINDOWS_FIXTURE_NONCE","")
        need(bool(re.fullmatch(r"[a-f0-9]{32}",nonce)),"fixture_nonce")
        parent_text=os.environ.get("TRENVOQ_WINDOWS_FIXTURE_PARENT","")
        need(bool(re.fullmatch(r"[A-Za-z]:\\[^\r\n]+",parent_text)),"fixture_parent_required")
        need(".." not in PureWindowsPath(parent_text).parts,"fixture_parent_traversal")
        self.parent=Path(parent_text).absolute()
        self.root=Path(root).absolute()
        need(self.root.parent==self.parent and self.root.name=="trenvoq-knowledge-generation-win-fixture-"+nonce,"fixture_root_scope")
        # No use of APPDATA/user profile discovery; runner passes disposable parent.
        self.api=WinApi()
        self._lease_owner=None
        self._lease_exclusive=False
        self._bootstrapping=False
        self.sid=self.api.user_sid()
        need(self.sid!=SYSTEM_SID,"normal_disposable_runner_required")
        self._volume_check()
        self._check_ancestors(self.parent)
        if create:
            need(root_pin is None and lock_pin is None,"fresh_bootstrap_only")
            self.api.create_protected_root(self.root,self.sid)
        with self.api.open(self.root,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=True) as h:
            self._validate(h,self.root,True,check_volume=False,root=True)
            self.root_identity=identity(self.api.info(h))
        self.volume=self.root_identity[0]
        if not create:need(tuple(root_pin or ())==self.root_identity,"root_identity_mismatch")
        self.lock_path=self.root/"lock"
        if create:
            self._bootstrapping=True
            try:self.write_new(self.lock_path,b"fixture lock")
            finally:self._bootstrapping=False
            with self._open_checked(self.lock_path,GENERIC_READ|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE) as h:
                self.lock_identity=identity(self.api.info(h))
        else:
            need(isinstance(lock_pin,(tuple,list)) and len(lock_pin)==3,"lock_pin_required")
            self.lock_identity=tuple(lock_pin)

    def _volume_check(self):
        drive=self.parent.anchor
        need(bool(re.fullmatch(r"[a-zA-Z]:\\",drive)),"local_drive_required")
        need(self.api.k.GetDriveTypeW(drive)==DRIVE_FIXED,"fixed_drive_required")
        fs=C.create_unicode_buffer(64)
        self.api.check(self.api.k.GetVolumeInformationW(drive,None,0,None,None,None,fs,len(fs)),"volume_info_failed")
        need(fs.value.upper()=="NTFS","ntfs_required")

    def _check_ancestors(self,p):
        # Attribute-only access to explicit disposable fixture parent path and
        # ancestors. No directory enumeration or content reads.
        for part in reversed((p,*p.parents)):
            with self.api.open(part,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=True) as h:
                i=self.api.info(h)
                need(i.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY and not i.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT,"ancestor_reparse_or_nondirectory")
                need(self.api.final_path(h)==canon(part),"ancestor_path_mismatch")

    def safe(self,p):
        raw=str(p)
        w=PureWindowsPath(raw)
        need(w.is_absolute() and not raw.startswith("\\\\") and ".." not in w.parts,"fixture_path_only")
        p=Path(raw).absolute()
        need(p==self.root or p.is_relative_to(self.root),"outside_fixture")
        for part in p.relative_to(self.root).parts:
            need(part not in (".","..") and ":" not in part and not part.endswith((".", " ")) and not re.fullmatch(r"(?i)(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\..*)?",part),"unsafe_path_component")
        return p

    def _validate(self,h,p,directory,check_volume=True,root=False):
        i=self.api.info(h)
        need(not i.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT,"reparse_refused")
        need(bool(i.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)==directory,"file_type_mismatch")
        if not directory:need(i.nNumberOfLinks==1,"hardlink_refused")
        if check_volume:need(i.dwVolumeSerialNumber==self.volume,"volume_mismatch")
        need(self.api.final_path(h)==canon(p),"final_path_mismatch")
        self.api.check_acl(h,self.sid,root=root)
        return i

    def _check_root_and_parents(self,p):
        p=self.safe(p)
        with self.api.open(self.root,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=True) as h:
            need(identity(self._validate(h,self.root,True,root=True))==self.root_identity,"root_identity_mismatch")
        if p==self.root:return
        # Per-component check, not a fully handle-relative hostile race proof.
        for parent in reversed(p.parents):
            if parent!=self.root and parent.is_relative_to(self.root):
                with self.api.open(parent,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=True) as h:
                    self._validate(h,parent,True)

    @contextlib.contextmanager
    def _open_checked(self,p,access,share,create=OPEN_EXISTING,directory=False):
        p=self.safe(p);self._check_root_and_parents(p)
        with self.api.open(p,access,share,create,directory,
                           fresh_sid=self.sid if create==CREATE_NEW else None) as h:
            self._validate(h,p,directory,root=(p==self.root))
            yield h

    def pins(self):
        return {"root_identity":self.root_identity,"lock_identity":self.lock_identity}

    @contextlib.contextmanager
    def lease(self,exclusive,timeout_ms=2000):
        need(type(exclusive) is bool and 0<timeout_ms<=5000,"lease_bound")
        need(self._lease_owner is None,"nested_lease_refused")
        with self._open_checked(self.lock_path,GENERIC_READ|GENERIC_WRITE|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE) as h:
            need(identity(self.api.info(h))==self.lock_identity,"lock_identity_mismatch")
            ov=OVERLAPPED()
            flags=LOCKFILE_FAIL_IMMEDIATELY|(LOCKFILE_EXCLUSIVE_LOCK if exclusive else 0)
            end=time.monotonic()+timeout_ms/1000
            while not self.api.k.LockFileEx(h,flags,0,1,0,C.byref(ov)):
                err=C.get_last_error()
                if err!=ERROR_LOCK_VIOLATION or time.monotonic()>=end:raise NativeError("lock_denied_or_timeout",err)
                time.sleep(0.01)
            self._lease_owner=threading.get_ident()
            self._lease_exclusive=exclusive
            try:yield
            finally:
                self._lease_owner=None
                self._lease_exclusive=False
                self.api.check(self.api.k.UnlockFileEx(h,0,1,0,C.byref(ov)),"unlock_failed")

    def _need_writer(self):
        need(self._lease_owner==threading.get_ident() and self._lease_exclusive,"exclusive_fixture_lease_required")

    def read(self,p,cap,trace):
        need(type(cap) is int and 0<cap<=MAX_IO,"read_cap")
        p=self.safe(p)
        with self._open_checked(p,GENERIC_READ|READ_CONTROL,FILE_SHARE_READ) as h:
            before=self.api.info(h)
            length=size(before)
            need(0<length<=cap,"file_bound")
            out=bytearray()
            while len(out)<length:
                wanted=min(65536,length-len(out));buf=C.create_string_buffer(wanted);got=DWORD()
                self.api.check(self.api.k.ReadFile(h,buf,wanted,C.byref(got),None),"bounded_read_failed")
                need(got.value==wanted,"short_read")
                out.extend(buf.raw[:got.value])
            after=self.api.info(h)
            need(identity(before)==identity(after) and size(before)==size(after) and mtime(before)==mtime(after),"file_changed")
        trace.append({"path":str(p.relative_to(self.root)),"bytes":len(out)})
        return bytes(out)

    def write_new(self,p,b):
        need(isinstance(b,bytes) and 0<len(b)<=MAX_IO,"write_bound")
        p=self.safe(p)
        if not (self._bootstrapping and p==self.lock_path):
            self._need_writer()
            is_temp=p.parent==self.root and bool(re.fullmatch(r"(?:pointer|authority)\.[a-f0-9]{32}\.tmp",p.name))
            is_stage=p.parent.parent==self.root/"generations" and bool(re.fullmatch(r"\.stage-[a-f0-9]{32}",p.parent.name)) and p.name in {"manifest.json","A-normalized.jsonl","A-structured.jsonl","B-normalized.jsonl","B-structured.jsonl"}
            need(is_temp or is_stage,"fixture_write_target_denied")
        with self._open_checked(p,GENERIC_WRITE|READ_CONTROL|FILE_READ_ATTRIBUTES,0,CREATE_NEW) as h:
            for start in range(0,len(b),65536):
                chunk=b[start:start+65536];buf=C.create_string_buffer(chunk);got=DWORD()
                self.api.check(self.api.k.WriteFile(h,buf,len(chunk),C.byref(got),None),"write_failed")
                need(got.value==len(chunk),"short_write")
            self.api.check(self.api.k.FlushFileBuffers(h),"file_flush_failed")
            need(size(self.api.info(h))==len(b),"written_size_mismatch")

    def make_directory(self,p):
        self._need_writer()
        p=self.safe(p);self._check_root_and_parents(p)
        need(p==self.root/"generations" or (p.parent==self.root/"generations" and bool(re.fullmatch(r"\.stage-[a-f0-9]{32}",p.name))),"fixture_directory_target_denied")
        # Fresh only; same explicit protected owner/DACL as root.
        self.api.create_protected_directory(p,self.sid,"stage_directory_create_failed")
        with self._open_checked(p,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=True):
            pass

    def directory_boundary(self,p):
        # Explicit observation, not POSIX fsync equivalence.
        # First validate directory identity/ACL/path with attribute access.
        # Only known open/flush capability failures may be classified unsupported;
        # security/identity failures propagate and abort the qualification.
        with self._open_checked(p,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=True):
            pass
        try:
            with self._open_checked(p,GENERIC_WRITE|READ_CONTROL|FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=True) as h:
                self.api.check(self.api.k.FlushFileBuffers(h),"directory_flush_failed")
            return {"directory_flush_reported_success":True,"power_loss_qualified":False}
        except NativeError as e:
            if e.reason not in ("open_failed","directory_flush_failed") or e.code not in (1,5,6,50,87):
                raise
            return {"directory_flush_reported_success":False,"reason":e.reason,"win32":e.code,"power_loss_qualified":False}

    def move_generation(self,stage,target):
        self._need_writer()
        stage,target=self.safe(stage),self.safe(target)
        need(stage.parent==self.root/"generations" and target.parent==stage.parent and bool(re.fullmatch(r"\.stage-[a-f0-9]{32}",stage.name)) and bool(re.fullmatch(r"[a-f0-9]{64}",target.name)),"fixture_generation_target_denied")
        need(stage.parent==target.parent and not os.path.lexists(target),"generation_target_exists_or_cross_parent")
        with self._open_checked(stage,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=True) as h:
            old=identity(self.api.info(h))
        self._check_root_and_parents(target)
        self.api.check(self.api.k.MoveFileExW(str(stage),str(target),MOVEFILE_WRITE_THROUGH),"generation_move_failed")
        with self._open_checked(target,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,directory=True) as h:
            need(identity(self.api.info(h))==old,"generation_move_identity_mismatch")
        return self.directory_boundary(target.parent)

    def publish_pointer(self,tmp,target,expected_bytes,replace):
        # Caller validates CAS and fixture grant before this; adapter also
        # requires the same thread to hold the native exclusive lease.
        self._need_writer()
        tmp,target=self.safe(tmp),self.safe(target)
        need(target in (self.root/"pointer.json",self.root/"authority.json") and tmp.parent==self.root and bool(re.fullmatch(r"(?:pointer|authority)\.[a-f0-9]{32}\.tmp",tmp.name)) and tmp.name.startswith(target.stem+"."),"fixture_pointer_target_denied")
        need(isinstance(expected_bytes,bytes) and 0<len(expected_bytes)<=(1024 if target.name=="pointer.json" else 4096),"pointer_payload_bound")
        need(tmp.parent==target.parent and type(replace) is bool,"pointer_parent_or_mode")
        trace=[]
        need(self.read(tmp,MAX_IO,trace)==expected_bytes,"pointer_temp_mismatch")
        with self._open_checked(tmp,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ) as h:
            old=identity(self.api.info(h))
        if replace:
            with self._open_checked(target,FILE_READ_ATTRIBUTES|READ_CONTROL,FILE_SHARE_READ):
                pass
        else:need(not os.path.lexists(target),"initial_pointer_exists")
        flags=MOVEFILE_WRITE_THROUGH|(MOVEFILE_REPLACE_EXISTING if replace else 0)
        # No COPY_ALLOWED, no remove target, no fallback on failure.
        self.api.check(self.api.k.MoveFileExW(str(tmp),str(target),flags),"pointer_move_failed_observe_and_stop")
        with self._open_checked(target,GENERIC_WRITE|READ_CONTROL|FILE_READ_ATTRIBUTES,FILE_SHARE_READ) as h:
            need(identity(self.api.info(h))==old,"pointer_move_identity_mismatch_observe_and_stop")
            self.api.check(self.api.k.FlushFileBuffers(h),"pointer_postmove_flush_failed_observe_and_stop")
        need(self.read(target,MAX_IO,trace)==expected_bytes,"pointer_readback_mismatch_observe_and_stop")
        boundary=self.directory_boundary(target.parent)
        return {"pointer_exact_visible":True,"file_flush_reported_success":True,"directory":boundary,
                "power_loss_qualified":False,"native_atomicity_qualified":False,"trace":trace}
