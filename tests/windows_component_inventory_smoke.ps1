param([string]$Scanner = (Join-Path $PSScriptRoot '../update/windows_component_inventory.ps1'))
$ErrorActionPreference = 'Stop'
$tokens = $null; $errors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($Scanner,[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
$csharp = [regex]::Match((Get-Content -Raw -LiteralPath $Scanner), '(?s)\$source = @''\r?\n(.*?)\r?\n''@').Groups[1].Value
if (-not $csharp) { throw 'Scanner C# is unavailable.' }
Add-Type -TypeDefinition $csharp -Language CSharp
function Entry([string]$path,[long]$size=1,[string]$digest=('a'*64)) { return [TrenvoqComponentInventory+Entry]::new($path,$size,$digest) }
function Rejected([scriptblock]$check,[string]$reason) {
    try { & $check }
    catch {
        if ($_.Exception.ToString().Contains($reason)) { return }
        throw "Expected $reason, got $($_.Exception.Message)"
    }
    throw "Accepted case expected to fail: $reason"
}

[TrenvoqComponentInventory]::Validate(@((Entry 'AuroraFox.exe'),(Entry 'core_runtime/engine/core.gguf')))
foreach ($bad in @('../outside','C:/outside','a\b','a/ads:x','COM1.txt','a//foo','a/SHORT~1','a/trailing.','a/trailing ',"a/newline$([char]10)")) {
    Rejected { [TrenvoqComponentInventory]::Validate(@((Entry $bad))) } 'invalid Windows relative path'
}
Rejected { [TrenvoqComponentInventory]::Validate(@((Entry 'A/file'),(Entry 'a/other'))) } 'inconsistent folder spelling'
Rejected { [TrenvoqComponentInventory]::Validate(@((Entry 'A/file'),(Entry 'A/FILE'))) } 'duplicate manifest path'
Rejected { [TrenvoqComponentInventory]::Validate(@((Entry 'a'),(Entry 'a/b'))) } 'file and ancestor collide'
Rejected { [TrenvoqComponentInventory]::Validate(@((Entry 'a' 4294967297))) } 'bad manifest row'
$bytes=[Text.Encoding]::ASCII.GetBytes('abc')
$fixture=[IO.MemoryStream]::new($bytes)
try {
    if ([TrenvoqComponentInventory]::DigestExact($fixture,3) -ne 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad') { throw 'Hash vector mismatch.' }
    $fixture.Position=0; Rejected { [TrenvoqComponentInventory]::DigestExact($fixture,2) } 'file longer than permit'
    $fixture.Position=0; Rejected { [TrenvoqComponentInventory]::DigestExact($fixture,4) } 'file shorter than permit'
} finally { $fixture.Dispose() }
Write-Host 'TRENVOQ_COMPONENT_INVENTORY_CONTRACT_OK path_errors=14 bounded_digest=true'

if ($env:OS -ne 'Windows_NT') {
    Rejected { & $Scanner -Root '/tmp' -PermitListJson '[]' } 'requires native Windows'
    return
}
$root=Join-Path ([IO.Path]::GetTempPath()) "TRENVOQ component inventory $([Guid]::NewGuid().ToString('N'))"
$live=Join-Path $root 'old application'
$staged=Join-Path $root 'isolated staged application'
$other=Join-Path $root 'outside allowed inventory'
$rootLink=Join-Path $root 'root junction'
foreach ($p in @($live,$staged,$other)) {
    $null=New-Item -ItemType Directory -Path (Join-Path $p 'core_runtime\engine') -Force
    [IO.File]::WriteAllText((Join-Path $p 'AuroraFox.exe'),'fixture-exe')
    [IO.File]::WriteAllText((Join-Path $p 'core_runtime\engine\aurorafox-core.gguf'),'synthetic-model')
}
$dirLink=Join-Path $live 'linked'
try {
    $permit=@(
      @{
        path='AuroraFox.exe';size=11
        sha256=(Get-FileHash -LiteralPath (Join-Path $live 'AuroraFox.exe') -Algorithm SHA256).Hash.ToLowerInvariant()
      },
      @{
        path='core_runtime/engine/aurorafox-core.gguf';size=15
        sha256=(Get-FileHash -LiteralPath (Join-Path $live 'core_runtime\engine\aurorafox-core.gguf') -Algorithm SHA256).Hash.ToLowerInvariant()
      })
    $payload=ConvertTo-Json -InputObject $permit -Compress
    $scan=(& $Scanner -Root $live -PermitListJson $payload) | ConvertFrom-Json
    if (-not $scan.ok -or $scan.files.Count -ne 2 -or $scan.files[1].sha256 -cne $permit[1].sha256) { throw 'No exact inventory.' }
    $ok=(& $Scanner -Root $staged -PermitListJson $payload -Phase VerifyStaging) | ConvertFrom-Json
    if ($ok.phase -ne 'VerifyStaging' -or $ok.files[1].sha256 -cne $permit[1].sha256) { throw 'No exact staged inventory.' }
    $extra=Join-Path $staged 'unexpected.dll'
    [IO.File]::WriteAllText($extra,'unlisted')
    Rejected { & $Scanner -Root $staged -PermitListJson $payload -Phase VerifyStaging } 'unexpected staging entry'
    [IO.File]::Delete($extra)
    $stagedModel=Join-Path $staged 'core_runtime\engine\aurorafox-core.gguf'
    [IO.File]::WriteAllText($stagedModel,'modified!-model')
    Rejected { & $Scanner -Root $staged -PermitListJson $payload -Phase VerifyStaging } 'file digest changed'
    [IO.File]::Delete($stagedModel)
    Rejected { & $Scanner -Root $staged -PermitListJson $payload -Phase VerifyStaging } 'cannot pin permitted path'
    $null=New-Item -ItemType Junction -Path $rootLink -Target $other
    Rejected { & $Scanner -Root $rootLink -PermitListJson $payload } 'linked or wrong-kind path'
    $null=New-Item -ItemType Junction -Path $dirLink -Target $other
    $nested=ConvertTo-Json -InputObject @(@{path='linked/AuroraFox.exe';size=11;sha256=$permit[0].sha256}) -Compress
    Rejected { & $Scanner -Root $live -PermitListJson $nested } 'linked or wrong-kind path'
    $hard=Join-Path $live 'hard.exe'
    $null=New-Item -ItemType HardLink -Path $hard -Target (Join-Path $other 'AuroraFox.exe')
    $hardPermit=ConvertTo-Json -InputObject @(@{path='hard.exe';size=11;sha256=$permit[0].sha256}) -Compress
    Rejected { & $Scanner -Root $live -PermitListJson $hardPermit } 'hard-linked file rejected'
    Write-Host 'TRENVOQ_COMPONENT_WINDOWS_INVENTORY_OK exact=true staged_hash_recheck=true exact_stage_names=true missing=true root_junction=true ancestor_junction=true hardlink=true'
} finally {
    # Never recursively traverse test junctions when cleaning up.
    if ([IO.Directory]::Exists($dirLink)) { [IO.Directory]::Delete($dirLink) }
    if ([IO.Directory]::Exists($rootLink)) { [IO.Directory]::Delete($rootLink) }
    Remove-Item -LiteralPath $root -Recurse -Force
}
