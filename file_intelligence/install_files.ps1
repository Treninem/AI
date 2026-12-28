param(
    [string]$StateFile = "",
    [string]$CancelFile = "",
    [switch]$PreparePortable
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$AppRoot = Split-Path -Parent $Root
$RuntimeScript = Join-Path $AppRoot 'runtime\ensure_uv.ps1'
$RuntimeRoot = Join-Path $AppRoot 'runtime\windows'
$Requirements = Join-Path $Root 'requirements.txt'
$OcrPrepare = Join-Path $Root 'prepare_windows_ocr.ps1'
$Venv = Join-Path $Root '.venv'
$VenvPython = Join-Path $Venv 'Scripts\python.exe'

function Write-AtomicText([string]$Path, [string]$Text) {
    $tmp = "$Path.$([Guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllText($tmp, $Text, (New-Object Text.UTF8Encoding($false)))
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($tmp, $Path, $null) }
        else { [IO.File]::Move($tmp, $Path) }
    } finally {
        if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) }
    }
}

function Set-Stage([string]$Name, [int]$Progress, [string]$Message) {
    if ($Name -notin @('error','ready') -and $CancelFile -and (Test-Path -LiteralPath $CancelFile)) {
        throw [System.OperationCanceledException]::new('Подготовка отменена.')
    }
    Write-Host ("[{0,3}%] {1}: {2}" -f $Progress, $Name, $Message) -ForegroundColor Cyan
    if ($StateFile) {
        $parent = Split-Path -Parent $StateFile
        if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
        $payload = @{ stage=$Name; progress=$Progress; message=$Message; time=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds() } | ConvertTo-Json -Compress
        Write-AtomicText $StateFile $payload
    }
}

function Test-FileIntelligencePython([string]$Python, [string]$PythonPath, [string]$ReadyMarker) {
    $oldPath = $env:PYTHONPATH
    try {
        $env:PYTHONPATH = $PythonPath
        Push-Location $Root
        try {
            & $Python -c "import pypdf,pypdfium2,PIL,fastapi; import local_ocr; h=local_ocr.health(); assert h['available']; assert h['network_required'] is False; assert h['external_ai_required'] is False; print('$ReadyMarker')"
            if ($LASTEXITCODE -ne 0) { throw 'File Intelligence Python verification failed.' }
        } finally {
            Pop-Location
        }
    } finally {
        $env:PYTHONPATH = $oldPath
    }
}

$installHash = [Security.Cryptography.SHA256]::Create()
try { $installKey = ([BitConverter]::ToString($installHash.ComputeHash([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFullPath($AppRoot).ToLowerInvariant())))).Replace('-', '') }
finally { $installHash.Dispose() }
$installMutex = [Threading.Mutex]::new($false, "Local\TRENVOQ-install-$installKey")
$ownsInstall = $false
try {
    try { $ownsInstall = $installMutex.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $ownsInstall = $true }
    if (-not $ownsInstall) { throw 'Другой модуль уже подготавливается.' }
    Set-Stage 'runtime' 5 'Подготовка локальной среды Python'
    if (-not (Test-Path -LiteralPath $RuntimeScript)) { throw "runtime/ensure_uv.ps1 was not found: $RuntimeScript" }
    $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $RuntimeScript -RuntimeRoot $RuntimeRoot
    if ($LASTEXITCODE -ne 0) { throw 'Failed to prepare managed Python 3.11.' }
    $uv = Join-Path $RuntimeRoot 'uv\uv.exe'
    if (-not (Test-Path -LiteralPath $uv)) { throw "uv.exe was not found: $uv" }
    $env:UV_PYTHON_INSTALL_DIR = Join-Path $RuntimeRoot 'python'
    $env:UV_CACHE_DIR = Join-Path $RuntimeRoot 'cache'
    $env:UV_PYTHON_PREFERENCE = 'only-managed'
    $managedPython = ((& $uv python find 3.11) | Select-Object -Last 1).Trim()
    if (-not (Test-Path -LiteralPath $managedPython)) { throw "Managed Python 3.11 was not found: $managedPython" }

    Set-Stage 'ocr' 20 'Подготовка локального OCR'
    if (-not (Test-Path -LiteralPath $OcrPrepare)) { throw "OCR prepare helper was not found: $OcrPrepare" }
    $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $OcrPrepare -RuntimeRoot (Join-Path $Root 'ocr_runtime')
    if ($LASTEXITCODE -ne 0) { throw 'Failed to prepare local OCR runtime.' }

    if ($PreparePortable) {
        Set-Stage 'portable' 35 'Подготовка переносимой среды'
        $portablePython = Join-Path $Root 'python'
        $vendor = Join-Path $Root 'vendor'
        if (Test-Path -LiteralPath $portablePython) { Remove-Item -LiteralPath $portablePython -Recurse -Force }
        if (Test-Path -LiteralPath $vendor) { Remove-Item -LiteralPath $vendor -Recurse -Force }
        Copy-Item -LiteralPath (Split-Path -Parent $managedPython) -Destination $portablePython -Recurse -Force
        New-Item -ItemType Directory -Force -Path $vendor | Out-Null
        & $uv pip install --python $managedPython --target $vendor --requirements $Requirements
        if ($LASTEXITCODE -ne 0) { throw 'Failed to build portable File Intelligence dependencies.' }
        $portableExe = Join-Path $portablePython 'python.exe'
        if (-not (Test-Path -LiteralPath $portableExe)) { throw "Portable Python missing: $portableExe" }
        Test-FileIntelligencePython $portableExe $vendor 'AURORA_FILE_PORTABLE_READY'
    } else {
        Set-Stage 'venv' 35 'Создание изолированной среды'
        if (-not (Test-Path -LiteralPath $VenvPython)) {
            & $uv venv --python 3.11 $Venv
            if ($LASTEXITCODE -ne 0) { throw 'Failed to create File Intelligence environment.' }
        }
        Set-Stage 'dependencies' 55 'Подготовка локальных парсеров'
        & $uv pip install --python $VenvPython --requirements $Requirements
        if ($LASTEXITCODE -ne 0) { throw 'Failed to install File Intelligence dependencies.' }
        Test-FileIntelligencePython $VenvPython '' 'AURORA_FILE_INTELLIGENCE_READY'
    }

    Set-Stage 'verify' 98 'Проверка подготовленных компонентов'
    if ($StateFile -and -not $PreparePortable) { Write-AtomicText (Join-Path $Root 'runtime_repair_managed.ok') 'managed-v1' }
    Set-Stage 'ready' 100 'Компоненты подготовлены; требуется контрольный запуск' 
    Write-Host 'AuroraFox File Intelligence installed.' -ForegroundColor Green
} catch {
    Set-Stage 'error' 0 $_.Exception.Message
    throw
} finally {
    if ($ownsInstall) { $installMutex.ReleaseMutex() }
    $installMutex.Dispose()
}
