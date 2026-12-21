[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Repo,
    [Parameter(Mandatory)][string]$GodotSource,
    [Parameter(Mandatory)][string]$EditorZip,
    [Parameter(Mandatory)][string]$Python,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{40}$')][string]$ApprovedSourceCommit,
    [Parameter(Mandatory)][string]$Dotnet,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$DotnetSha256,
    [Parameter(Mandatory)][string]$PackageFeed,
    [Parameter(Mandatory)][string]$PackageInventory,
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$PackageInventorySha256,
    [Parameter(Mandatory)][string[]]$ApprovedOrdinaryMethods,
    [Parameter(Mandatory)][string]$PayloadZip,
    [Parameter(Mandatory)][string]$PayloadZipSha256,
    [Parameter(Mandatory)][string]$Iscc,
    [Parameter(Mandatory)][string]$IsccSha256
)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
function Sha([string]$p){ (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
Need ($IsWindows -and [Environment]::Is64BitProcess -and $env:PROCESSOR_ARCHITECTURE -eq 'AMD64') 'Requires isolated disposable Windows x64.'
Need ($IsccSha256 -cmatch '^([0-9a-f]{64})$' -and (Sha $Iscc) -ceq $IsccSha256) 'Independent offline Inno Setup compiler pin required.'
Need ($PayloadZipSha256 -cmatch '^([0-9a-f]{64})$') 'Independent previously approved Windows payload digest required.'
$builder=Join-Path $PSScriptRoot 'build_windows_ordinary_offline_candidate.ps1'
# Existing reference build has exact compile, resource and native-code readback.
$notes=@(& $builder -Repo $Repo -GodotSource $GodotSource -EditorZip $EditorZip -Python $Python -ApprovedSourceCommit $ApprovedSourceCommit -Dotnet $Dotnet -DotnetSha256 $DotnetSha256 -PackageFeed $PackageFeed -PackageInventory $PackageInventory -PackageInventorySha256 $PackageInventorySha256 -ApprovedOrdinaryMethods $ApprovedOrdinaryMethods)
$streams=@($notes | Where-Object { $_ -is [Collections.IDictionary] -and $_.Contains('candidate_root') })
Need ($streams.Count -eq 1) 'No single verified compiled candidate produced.'
$drop=$streams[0]['candidate_root']
$exe=Join-Path $drop 'AuroraFox.exe'
$provenance=Get-Content -Raw -LiteralPath (Join-Path $drop 'provenance.json') | ConvertFrom-Json
$exeSha=Sha $exe
Need ($provenance.source_commit -ceq $ApprovedSourceCommit -and
      $provenance.executable_sha256 -ceq $exeSha -and $provenance.dispatcher_sha256 -cmatch '^[0-9a-f]{64}$' -and $provenance.offline_package_inventory_sha256 -ceq $PackageInventorySha256 -and
      $provenance.signed -eq $false -and $provenance.helper_launched -eq $false) 'Candidate report mismatch.'
$root=Join-Path (Split-Path -Parent $drop) 'installer-stage'
$build=Join-Path $root 'build'
$assets=Join-Path $root 'assets/ui'
[void][IO.Directory]::CreateDirectory($build);[void][IO.Directory]::CreateDirectory($assets)
foreach($entry in @(
    @('build/AuroraFox.iss','5d3c86059fc10b57133d59befd9abe5d6b8474cb'),
    @('assets/ui/trenvoq_windows.ico','4332d7c0bba244f2f21668bce8ddb17d5cb52a73')
)) {
    $from=Join-Path $Repo $entry[0]
    Need ((& git hash-object --no-filters $from).Trim() -ceq $entry[1]) 'Installer recipe or icon differs from candidate source.'
    [IO.File]::Copy($from,(Join-Path $root $entry[0]),$false)
}
$modelSha=(& $Python -I (Join-Path $PSScriptRoot 'stage_ordinary_windows_payload.py') $PayloadZip $PayloadZipSha256 $exe $exeSha (Join-Path $build 'windows'))
Need ($LASTEXITCODE -eq 0 -and $modelSha -is [string] -and $modelSha -cmatch '^[0-9a-f]{64}$') 'Offline runtime payload assembly failed.'
Need ((Sha (Join-Path $build 'windows/AuroraFox.exe')) -ceq $exeSha) 'Staged setup executable changed.'
$psi=[Diagnostics.ProcessStartInfo]::new()
$psi.FileName=[IO.Path]::GetFullPath($Iscc);$psi.WorkingDirectory=$build;$psi.UseShellExecute=$false
foreach($arg in @('/Qp','/DMyAppVersion=1.5.0.5',(Join-Path $build 'AuroraFox.iss'))){$psi.ArgumentList.Add($arg)}
$p=[Diagnostics.Process]::Start($psi)
try {
    if(!$p.WaitForExit(3600000)){$p.Kill($true);throw 'Inno compiler timed out.'}
    Need ($p.ExitCode -eq 0) "Inno compiler exit $($p.ExitCode)."
} finally { $p.Dispose() }
$setup=Join-Path $build 'release/AuroraFox_Setup_Windows.exe'
$auth=(Get-AuthenticodeSignature -LiteralPath $setup).Status
Need ($auth -eq 'NotSigned') 'Offline assembly should not sign.'
$setupSha=Sha $setup
[ordered]@{
  schema='trenvoq.windows.ordinary.bundle-review.v1'; source_commit=$provenance.source_commit
  setup=$setup; setup_sha256=$setupSha; exe_sha256=$exeSha; dispatcher_sha256=$provenance.dispatcher_sha256
  runtime_zip_sha256=$PayloadZipSha256; model_sha256=$modelSha; iscc_sha256=$IsccSha256
  ready=$false; signed=$false; published=$false
  windows_qualifications=@(
      @{name='direct-in-place';setup_sha256=$setupSha;exe_sha256=$exeSha;status='not-executed'},
      @{name='ordinary-button-success-and-rollback';exe_sha256=$exeSha;status='blocked-by-official-feed-and-native-authority'}
  )
} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $drop 'bundle-proof.json') -Encoding utf8NoBOM
Write-Host "OFFLINE_ORDINARY_SETUP_ASSEMBLED sha=$setupSha exe_sha=$exeSha ready=false"
