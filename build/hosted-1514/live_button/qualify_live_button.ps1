[CmdletBinding()]
param(
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$TargetSha,
 [Parameter(Mandatory)][long]$TargetBytes,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$ManifestSha,
 [Parameter(Mandatory)][ValidatePattern('^[0-9a-f]{64}$')][string]$SignatureSha
)
$ErrorActionPreference='Stop'
# Software qualification on disposable GitHub Windows only. Never run on the owner's PC.
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows') { throw 'Disposable hosted Windows is required' }
. ./tests/windows_bounded_process.ps1
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Pin([string]$p,[string]$h,[long]$b){Need (((Get-Item -LiteralPath $p).Length -eq $b) -and (Hash $p) -ceq $h) ('Exact input mismatch: '+$p)}
$baseSha='a5f794803da67573b140c465d359739094ae2e11ba96ffc293fc89a89b338ad0'
$modelSha='d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5'
$engineSha='489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2'
$local=[Environment]::GetFolderPath('LocalApplicationData')
$profile=Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'Godot/app_userdata/AuroraFox'
$dest=Join-Path $local 'Programs/AuroraFox'
$alt=Join-Path $local 'Programs/TRENVOQ AI'
$managed=Join-Path $local 'TRENVOQ.ManagedUpdate'
Need (-not(Test-Path -LiteralPath $dest) -and -not(Test-Path -LiteralPath $alt) -and -not(Test-Path -LiteralPath $profile) -and -not(Test-Path -LiteralPath $managed)) 'Not clean hosted test runner'
$logs=Join-Path $env:GITHUB_WORKSPACE '.ci/live-button-evidence'
New-Item -ItemType Directory -Path $logs -Force|Out-Null
# Prove current public feed equals the qualified offer, without replacing URLs or TLS.
$feed='https://github.com/Treninem/AI/releases/latest/download/'
Invoke-WebRequest -UseBasicParsing -Uri ($feed+'update.json') -OutFile (Join-Path $logs 'update.json') -TimeoutSec 60
Invoke-WebRequest -UseBasicParsing -Uri ($feed+'update.sig') -OutFile (Join-Path $logs 'update.sig') -TimeoutSec 60
Need ((Hash (Join-Path $logs 'update.json')) -ceq $ManifestSha -and (Hash (Join-Path $logs 'update.sig')) -ceq $SignatureSha) 'Approved public offer is not current'
$base=(Resolve-Path '.ci/base1513/TRENVOQ-1.5.1.3-Windows-Full-Setup.exe').Path
Pin $base '6f7c5233ff413278135ad4b97b8d53ad70ada794d5a75d9a8a91e45b33af0b1b' 2755305091
$rc=Invoke-AuroraBoundedProcess -FilePath $base -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS') -Phase 'actual-button-base-1513' -TimeoutSeconds 1200
Need ($rc -eq 0) 'Prior full setup failed'
$key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1'
Need ((Get-ItemProperty -LiteralPath $key).InstallLocation.TrimEnd('\') -ceq $dest) 'Prior registered root mismatch'
Move-Item -LiteralPath $dest -Destination $alt
Set-ItemProperty -LiteralPath $key -Name InstallLocation -Value ($alt+'\')
$app=Join-Path $alt 'AuroraFox.exe';$model=Join-Path $alt 'core_runtime/engine/aurorafox-core.gguf';$engine=Join-Path $alt 'core_runtime/engine/llama-server.exe'
Pin $app $baseSha 107738080;Pin $model $modelSha 1282439264;Pin $engine $engineSha 10240
# Test harness only: give the unmodified shipping EXE a supported software renderer.
# No system-wide DLL replacement, no registry graphics changes, no release modification.
$mesaBin='C:\msys64\ucrt64\bin'
$mesaPaths=@('opengl32.dll','libgallium_wgl.dll')
$mesaHashes=@{}
foreach($name in $mesaPaths){
 $source=Join-Path $mesaBin $name;$target=Join-Path $alt $name
 Need ((Test-Path -LiteralPath $source -PathType Leaf) -and -not(Test-Path -LiteralPath $target)) 'Software graphics fixture conflicts with shipped file'
 Copy-Item -LiteralPath $source -Destination $target
 $mesaHashes[$name]=Hash $target
 Need ($mesaHashes[$name] -ceq (Hash $source)) 'Software graphics fixture hash mismatch'
}
$env:PATH=$mesaBin+';'+$env:PATH
$env:GALLIUM_DRIVER='llvmpipe'
$env:LIBGL_ALWAYS_SOFTWARE='true'
$mesaHashes|ConvertTo-Json|Set-Content (Join-Path $logs 'software-graphics.json') -Encoding utf8NoBOM
$activationParent=Join-Path $local 'TRENVOQ_AI/updates/component-activation'
Need (-not(Test-Path -LiteralPath $activationParent)) 'Unexpected prior activation fixture'

$uninstaller=(Get-ChildItem -LiteralPath $alt -File -Filter 'unins*.exe'|Select-Object -First 1).FullName
$uninstallerHash=Hash $uninstaller
New-Item -ItemType Directory -Path $profile -Force|Out-Null
$chat=Join-Path $profile 'aurorafox_chats.json'
$fixture=@{active_chat_id='button-1514';chats=@(@{id='button-1514';title='Actual button synthetic profile';created_at='2026-01-01T00:00:00';updated_at='2026-01-01T00:00:00';messages=@();attachments=@()})}
Set-Content -LiteralPath $chat -Value ($fixture|ConvertTo-Json -Compress -Depth 8) -Encoding utf8NoBOM
# Discovery allowed; automatic download/activation disabled, so only the explicit real button initiates the update.
Set-Content -LiteralPath (Join-Path $profile 'aurora_update_settings.json') -Value '{"auto_check":true,"auto_download":false,"auto_apply":false}' -Encoding utf8NoBOM
$installedKey=Join-Path $alt 'update/release_public.pub'
$openssl=(Get-Command openssl.exe -ErrorAction SilentlyContinue).Source
if(-not $openssl){$openssl='C:\Program Files\Git\usr\bin\openssl.exe'}
& $openssl dgst -sha256 -verify $installedKey -signature (Join-Path $logs 'update.sig') (Join-Path $logs 'update.json')
Need ($LASTEXITCODE -eq 0) 'Public signature failed installed pinned key'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$process=$null;$upgraded=$null
$journal=Join-Path $profile 'logs/aurora_update.log'
try {
 $process=Start-Process -FilePath $app -WorkingDirectory $alt -ArgumentList @('--accessibility','always') -PassThru -RedirectStandardOutput (Join-Path $logs '1513.stdout') -RedirectStandardError (Join-Path $logs '1513.stderr')
 $null=$process.Handle
 $sw=[Diagnostics.Stopwatch]::StartNew()
 $button=$null
 $targetLabel='Установить обновление 1.5.1.4 и перезапустить'
 while($sw.Elapsed.TotalSeconds -lt 150 -and -not $process.HasExited){
  $process.Refresh()
  if($process.MainWindowHandle -ne 0){
   $root=[Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
   $name=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::NameProperty,$targetLabel)
   $type=New-Object Windows.Automation.PropertyCondition([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button)
   $and=New-Object Windows.Automation.AndCondition($name,$type)
   $matches=$root.FindAll([Windows.Automation.TreeScope]::Descendants,$and)
   $visible=@(for($i=0;$i -lt $matches.Count;$i++){ $candidate=$matches.Item($i); if($candidate.Current.IsEnabled -and -not $candidate.Current.IsOffscreen -and -not $candidate.Current.BoundingRectangle.IsEmpty){$candidate}})
   if($visible.Count -eq 1){$button=$visible[0];break}
  }
  Start-Sleep -Milliseconds 500
 }
 if($null -eq $button -and -not $process.HasExited -and $process.MainWindowHandle -ne 0){
  try{
   $root=[Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
   $children=$root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)
   $info=@(for($i=0;$i -lt [Math]::Min(250,$children.Count);$i++){try{$x=$children.Item($i);@{name=$x.Current.Name;type=$x.Current.ControlType.ProgrammaticName;visible=(-not $x.Current.IsOffscreen);enabled=$x.Current.IsEnabled;rect=$x.Current.BoundingRectangle.ToString()}}catch{}})
   $info|ConvertTo-Json -Depth 4|Set-Content (Join-Path $logs 'uia-diagnostic.json') -Encoding utf8NoBOM
  }catch{Write-Host ('UIA diagnostic failed: '+$_.Exception.Message)}
 }
 Need ($null -ne $button -and -not $process.HasExited -and (Hash $app) -ceq $baseSha) 'Live update button not available through Windows accessibility; no click was made'
 $pattern=$null
 Need ($button.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)) 'No actual InvokePattern; no fabricated button result'
 $before=@{pid=$process.Id;label=$button.Current.Name;runtime_id=$button.GetRuntimeId();rect=$button.Current.BoundingRectangle.ToString();exe_sha=(Hash $app)}
 $before|ConvertTo-Json -Depth 4|Set-Content (Join-Path $logs 'button-before.json') -Encoding utf8NoBOM
 # This invokes the actual visible enabled application control, not a helper or update-manager function.
 ([Windows.Automation.InvokePattern]$pattern).Invoke()
 Write-Host "TRENVOQ_ACTUAL_UI_BUTTON_INVOKED pid=$($process.Id) label=$targetLabel"
 $deadline=[Diagnostics.Stopwatch]::StartNew()
 $committed=$null
 while($deadline.Elapsed.TotalSeconds -lt 300){
  $process.Refresh()
  $targetPresent=$false
  if($process.HasExited){try{$targetPresent=((Hash $app) -ceq $TargetSha)}catch{}}
  if($targetPresent){
   $found=@(Get-Process -Name AuroraFox -ErrorAction SilentlyContinue|Where-Object {try{$_.MainModule.FileName -ieq $app -and $_.Id -ne $process.Id}catch{$false}})
   if($found.Count -eq 1 -and $found[0].MainWindowHandle -ne 0){
    $roots=@(Get-ChildItem -LiteralPath $activationParent -Directory -ErrorAction SilentlyContinue|Where-Object {$_.Name -cmatch '^[0-9a-f]{64}$'})
    if($roots.Count -eq 1){
     $file=Join-Path $roots[0].FullName 'status.json'
     if(Test-Path -LiteralPath $file -PathType Leaf){
      $st=Get-Content -LiteralPath $file -Raw|ConvertFrom-Json
      if($st.state -ceq 'updated' -and $st.nonce -ceq $roots[0].Name -and [int]$st.process_id -eq $found[0].Id){
       $upgraded=$found[0];$committed=$st;Copy-Item -LiteralPath $file -Destination (Join-Path $logs 'activation-status.json');break
      }
     }
    }
   }
  }
  Start-Sleep -Milliseconds 500
 }
 Need ($null -ne $upgraded -and $null -ne $committed -and -not $upgraded.HasExited) 'Ordinary button did not produce the new running GUI'
 Pin $app $TargetSha $TargetBytes;Pin $model $modelSha 1282439264;Pin $engine $engineSha 10240
 Need ((Hash $uninstaller) -ceq $uninstallerHash -and (Get-ItemProperty -LiteralPath $key).InstallLocation.TrimEnd('\') -ceq $alt) 'Unrelated install metadata changed'
 $s=Get-Content -LiteralPath $chat -Raw|ConvertFrom-Json
 Need (@($s.chats|Where-Object {$_.id -ceq 'button-1514' -and $_.title -ceq 'Actual button synthetic profile'}).Count -eq 1) 'Synthetic profile missing'
 foreach($name in $mesaPaths){Need ((Hash (Join-Path $alt $name)) -ceq $mesaHashes[$name]) 'Software graphics test fixture changed unexpectedly'}
 Start-Sleep -Seconds 5
 $upgraded.Refresh();Need (-not $upgraded.HasExited -and $upgraded.MainWindowHandle -ne 0) 'New visible GUI not stable'
 Need (Test-Path -LiteralPath $journal -PathType Leaf) 'Updater journal missing'
 $journalText=Get-Content -LiteralPath $journal -Raw
 Need ($journalText.Contains('windows component owner handed off after signed staging and scoped lease')) 'Ordinary updater handoff evidence missing'
 Write-Host 'TRENVOQ_ACTUAL_1513_TO_1514_BUTTON_OK signed_live_feed=true new_gui=true model_engine_chat_preserved=true actual_button=true software_graphics_fixture=true committed_state=true'
}finally{
 if(Test-Path -LiteralPath $activationParent -PathType Container){foreach($dir in @(Get-ChildItem -LiteralPath $activationParent -Directory)){foreach($name in @('status.json','ready-to-quit.json')){$f=Join-Path $dir.FullName $name;if(Test-Path -LiteralPath $f -PathType Leaf){Copy-Item -LiteralPath $f -Destination (Join-Path $logs ($dir.Name.Substring(0,8)+'-'+$name))}}}}
 if(Test-Path -LiteralPath $journal -PathType Leaf){ Copy-Item -LiteralPath $journal -Destination (Join-Path $logs 'aurora_update.log') }
 foreach($p in @($upgraded,$process)){if($p){try{if(-not $p.HasExited){$p.Kill();$null=$p.WaitForExit(5000)}}catch{};$p.Dispose()}}
}
