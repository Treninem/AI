[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Native Windows required.' }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$sourceUpdate = Join-Path $PSScriptRoot '..\update'
. (Join-Path $sourceUpdate 'windows_component_replace.ps1')
Initialize-TrenvoqComponentReplaceIO
$temp = [IO.Path]::GetTempPath().TrimEnd('\')
$root = Join-Path $temp ('TRENVOQ component handoff ' + [Guid]::NewGuid().ToString('N'))
[TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($root)

function Write-TestOwnerSignal([string]$Path,[string]$Nonce,[int]$HelperPid) {
    $tmp=$Path+'.tmp'
    Write-TrenvoqComponentRecord $tmp (ConvertTo-Json -Compress -InputObject @{nonce=$Nonce;pid=$HelperPid})
    [IO.File]::Move($tmp,$Path)
}

function Wait-File([string]$Path,[int]$TimeoutMs) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        if (Test-Path -LiteralPath $Path -PathType Leaf) { return $true }
        Start-Sleep -Milliseconds 50
    }
    return $false
}
$oldSource = @'
using System;
using System.IO;
using System.Threading;
public class OldTestApp {
  public static void Main() {
    var path=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"fixture-exit-old");
    for(int count=0;count<1800&&!File.Exists(path);count++) Thread.Sleep(50);
  }
}
'@
$newSource = @'
using System;
using System.IO;
using System.Text;
using System.Threading;
using System.Diagnostics;
using System.Security.Cryptography;
public class NewTestApp {
  public static void Main(string[] args) {
    if((args.Length!=4&&args.Length!=5)||args[0]!="--"||args[1]!="--trenvoq-component-ready"||!args[3].StartsWith("a")) return;
    var installed=AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
    string digest;
    using(var sha=SHA256.Create()) {
      digest=BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(installed.ToLowerInvariant()))).Replace("-","").ToLowerInvariant();
    }
    var transaction=Path.Combine(Directory.GetParent(installed).FullName,".tq-upd-"+digest.Substring(0,32));
    if(args.Length==5) transaction=Path.Combine(transaction,args[4]);
    var receipt=Path.Combine(transaction,"r-"+args[3].Substring(0,32)+".ok");
    using (var process=Process.GetCurrentProcess()) {
      var text="ok|"+args[2]+"|"+args[3]+"|"+process.Id;
      File.WriteAllText(receipt+".tmp",text,new UTF8Encoding(false));
      File.Move(receipt+".tmp",receipt);
    }
    var marker=Path.Combine(installed,"fixture-exit-"+args[2]);
    for(int count=0;count<1200&&!File.Exists(marker);count++) Thread.Sleep(50);
  }
}
'@
$oldBinary=Join-Path $root 'old-test.exe'
$newBinary=Join-Path $root 'new-test.exe'
$nextBinary=Join-Path $root 'next-test.exe'
try {
    Add-Type -TypeDefinition $oldSource -OutputAssembly $oldBinary -OutputType ConsoleApplication
    Add-Type -TypeDefinition $newSource -OutputAssembly $newBinary -OutputType ConsoleApplication
    Add-Type -TypeDefinition ($newSource.Replace('NewTestApp','NextTestApp')) -OutputAssembly $nextBinary -OutputType ConsoleApplication
    $nextHash=(Get-FileHash -LiteralPath $nextBinary).Hash.ToLowerInvariant()
    $oldHash=(Get-FileHash -LiteralPath $oldBinary).Hash.ToLowerInvariant()
    $newHash=(Get-FileHash -LiteralPath $newBinary).Hash.ToLowerInvariant()
    foreach ($case in @('accept','recover','cancel','closed-without-consent')) {
        $caseRoot=Join-Path $root $case
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($caseRoot)
        $install=Join-Path $caseRoot 'installed app'
        $job=Join-Path $caseRoot 'job scripts'
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($install)
        [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($job)
        $app=Join-Path $install 'AuroraFox.exe'
        $archive=Join-Path $job 'overlay.zip'
        Copy-Item -LiteralPath $oldBinary -Destination $app
        [IO.File]::WriteAllText((Join-Path $install 'model.gguf'),'model that must not be changed')
        [IO.File]::WriteAllText((Join-Path $install 'unins000.dat'),'registration that must not be changed')
        foreach ($script in @('windows_component_apply_job.ps1','windows_component_replace.ps1','windows_component_stage.ps1','windows_component_inventory.ps1')) {
            Copy-Item -LiteralPath (Join-Path $sourceUpdate $script) -Destination $job
        }
        $zip=[IO.Compression.ZipFile]::Open($archive,[IO.Compression.ZipArchiveMode]::Create)
        try { $null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip,$newBinary,'AuroraFox.exe') } finally { $zip.Dispose() }
        $nonce=if($case -eq 'accept'){ 'a'*64 } else { 'b'*64 }
        $fixtureBody=[Text.Encoding]::UTF8.GetBytes('synthetic prior authenticated input, no remote access')
        $sha=[Security.Cryptography.SHA256]::Create()
        try { $manifestDigest=([BitConverter]::ToString($sha.ComputeHash($fixtureBody))).Replace('-','').ToLowerInvariant() }
        finally { $sha.Dispose() }
        [byte[]]$envelope=[BitConverter]::GetBytes([uint32]$fixtureBody.Length)+[BitConverter]::GetBytes([uint32]128)+$fixtureBody+([byte[]]::new(128))
        [IO.File]::WriteAllBytes((Join-Path $job 'signed-input.bin'), $envelope)
        $spec=@{
            manifest_sha256=$manifestDigest; old_sha256=$oldHash; new_sha256=$newHash; nonce=$nonce
            old_bytes=(Get-Item -LiteralPath $oldBinary).Length; new_bytes=(Get-Item -LiteralPath $newBinary).Length
            base_version='1.5.1.0'; target_version='1.5.1.1'
        }
        $request=@{job_nonce=$nonce;package_sha256=(Get-FileHash -LiteralPath $archive).Hash.ToLowerInvariant()
            package_bytes=(Get-Item -LiteralPath $archive).Length;spec=$spec}
        [IO.File]::WriteAllText((Join-Path $job 'activate.json'),(ConvertTo-Json -Compress -Depth 4 -InputObject $request))
        $old=$null; $helper=$null; $model=$null
        try {
            $old=Start-Process -FilePath $app -WorkingDirectory $install -PassThru
            $model=[IO.File]::Open((Join-Path $install 'model.gguf'),'Open','Read','None')
            $native=Join-Path $PSHOME 'powershell.exe'
            $wrapper=Join-Path $job 'windows_component_apply_job.ps1'
            $jobArgs=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $wrapper + '"'),
                '-InstallRoot',('"' + $install + '"'),'-ParentPid',[string]$old.Id,'-JobNonce',$nonce)
            $helperOut=Join-Path $job 'helper.stdout.txt'
            $helperErr=Join-Path $job 'helper.stderr.txt'
            $helper=Start-Process -FilePath $native -ArgumentList $jobArgs -PassThru -RedirectStandardOutput $helperOut -RedirectStandardError $helperErr
            $isReady=Wait-File (Join-Path $job 'ready-to-quit.json') 30000
            if (-not $isReady -or $old.HasExited -or (Get-FileHash -LiteralPath $app).Hash.ToLowerInvariant() -cne $oldHash) {
                foreach($log in @($helperOut,$helperErr,(Join-Path $job 'status.json'))) { if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log } }
                throw "Expected handshake before any change to the running application (test=$case ready=$isReady ownerExited=$($old.HasExited) helperExited=$($helper.HasExited))."
            }
            if ($case -in @('cancel','closed-without-consent')) {
                if ($case -eq 'cancel') {
                    Write-TestOwnerSignal (Join-Path $job 'cancel-request.json') $nonce $helper.Id
                } else {
                    [IO.File]::WriteAllText((Join-Path $install 'fixture-exit-old'),'exit')
                }
                if (-not $helper.WaitForExit(15000)) { throw 'Unapproved helper did not exit.' }
                $txn=Get-ChildItem -LiteralPath $caseRoot -Directory -Force -Filter '.tq-upd-*'
                if ((Get-FileHash -LiteralPath $app).Hash.ToLowerInvariant() -cne $oldHash -or
                    @([IO.Directory]::EnumerateDirectories($txn.FullName)).Count -ne 0 -or
                    (Test-Path -LiteralPath (Join-Path $txn.FullName 'signed-input.bin')) -or
                    (Test-Path -LiteralPath (Join-Path $txn.FullName 'prepared.json')) -or
                    ($case -eq 'cancel' -and $old.HasExited)) { throw 'Unapproved owner handoff changed live bytes or reserved transaction.' }
                Write-Output "TRENVOQ_NATIVE_OWNER_HANDOFF_BOUNDARY_OK case=$case"
                continue
            }
            Write-TestOwnerSignal (Join-Path $job 'owner-quit.json') $nonce $helper.Id
            if (-not (Wait-File (Join-Path $job 'owner-ack.json') 10000)) { throw 'Missing owner consent acknowledgment.' }
            [IO.File]::WriteAllText((Join-Path $install 'fixture-exit-old'),'exit')
            if (-not $helper.WaitForExit(103000)) { throw 'Helper ended too late.' }
            $statusPath=Join-Path $job 'status.json'
            if (-not (Test-Path -LiteralPath $statusPath)) {
                foreach($log in @($helperOut,$helperErr)) { if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log } }
                throw "Helper exited without status (test=$case code=$($helper.ExitCode))."
            }
            $status=Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
            $expected=if($case -eq 'accept'){ $newHash } else { $oldHash }
            $expectedState=if($case -eq 'accept'){ 'updated' } else { 'failed' }
            if ($status.nonce -cne $nonce -or $status.state -cne $expectedState -or
                (Get-FileHash -LiteralPath $app).Hash.ToLowerInvariant() -cne $expected -or
                [IO.File]::ReadAllText((Join-Path $install 'unins000.dat')) -cne 'registration that must not be changed') {
                foreach($log in @($helperOut,$helperErr,$statusPath)) { if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log } }
                throw "Wrong installed application result for $case."
            }
            $model.Dispose(); $model=$null
            if ([IO.File]::ReadAllText((Join-Path $install 'model.gguf')) -cne 'model that must not be changed') { throw 'Model was affected.' }
            if ($case -in @('accept','recover')) {
                $isRetry = $case -eq 'recover'
                $nextJob=Join-Path $caseRoot 'next job'
                [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($nextJob)
                foreach ($script in @('windows_component_apply_job.ps1','windows_component_replace.ps1','windows_component_stage.ps1','windows_component_inventory.ps1')) {
                    Copy-Item -LiteralPath (Join-Path $sourceUpdate $script) -Destination $nextJob
                }
                $nextZip=Join-Path $nextJob 'overlay.zip'
                $z=[IO.Compression.ZipFile]::Open($nextZip,[IO.Compression.ZipArchiveMode]::Create)
                try { $null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z,$(if($isRetry){$newBinary}else{$nextBinary}),'AuroraFox.exe') } finally { $z.Dispose() }
                $nextNonce='ac'+('2'*62)
                $nextBody=[Text.Encoding]::UTF8.GetBytes('synthetic next independently authenticated manifest')
                $hash=[Security.Cryptography.SHA256]::Create()
                try { $nextManifest=([BitConverter]::ToString($hash.ComputeHash($nextBody))).Replace('-','').ToLowerInvariant() }
                finally { $hash.Dispose() }
                [byte[]]$nextEnvelope=[BitConverter]::GetBytes([uint32]$nextBody.Length)+[BitConverter]::GetBytes([uint32]128)+$nextBody+([byte[]]::new(128))
                [IO.File]::WriteAllBytes((Join-Path $nextJob 'signed-input.bin'), $nextEnvelope)
                $nextSpec=@{manifest_sha256=$nextManifest;old_sha256=$newHash;new_sha256=$nextHash;nonce=$nextNonce
                    old_bytes=(Get-Item -LiteralPath $newBinary).Length;new_bytes=(Get-Item -LiteralPath $nextBinary).Length
                    base_version='1.5.1.1';target_version='1.5.1.2'}
                if ($isRetry) {
                    # Same signed target and exact 1.5.1.0 base, new nonce.
                    [IO.File]::WriteAllBytes((Join-Path $nextJob 'signed-input.bin'), $envelope)
                    $nextSpec=$spec.Clone()
                    $nextSpec.nonce=$nextNonce
                }
                $nextRequest=@{job_nonce=$nextNonce;package_sha256=(Get-FileHash -LiteralPath $nextZip).Hash.ToLowerInvariant()
                    package_bytes=(Get-Item -LiteralPath $nextZip).Length;spec=$nextSpec;previous=$spec}
                [IO.File]::WriteAllText((Join-Path $nextJob 'activate.json'),(ConvertTo-Json -Compress -Depth 4 -InputObject $nextRequest))
                if ($isRetry) {
                    # The rollback relaunch saw the initial fixture's exit marker.
                    # Launch a fresh exact old binary for the next ordinary handoff.
                    Start-Sleep -Milliseconds 500
                    Remove-Item -LiteralPath (Join-Path $install 'fixture-exit-old')
                    $priorProcess=Start-Process -FilePath $app -WorkingDirectory $install -PassThru
                } else {
                    $priorProcess=Get-Process -Id ([int]$status.process_id)
                }
                $nextHelper=$null
                try {
                    $nextWrapper=Join-Path $nextJob 'windows_component_apply_job.ps1'
                    $nextArgs=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + $nextWrapper + '"'),
                        '-InstallRoot',('"' + $install + '"'),'-ParentPid',[string]$priorProcess.Id,'-JobNonce',$nextNonce)
                    $nextOut=Join-Path $nextJob 'stdout.txt'
                    $nextErr=Join-Path $nextJob 'stderr.txt'
                    $nextHelper=Start-Process -FilePath $native -ArgumentList $nextArgs -PassThru -RedirectStandardOutput $nextOut -RedirectStandardError $nextErr
                    $null = $nextHelper.Handle
                    if (-not (Wait-File (Join-Path $nextJob 'ready-to-quit.json') 30000)) {
                        foreach($log in @($nextOut,$nextErr,(Join-Path $nextJob 'status.json'))) { if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log } }
                        throw 'Expected a separate next-generation handshake.'
                    }
                    Write-TestOwnerSignal (Join-Path $nextJob 'owner-quit.json') $nextNonce $nextHelper.Id
                    if (-not (Wait-File (Join-Path $nextJob 'owner-ack.json') 10000)) { throw 'Missing next-generation consent acknowledgment.' }
                    $exitMarker=if($isRetry){'fixture-exit-old'}else{'fixture-exit-1.5.1.1'}
                    [IO.File]::WriteAllText((Join-Path $install $exitMarker),'exit')
                    if (-not $nextHelper.WaitForExit(103000)) { throw 'Next-generation helper ended too late.' }
                    $nextStatePath=Join-Path $nextJob 'status.json'
                    if ($null -ne $nextHelper.ExitCode -and $nextHelper.ExitCode -ne 0) {
                        foreach($log in @($nextOut,$nextErr,$nextStatePath)) { if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log } }
                        throw 'Next-generation helper did not commit.'
                    }
                    $nextState=Get-Content -LiteralPath $nextStatePath -Raw | ConvertFrom-Json
                    $txn=Get-ChildItem -LiteralPath $caseRoot -Directory -Force -Filter '.tq-upd-*'
                    if ($isRetry) {
                        $selection=Get-Content -LiteralPath (Join-Path $txn.FullName 'generation-0001\selection.json') -Raw | ConvertFrom-Json
                        if ($selection.schema -ne 2 -or $selection.prior_terminal -cne 'restored' -or
                            $nextState.nonce -cne $nextNonce -or $nextState.state -cne 'updated' -or
                            (Get-FileHash -LiteralPath $app).Hash.ToLowerInvariant() -cne $newHash -or
                            (Get-FileHash -LiteralPath (Join-Path $txn.FullName 'failed.exe')).Hash.ToLowerInvariant() -cne $newHash -or
                            (Get-FileHash -LiteralPath (Join-Path $txn.FullName 'generation-0001\previous.exe')).Hash.ToLowerInvariant() -cne $oldHash -or
                            -not (Test-Path -LiteralPath (Join-Path $txn.FullName 'restored.json'))) {
                            throw 'Restored retry did not preserve the exact signed failure evidence.'
                        }
                    } elseif ($nextState.nonce -cne $nextNonce -or $nextState.state -cne 'updated' -or
                        (Get-FileHash -LiteralPath $app).Hash.ToLowerInvariant() -cne $nextHash -or
                        (Get-FileHash -LiteralPath (Join-Path $txn.FullName 'previous.exe')).Hash.ToLowerInvariant() -cne $oldHash -or
                        (Get-FileHash -LiteralPath (Join-Path $txn.FullName 'generation-0001\\previous.exe')).Hash.ToLowerInvariant() -cne $newHash) {
                        throw 'Sequential component generations did not preserve the exact two backups.'
                    }
                } finally {
                    if ($nextHelper) { if (-not $nextHelper.HasExited) { $nextHelper.Kill(); $null=$nextHelper.WaitForExit(3000) }; $nextHelper.Dispose() }
                    if ($priorProcess) { $priorProcess.Dispose() }
                }
            }
        } finally {
            [IO.File]::WriteAllText((Join-Path $install 'fixture-exit-1.5.1.1'),'exit')
            [IO.File]::WriteAllText((Join-Path $install 'fixture-exit-1.5.1.2'),'exit')
            [IO.File]::WriteAllText((Join-Path $install 'fixture-exit-old'),'exit')
            if ($model) { $model.Dispose() }
            if ($helper) { if (-not $helper.HasExited) { $helper.Kill(); $null=$helper.WaitForExit(3000) }; $helper.Dispose() }
            if ($old) { if (-not $old.HasExited) { $old.Kill(); $null=$old.WaitForExit(3000) }; $old.Dispose() }
        }
    }
    Write-Output 'TRENVOQ_NATIVE_COMPONENT_APPLY_JOB_OK accepted_rolled_back_and_next_generation_and_same_target_retry'
} finally {
    Start-Sleep -Milliseconds 300
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
