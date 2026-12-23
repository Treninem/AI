$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$fullName = 'TRENVOQ-1.5.1.4-Windows-Full-Setup.exe'
$partNames = @("$fullName.part-00","$fullName.part-01")
$hashes = @{}
foreach ($line in (Get-Content -LiteralPath (Join-Path $root 'TRENVOQ-1.5.1.4-Windows-Full-Setup.exe.sha256'))) {
    if ($line -notmatch '\A([A-Fa-f0-9]{64})  (TRENVOQ-1\.5\.1\.4-Windows-Full-Setup\.exe(?:\.part-0[01])?)\z' -or $hashes.ContainsKey($Matches[2])) {
        throw 'Unexpected checksum list.'
    }
    $hashes[$Matches[2]] = $Matches[1]
}
if ($hashes.Count -ne 3) { throw 'Checksum list is incomplete.' }
foreach ($part in $partNames) {
    $partPath = Join-Path $root $part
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
if ((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $hashes[$fullName]) { throw 'Installer checksum mismatch.' }
[System.IO.File]::Move($temp,$final)
Write-Output "Installer verified: $final"
# Does not run the installer.
