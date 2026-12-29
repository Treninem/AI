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
$claim='424ce2b122a58bb275bb7a0aa5f00f6483758fc1'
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
Write-Host 'M3710_AST_SCOPE_OK'
Need (@(Get-NetFirewallProfile | Where-Object Enabled -NE $true).Count -eq 0) 'Firewall profiles must be enabled.'
$prefix=[IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')+'\'
$root=Join-Path $prefix ('tq-m3710-angle-'+[Guid]::NewGuid().ToString('N'))
Need (!(Test-Path -LiteralPath $root)) 'Unexpected existing root.'
[void][IO.Directory]::CreateDirectory($root)
Add-Content -LiteralPath $env:GITHUB_ENV -Value "TQ_M3710_ROOT=$root"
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
 Write-Host "M3710_FIXTURE kind=$kind template_sha256=$templateSha executable_sha256=$exePin text_sha256=$textHash"
 Block $exe
 $h=Probe "$kind-headless" $exe $true $expectedNative
 $v=Probe "$kind-visible" $exe $false $expectedNative
 $a=Probe "$kind-angle" $exe $false $expectedNative 'opengl3_angle'
 Need ((Sha $exe) -ceq $exePin -and (Sha $template) -ceq $templateSha) 'Fixture changed.'
 Write-Host "M3710_ENGINE_SUMMARY kind=$kind headless=$h visible=$v explicit_angle=$a"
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
 # Pinned ANGLE and explicit existing ASTC module are the intentional configuration changes
 # compared with M3630 linked fixture. Keep d3d12=no and exact module tree.
 $angleZip=Join-Path $root 'angle.zip'
 Grab 'https://github.com/godotengine/godot-angle-static/releases/download/chromium/7219/godot-angle-static-x86_64-gcc-release.zip' $angleZip 'ebf94e32334b04fa76b3907727c7a69c35adb713cf0a5d194c83c7ad955217bd'
 Need ((Get-Item -LiteralPath $angleZip).Length -eq 4739323) 'Unexpected ANGLE asset bytes.'
 $angleRoot=Join-Path $root 'angle'
 Expand-Archive -LiteralPath $angleZip -DestinationPath $angleRoot
 $libs=@{
  'libGLES.windows.x86_64.a'='e840d55299525bb489daa37938f3f4982e9f2e88d2bfda4808a2443d5f412067'
  'libANGLE.windows.x86_64.a'='1d94ce96252a6c9e76e9cccb4491cb942f70226d991e0c68f0be9c137ef13dac'
  'libEGL.windows.x86_64.a'='a0453a1c3fb34664ba927eea3e724f5680abb1ed4c1cadd7c2ad792871720a2b'
 }
 Need (@(Get-ChildItem -LiteralPath $angleRoot -Recurse -File).Count -eq 3) 'Unexpected ANGLE archive members.'
 foreach($lib in $libs.Keys){Need ((Sha (Join-Path $angleRoot $lib)) -ceq $libs[$lib]) 'ANGLE member hash mismatch.'}
 Write-Host 'M3710_ANGLE_STATIC_PIN_OK'
 # Verify exact compiler and libraries before the real engine compilation.
 $gccPath='C:\mingw64\bin\g++.exe'
 $gccDir=Split-Path -Parent $gccPath
 $gccMatches=@(Get-Command g++.exe -CommandType Application -All -ErrorAction Stop | Where-Object { $_.Source -ieq $gccPath })
 Need ($gccMatches.Count -eq 1 -and [IO.File]::Exists($gccPath)) 'Expected single pinned MinGW compiler path absent.'
 $gcc=$gccMatches[0].Source
 $env:PATH=$gccDir+';'+$env:PATH
 foreach($toolName in @('g++.exe','gcc.exe','ar.exe','windres.exe')){
  $selected=Get-Command $toolName -CommandType Application -All -ErrorAction Stop | Select-Object -First 1
  Need ($selected.Source -ieq (Join-Path $gccDir $toolName)) ('Unexpected first tool resolution: '+$toolName)
 }
 Write-Host "M3710_GCC_PATH_OK compiler=$gcc"
 $triple=(& $gcc '-dumpmachine').Trim()
 Need ($LASTEXITCODE -eq 0 -and $triple -ceq 'x86_64-w64-mingw32') 'Unexpected MinGW target.'
 $ver=(& $gcc '-dumpfullversion').Trim()
 Need ($LASTEXITCODE -eq 0 -and $ver -cmatch '^15\.2\.0$') 'Runner compiler changed from prior GCC 15.2.0; stop before building.'
 # M3690 standalone link omitted the real ASTC implementation. Do not stub it.
 # Use the pinned Godot SCons module and verify the actual GUI executable map.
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
 $linkMap=Join-Path $root 'godot-gui.map'
 Need ($linkMap -notmatch '[\s,]') 'Runner map path must not contain whitespace or commas.'
 $guiTarget='bin/godot.windows.template_release.x86_64.exe'
 Need (!(Test-Path -LiteralPath $linkMap)) 'Unexpected existing linker map.'
 Push-Location $source
 try{
  & $python -I -m SCons platform=windows arch=x86_64 target=template_release use_mingw=yes use_llvm=no d3d12=no angle=yes module_astcenc_enabled=yes redirect_build_objects=yes "angle_libs=$angleRoot" "custom_modules=$moduleBase" "linkflags=-Wl,-Map,$linkMap" '-j4' $guiTarget *> $log
  $code=$LASTEXITCODE
 }finally{Pop-Location}
 if($code -ne 0){Get-Content -LiteralPath $log -Tail 35|Write-Host}
 Need ($code -eq 0) 'Linked ANGLE compilation failed.'
 Need (!(Select-String -LiteralPath $log -Pattern 'The ANGLE rendering driver requires dependencies' -Quiet)) 'ANGLE silently disabled.'
 Need ([IO.File]::Exists($linkMap)) 'Actual GUI linker map absent.'
 $loads=@([IO.File]::ReadLines($linkMap) | Where-Object { $_ -cmatch '^LOAD ' } | ForEach-Object { $_.Substring(5).Trim().Trim('"') })
 foreach($lib in $libs.Keys){
  $matches=@($loads | Where-Object { [IO.Path]::GetFileName($_) -ieq $lib })
  Need ($matches.Count -eq 1) ('Expected exactly one actual GUI linker LOAD entry: '+$lib)
  $resolved=[IO.Path]::GetFullPath($matches[0],$source)
  $expected=[IO.Path]::GetFullPath((Join-Path $angleRoot $lib))
  Need ($resolved -ieq $expected -and [IO.File]::Exists($resolved) -and (Sha $resolved) -ceq $libs[$lib]) ('Actual GUI link archive path/hash mismatch: '+$lib)
  Write-Host "M3710_GUI_LINK_MAP_PIN_OK archive=$lib"
 }
 $astcLoads=@($loads | Where-Object { [IO.Path]::GetFileName($_) -cmatch '^libmodule_astcenc\..*\.a$' })
 Need ($astcLoads.Count -eq 1) 'Expected exact native ASTC module archive in actual GUI link.'
 $astcPath=[IO.Path]::GetFullPath($astcLoads[0],$source)
 $modulePrefix=[IO.Path]::GetFullPath((Join-Path $source 'bin/obj/modules')).TrimEnd('\')+'\'
 Write-Host "M3710_ASTC_MAP_LOAD path=$($astcLoads[0])"
 Need ($astcPath.StartsWith($modulePrefix,[StringComparison]::OrdinalIgnoreCase)) 'Native ASTC library not in exact redirected source build.'
 Need ([IO.File]::Exists($astcPath)) 'Native ASTC mapped library not present.'
 $expectedAstc=[IO.Path]::GetFullPath((Join-Path $modulePrefix ([IO.Path]::GetFileName($astcPath))))
 Need ($astcPath -ieq $expectedAstc) 'Unexpected ASTC module archive subpath.'
 Need (!((Get-Item -LiteralPath $astcPath).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'Unexpected ASTC archive reparse point.'
 Write-Host "M3710_ASTC_GUI_LINK_MAP_OK archive=$([IO.Path]::GetFileName($astcPath)) sha256=$(Sha $astcPath) map_sha256=$(Sha $linkMap)"
 $header=[IO.File]::ReadAllText((Join-Path $source 'modules/modules_enabled.gen.h'))
 Need ($header -cmatch '(?m)^#define MODULE_ASTCENC_ENABLED\b') 'Expected ASTC module absent.'
 Need ($header -cmatch '(?m)^#define MODULE_TRENVOQ_WINDOWS_MANAGED_NATIVE_ENABLED\b') 'Expected linked native module absent.'
 $linked=Join-Path $source 'bin/godot.windows.template_release.x86_64.exe'
 Write-Host "M3710_LINKED_TEMPLATE_BUILT source=$pin compile_log_sha256=$(Sha $log) module=true angle=yes astcenc=yes"
 $result=Export-Probe 'linked-angle' $linked $true
 Write-Host "M3710_FINAL headless=$($result.headless) visible=$($result.visible) explicit_angle=$($result.angle) diagnostic_only=true"
 Need ($result.headless -and $result.visible -and $result.angle) 'Linked ANGLE minimal fixture not qualified.'

}finally{
 foreach($name in $rules){Remove-NetFirewallRule -DisplayName $name -ErrorAction Stop}
 Need ($root.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) -and [IO.Path]::GetFileName($root) -cmatch '^tq-m3710-angle-[a-f0-9]{32}$') 'Unsafe cleanup root.'
 if([IO.Directory]::Exists($root)){Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop}
}
Write-Host 'M3710_DISCARDED_NO_UPLOAD_NO_RELEASE'
