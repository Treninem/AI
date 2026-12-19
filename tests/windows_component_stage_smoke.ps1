[CmdletBinding()]
param([string]$StageDriver = (Join-Path $PSScriptRoot '..\update\windows_component_stage.ps1'))
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Native Windows required.' }
Add-Type -AssemblyName System.IO.Compression
$root = Join-Path ([IO.Path]::GetTempPath()) "TRENVOQ component test $([Guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $root
$install = Join-Path $root 'installed app'
$null = New-Item -ItemType Directory -Path (Join-Path $install 'core') -Force
[IO.File]::WriteAllText((Join-Path $install 'app.exe'),'synthetic old bytes never executed')
[IO.File]::WriteAllText((Join-Path $install 'app.pck'),'synthetic old PCK bytes')
[IO.File]::WriteAllText((Join-Path $install 'core\model.gguf'),'synthetic preserved model marker')
[IO.File]::WriteAllText((Join-Path $install 'unlisted.txt'),'must not be copied')
$oldPck = (Get-FileHash -LiteralPath (Join-Path $install 'app.pck')).Hash
$oldExe = (Get-FileHash -LiteralPath (Join-Path $install 'app.exe')).Hash
$model = (Get-FileHash -LiteralPath (Join-Path $install 'core\model.gguf')).Hash
$source = Join-Path $root 'new synthetic app bytes'
[IO.File]::WriteAllText($source,'synthetic replacement bytes never executed')
$target = @(
    @{path='app.exe';size=(Get-Item -LiteralPath $source).Length;sha256=(Get-FileHash -LiteralPath $source).Hash.ToLowerInvariant()},
    @{path='app.pck';size=(Get-Item -LiteralPath $source).Length;sha256=(Get-FileHash -LiteralPath $source).Hash.ToLowerInvariant()},
    @{path='core/model.gguf';size=(Get-Item -LiteralPath (Join-Path $install 'core\model.gguf')).Length;sha256=$model.ToLowerInvariant()}
)
$targetJson = ConvertTo-Json -InputObject $target -Compress
function Zip-Entries([string]$Path,[string[]]$Names,[switch]$Reparse) {
    $stream = [IO.File]::Open($Path,[IO.FileMode]::CreateNew)
    try {
        $zip = [IO.Compression.ZipArchive]::new($stream,[IO.Compression.ZipArchiveMode]::Create,$true)
        try {
            foreach ($name in $Names) {
                $entry = $zip.CreateEntry($name)
                if ($Reparse) { $entry.ExternalAttributes = 1024 }
                $input = [IO.File]::OpenRead($source)
                try { $out = $entry.Open(); try { $input.CopyTo($out) } finally { $out.Dispose() } }
                finally { $input.Dispose() }
            }
        } finally { $zip.Dispose() }
    } finally { $stream.Dispose() }
}
function Stage([string]$zip,[string]$changed='["app.exe","app.pck"]',[string]$override='') {
    $digest = if ($override) {$override} else {(Get-FileHash -LiteralPath $zip).Hash.ToLowerInvariant()}
    & $StageDriver -InstallRoot $install -Package $zip -PackageSize (Get-Item -LiteralPath $zip).Length -PackageSha256 $digest `
        -VerifiedTargetJson $targetJson -ChangedPathsJson $changed -VerifiedAppPathsJson '["app.exe","app.pck"]' | ConvertFrom-Json
}
function Reject([scriptblock]$body) {
    $rejected=$false
    try { $null = & $body } catch { $rejected=$true }
    if (-not $rejected) { throw 'Unexpected successful staging.' }
}
try {
    $good = Join-Path $root 'component payload.zip'
    Zip-Entries $good @('app.exe','app.pck')
    $proof = Stage $good
    if (-not $proof.ok -or $proof.phase -cne 'VerifyStaging' -or
        (Split-Path -Parent $proof.staged_root) -cne $root -or
        (Get-FileHash -LiteralPath (Join-Path $proof.staged_root 'app.exe')).Hash.ToLowerInvariant() -cne $target[0].sha256 -or
        (Get-FileHash -LiteralPath (Join-Path $proof.staged_root 'app.pck')).Hash.ToLowerInvariant() -cne $target[1].sha256 -or
        (Get-FileHash -LiteralPath (Join-Path $proof.staged_root 'core\model.gguf')).Hash -cne $model -or
        (Test-Path -LiteralPath (Join-Path $proof.staged_root 'unlisted.txt'))) { throw 'Wrong full staged inventory.' }
    $stagesBefore = @(Get-ChildItem -LiteralPath $root -Filter '.trenvoq-staging-*' -Directory).Count
    foreach ($case in @('traversal','ADS','duplicate','extra','reparse')) {
        $bad = Join-Path $root "$case.zip"
        switch ($case) {
            'traversal' { Zip-Entries $bad @('../app.exe','app.pck') }
            'ADS' { Zip-Entries $bad @('app.exe:alternate','app.pck') }
            'duplicate' { Zip-Entries $bad @('app.exe','app.exe') }
            'extra' { Zip-Entries $bad @('app.exe','unlisted.txt') }
            'reparse' { Zip-Entries $bad @('app.exe','app.pck') -Reparse }
        }
        Reject { Stage $bad }
    }
    Reject { Stage $good '["core/model.gguf"]' }
    Reject { Stage $good '["app.exe","app.pck"]' ('0'*64) }
    if (@(Get-ChildItem -LiteralPath $root -Filter '.trenvoq-staging-*' -Directory).Count -ne $stagesBefore) {
        throw 'Preflight refusal left newly created staging.'
    }
    if ((Get-FileHash -LiteralPath (Join-Path $install 'app.exe')).Hash -cne $oldExe -or
        (Get-FileHash -LiteralPath (Join-Path $install 'app.pck')).Hash -cne $oldPck -or
        (Get-FileHash -LiteralPath (Join-Path $install 'core\model.gguf')).Hash -cne $model) {
        throw 'Installed fixture was modified.'
    }
    Write-Output 'TRENVOQ_WINDOWS_COMPONENT_STAGE_SMOKE_OK'
} finally { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue }
