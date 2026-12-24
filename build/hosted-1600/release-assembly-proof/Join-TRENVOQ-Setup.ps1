$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$fullName = 'TRENVOQ-1.6.0.0-Windows-Full-Setup.exe'
$expectedFullSha = '9b41b9124daa1c6816265f9d260fe3d03ee629bbf5429cefacfc8e0dd249dc94'
$expectedFullBytes = 2755667052L
$partNames = @("$fullName.part-00","$fullName.part-01")
$hashes = @{}
foreach ($line in (Get-Content -LiteralPath (Join-Path $root 'TRENVOQ-1.6.0.0-Windows-Full-Setup.exe.sha256'))) {
    if ($line -notmatch '\A([A-Fa-f0-9]{64})  (TRENVOQ-1\.6\.0\.0-Windows-Full-Setup\.exe(?:\.part-0[01])?)\z' -or $hashes.ContainsKey($Matches[2])) {
        throw 'Unexpected checksum list.'
    }
    $hashes[$Matches[2]] = $Matches[1]
}
if ($hashes.Count -ne 3 -or $hashes[$fullName] -cne $expectedFullSha) { throw 'Checksum list is incomplete or full installer pin is wrong.' }
foreach ($part in $partNames) {
    $partPath = Join-Path $root $part
    $expectedBytes = if ($part -ceq $partNames[0]) { 1572864000L } else { 1182803052L }
    $item = Get-Item -LiteralPath $partPath
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.Length -ne $expectedBytes) { throw "Wrong part type or length: $part" }
    if ((Get-FileHash -LiteralPath $partPath -Algorithm SHA256).Hash -ne $hashes[$part]) { throw "Corrupt or incomplete file: $part" }
}
$final = Join-Path $root $fullName
if (Test-Path -LiteralPath $final) { throw 'Installer already exists. It was not overwritten.' }
$temp = Join-Path $root ($fullName + '.' + [Guid]::NewGuid().ToString('N') + '.partial')
$output = [System.IO.File]::Open($temp,'CreateNew','Write','None')
try {
    foreach ($part in $partNames) {
        $inputFile = [System.IO.File]::OpenRead((Join-Path $root $part))
        try { $inputFile.CopyTo($output) } finally { $inputFile.Dispose() }
    }
} finally { $output.Dispose() }
if ((Get-Item -LiteralPath $temp).Length -ne $expectedFullBytes -or (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expectedFullSha) { throw 'Installer checksum mismatch.' }
[System.IO.File]::Move($temp,$final)
Write-Output "Installer verified: $final"
# Does not run the installer.
