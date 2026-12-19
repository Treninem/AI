[CmdletBinding()]
param([switch] $NativeAot,[switch] $RetainForStaticReceipt)
$ErrorActionPreference = 'Stop'
if($RetainForStaticReceipt -and (!$NativeAot -or !$IsWindows -or !$env:RUNNER_TEMP -or
        !$env:GITHUB_OUTPUT -or $env:GITHUB_ACTIONS -cne 'true')){
    throw 'Static custody requires the same disposable Windows Actions job and NativeAOT mode'
}

Set-StrictMode -Version Latest
$repo = Split-Path -Parent $PSScriptRoot
$productionParser = Join-Path $repo 'update/native/windows_generation_signed_inventory.cs'
$productionDispatcher = Join-Path $repo 'update/native/dispatcher'
$root = Join-Path ([IO.Path]::GetTempPath()) ('tq-aot-dispatcher-' + [Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$custodySourcePin = $null
$custody = $null
$custodyReady = $false


function Require([bool] $ok, [string] $reason) { if (!$ok) { throw $reason } }

function Convert-Request([uint32] $op, [byte[]] $raw, [byte[]] $sig, [uint32[]] $version = @(0,0,0,0),
                         [switch] $Trailing, [uint32] $DeclaredSize = 0) {
    $stream = [IO.MemoryStream]::new()
    $writer = [IO.BinaryWriter]::new($stream)
    try {
        $writer.Write([Text.Encoding]::ASCII.GetBytes('TQD1'))
        $writer.Write($op)
        if ($DeclaredSize) { $writer.Write($DeclaredSize) } else { $writer.Write([uint32]$raw.Length) }
        $writer.Write([uint32]$sig.Length)
        foreach ($part in $version) { $writer.Write($part) }
        $writer.Write($raw)
        $writer.Write($sig)
        if ($Trailing) { $writer.Write([byte]0xaa) }
        $writer.Flush()
        return ,$stream.ToArray()
    } finally { $writer.Dispose() }
}

function Invoke-Frame([string] $exe, [string[]] $arguments, [byte[]] $request, [uint32] $expected) {
    $params = [Diagnostics.ProcessStartInfo]::new($exe)
    $params.WorkingDirectory = $root
    $params.UseShellExecute = $false
    $params.RedirectStandardInput = $true
    $params.RedirectStandardOutput = $true
    $params.RedirectStandardError = $true
    foreach ($arg in $arguments) { [void]$params.ArgumentList.Add($arg) }
    if($RetainForStaticReceipt){
        foreach($key in @('GITHUB_ENV','GITHUB_OUTPUT','GITHUB_TOKEN','GH_TOKEN','ACTIONS_RUNTIME_TOKEN',
                'ACTIONS_ID_TOKEN_REQUEST_TOKEN','ACTIONS_ID_TOKEN_REQUEST_URL')){
            [void]$params.Environment.Remove($key)
        }
    }

    foreach ($key in @('HOME','USERPROFILE','APPDATA','LOCALAPPDATA','XDG_DATA_HOME','XDG_CONFIG_HOME','XDG_CACHE_HOME')) {
        $target = Join-Path $root "profile-$key"
        [void][IO.Directory]::CreateDirectory($target)
        $params.Environment[$key] = $target
    }
    $process = [Diagnostics.Process]::Start($params)
    try {
        $out = [IO.MemoryStream]::new()
        $outTask = $process.StandardOutput.BaseStream.CopyToAsync($out)
        $errors = $process.StandardError.ReadToEndAsync()
        # Test requests are small. Real caller must independently deadline the
        # whole operation, including pipe send and process wait.
        $process.StandardInput.BaseStream.Write($request, 0, $request.Length)
        $process.StandardInput.Close()
        if (!$process.WaitForExit(20000)) { $process.Kill(); $process.WaitForExit(); throw 'dispatcher deadline exceeded' }
        [void]$outTask.GetAwaiter().GetResult()
        $err = $errors.GetAwaiter().GetResult()
        $reply = $out.ToArray()
        Require ($process.ExitCode -eq 0 -and $reply.Length -eq 8 -and $err -eq '') "dispatcher '$exe' did not return one frame and empty stderr (code=$($process.ExitCode); bytes=$($reply.Length)): $err"
        Require ([Text.Encoding]::ASCII.GetString($reply,0,4) -ceq 'TQR1') 'Invalid response domain'
        Require ([BitConverter]::ToUInt32($reply,4) -eq $expected) "wrong verdict: got $([BitConverter]::ToUInt32($reply,4)); expected $expected"
    } finally {
        if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
}

function Invoke-PrivateSession([string] $exe,[string[]] $argsList,[byte[]] $frame,
        [ValidateSet('valid','replay','wrong-nonce','foreign','truncated')][string] $mode) {
    $psi=[Diagnostics.ProcessStartInfo]::new($exe)
    $psi.WorkingDirectory=$root
    $psi.UseShellExecute=$false
    $psi.RedirectStandardInput=$true
    $psi.RedirectStandardOutput=$true
    $psi.RedirectStandardError=$true
    foreach($arg in $argsList){ [void]$psi.ArgumentList.Add($arg) }
    foreach($key in @('GITHUB_ENV','GITHUB_OUTPUT','GITHUB_TOKEN','GH_TOKEN','ACTIONS_RUNTIME_TOKEN',
            'ACTIONS_ID_TOKEN_REQUEST_TOKEN','ACTIONS_ID_TOKEN_REQUEST_URL')){ [void]$psi.Environment.Remove($key) }
    foreach($key in @('HOME','USERPROFILE','APPDATA','LOCALAPPDATA','XDG_DATA_HOME','XDG_CONFIG_HOME','XDG_CACHE_HOME')){
        $folder=Join-Path $root "profile-$key"
        [void][IO.Directory]::CreateDirectory($folder)
        $psi.Environment[$key]=$folder
    }
    $child=[Diagnostics.Process]::Start($psi)
    try {
        $errorTask=$child.StandardError.ReadToEndAsync()
        $stdin=$child.StandardInput.BaseStream
        $stdout=$child.StandardOutput.BaseStream
        $nonce=[Security.Cryptography.RandomNumberGenerator]::GetBytes(32)
        $digest=[Security.Cryptography.SHA256]::HashData($frame)
        $header=[byte[]]([Text.Encoding]::ASCII.GetBytes('TQP2')+[BitConverter]::GetBytes([int]$frame.Length)+$nonce)
        $stdin.Write($header,0,$header.Length)
        $stdin.Write($frame,0,$frame.Length)
        $stdin.Flush()
        $verify={
            param([uint32]$sequence,[uint32]$operation,[uint32]$status)
            $reply=[byte[]]::new(80)
            $mem=[Memory[byte]]::new($reply)
            $read=$stdout.ReadExactlyAsync($mem).AsTask()
            if(!$read.Wait(10000)){throw 'persistent fixture deadline'}
            if([Text.Encoding]::ASCII.GetString($reply,0,4) -cne 'TQA2' -or
                [BitConverter]::ToUInt32($reply,4) -ne $sequence -or [BitConverter]::ToUInt32($reply,8) -ne $operation -or
                [BitConverter]::ToUInt32($reply,12) -ne $status -or
                [Convert]::ToHexString($reply,16,32) -cne [Convert]::ToHexString($nonce) -or
                [Convert]::ToHexString($reply,48,32) -cne [Convert]::ToHexString($digest)) { throw 'persistent fixture reply mismatch' }
        }
        & $verify 0 0 $(if($mode -ceq 'foreign'){2}else{3})
        if($mode -cne 'foreign'){
            for($i=1;$i -le 3;++$i){
                $op=if($i -eq 3){[uint32]2}else{[uint32]1}
                $seq=if($mode -ceq 'replay' -and $i -eq 2){[uint32]1}else{[uint32]$i}
                $sentNonce=[byte[]]$nonce.Clone()
                if($mode -ceq 'wrong-nonce'){ $sentNonce[0]=$sentNonce[0] -bxor 1 }
                $wire=[byte[]]([Text.Encoding]::ASCII.GetBytes('TQC2')+[BitConverter]::GetBytes($seq)+[BitConverter]::GetBytes($op)+$sentNonce+$digest)
                if($mode -ceq 'truncated'){ $stdin.Write($wire,0,20); break }
                $stdin.Write($wire,0,$wire.Length)
                $stdin.Flush()
                if($mode -ceq 'wrong-nonce' -or ($mode -ceq 'replay' -and $i -eq 2)){ break }
                if($op -eq 2){ $child.StandardInput.Close() }
                & $verify $i $op 3
            }
        }
        $child.StandardInput.Close()
        if(!$child.WaitForExit(10000)){ throw 'persistent test child did not exit' }
        $wanted=if($mode -cin @('valid','foreign')){0}else{1}
        if($child.ExitCode -ne $wanted -or $stdout.ReadByte() -ne -1 -or $errorTask.Result -ne ''){
            throw "persistent fixture did not fail/close as expected for $mode"
        }
    } finally {
        if(!$child.HasExited){ $child.Kill(); $child.WaitForExit(3000)|Out-Null }
        $child.Dispose()
    }
}

try {
    $rsa = [Security.Cryptography.RSA]::Create(4096)
    $bridge = [Text.Encoding]::UTF8.GetBytes('{"channel":"stable","version":"1.5.0.5","windows_components":{"descriptor":{"schema":"trenvoq.windows.components.v1","base_version":"1.5.0.4","target_version":"1.5.0.5","files":[{"path":"AuroraFox.exe","size":1,"sha256":"' + ('1' * 64) + '"}]}}}')
    $a = 'a' * 64
    $managed = [Text.Encoding]::UTF8.GetBytes('{"schema_version":2,"version":"1.5.0.6","channel":"stable","windows_managed":{"schema":"trenvoq.windows.managed.v2","layout":"trenvoq.windows.managed-core.v1","target_version":"1.5.0.6","target_commit":"' + ('b' * 40) +
        '","min_compatible_version":"1.5.0.5","managed_files":[{"path":"AuroraFox.exe","size":1,"sha256":"' + $a +
        '"},{"path":"api/install_api.ps1","size":1,"sha256":"' + $a +
        '"},{"path":"computer/install_computer.ps1","size":1,"sha256":"' + $a + '"}],"blobs":{"' + $a + '":{}}}}')
    $bridgeSig = $rsa.SignData($bridge, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $managedSig = $rsa.SignData($managed, [Security.Cryptography.HashAlgorithmName]::SHA256, [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $productionSource = [IO.File]::ReadAllText($productionParser)
    $pub = [Convert]::ToBase64String($rsa.ExportSubjectPublicKeyInfo())
    $sourceAnchor = [regex]'(ReleaseDerBase64\s*=\s*")[A-Za-z0-9+/=]+(")'
    Require ($sourceAnchor.Matches($productionSource).Count -eq 1) 'No exact production trust field in source'
    $separateFixtureSource = $sourceAnchor.Replace($productionSource, ('${1}' + $pub + '${2}'), 1)
    $rsa.Dispose()

    $tempSource = Join-Path $root 'native'
    $tempDispatcher = Join-Path $tempSource 'dispatcher'
    [void][IO.Directory]::CreateDirectory($tempDispatcher)
    Copy-Item (Join-Path $productionDispatcher '*.cs') $tempDispatcher
    Copy-Item (Join-Path $productionDispatcher '*.csproj') $tempDispatcher
    Copy-Item (Join-Path $productionDispatcher 'global.json') $tempDispatcher
    $tempParser = Join-Path $tempSource 'windows_generation_signed_inventory.cs'
    [IO.File]::WriteAllText($tempParser, $productionSource)
    $separateFixture = Join-Path $root 'isolated_ephemeral_control.cs'
    [IO.File]::WriteAllText($separateFixture, $separateFixtureSource)
    $entry = Join-Path $root 'fixture-entry.ps1'
    @'
param($Dispatcher, $Parser)
$ErrorActionPreference = 'Stop'
Add-Type -Path @($Dispatcher,$Parser)
exit [Trenvoq.Update.Dispatcher.ManagedDispatcher]::Main()
'@ | Set-Content -LiteralPath $entry -Encoding utf8
    $dispatcherSource = Join-Path $tempDispatcher 'managed_dispatcher.cs'
    $hostPath = (Get-Process -Id $PID).Path
    $fixtureArguments = @('-NoProfile','-NonInteractive','-File',$entry,$dispatcherSource,$separateFixture)
    $productionArguments = @('-NoProfile','-NonInteractive','-File',$entry,$dispatcherSource,$tempParser)
    $productionPath = $hostPath
    if ($NativeAot) {
        Require ([Environment]::Is64BitProcess) 'x64 NativeAOT smoke only'
        $rid = if ($IsWindows) { 'win-x64' } elseif ($IsLinux) { 'linux-x64' } else { throw 'unsupported NativeAOT fixture platform' }
        $published = Join-Path $root 'aot'
        Push-Location $tempDispatcher
        try {
            Require ((& dotnet --version) -ceq '10.0.405') 'Supply exact .NET SDK 10.0.405'
            $publishArgs=@()
            if($RetainForStaticReceipt){$publishArgs+= '-p:RuntimeFrameworkVersion=10.0.16'}
            & dotnet publish trenvoq_managed_dispatcher.csproj --configuration Release --runtime $rid --output $published @publishArgs
            Require ($LASTEXITCODE -eq 0) 'NativeAOT compile failed'
            if($RetainForStaticReceipt){
                $lock=Get-Content -Raw -LiteralPath 'obj/project.assets.json' | ConvertFrom-Json -AsHashtable
                $ilc=@($lock.libraries.Keys | Where-Object { $_ -match '(?i)^Microsoft\.DotNet\.ILCompiler/' })
                Require ($ilc.Count -eq 1 -and $ilc[0] -ceq 'Microsoft.DotNet.ILCompiler/10.0.16') 'The static fixture requires the patched exact NativeAOT compiler pack'
            }
        } finally { Pop-Location }
        $leaf = if ($IsWindows) { 'TrenvoqManagedDispatcher.exe' } else { 'TrenvoqManagedDispatcher' }
        $built = Join-Path $published $leaf
        Require ([IO.File]::Exists($built)) 'Missing standalone NativeAOT exact executable'
        $alone = Join-Path $root 'single-image'
        [void][IO.Directory]::CreateDirectory($alone)
        $productionPath = Join-Path $alone $leaf
        [IO.File]::Copy($built, $productionPath)
        Require ((Get-ChildItem -LiteralPath $alone -Force | Measure-Object).Count -eq 1) 'No native runtime sidecars allowed'
        $productionArguments = @()
        if($RetainForStaticReceipt){
            # Hold the exact executable through every direct control and transfer.
            $custodySourcePin=[IO.File]::Open($productionPath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            Require ($custodySourcePin.Length -gt 0 -and $custodySourcePin.Length -le 32MB) 'Diagnostic executable size outside resource bounds'
            $custodyHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($custodySourcePin)).ToLowerInvariant()
            $custodySourcePin.Position=0
        }
    }

    $validVersion = @(1,5,0,6)
    Invoke-Frame $productionPath $productionArguments (Convert-Request 1 $bridge $bridgeSig) 2
    Invoke-Frame $productionPath $productionArguments (Convert-Request 2 $managed $managedSig $validVersion) 2
    Invoke-Frame $productionPath $productionArguments (Convert-Request 3 $bridge $bridgeSig) 1
    Invoke-Frame $productionPath $productionArguments (Convert-Request 1 $bridge $bridgeSig -DeclaredSize 8388609) 1
    Invoke-Frame $productionPath $productionArguments (Convert-Request 1 $bridge $bridgeSig -Trailing) 1
    Invoke-Frame $productionPath $productionArguments ([byte[]]@(1,2,3)) 1
    Invoke-Frame $hostPath $fixtureArguments (Convert-Request 1 $bridge $bridgeSig) 3
    Invoke-Frame $hostPath $fixtureArguments (Convert-Request 2 $managed $managedSig $validVersion) 3
    $sessionWire=Convert-Request 2 $managed $managedSig $validVersion
    Invoke-PrivateSession $hostPath $fixtureArguments $sessionWire valid
    Invoke-PrivateSession $hostPath $fixtureArguments $sessionWire replay
    Invoke-PrivateSession $hostPath $fixtureArguments $sessionWire wrong-nonce
    Invoke-PrivateSession $hostPath $fixtureArguments $sessionWire truncated
    Invoke-PrivateSession $productionPath $productionArguments $sessionWire foreign
    Write-Output 'TRENVOQ_PERSISTENT_HELPER_TRANSCRIPT_OK signed_exact=true two_roundtrips=true replay_nonce_truncation_denied=true activation=false'
    Invoke-Frame $hostPath $fixtureArguments (Convert-Request 2 $managed $managedSig @(1,5,0,7)) 2
    $managed[2] = [byte]($managed[2] -bxor 1)
    Invoke-Frame $hostPath $fixtureArguments (Convert-Request 2 $managed $managedSig $validVersion) 2
    if ($NativeAot) {
        if ($IsWindows -and !$RetainForStaticReceipt) {
            & $hostPath -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'windows_managed_dispatcher_owner_smoke.ps1') -NativeDispatcherExe $productionPath
            Require ($LASTEXITCODE -eq 0) 'Owned diagnostic NativeAOT launch fixture failed'
            & $hostPath -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'windows_generation_external_dispatcher_smoke.ps1') -NativeDispatcherExe $productionPath -ProvisionEmbedded
            Require ($LASTEXITCODE -eq 0) 'External preparation NativeAOT diagnostic launch fixture failed'
        }
        Write-Output 'TRENVOQ_NATIVEAOT_DISPATCHER_EXE_ONLY_OK direct_image=true foreign_denied=true bounded=true activation=false'
    } else {
        Write-Output 'TRENVOQ_MANAGED_DISPATCHER_PROCESS_OK nativeaot=false production_key_foreign_denied=true bounded=true activation=false'
    }
    Write-Output 'TRENVOQ_MANAGED_DISPATCHER_ISOLATED_TRUST_OK legacy=true v2=true bad_target_denied=true tamper_denied=true'
    if($RetainForStaticReceipt){
        # Not a publication or production signature. The exact build underwent
        # direct NACK/bounds controls; independent owner/provisioning tests
        # remain separate and continue running on the default NativeAOT path.
        $commit=(& git -C $repo rev-parse HEAD).Trim()
        Require ($LASTEXITCODE -eq 0 -and $commit -cmatch '^[0-9a-f]{40}$' -and
            $commit -ceq $env:GITHUB_SHA) 'Cannot attest diagnostic artifact to this exact checkout'
        $custody=Join-Path $env:RUNNER_TEMP ('tq-static-rcdata-custody-' + [Guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($custody)
        $pinned=Join-Path $custody 'TrenvoqManagedDispatcher.exe'
        $out=[IO.File]::Open($pinned,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try { $custodySourcePin.CopyTo($out); $out.Flush($true) } finally { $out.Dispose() }
        Require ((Get-FileHash -LiteralPath $pinned -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $custodyHash) 'Diagnostic retained bytes changed'
        ([ordered]@{
            schema='trenvoq.windows.static.fixture.receipt.v1'; commit=$commit; rid='win-x64'; sdk='10.0.405'
            ilcompiler='10.0.16'; runtime_requested='10.0.16'; sha256=$custodyHash; image='TrenvoqManagedDispatcher.exe'
            direct_controls='foreign-key/malformed/oversize/trailing/truncated-denied'; owner_or_provisioning_checked=$false
        } | ConvertTo-Json -Compress) | Set-Content -LiteralPath (Join-Path $custody 'fixture-receipt.json') -Encoding utf8
        Write-Output "TRENVOQ_STATIC_RCDATA_NATIVEAOT_CUSTODY_OK commit=$commit sdk=10.0.405 ilcompiler=10.0.16 sha=$custodyHash direct_controls=true"
        @("helper=$pinned","sha256=$custodyHash","commit=$commit") | Add-Content -LiteralPath $env:GITHUB_OUTPUT -Encoding utf8
        $custodyReady=$true
    }
} finally {
    if($null -ne $custodySourcePin){$custodySourcePin.Dispose()}
    if(!$custodyReady -and $custody -and (Test-Path -LiteralPath $custody)){Remove-Item -Recurse -Force -LiteralPath $custody}
    Remove-Item -Recurse -Force -LiteralPath $root
}
