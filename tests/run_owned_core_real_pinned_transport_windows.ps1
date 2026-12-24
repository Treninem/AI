[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$EvidencePath)
$ErrorActionPreference = 'Stop'
if ($env:OS -cne 'Windows_NT' -or $env:GITHUB_ACTIONS -cne 'true' -or -not $env:RUNNER_TEMP) { throw 'Dedicated disposable native Windows Actions runner only.' }
$runner = (Resolve-Path -LiteralPath $env:RUNNER_TEMP).Path.TrimEnd('\')
$evidence = [IO.Path]::GetFullPath($EvidencePath)
if (-not $evidence.StartsWith($runner + '\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Evidence must be within runner temp' }
New-Item -ItemType Directory -Force -Path $evidence | Out-Null
$work = Join-Path $runner ('trenvoq-real-native-transport-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
function Assert-Pin([string]$path,[string]$hash,[long]$bytes) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing pinned file $path" }
    $item = Get-Item -LiteralPath $path
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -ne $bytes -or (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $hash) { throw "pin mismatch $($item.Name)" }
}
function Fetch-Pin([string]$url,[string]$path,[string]$hash,[long]$bytes,[int]$seconds) {
    & curl.exe -fLSs --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 30 --max-time $seconds --max-filesize $bytes -o $path $url
    if ($LASTEXITCODE -ne 0) { throw 'Pinned transfer failed' }
    Assert-Pin $path $hash $bytes
}
function Assert-AssetRows($rows,[string]$modelSha,[string]$engineSha) {
    $m=@($rows | Where-Object { $_.path -ceq 'core_runtime/engine/aurorafox-core.gguf' });$e=@($rows | Where-Object { $_.path -ceq 'core_runtime/engine/llama-server.exe' })
    if ($m.Count -ne 1 -or $e.Count -ne 1 -or $m[0].sha256 -cne $modelSha -or [long]$m[0].size -ne 1282439264 -or $e[0].sha256 -cne $engineSha -or [long]$e[0].size -ne 10240) { throw 'Signed engine/model identity mismatch' }
}
try {
    $manifest = Join-Path $work 'update.json'; $signature = Join-Path $work 'update.sig'
    Fetch-Pin 'https://github.com/Treninem/AI/releases/download/v1.5.1.5/update.json' $manifest '75d1e24b2bc9f3fcf528ac0ae0055f550fbebf180f1b6413700002105cb8a377' 12033 120
    Fetch-Pin 'https://github.com/Treninem/AI/releases/download/v1.5.1.5/update.sig' $signature 'bc8cbd6c3873fff113b4efc1da2e27ec6b9d184eba24212fdbfe0c8f7cd2121e' 512 120
    $public = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../update/release_public.pub')).Path
    if ((Get-FileHash -LiteralPath $public -Algorithm SHA256).Hash.ToLowerInvariant() -cne '32f09632cf36ee6b8991a0c6fbbc7801402d9a2a0315d71234961b437cea2a36') { throw 'Unexpected release public key' }
    $ssl=Get-Command openssl.exe -ErrorAction SilentlyContinue
    $sslPath=if($ssl){$ssl.Source}else{Join-Path $env:ProgramFiles 'Git/usr/bin/openssl.exe'}
    if(-not (Test-Path -LiteralPath $sslPath -PathType Leaf)){throw 'OpenSSL missing'}
    & $sslPath dgst -sha256 -verify $public -signature $signature $manifest
    if($LASTEXITCODE -ne 0){throw 'Published signed1515 asset manifest verification failed'}
    $signed = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
    if ($signed.version -cne '1.5.1.5' -or @($signed.windows_component_variants).Count -ne 4) { throw 'Unexpected signed variants' }
    $modelSha='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'
    $engineSha='489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'
    foreach ($variant in @($signed.windows_component_variants)) {
        $desc=$variant.descriptor
        if ($desc.target_commit -cne 'a4b180325ca82b3d4d18bcf3dd6344ebd750c913' -or $desc.target_version -cne '1.5.1.5') { throw 'Signed target mismatch' }
        Assert-AssetRows $desc.files $modelSha $engineSha
        Assert-AssetRows $variant.base_files $modelSha $engineSha
    }
    $runtimeZip=Join-Path $work 'runtime.zip';$runtimeDir=Join-Path $work 'runtime';$model=Join-Path $work 'verified-original.gguf'
    Fetch-Pin 'https://github.com/ggml-org/llama.cpp/releases/download/b13368/llama-b13368-bin-win-cpu-x64.zip' $runtimeZip '6ddc1b22f4d41c191097cb1474e6ccc64d76f006c2b178cb04c61e64cddc103f' 27446602 300
    Fetch-Pin 'https://huggingface.co/ggml-org/Qwen3-1.7B-GGUF/resolve/daeb8e2d528a760970442092f6bf1e55c3b659eb/Qwen3-1.7B-Q4_K_M.gguf' $model $modelSha 1282439264 1500
    $magic = New-Object byte[] 4;$stream=[IO.File]::OpenRead($model)
    try { if ($stream.Read($magic,0,4) -ne 4 -or [Text.Encoding]::ASCII.GetString($magic) -cne 'GGUF') { throw 'Verified model GGUF magic mismatch' } } finally { $stream.Dispose() }
    Expand-Archive -LiteralPath $runtimeZip -DestinationPath $runtimeDir
    $server=@(Get-ChildItem -LiteralPath $runtimeDir -Recurse -File -Filter 'llama-server.exe')
    if ($server.Count -ne 1) { throw 'Expected exact one runtime engine' }
    $engine=$server[0].FullName;Assert-Pin $engine $engineSha 10240
    $inventory=@(Get-ChildItem -LiteralPath $server[0].Directory.FullName -Recurse -File | Sort-Object FullName | ForEach-Object {
        if ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Unexpected runtime file reparse point' }
        [ordered]@{ path=[IO.Path]::GetRelativePath($server[0].Directory.FullName,$_.FullName);bytes=$_.Length;sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() }
    })
    $inventory | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $evidence 'runtime-inventory.json') -Encoding utf8
    $vswhere=Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft Visual Studio/Installer/vswhere.exe'
    $vs=(& $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1)
    if ([string]::IsNullOrWhiteSpace($vs)) { throw 'MSVC x86-64 unavailable' }
    $vsCommand=Join-Path $vs 'Common7/Tools/VsDevCmd.bat'; if (-not (Test-Path -LiteralPath $vsCommand -PathType Leaf)) { throw 'VS developer environment missing' }
    $source=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'owned_core_real_pinned_transport_windows.cpp')).Path
    $bat=Join-Path $work 'compile.cmd'
    $commands=@('@echo off',('call "'+$vsCommand+'" -no_logo -arch=x64'),'if errorlevel 1 exit /b 2',('cd /d "'+$work+'"'),('cl /nologo /std:c++17 /EHsc /W4 /WX /utf-8 "'+$source+'" /Fe:transport.exe /link iphlpapi.lib ws2_32.lib bcrypt.lib'),'if errorlevel 1 exit /b 3','exit /b 0')
    [IO.File]::WriteAllLines($bat,$commands,[Text.Encoding]::ASCII)
    & $env:ComSpec /d /c $bat *> (Join-Path $evidence 'compile.log')
    $code=$LASTEXITCODE;Get-Content -LiteralPath (Join-Path $evidence 'compile.log') | Write-Output
    if ($code -ne 0) { throw 'Native real transport fixture compilation failed' }
    $notes=@('signed1515_verified=true','managed_provider_grant=false','runtime_zip_sha256=6ddc1b22f4d41c191097cb1474e6ccc64d76f006c2b178cb04c61e64cddc103f',"engine_sha256=$engineSha","model_sha256=$modelSha",'no_install=true no_release=true synthetic_only=true')
    $notes | Set-Content -LiteralPath (Join-Path $evidence 'asset-evidence.log') -Encoding utf8
    $log=Join-Path $evidence 'native-real-transport.log'
    & (Join-Path $work 'transport.exe') $engine $model $evidence *> $log
    $code=$LASTEXITCODE;Get-Content -LiteralPath $log | Write-Output
    if ($code -ne 0) { throw "Native real transport failed ($code)" }
    & python.exe (Join-Path $PSScriptRoot 'verify_owned_core_real_transport.py') $evidence
    if ($LASTEXITCODE -ne 0) { throw 'Strict SSE verification failed' }
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
