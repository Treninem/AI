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
    File.AppendAllText(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"fixture-child.tsv"),"started old image "+System.Diagnostics.Process.GetCurrentProcess().Id+Environment.NewLine);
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
    var installed=AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
    var report=Path.Combine(installed,"fixture-child.tsv");
    File.AppendAllText(report,"started new image "+Process.GetCurrentProcess().Id+" args="+String.Join("|",args)+Environment.NewLine);
    if(args.Length!=4||args[0]!="--"||args[1]!="--trenvoq-component-ready"||!args[3].StartsWith("a")) return;
    try {
    string digest;
    using(var sha=SHA256.Create()) {
      digest=BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(installed.ToLowerInvariant()))).Replace("-","").ToLowerInvariant();
    }
    var transaction=Path.Combine(Directory.GetParent(installed).FullName,".tq-upd-"+digest.Substring(0,32));
    var receipt=Path.Combine(transaction,"r-"+args[3].Substring(0,32)+".ok");
    using (var process=Process.GetCurrentProcess()) {
      var text="ok|"+args[2]+"|"+args[3]+"|"+process.Id;
      File.WriteAllText(receipt+".tmp",text,new UTF8Encoding(false));
      File.Move(receipt+".tmp",receipt);
    }
    var marker=Path.Combine(installed,"fixture-exit-new");
    for(int count=0;count<1200&&!File.Exists(marker);count++) Thread.Sleep(50);
    } catch (Exception problem) {
      File.AppendAllText(report,problem.ToString()+Environment.NewLine);
      throw;
    }
  }
}
'@
$oldBinary=Join-Path $root 'old-test.exe'
$newBinary=Join-Path $root 'new-test.exe'
try {
    Add-Type -TypeDefinition $oldSource -OutputAssembly $oldBinary -OutputType ConsoleApplication
    Add-Type -TypeDefinition $newSource -OutputAssembly $newBinary -OutputType ConsoleApplication
    $oldHash=(Get-FileHash -LiteralPath $oldBinary).Hash.ToLowerInvariant()
    $newHash=(Get-FileHash -LiteralPath $newBinary).Hash.ToLowerInvariant()
    foreach ($case in @('accept','recover')) {
        $caseRoot=Join-Path $root "$case transaction"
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
            base_version='1.5.0.4'; target_version='1.5.0.5'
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
            [IO.File]::WriteAllText((Join-Path $install 'fixture-exit-old'),'exit')
            if (-not $helper.WaitForExit(48000)) { throw 'Helper ended too late.' }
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
                foreach($log in @($helperOut,$helperErr,$statusPath,(Join-Path $install 'fixture-child.tsv'))) { if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log } }
                throw "Wrong installed application result for $case."
            }
            $model.Dispose(); $model=$null
            if ([IO.File]::ReadAllText((Join-Path $install 'model.gguf')) -cne 'model that must not be changed') { throw 'Model was affected.' }
        } finally {
            [IO.File]::WriteAllText((Join-Path $install 'fixture-exit-new'),'exit')
            [IO.File]::WriteAllText((Join-Path $install 'fixture-exit-old'),'exit')
            if ($model) { $model.Dispose() }
            if ($helper) { if (-not $helper.HasExited) { $helper.Kill(); $null=$helper.WaitForExit(3000) }; $helper.Dispose() }
            if ($old) { if (-not $old.HasExited) { $old.Kill(); $null=$old.WaitForExit(3000) }; $old.Dispose() }
        }
    }
    Write-Output 'TRENVOQ_NATIVE_COMPONENT_APPLY_JOB_OK accepted_and_rolled_back'
} finally {
    Start-Sleep -Milliseconds 300
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
