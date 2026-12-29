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
Need ($IsWindows -and $env:CI -ceq 'true' -and $env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_EVENT_NAME -ceq 'push' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-v1601-engine-isolation-m3640') 'Exact disposable workflow required.'
foreach($name in @('GH_TOKEN','GITHUB_TOKEN','AURORA_UPDATE_SIGNING_PRIVATE_KEY_BASE64','AURORA_ANDROID_KEYSTORE_BASE64')){Need (![Environment]::GetEnvironmentVariable($name,'Process')) 'Credentials prohibited.'}
$head=(& git -C $Repo rev-parse HEAD).Trim()
Need ($LASTEXITCODE -eq 0 -and $head -ceq $env:GITHUB_SHA) 'Wrong checkout.'
$claim='0f9bfcc9a6a89bcdc9bbaf8d4a2190552baffa95'
$src='294dcb600d27f0c1aeb5cc2280f4ae00f65ec9d8'
$pin='a13da4feb8d8aefc283c3763d33a2f170a18d541'
Need ((& git -C $Repo rev-parse "${src}^{tree}").Trim() -ceq '229c416193ec160dce72908862f362202f6852e6') 'Wrong product tree.'
Need ((& git -C $Repo rev-parse "${src}:native/godot_modules").Trim() -ceq 'b9b0d1cf6e20e8b44077240c334deb1801721211') 'Wrong module tree.'
$allowed=@('.github/workflows/trenvoq-1601-engine-isolation-m3640.yml','build/hosted-1601-m3640/extract.py','build/hosted-1601-m3640/fixture.gd','build/hosted-1601-m3640/fixture.tscn','build/hosted-1601-m3640/helpers.ps1','build/hosted-1601-m3640/project.godot','build/hosted-1601-m3640/run.ps1')
$changed=@(& git -C $Repo diff --no-renames --name-only $claim HEAD)
Need ($LASTEXITCODE -eq 0 -and $changed.Count -eq $allowed.Count -and @(Compare-Object ($allowed|Sort-Object -CaseSensitive) ($changed|Sort-Object -CaseSensitive) -CaseSensitive).Count -eq 0) 'Unexpected harness delta.'
Need (@(& git -C $Repo status --porcelain --untracked-files=all).Count -eq 0) 'Unclean checkout.'
foreach($checked in @($PSCommandPath,(Join-Path $PSScriptRoot 'helpers.ps1'))){
 $tokens=$null;$errors=$null
 [void][Management.Automation.Language.Parser]::ParseFile($checked,[ref]$tokens,[ref]$errors)
 Need ($errors.Count -eq 0) ("PowerShell AST failure: "+$checked)
}
Write-Host 'M3640_AST_SCOPE_OK'
Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles must be enabled.'
$prefix=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
$root=Join-Path $prefix ('tq-m3640-engine-'+[Guid]::NewGuid().ToString('N'))
Need (!(Test-Path -LiteralPath $root)) 'Unexpected existing root.'
[void][IO.Directory]::CreateDirectory($root)
Add-Content -LiteralPath $env:GITHUB_ENV -Value "TQ_M3640_ROOT=$root"
$rules=[Collections.Generic.List[string]]::new()
. (Join-Path $PSScriptRoot 'helpers.ps1')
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
 $textHash=(& $python -I (Join-Path $PSScriptRoot 'extract.py') compare $template $exe).Trim()
 Need ($LASTEXITCODE -eq 0 -and $textHash -cmatch '^[a-f0-9]{64}$') 'Fixture engine text differs.'
 $exePin=Sha $exe
 Write-Host "M3640_FIXTURE kind=$kind template_sha256=$templateSha executable_sha256=$exePin text_sha256=$textHash"
 Block $exe
 $h=Probe "$kind-headless" $exe $true $expectedNative
 $v=Probe "$kind-visible" $exe $false $expectedNative
 Need ((Sha $exe) -ceq $exePin -and (Sha $template) -ceq $templateSha) 'Fixture changed.'
 Write-Host "M3640_ENGINE_SUMMARY kind=$kind headless=$h visible=$v"
 return [ordered]@{headless=$h;visible=$v}
}
try{
 $editorZip=Join-Path $root 'editor.zip'
 $tpz=Join-Path $root 'templates.tpz'
 Grab 'https://github.com/godotengine/godot/releases/download/4.7.1-stable/Godot_v4.7.1-stable_win64.exe.zip' $editorZip 'c7a289051eaefb460b0106b60e9cd5bee0ef55fd102dcb2bed1eb356cf3d90a1'
 Grab 'https://github.com/godotengine/godot/releases/download/4.7.1-stable/Godot_v4.7.1-stable_export_templates.tpz' $tpz '86409db6200b6f8fd3230989c2d2002851f3dd18acf11d7bdbafddf5a0dd0f72'
 Need ((Get-Item -LiteralPath $tpz).Length -eq 1280486955) 'Unexpected archive length.'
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
 $stock=Join-Path $root 'stock.exe'
 & $python -I (Join-Path $PSScriptRoot 'extract.py') extract $tpz $stock
 Need ($LASTEXITCODE -eq 0 -and [IO.File]::Exists($stock)) 'Official template extraction failed.'
 $project=Join-Path $root 'project';[void][IO.Directory]::CreateDirectory($project)
 foreach($name in @('project.godot','fixture.gd','fixture.tscn')){[IO.File]::Copy((Join-Path $PSScriptRoot $name),(Join-Path $project $name),$false)}
 $import=Start-Owned 'fixture-import' $editor $project @('--headless','--path',$project,'--editor','--import','--quit') 120
 Need (!$import.timedOut -and $import.code -eq 0 -and $import.all -notmatch 'SCRIPT ERROR:|Parse Error:') 'Fixture import failed.'
 $stockResult=Export-Probe 'official' $stock $false
 # No product execution: source-only, no module. Compare the exact prior compilation settings.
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
  & $python -I -m SCons platform=windows arch=x86_64 target=template_release d3d12=no '-j4' *> $log
  $code=$LASTEXITCODE
 }finally{Pop-Location}
 if($code -ne 0){Get-Content -LiteralPath $log -Tail 35|Write-Host}
 Need ($code -eq 0) 'Clean no-module compilation failed.'
 $header=[IO.File]::ReadAllText((Join-Path $source 'modules/modules_enabled.gen.h'))
 Need ($header -cnotmatch '(?m)^#define MODULE_TRENVOQ_WINDOWS_MANAGED_NATIVE_ENABLED\b') 'Unexpected linked native module.'
 $clean=Join-Path $source 'bin/godot.windows.template_release.x86_64.exe'
 Write-Host "M3640_CLEAN_TEMPLATE_BUILT source=$pin compile_log_sha256=$(Sha $log) module=false"
 $cleanResult=Export-Probe 'clean-d3d12-no' $clean $false
 Write-Host "M3640_FINAL official_headless=$($stockResult.headless) official_visible=$($stockResult.visible) clean_headless=$($cleanResult.headless) clean_visible=$($cleanResult.visible) prior_linked_visible=false diagnostic_only=true"
}finally{
 foreach($name in $rules){Remove-NetFirewallRule -DisplayName $name -ErrorAction Stop}
 Need ($root.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($root) -cmatch '^tq-m3640-engine-[a-f0-9]{32}$') 'Unsafe cleanup root.'
 if([IO.Directory]::Exists($root)){[IO.Directory]::Delete($root,$true)}
}
Write-Host 'M3640_DISCARDED_NO_UPLOAD_NO_RELEASE'
