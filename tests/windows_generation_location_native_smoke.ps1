# Disposable test only. Does not launch a child or assert that synthetic images
# are actual process images. Never consumes external install/manifest arguments.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or -not $env:RUNNER_TEMP -or $env:GITHUB_ACTIONS -cne 'true') {
    throw 'Disposable Windows runner required.'
}

Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;

public static class TrenvoqLocationFixtureNative {
    [StructLayout(LayoutKind.Sequential)]
    private struct Info {
        public uint Attributes;
        public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
        public uint VolumeSerial, SizeHigh, SizeLow, LinkCount, FileIdHigh, FileIdLow;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, uint share,
        IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info i);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle h, StringBuilder value, uint capacity, uint flags);

    public sealed class PathPin : IDisposable {
        internal SafeFileHandle Handle;
        public string Key, Volume, FileId, Hash;
        public long Length;
        public void Dispose() { if (Handle != null) Handle.Dispose(); }
    }

    public static PathPin Open(string path, bool directory, bool hash) {
        // No write/delete sharing while sampled. OPEN_REPARSE_POINT means the
        // final path must itself be a real object instead of following a link.
        var h = CreateFileW(path, hash ? 0x80000000u : 0x80u, 1, IntPtr.Zero, 3,
            0x02200000u, IntPtr.Zero);
        if (h.IsInvalid) {
            var code = Marshal.GetLastWin32Error();
            h.Dispose();
            throw new Win32Exception(code);
        }
        try {
            Info i;
            if (!GetFileInformationByHandle(h, out i)) throw new Win32Exception(Marshal.GetLastWin32Error());
            if ((i.Attributes & 0x400) != 0) throw new IOException("Reparse entry refused");
            if (((i.Attributes & 0x10) != 0) != directory) throw new IOException("Wrong object type");
            if (!directory && i.LinkCount != 1) throw new IOException("Non-unique fixture file");
            var buffer = new StringBuilder(32768);
            var count = GetFinalPathNameByHandleW(h, buffer, (uint)buffer.Capacity, 1);
            if (count == 0) throw new Win32Exception(Marshal.GetLastWin32Error());
            if (count >= buffer.Capacity) throw new IOException("Canonical path too long");
            var text = buffer.ToString();
            if (!text.StartsWith(@"\\?\Volume{", StringComparison.OrdinalIgnoreCase))
                throw new IOException("Canonical local volume GUID required");
            var cut = text.IndexOf('\\', 4);
            if (cut < 0) throw new IOException("Volume root delimiter absent");
            var volume = text.Substring(4, cut - 4).ToLowerInvariant();
            Guid id;
            if (!Guid.TryParseExact(volume.Substring(6), "B", out id))
                throw new IOException("Invalid canonical volume GUID");
            var pin = new PathPin {
                Handle = h, Key = volume + text.Substring(cut).Replace('\\', '/'), Volume = volume,
                FileId = i.VolumeSerial.ToString("x8") + ":" + i.FileIdHigh.ToString("x8") + i.FileIdLow.ToString("x8"),
                Length = ((long)i.SizeHigh << 32) | i.SizeLow
            };
            if (hash) {
                // Non-owning handle view permits hashing while retaining the
                // original no-write/no-delete handle through the caller check.
                using (var view = new SafeFileHandle(h.DangerousGetHandle(), false))
                using (var stream = new FileStream(view, FileAccess.Read))
                using (var sha = SHA256.Create()) {
                    if (stream.Length != pin.Length || stream.Length > 4096)
                        throw new IOException("Invalid bounded synthetic fixture length");
                    pin.Hash = BitConverter.ToString(sha.ComputeHash(stream)).Replace("-", "").ToLowerInvariant();
                }
            }
            return pin;
        } catch { h.Dispose(); throw; }
    }
}
'@

function Assert-Fixture([bool] $Condition, [string] $Failure) {
    if (-not $Condition) { throw $Failure }
}

