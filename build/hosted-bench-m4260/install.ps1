param([Parameter(Mandatory=$true)][string]$Root)
$ErrorActionPreference='Stop'
$rootFull=[IO.Path]::GetFullPath($Root)
$tempFull=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
if (!$rootFull.StartsWith($tempFull,[StringComparison]::OrdinalIgnoreCase) -or [IO.Path]::GetFileName($rootFull) -cne 'tq-bench-m4260') {throw 'Not a runner-owned bench root'}
$setup=Join-Path $rootFull 'AuroraFox-V1.5.0.3-Setup-Windows.exe'
$proof=Get-Content -Raw -LiteralPath (Join-Path $rootFull 'proof.json') | ConvertFrom-Json
$setupHash=(Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant()
if ($setupHash -cne 'ebf2a9b91157d880c9110be3831a8bc1e37934c346bf76ae86d5196a7b61522b') {throw 'Installer hash mismatch'}
$install=Join-Path $rootFull 'installed'
$roaming=Join-Path $rootFull 'profile\Roaming'
$local=Join-Path $rootFull 'profile\Local'
$log=Join-Path $rootFull 'setup.log'
if (Test-Path -LiteralPath $install){throw 'Install target already exists'}
if ((Get-PSDrive (Get-Item $rootFull).PSDrive.Name).Free -lt 6GB){throw 'Insufficient disk for isolated setup'}
New-Item -ItemType Directory -Force $roaming,$local | Out-Null
$env:APPDATA=$roaming; $env:LOCALAPPDATA=$local
# Restrict only the known exact installer. Do not alter global firewall, or any unrelated processes.
$rule='TQBenchM4260-setup-'+[Guid]::NewGuid().ToString('N')
$created=$false
$addresses=@('0.0.0.0-126.255.255.255','128.0.0.0-255.255.255.255','::','::2-ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff')
try {
  if (Get-NetFirewallRule -DisplayName $rule -ErrorAction SilentlyContinue){throw 'Conflicting firewall rule'}
  New-NetFirewallRule -DisplayName $rule -Direction Outbound -Program $setup -Action Block -Profile Any -RemoteAddress $addresses | Out-Null
  $created=$true
  $read=Get-NetFirewallRule -DisplayName $rule
  if ($read.Enabled -ne 'True' -or $read.Action -ne 'Block' -or $read.Direction -ne 'Outbound'){throw 'Firewall rule mismatch'}
  $program=$read|Get-NetFirewallApplicationFilter
  if (![string]::Equals($program.Program,$setup,[StringComparison]::OrdinalIgnoreCase)){throw 'Firewall program mismatch'}
  $addr=@(($read|Get-NetFirewallAddressFilter).RemoteAddress)
  $addrFile=Join-Path $rootFull 'firewall.json'
  ConvertTo-Json -InputObject $addr -Compress | Set-Content -LiteralPath $addrFile -Encoding utf8
  python (Join-Path $PSScriptRoot "firewall_verify.py") $addrFile
  if ($LASTEXITCODE -ne 0){throw 'Firewall remote ranges failed semantic readback'}
  $p=Start-Process -FilePath $setup -ArgumentList @('/SP-','/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART',('/DIR="'+$install+'"'),('/LOG="'+$log+'"'),'/TASKS=""') -PassThru
  if (!$p.WaitForExit(600000)){Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue;throw 'Installer timed out'}
  if ($p.ExitCode -ne 0){throw "Installer exit $($p.ExitCode)"}
  $exe=Join-Path $install 'AuroraFox.exe'
  $model=Join-Path $install 'core_runtime\engine\aurorafox-core.gguf'
  if (!(Test-Path -LiteralPath $exe -PathType Leaf) -or !(Test-Path -LiteralPath $model -PathType Leaf)){throw 'Installed payload absent'}
  $e=(Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant()
  $m=(Get-FileHash -LiteralPath $model -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($e -cne $proof.portable_exe.sha256 -or $m -cne 'd2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5' -or (Get-Item -LiteralPath $model).Length -ne 1282439264){throw 'Installed exact payload mismatch'}
  Write-Host "M4260_EXACT_INSTALL_OK exe_sha256=$e model_sha256=$m"
  # This is acquisition and installation only, no product-chat question or startup claim.
} finally {
  if ($created){Remove-NetFirewallRule -DisplayName $rule -ErrorAction Stop}
}
