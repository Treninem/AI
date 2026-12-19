[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$InstallRoot,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{64}$')][string]$Nonce
)
$ErrorActionPreference = 'Stop'
# Fixed files next to the executable script copied from the installed app,
# never a path from the incoming permit-list JSON.
$inputPath = Join-Path $PSScriptRoot 'permit.json'
$proofPath = Join-Path $PSScriptRoot 'proof.json'
$scanner = Join-Path $PSScriptRoot 'windows_component_inventory.ps1'
if ((Get-Item -LiteralPath $inputPath).Length -gt 4194304) { throw 'Permit list too large.' }
$permit = [IO.File]::ReadAllText($inputPath)
$result = & $scanner -Root $InstallRoot -Phase Scan -PermitListJson $permit | ConvertFrom-Json
if ($result.ok -ne $true -or $result.phase -cne 'Scan' -or $result.reparse_free -ne $true) {
    throw 'Installed inventory was not verified.'
}
$snapshot = [ordered]@{
    ok = $true; phase = 'Scan'; nonce = $Nonce
    component_capable = $true; reparse_free = $true; files = $result.files
} | ConvertTo-Json -Compress -Depth 5
$data = [Text.UTF8Encoding]::new($false).GetBytes($snapshot)
if ($data.Length -gt 4195328) { throw 'Inventory result too large.' }
$proof = [IO.File]::Open($proofPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
try { $proof.Write($data, 0, $data.Length); $proof.Flush($true) } finally { $proof.Dispose() }