$fixture = Join-Path $env:RUNNER_TEMP ('tqloc-' + [Guid]::NewGuid().ToString('N'))
$ntfs = [IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($fixture)))
Assert-Fixture ($ntfs.DriveType -eq 'Fixed' -and $ntfs.DriveFormat -eq 'NTFS') 'Fixed local NTFS required'
$rootName = Join-Path $fixture 'AuroraFox'
$store = Join-Path $rootName '.tq-generations'
$gen = 'generation-0000000000000042'
$genDir = Join-Path $store $gen
$childName = Join-Path $genDir 'AuroraFox.exe'
$modelPath = Join-Path $rootName 'core_runtime/engine/aurorafox-core.gguf'
$link = Join-Path $store 'staged-link'
$f = $null
$r = $null
$s = $null
$g = $null
$child = $null
$model = $null
$core = $null
$engine = $null
try {
    [void][IO.Directory]::CreateDirectory($genDir)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($modelPath))
    # These bytes are deliberately not executable or a neural model.
    $encoding = [Text.UTF8Encoding]::new($false)
    [IO.File]::WriteAllText($childName, "TRENVOQ-LOCATION-CHILD" + [char]10, $encoding)
    [IO.File]::WriteAllText($modelPath, "TRENVOQ-ORIGINAL-MODEL" + [char]10, $encoding)
    [void](New-Item -ItemType Junction -Path $link -Target $genDir)
    $f = [TrenvoqLocationFixtureNative]::Open($fixture, $true, $false)
    $r = [TrenvoqLocationFixtureNative]::Open($rootName, $true, $false)
    $s = [TrenvoqLocationFixtureNative]::Open($store, $true, $false)
    $g = [TrenvoqLocationFixtureNative]::Open($genDir, $true, $false)
    $child = [TrenvoqLocationFixtureNative]::Open($childName, $false, $true)
    $core = [TrenvoqLocationFixtureNative]::Open((Join-Path $rootName 'core_runtime'), $true, $false)
    $engine = [TrenvoqLocationFixtureNative]::Open((Join-Path $rootName 'core_runtime/engine'), $true, $false)
    $model = [TrenvoqLocationFixtureNative]::Open($modelPath, $false, $true)
    $volume = $r.Volume
    $pathPins = @($f,$s,$g,$child,$core,$engine,$model)
    foreach ($pin in $pathPins) { Assert-Fixture ($pin.Volume -ceq $volume) 'Wrong volume' }
    $rootPinAgain = [TrenvoqLocationFixtureNative]::Open($rootName, $true, $false)
    try { Assert-Fixture ($r.FileId -ceq $rootPinAgain.FileId -and $r.Key -ceq $rootPinAgain.Key) 'Root did not retain identity' }
    finally { $rootPinAgain.Dispose() }
    Assert-Fixture ($r.Key -ceq ($f.Key + '/AuroraFox') -and $s.Key -ceq ($r.Key + '/.tq-generations') -and $g.Key -ceq ($s.Key + '/' + $gen)) 'Wrong canonical directory chain'
    Assert-Fixture ($child.Key -ceq ($g.Key + '/AuroraFox.exe') -and $child.Hash -ceq '0bbbf9907278ea345e276fdd1cc6ad217fb2dea1050137b3cc4be1bad10d791a') 'Wrong native synthetic child path or bytes'
    Assert-Fixture ($core.Key -ceq ($r.Key + '/core_runtime') -and $engine.Key -ceq ($core.Key + '/engine')) 'Wrong canonical model ancestry'
    Assert-Fixture ($model.Key -ceq ($r.Key + '/core_runtime/engine/aurorafox-core.gguf') -and $model.Hash -ceq '50cc31b0959e6d0a9b8ab0e202749d47d3e950ec7ff320e21733aa75a10fff0c') 'Original model fixture not selected'

    # Native final-component open refuses a reparse point even if its target
    # bytes/volume would match. Each managed ancestor requires its own handle.
    $rejected = $false
    try { $bad = [TrenvoqLocationFixtureNative]::Open($link, $true, $false); $bad.Dispose() }
    catch { if ($_.Exception.GetBaseException().Message -cne 'Reparse entry refused') { throw }; $rejected = $true }
    Assert-Fixture $rejected 'Junction was followed or accepted'
    Write-Output 'TRENVOQ_WINDOWS_GENERATION_LOCATION_NATIVE_FIXTURE_OK ntfs=true held_handles=true reparse_denied=true process_image=false profile=false'
} finally {
    foreach ($old in @($model,$engine,$core,$child,$g,$s,$r,$f)) { if ($null -ne $old) { $old.Dispose() } }
    if ([IO.Directory]::Exists($link)) { [IO.Directory]::Delete($link) }
    if ([IO.Directory]::Exists($fixture)) { [IO.Directory]::Delete($fixture, $true) }
}
