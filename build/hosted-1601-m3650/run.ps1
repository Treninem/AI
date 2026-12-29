[CmdletBinding()]
param([Parameter(Mandatory)][string]$Repo)
$ErrorActionPreference='Stop'
function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
function Sha([string]$file){(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()}
function Grab([string]$url,[string]$dest,[string]$hash){
 Write-Host "Fetching pinned input: $url"
 Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dest -TimeoutSec 600
 Need ((Sha $dest) -ceq $hash) 'Pinned download digest mismatch.'
}
Need ($IsWindows -and $env:CI -ceq 'true' -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1601-angle-probe-m3650') 'Exact disposable workflow required.'
foreach($name in @('GH_TOKEN','GITHUB_TOKEN','AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64','AURORA_ANDROID_KEYSTORE_BASE64')){Need (![Environment]::GetEnvironmentVariable($name,'Process')) 'Credentials prohibited.'}
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong checkout.'
$claim='f3fb41de0f9366056e9a127e55d39795b3de9c6e'
$src='294dcb600d27f0c1aeb5cc2280f4ae00f65ec9d8'
$pin='a13da4feb8d8aefc283c3763d33a2f170a18d541'
Need ((& git -C $Repo rev-parse "${src}^{tree}").Trim() -ceq '229c416193ec160dce72908862f362202f6852e6') 'Wrong product tree.'
Need ((& git -C $Repo rev-parse "${src}:native/godot_modules").Trim() -ceq 'b9b0d1cf6e20e8b44077240c334deb1801721211') 'Wrong module tree.'
$allowed=@('.github/workflows/trenvoq-1601-angle-probe-m3650.yml','build/hosted-1601-m3650/run.ps1')
$changed=@(& git -C $Repo diff --no-renames --name-only $claim HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allowed.Count -and @(Compare-Object ($allowed|Sort-Object -CaseSensitive) ($changed|Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected harness delta.'
Need (@(& git -C $Repo status --porcelain --untracked-files=all).Count -eq 0) 'Unclean checkout.'
$prior=Join-Path (Split-Path -Parent $PSScriptRoot) 'hosted-1601-m3640'
Need ((& git -C $Repo rev-parse 'HEAD:build/hosted-1601-m3640/helpers.ps1').Trim() -ceq '689c0fad7a9842ac3cda068154046dd2216be7fc') 'Prior helper changed.'
Need ((& git -C $Repo rev-parse 'HEAD:build/hosted-1601-m3640/extract.py').Trim() -ceq '42a84fe11789d819a2ab03875f4c4842c7c781c4') 'Prior PE extractor changed.'
foreach($entry in @(
 'project.godot|14f5b2e8c50332063c01faa4ee9609f91cb8c64f',
 'fixture.gd|0b8215008f4d0fc441fb77eee19f5f8ca101d773',
 'fixture.tscn|8d0938203f3e92133ec2c99b9f25d3001ede5857'
)){
 $parts=$entry.Split('|')
 Need ((& git -C $Repo rev-parse ("HEAD:build/hosted-1601-m3640/"+$parts[0])).Trim() -ceq $parts[1]) 'Prior fixture changed.'
}
foreach($checked in @($PSCommandPath,(Join-Path $prior 'helpers.ps1'))){
 $tokens=$null;$errors=$null
 [void][Management.Automation.Language.Parser]::ParseFile($checked,[ref]$tokens,[ref]$errors)
 Need ($errors.Count -eq 0) ("PowerShell AST failure: "+$checked)
}
Write-Host 'M3650_AST_SCOPE_OK'
Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles must be enabled.'
$prefix=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
$root=Join-Path $prefix ('tq-m3650-angle-'+[Guid]::NewGuid().ToString('N'))
Need (!(Test-Path -LiteralPath $root)) 'Unexpected existing root.'
[void][IO.Directory]::CreateDirectory($root)
Add-Content -LiteralPath $env:GITHUB_ENV -Value "TQ_M3650_ROOT=$root"
$rules=[Collections.Generic.List[string]]::new()
. (Join-Path $prior 'helpers.ps1')
function Export-Probe([string]$kind,[string]$template,[bool]$expectedNative){
 $template=[IO.Path]::GetFullPath($template)
 Need ([IO.File]::Exists($template)) 'Missing template.'
 $templateSha=Sha $template
 $tpl=$template.Replace('\','/');Need (!$tpl.Contains('"')) 'Unsafe template path.'
 $preset=@"
[preset.0]
name="Windows Desktop"
platform="Windows Desktop"
runnable=true
advanced_options=false
dedicated_server=false
custom_features="trenvoq_component_candidate"
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path=""
encryption_include_filters=""
encryption_exclude_filters=""
encrypt_pck=false
encrypt_directory=false
script_export_mode=2
[preset.0.options]
custom_template/debug=""
custom_template/release="$tpl"
debug/export_console_wrapper=0
binary_format/embed_pck=true
binary_format/architecture="x86_64"
codesign/enable=false
application/modify_resources=false
"@
 [IO.File]::WriteAllText((Join-Path $project 'export_presets.cfg'),$preset,[Text.UTF8Encoding]::new($false))
 $exe=Join-Path $root ("fixture-$kind.exe")
 $export=Start-Owned ("export-$kind") $editor $project @('--headless','--path',$project,'--export-release','Windows Desktop',$exe) 120
 Need (!$export.timedOut -and $export.code -eq 0 -and [IO.File]::Exists($exe) -and !(Test-Path -LiteralPath ([IO.Path]::ChangeExtension($exe,'.pck'))) -and (Get-AuthenticodeSignature -LiteralPath $exe).Status -eq 'NotSigned') 'Fixture embedded export failed.'
 $textHash=(& $python -I (Join-Path $prior 'extract.py') compare $template $exe).Trim()
 Need ($LASTEXITCODE -eq 0 -and $textHash -cmatch '^[a-f0-9]{64}$') 'Fixture engine text differs.'
 $exePin=Sha $exe
 Write-Host "M3650_FIXTURE kind=$kind template_sha256=$templateSha executable_sha256=$exePin text_sha256=$textHash"
 Block $exe
 $h=Probe "$kind-headless" $exe $true $expectedNative
 $v=Probe "$kind-visible" $exe $false $expectedNative
 $a=Probe "$kind-angle" $exe $false $expectedNative 'opengl3_angle'
 Need ((Sha $exe) -ceq $exePin -and (Sha $template) -ceq $templateSha) 'Fixture changed.'
 Write-Host "M3650_ENGINE_SUMMARY kind=$kind headless=$h visible=$v explicit_angle=$a"
 return [ordered]@{headless=$h;visible=$v;angle=$a}
}
try{
 $editorZip=Join-Path $root 'editor.zip'
 Grab 'https://github.com/godotengine/godot/releases/download/4.7.1-stable/Godot_v4.7.1-stable_win64.exe.zip' $editorZip 'c7a289051eaefb460b0106b60e9cd5bee0ef55fd102dcb2bed1eb356cf3d90a1'
 $edRoot=Join-Path $root 'editor'
 Expand-Archive -LiteralPath $editorZip -DestinationPath $edRoot
 $editors=@(Get-ChildItem -LiteralPath $edRoot -Recurse -File -Filter '*_console.exe')
 $guiEditors=@(Get-ChildItem -LiteralPath $edRoot -Recurse -File -Filter 'Godot_v4.7.1-stable_win64.exe')
 Need ($editors.Count -eq 1 -and $guiEditors.Count -eq 1) 'Expected exact console and GUI editors.'
 $editor=$editors[0].FullName;$guiEditor=$guiEditors[0].FullName
 Need ((Sha $guiEditor) -ceq '323f9c4cc5db674e98815cdd8e69da007d5efc779abedc8c0e42883b7fdea12a') 'Official GUI digest mismatch.'
 Block $editor;Block $guiEditor
 $venv=Join-Path $root 'py'
 & py -3.12 -m venv $venv
 Need ($LASTEXITCODE -eq 0) 'Python venv failed.'
 $python=Join-Path $venv 'Scripts/python.exe'
 $project=Join-Path $root 'project';[void][IO.Directory]::CreateDirectory($project)
 foreach($name in @('project.godot','fixture.gd','fixture.tscn')){[IO.File]::Copy((Join-Path $prior $name),(Join-Path $project $name),$false)}
 $import=Start-Owned 'fixture-import' $editor $project @('--headless','--path',$project,'--editor','--import','--quit') 120
 Need (!$import.timedOut -and $import.code -eq 0 -and $import.all -notmatch 'SCRIPT ERROR:|Parse Error:') 'Fixture import failed.'
 # Pinned ANGLE static libraries are the only intentional configuration change
 # compared with M3630 linked fixture. Keep d3d12=no and exact module tree.
 $angleZip=Join-Path $root 'angle.zip'
 Grab 'https://github.com/godotengine/godot-angle-static/releases/download/chromium/7219/godot-angle-static-x86_64-msvc-release.zip' $angleZip 'ccca7ac3d989858f853ad1a84d1a791f10ae5ced0b3b88cadc27204ffe34147b'
 Need ((Get-Item -LiteralPath $angleZip).Length -eq 31123250) 'Unexpected ANGLE asset bytes.'
 $angleRoot=Join-Path $root 'angle'
 Expand-Archive -LiteralPath $angleZip -DestinationPath $angleRoot
 $libs=@{
  'libGLES.windows.x86_64.lib'='9de20eea788b323b76b338a724489eda23cd59b08d984ecac8ca9db2b32f24d3'
  'libANGLE.windows.x86_64.lib'='4212a16caf5617e75f417387b90459180f6de976d7e33d6a077c629ca04b72ef'
  'libEGL.windows.x86_64.lib'='4a5f10be525d991e3d5817ee8449335d46c07a5a7471b4468ed6b4b2cfc54f46'
 }
 Need (@(Get-ChildItem -LiteralPath $angleRoot -Recurse -File).Count -eq 3) 'Unexpected ANGLE archive members.'
 foreach($lib in $libs.Keys){Need ((Sha (Join-Path $angleRoot $lib)) -ceq $libs[$lib]) 'ANGLE member hash mismatch.'}
 Write-Host 'M3650_ANGLE_STATIC_PIN_OK'
 $modulesZip=Join-Path $root 'modules.zip'
 & git -C $Repo archive --format=zip "--output=$modulesZip" $src native/godot_modules
 Need ($LASTEXITCODE -eq 0) 'Exact native module extraction failed.'
 $modulesRoot=Join-Path $root 'product-modules'
 Expand-Archive -LiteralPath $modulesZip -DestinationPath $modulesRoot
 $moduleBase=Join-Path $modulesRoot 'native/godot_modules'
 Need ([IO.Directory]::Exists((Join-Path $moduleBase 'trenvoq_windows_managed_native'))) 'Native module missing.'
 $wheel=Join-Path $root 'scons-4.9.1-py3-none-any.whl'
 Grab 'https://files.pythonhosted.org/packages/45/92/50b739021983b131dcacd57aa8b04d31c5acc2e7e0eb4ed4a362f438c6b7/scons-4.9.1-py3-none-any.whl' $wheel 'd2db1a22eb6039e97cbbb0106f18f435af033d0aad190299c9688378e2810a5e'
 & $python -I -m pip --disable-pip-version-check install --no-deps --no-index $wheel
 Need ($LASTEXITCODE -eq 0) 'Pinned SCons install failed.'
 $source=Join-Path $root 'godot-source'
 & git init -q $source
 Need ($LASTEXITCODE -eq 0) 'Source init failed.'
 & git -C $source fetch --depth=1 --no-tags https://github.com/godotengine/godot.git $pin
 Need ($LASTEXITCODE -eq 0) 'Pinned Godot fetch failed.'
 & git -c core.autocrlf=false -C $source checkout --detach $pin
 Need ($LASTEXITCODE -eq 0 -and (& git -C $source rev-parse HEAD).Trim() -ceq $pin) 'Wrong source checkout.'
 $log=Join-Path $root 'compile.log'
 Push-Location $source
 try{
  & $python -I -m SCons platform=windows arch=x86_64 target=template_release d3d12=no angle=yes "angle_libs=$angleRoot" "custom_modules=$moduleBase" '-j4' *> $log
  $code=$LASTEXITCODE
 }finally{Pop-Location}
 if($code -ne 0){Get-Content -LiteralPath $log -Tail 35|Write-Host}
 Need ($code -eq 0) 'Linked ANGLE compilation failed.'
 Need (!(Select-String -LiteralPath $log -Pattern 'The ANGLE rendering driver requires dependencies' -Quiet)) 'ANGLE silently disabled.'
 $header=[IO.File]::ReadAllText((Join-Path $source 'modules/modules_enabled.gen.h'))
 Need ($header -cmatch '(?m)^#define MODULE_TRENVOQ_WINDOWS_MANAGED_NATIVE_ENABLED\b') 'Expected linked native module absent.'
 $linked=Join-Path $source 'bin/godot.windows.template_release.x86_64.exe'
 Write-Host "M3650_LINKED_TEMPLATE_BUILT source=$pin compile_log_sha256=$(Sha $log) module=true angle=yes"
 $result=Export-Probe 'linked-angle' $linked $true
 Write-Host "M3650_FINAL headless=$($result.headless) visible=$($result.visible) explicit_angle=$($result.angle) diagnostic_only=true"
 Need ($result.headless -and $result.visible -and $result.angle) 'Linked ANGLE minimal fixture not qualified.'

}finally{
 foreach($name in $rules){Remove-NetFirewallRule -DisplayName $name -ErrorAction Stop}
 Need ($root.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($root) -cmatch '^tq-m3650-angle-[a-f0-9]{32}$') 'Unsafe cleanup root.'
 if([IO.Directory]::Exists($root)){Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop}
}
Write-Host 'M3650_DISCARDED_NO_UPLOAD_NO_RELEASE'
