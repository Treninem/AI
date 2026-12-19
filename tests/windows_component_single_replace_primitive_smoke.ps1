# Deliberately test-only: every path is created below this process's temporary
# root; no caller-supplied install path, executable launch, or update routing.
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) "TRENVOQ File.Replace primitive $([Guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $root
$checks = 0

function Ensure([bool]$Condition,[string]$Label) {
    $script:checks++
    if (-not $Condition) { throw $Label }
}
function Sha([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Persist([string]$Path,[string]$Record) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Record)
    $stream = [IO.File]::Open($Path,'CreateNew','Write','None')
    try { $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) }
    finally { $stream.Dispose() }
}
function Try-Promote($case) {
    if ((Sha $case.live) -ne $case.oldHash -or (Sha $case.staged) -ne $case.newHash -or [IO.File]::Exists($case.backup)) {
        return $false
    }
    # The fixture directory is isolated; these path-based digest checks alone
    # are NOT a production transaction lock or file identity guarantee.
    Persist $case.journal (ConvertTo-Json -InputObject @{old=$case.oldHash;new=$case.newHash;step='before_replace'} -Compress)
    [IO.File]::Replace($case.staged,$case.live,$case.backup,$false)
    return $true
}
function Try-Restore($case) {
    if (-not ([IO.File]::Exists($case.live) -and [IO.File]::Exists($case.backup) -and [IO.File]::Exists($case.journal)) -or
        [IO.File]::Exists($case.quarantine) -or (Sha $case.live) -ne $case.newHash -or (Sha $case.backup) -ne $case.oldHash) {
        return $false
    }
    $journal = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($case.journal))
    if ($journal.step -ne 'before_replace' -or $journal.old -cne $case.oldHash -or $journal.new -cne $case.newHash) { return $false }
    [IO.File]::Replace($case.backup,$case.live,$case.quarantine,$false)
    return $true
}
function New-Case([string]$Label) {
    $d = Join-Path $root $Label
    $install = Join-Path $d 'installed tree'
    $private = Join-Path $d 'separate staged tree'
    $modelDir = Join-Path $install 'core_runtime/engine'
    foreach ($p in @($modelDir,$private)) { $null = [IO.Directory]::CreateDirectory($p) }
    $c = @{
        live = Join-Path $install 'AuroraFox.exe'
        staged = Join-Path $private 'AuroraFox.exe'
        backup = Join-Path $private 'rollback-old.exe'
        quarantine = Join-Path $private 'failed-new.exe'
        journal = Join-Path $private 'transaction.json'
        model = Join-Path $modelDir 'aurorafox-core.gguf'
        unins = Join-Path $install 'unins000.dat'
        uninsExe = Join-Path $install 'unins000.exe'
    }
    [IO.File]::WriteAllText($c.live,'synthetic old bytes: never execute')
    [IO.File]::WriteAllText($c.staged,'synthetic candidate bytes: never execute')
    [IO.File]::WriteAllText($c.model,'synthetic unchanged model')
    [IO.File]::WriteAllText($c.unins,'synthetic unchanged installer record')
    [IO.File]::WriteAllText($c.uninsExe,'synthetic uninstaller: never execute')
    $c.oldHash = Sha $c.live
    $c.newHash = Sha $c.staged
    return $c
}

try {
    $case = New-Case 'replace then rollback'
    $keep = @($case.model,$case.unins,$case.uninsExe)
    $before = @($keep | ForEach-Object { "$(Sha $_)/$([IO.File]::GetLastWriteTimeUtc($_).Ticks)" })
    # On Windows these held handles deny cooperative write/delete access, so
    # blindly swapping the installation or touching these files can't pass.
    $preserved = @($keep | ForEach-Object { [IO.File]::Open($_,'Open','Read','Read') })
    try {
        Ensure (Try-Promote $case) 'exact candidate would not promote'
        Ensure ((Sha $case.live) -eq $case.newHash) 'live candidate differs'
        Ensure ((Sha $case.backup) -eq $case.oldHash) 'old backup differs'
        Ensure (-not [IO.File]::Exists($case.staged)) 'replacement was not consumed'
        Ensure ([IO.File]::Exists($case.journal)) 'missing recovery record'
        Ensure (Try-Restore $case) 'known interrupted candidate did not recover'
        Ensure ((Sha $case.live) -eq $case.oldHash) 'previous executable not restored'
        Ensure ((Sha $case.quarantine) -eq $case.newHash) 'failed candidate not quarantined'
        $after = @($keep | ForEach-Object { "$(Sha $_)/$([IO.File]::GetLastWriteTimeUtc($_).Ticks)" })
        Ensure (($before -join '|') -ceq ($after -join '|')) 'model or installer files changed'
    } finally { foreach ($h in $preserved) { $h.Dispose() } }

    $case = New-Case 'wrong replacement hash'
    [IO.File]::AppendAllText($case.staged,'altered')
    Ensure (-not (Try-Promote $case)) 'wrong candidate hash accepted'
    Ensure ((Sha $case.live) -eq $case.oldHash -and -not [IO.File]::Exists($case.journal)) 'preflight modified old application'

    $case = New-Case 'wrong base hash'
    [IO.File]::AppendAllText($case.live,'unexpected current version')
    $unexpectedOld = Sha $case.live
    Ensure (-not (Try-Promote $case)) 'wrong installed hash accepted'
    Ensure ((Sha $case.live) -eq $unexpectedOld) 'unknown existing executable was overwritten'

    $case = New-Case 'uncertain state after replacement'
    Ensure (Try-Promote $case) 'uncertainty fixture did not promote'
    [IO.File]::AppendAllText($case.live,'later unrelated change')
    $unknown = Sha $case.live
    Ensure (-not (Try-Restore $case)) 'uncertain path overwritten during recovery'
    Ensure ((Sha $case.live) -eq $unknown -and (Sha $case.backup) -eq $case.oldHash) 'uncertain state or backup destroyed'
    Write-Host "TRENVOQ_SINGLE_REPLACE_PRIMITIVE_OK checks=$checks host=$($env:OS) never_executed=true"
} finally { Remove-Item -LiteralPath $root -Recurse -Force }
