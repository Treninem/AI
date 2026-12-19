# Create-only provisioning of the embedded diagnostic helper

This is an unwired, internal operation on the existing authenticated
`SiblingPreparation.PreparedLayout`. Its caller supplies release envelopes
only, not an EXE, payload bytes, file path, trust key, lease, or install root.
No launch, model/profile operation, journal/pointer, readiness, or product
activation is performed. Policy and ownership remain shared with the existing
external prepared workspace; the prior install is untouched.

1. Re-authenticate the fixed signed 04→05 bridge and full signed compatible
   target against the workspace's native pins and phase gate; re-authenticate
   the dedicated signed external dispatcher bundle binding the exact bridge,
   target raw digest, and helper name/length/digest. The bundle stays detached
   to avoid hashing the bridge recursively.
2. Read the exact signed 05 PE through the already held source file handle
   using PEReader, not LoadLibrary, PCK script, directory search or extraction
   by a caller. The fixed Windows resource is numeric RCDATA type **10**, ID
   **21585**, language **0x0409**. The resource table and every inspected row
   are bounded, the bytes must match the signed helper precisely, and the
   payload must be an x64 executable PE. Existing signed bridge and helper
   trust anchors are unchanged.
3. Only then create two fixed sibling subdirectories with protected native
   owner/SYSTEM DACLs. Create a fixed incoming file exclusively by relative
   native NTFS open; verify ACL, canonical identity, no reparse/hardlink/ADS,
   write expected bytes and flush, then re-read the digest. Reveal only the
   exact final helper leaf with a relative, handle-bound **no-replace**
   [NT rename](https://learn.microsoft.com/windows-hardware/drivers/ddi/ntifs/ns-ntifs-_file_rename_information).
   Flush again, compare a simultaneously open named observer against the
   writer, then reacquire a read-only/no-write/no-delete pin and check the same
   NTFS object and digest. No status is promoted and no helper is started.

Existing/partial directories are refused, never reused or deleted. Before
the atomic reveal, the ordinary launch edge cannot find a final helper and
will refuse a directory with any unexpected entries. On failure afterwards
the launch edge must independently re-authenticate the entire named helper
and private state; provisioning does not provide any activation receipt.
This does not claim machine-power-loss recovery or a durable active pointer.

## Disposable verification

```powershell
pwsh -NoLogo -NoProfile -File tests/windows_generation_external_dispatcher_smoke.ps1
pwsh -NoLogo -NoProfile -File tests/windows_generation_external_dispatcher_smoke.ps1 -NativeDispatcherExe <diagnostic NativeAOT image built on this CI runner> -ProvisionEmbedded
```

The first command exercises actual bounded resource-directory logic and
closed helper inventory with isolated fixture trust; it does not exercise
NTFS or native PE embedding. The second injects the helper as a PE resource
in a never-executed Windows fixture bridge, signs that complete fixture
image/envelopes using a throwaway key, and checks that valid provisioning
changes only the private workspace. It also checks a signed wrong helper
digest leaves the workspace untouched, and a precreated partial incoming
file is refused without adoption/cleanup. It does not launch the helper.
Optional kernel proof must be run only on a disposable Windows CI runner
using the exact owned diagnostic image.

Product packaging must separately embed this resource into an approved
bridge PE **before** its release signature/inventory is issued and qualify
the exact 04→05 same-PID receipt. There is no live signer, publisher,
customer-path action, or release automation here. Do not treat this proof
as release authorization.
