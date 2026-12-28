[CmdletBinding()]
param([string]$Repo=$env:GITHUB_WORKSPACE)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why) { if (!$ok) {throw $why} }
function Sha([string]$p) {(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
Need ($IsWindows -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1601-readiness-diag-m3575') 'Exact disposable runner required.'
Need ([string]::IsNullOrEmpty($env:UPDATE_KEY_B64)) 'No signing key allowed.'
$source=Join-Path $Repo 'update'
foreach($n in @('windows_component_apply_job.ps1','windows_component_replace.ps1','windows_component_stage.ps1','windows_component_inventory.ps1')) {
    $expected=(& git -C $Repo rev-parse "294dcb600d27f0c1aeb5cc2280f4ae00f65ec9d8:update/$n").Trim()
    Need ($LASTEXITCODE -eq 0 -and (& git -C $Repo hash-object (Join-Path $source $n)).Trim() -ceq $expected) "Source mismatch $n"
    $tokens=$null; $errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $source $n),[ref]$tokens,[ref]$errors)
    Need (@($errors).Count -eq 0) "Parser rejected $n"
}
. (Join-Path $source 'windows_component_replace.ps1')
Initialize-TrenvoqComponentReplaceIO
$root=Join-Path $env:RUNNER_TEMP ('tq-ready-'+[Guid]::NewGuid().ToString('N'))
Need (!(Test-Path -LiteralPath $root)) 'Fixture collision.'
[TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($root)
$install=Join-Path $root 'install'; [TrenvoqComponentReplaceIO]::EnsurePrivateDirectory($install)
$job=Join-Path $root 'job'; $newdir=Join-Path $root 'new'; foreach($dir in @($job,$newdir)) {$null=[IO.Directory]::CreateDirectory($dir)}
$live=Join-Path $install 'AuroraFox.exe'; $new=Join-Path $newdir 'AuroraFox.exe'
$owner=$null;$helper=$null
$rule='TRENVOQ-M3575-'+[Guid]::NewGuid().ToString('N');$createdRule=$false
$prior=@{}
foreach($name in @('APPDATA','LOCALAPPDATA','TEMP','TMP')) { $prior[$name]=[Environment]::GetEnvironmentVariable($name,'Process') }
try {
    $cs=Join-Path $root 'fixture.cs';$csc=Join-Path $env:SystemRoot 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
    Need (Test-Path -LiteralPath $csc) 'Native compiler unavailable.'
    [IO.File]::WriteAllText($cs,'using System; using System.Threading; class F { static void Main() { Thread.Sleep(Timeout.Infinite); } }')
    & $csc /nologo /target:winexe "/out:$live" $cs
    Need ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $live)) 'Old fixture compile failed.'
    [IO.File]::WriteAllText($cs,'using System; using System.Threading; class F { static void Main() { Console.Write(1); Thread.Sleep(Timeout.Infinite); } }')
    & $csc /nologo /target:winexe "/out:$new" $cs
    Need ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $new) -and (Sha $new) -cne (Sha $live)) 'New fixture compile failed.'
    $oldhash=Sha $live
    $zip=Join-Path $job 'overlay.zip'
    Compress-Archive -LiteralPath $new -DestinationPath $zip
    $nonce=[Guid]::NewGuid().ToString('N')+[Guid]::NewGuid().ToString('N')
    $body=[Text.Encoding]::UTF8.GetBytes('{"synthetic_fixture":true,"not_an_authorized_offer":true}')
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$digest=[Convert]::ToHexString($sha.ComputeHash($body)).ToLowerInvariant()} finally {$sha.Dispose()}
    $spec=[ordered]@{manifest_sha256=$digest;base_version='1.6.0.0';target_version='1.6.0.1';old_bytes=[long](Get-Item -LiteralPath $live).Length;old_sha256=$oldhash;new_bytes=[long](Get-Item -LiteralPath $new).Length;new_sha256=(Sha $new);nonce=$nonce}
    $request=[ordered]@{job_nonce=$nonce;package_sha256=(Sha $zip);package_bytes=[long](Get-Item -LiteralPath $zip).Length;spec=$spec}
    [IO.File]::WriteAllText((Join-Path $job 'activate.json'),(ConvertTo-Json -Compress -Depth 6 $request))
    foreach($n in @('windows_component_apply_job.ps1','windows_component_replace.ps1','windows_component_stage.ps1','windows_component_inventory.ps1')) {Copy-Item -LiteralPath (Join-Path $source $n) -Destination $job}
    # Synthetic proof envelope only, never a production signature. No activation allowed.
    $signature=[byte[]]::new(128)
    $stream=[IO.File]::Open((Join-Path $job 'signed-input.bin'),'CreateNew','Write','None')
    try {$w=[IO.BinaryWriter]::new($stream);$w.Write([uint32]$body.Length);$w.Write([uint32]$signature.Length);$w.Write($body);$w.Write($signature);$w.Flush();$stream.Flush($true)} finally {$stream.Dispose()}
    foreach($name in $prior.Keys) { $dir=Join-Path $root $name; $null=[IO.Directory]::CreateDirectory($dir); [Environment]::SetEnvironmentVariable($name,$dir,'Process') }
    Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles must be enabled.'
    New-NetFirewallRule -DisplayName $rule -Direction Outbound -Program $live -Action Block -Profile Any | Out-Null
    $createdRule=$true
    $fr=Get-NetFirewallRule -DisplayName $rule; $af=$fr | Get-NetFirewallApplicationFilter
    Need ($fr.Enabled -eq 'True' -and $fr.Action -eq 'Block' -and $fr.Direction -eq 'Outbound' -and $af.Program -ieq $live) 'Fixture firewall readback failed.'
    $owner=Start-Process -FilePath $live -WorkingDirectory $install -PassThru
    Need (!$owner.HasExited -and $owner.MainModule.FileName -ieq $live) 'Wrong synthetic owner.'
    $shell=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $psi=[Diagnostics.ProcessStartInfo]::new(); $psi.FileName=$shell; $psi.WorkingDirectory=$job; $psi.UseShellExecute=$false
    $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    # Restrict only this child to trusted Windows PowerShell system modules.
    # No ACL validation is disabled or replaced.
    $nativeModules=Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/Modules'
    Need (Test-Path -LiteralPath (Join-Path $nativeModules 'Microsoft.PowerShell.Security') -PathType Container) 'Native security module missing.'
    $psi.Environment['PSModulePath']=$nativeModules
    $probe=[Diagnostics.ProcessStartInfo]::new()
    $probe.FileName=$shell;$probe.WorkingDirectory=$job;$probe.UseShellExecute=$false
    $probe.RedirectStandardOutput=$true;$probe.RedirectStandardError=$true
    $probe.Environment['PSModulePath']=$nativeModules
    $probe.Environment['TQ_ACL_FIXTURE']=$install
    foreach($arg in @('-NoProfile','-NonInteractive','-Command','$ErrorActionPreference="Stop"; Import-Module Microsoft.PowerShell.Security -ErrorAction Stop; $a=Get-Acl -LiteralPath $env:TQ_ACL_FIXTURE; if(!$a.AreAccessRulesProtected){throw "Private fixture ACL missing"}; $c=Get-Command Get-Acl; if($c.ModuleName -cne "Microsoft.PowerShell.Security"){throw "Wrong ACL module"}; Write-Output "M3575_NATIVE_ACL_MODULE_OK"')) {$probe.ArgumentList.Add($arg)}
    $pp=[Diagnostics.Process]::Start($probe)
    try {
        $po=$pp.StandardOutput.ReadToEndAsync();$pe=$pp.StandardError.ReadToEndAsync()
        if(!$pp.WaitForExit(30000)){$pp.Kill($true);throw 'Native ACL probe timed out.'}
        $pout=$po.GetAwaiter().GetResult();$perr=$pe.GetAwaiter().GetResult()
        Write-Host $pout;Write-Host $perr
        Need ($pp.ExitCode -eq 0 -and $pout.Contains('M3575_NATIVE_ACL_MODULE_OK')) 'Native ACL probe failed.'
    } finally {if(!$pp.HasExited){$pp.Kill($true);$null=$pp.WaitForExit(10000)};$pp.Dispose()}

    foreach($arg in @('-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',(Join-Path $job 'windows_component_apply_job.ps1'),'-InstallRoot',$install,'-ParentPid',[string]$owner.Id,'-JobNonce',$nonce)) {$psi.ArgumentList.Add($arg)}
    $helper=[Diagnostics.Process]::Start($psi)
    $stdout=$helper.StandardOutput.ReadToEndAsync();$stderr=$helper.StandardError.ReadToEndAsync()
    $ready=Join-Path $job 'ready-to-quit.json';$watch=[Diagnostics.Stopwatch]::StartNew()
    $seen=$false
    while(!$helper.HasExited -and $watch.Elapsed.TotalSeconds -lt 100) {
        if(Test-Path -LiteralPath $ready) {
            try {$receipt=Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json; if($receipt.nonce -ceq $nonce -and $receipt.pid -eq $helper.Id) {$seen=$true;break}} catch {}
        }
        Start-Sleep -Milliseconds 100
    }
    # Never close owner while helper runs. Even success deliberately exercises refusal.
    Need ($helper.WaitForExit(45000)) 'Helper failed to terminate while owner remained open.'
    $so=$stdout.GetAwaiter().GetResult();$se=$stderr.GetAwaiter().GetResult()
    if($so.Length -gt 10000){$so=$so.Substring(0,10000)}
    if($se.Length -gt 10000){$se=$se.Substring(0,10000)}
    Write-Host ('M3575_HELPER_STDOUT '+$so);Write-Host ('M3575_HELPER_STDERR '+$se)
    $status=Join-Path $job 'status.json'
    if(Test-Path -LiteralPath $status) {Write-Host ('M3575_HELPER_STATUS '+(Get-Content -LiteralPath $status -Raw))}
    Need (!$owner.HasExited -and (Sha $live) -ceq $oldhash) 'Synthetic owner changed.'
    if(!$seen) {throw "M3575_NATIVE_READINESS_REFUSED exit=$($helper.ExitCode)"}
    Need ($helper.ExitCode -ne 0) 'Unexpected success despite open owner.'
    Write-Host 'TRENVOQ_M3575_NATIVE_READINESS_OK OWNER_LEFT_OPEN NO_SWAP SYNTHETIC_PROOF_NO_SIGNATURE'
} finally {
    # Kill helper first, never permit swap on cleanup.
    if($helper){if(!$helper.HasExited){$helper.Kill($true);$null=$helper.WaitForExit(10000)};$helper.Dispose()}
    if($owner){if(!$owner.HasExited){$owner.Kill($true);$null=$owner.WaitForExit(10000)};$owner.Dispose()}
    foreach($name in $prior.Keys) {[Environment]::SetEnvironmentVariable($name,$prior[$name],'Process')}
    if($createdRule){Remove-NetFirewallRule -DisplayName $rule -ErrorAction Stop}
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop
}
