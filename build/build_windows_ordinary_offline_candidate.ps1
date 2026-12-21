<#
Read-only source inputs. Windows x64 disposable VM with network already
disconnected. Writes only beneath fresh scratch. Never calls release scripts,
retrieves keys/weights, signs, installs, uploads, or publishes. This produces
a local unsigned EXE-only portable review bundle, not a full Setup.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$Repo,
    [Parameter(Mandatory=$true)][string]$GodotSource,
    [Parameter(Mandatory=$true)][string]$EditorZip,
    [Parameter(Mandatory=$true)][string]$Python,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{40}$')][string]$ApprovedSourceCommit,
    [Parameter(Mandatory=$true)][string]$Dotnet,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{64}$')][string]$DotnetSha256,
    [Parameter(Mandatory=$true)][string]$PackageFeed,
    [Parameter(Mandatory=$true)][string]$PackageInventory,
    [Parameter(Mandatory=$true)][ValidatePattern('^[0-9a-f]{64}$')][string]$PackageInventorySha256,
    [Parameter(Mandatory=$true)][string[]]$ApprovedOrdinaryMethods,
    [ValidateRange(1,12)][int]$Jobs=4
)
$ErrorActionPreference='Stop'
$Exact=$ApprovedSourceCommit
$Godot='a13da4feb8d8aefc283c3763d33a2f170a18d541'
$EditorSha='c7a289051eaefb460b0106b60e9cd5bee0ef55fd102dcb2bed1eb356cf3d90a1'
function Need([bool]$ok,[string]$reason) { if (-not $ok) { throw $reason } }
function Sha([string]$p) { return (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
function Offline {
    $loops=@(Get-NetIPAddress -IPAddress '127.0.0.1' -ErrorAction Stop | Select-Object -ExpandProperty InterfaceIndex)
    Need ($loops.Count -gt 0) 'Cannot identify loopback.'
    $live=@(Get-NetIPInterface -PolicyStore ActiveStore -ErrorAction Stop |
        Where-Object { $_.ConnectionState -eq 'Connected' -and $_.InterfaceIndex -notin $loops })
    Need ($live.Count -eq 0) 'Detach all non-loopback network interfaces in the disposable VM first.'
}
function Assert-OrdinaryDispatcherProject([string]$XmlText) {
    Need ($XmlText -cnotmatch '<!(DOCTYPE|ENTITY)') 'Unexpected dispatcher project XML directive.'
    [xml]$doc=$XmlText
    $defines=@($doc.SelectNodes('/Project/PropertyGroup/DefineConstants'))
    Need ($defines.Count -eq 1) 'Expected exact sole ordinary compile source symbol.'
    $symbol=$defines[0]
    Need ($symbol.Attributes.Count -eq 0 -and $symbol.ParentNode.Attributes.Count -eq 0 -and
          $symbol.InnerText -ceq '$(DefineConstants);TRENVOQ_NATIVE_ORDINARY_CACHE') 'Unexpected helper build symbol.'
    $without=$XmlText.Replace($symbol.OuterXml,'')
    Need ($without -cnotmatch '(?i:DefineConstants|Fixture|ReviewOnly|Proof)') 'Ordinary helper project must not enable proof modes.'
    $audit=@($doc.SelectNodes('/Project/PropertyGroup/NuGetAudit'))
    Need ($audit.Count -eq 1 -and $audit[0].InnerText -ceq 'true' -and
          $audit[0].Attributes.Count -eq 0 -and $audit[0].ParentNode.Attributes.Count -eq 0) 'NuGet audit must remain enabled.'
}
function Invoke-Bounded([string]$Exe,[string[]]$Arguments,[string]$Cwd,[string]$Log,[int]$seconds,[string]$Profile='', [int]$ExpectedExit=0) {
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$Exe; $psi.WorkingDirectory=$Cwd; $psi.UseShellExecute=$false
    $psi.RedirectStandardOutput=$true; $psi.RedirectStandardError=$true
    foreach($a in $Arguments){$psi.ArgumentList.Add($a)}
    if($Profile) {
        $null=[IO.Directory]::CreateDirectory($Profile)
        foreach($key in @('APPDATA','LOCALAPPDATA','TEMP','TMP','XDG_DATA_HOME','XDG_CACHE_HOME','XDG_CONFIG_HOME')) {
            $psi.Environment[$key]=$Profile
        }
    }
    $p=[Diagnostics.Process]::Start($psi)
    try{
        $o=$p.StandardOutput.ReadToEndAsync()
        $e=$p.StandardError.ReadToEndAsync()
        if(-not $p.WaitForExit($seconds*1000)) { $p.Kill($true); $null=$p.WaitForExit(3000); throw "Timed out: $Log" }
        $stdout=$o.GetAwaiter().GetResult()
        $stderr=$e.GetAwaiter().GetResult()
        [IO.File]::WriteAllText($Log,$stdout+[Environment]::NewLine+$stderr)
        Need ($p.ExitCode -eq $ExpectedExit) "Exit $($p.ExitCode): $Log"
        return @{pid=$p.Id;stdout=$stdout;stderr=$stderr}
    } finally { $p.Dispose() }
}
function Archive-Exact([string]$From,[string]$Sha,[string]$Zip,[string]$To) {
    # Never fetch a missing promisor blob or use a remote. The VM also has
    # disconnected NICs. A complete immutable checkout is a direct input.
    Need ($env:GIT_NO_LAZY_FETCH -eq '1' -and $env:GIT_TERMINAL_PROMPT -eq '0') 'Local Git guards absent.'
    $head=(& git -C $From rev-parse HEAD).Trim()
    Need ($LASTEXITCODE -eq 0 -and $head -ceq $Sha) "Wrong source HEAD: $From"
    & git -C $From archive --format=zip -o $Zip $Sha
    Need ($LASTEXITCODE -eq 0) "Archive failed: $From"
    Expand-Archive -LiteralPath $Zip -DestinationPath $To
}
function Use-ReleaseTemplate([string]$Preset,[string]$Template) {
    $raw=[IO.File]::ReadAllText($Preset)
    $windows=[regex]::new('(?ms)^\[preset\.0\]\s*\r?\n.*?(?=^\[preset\.1\]|\z)')
    Need ($windows.Matches($raw).Count -eq 1) 'Ambiguous Windows preset.'
    $m=$windows.Match($raw)
    Need (!$Template.Contains('"') -and !$Template.Contains([char]13) -and !$Template.Contains([char]10)) 'Unsafe template path.'
    foreach($setting in @('platform="Windows Desktop"','custom_features=""','binary_format/embed_pck=true','binary_format/architecture="x86_64"','codesign/enable=false')) {
        Need ($m.Value.Contains($setting)) "Unsafe Windows build setting: $setting"
    }
    $slot=[regex]::new('(?m)^custom_template/release=""(?=\r?$)')
    Need ($slot.Matches($m.Value).Count -eq 1) 'Expected sole empty Windows custom release template.'
    $value='custom_template/release="'+$Template.Replace('\','/')+'"'
    $edit=$slot.Replace($m.Value,{param($x)$value},1)
    foreach($setting in @('application/file_version','application/product_version','application/modify_resources')) {
        Need ($edit -cnotmatch ('(?m)^'+[regex]::Escape($setting)+'=')) "Unexpected preexisting Win32 resource setting: $setting"
    }
    $edit=$edit.TrimEnd()+[Environment]::NewLine+'application/modify_resources=false'+[Environment]::NewLine+[Environment]::NewLine
    [IO.File]::WriteAllText($Preset,$raw.Substring(0,$m.Index)+$edit+$raw.Substring($m.Index+$m.Length),[Text.UTF8Encoding]::new($false))
}

Need ($env:OS -eq 'Windows_NT' -and $PSVersionTable.PSVersion.Major -ge 7 -and [Environment]::Is64BitProcess -and $env:PROCESSOR_ARCHITECTURE -eq 'AMD64') 'Requires pwsh x64 on disposable Windows.'
Offline
foreach($name in @('SCONSFLAGS','SCONS_LIB_DIR','CL','_CL_','CFLAGS','CXXFLAGS','LDFLAGS','CPPFLAGS','GODOT_SCONS_CACHE','PYTHONPATH','PYTHONHOME')) {
    if ([Environment]::GetEnvironmentVariable($name,'Process')) { throw "Refusing pre-existing build override: $name" }
}
Need (@(Get-ChildItem Env: | Where-Object { $_.Name -match '^(TRENVOQ_|AURORAFOX_INSTALLED_SMOKE_MODE)' }).Count -eq 0) 'Refusing fixture or runtime overrides.'
Need ((Sha $EditorZip) -ceq $EditorSha) 'Wrong offline editor archive.'
$guard=(& $Python -I -c 'import sys,SCons; print(str(sys.version_info.major)+"."+str(sys.version_info.minor)+"/"+SCons.__version__)').Trim()
Need ($LASTEXITCODE -eq 0 -and $guard -ceq '3.12/4.9.1') 'Expected preloaded offline Python 3.12 and SCons 4.9.1.'
$root=Join-Path ([IO.Path]::GetTempPath()) ('tq-release-local-'+[Guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($root)
$engine=Join-Path $root 'engine'
$app=Join-Path $root 'app'
$editorRoot=Join-Path $root 'editor'
$logs=Join-Path $root 'logs'
$drop=Join-Path $root 'unsigned-review'
$null=[IO.Directory]::CreateDirectory($logs)
$null=[IO.Directory]::CreateDirectory($drop)
$noFetch=$env:GIT_NO_LAZY_FETCH; $noPrompt=$env:GIT_TERMINAL_PROMPT
try {
    $env:GIT_NO_LAZY_FETCH='1'; $env:GIT_TERMINAL_PROMPT='0'
    Archive-Exact $Repo $Exact (Join-Path $root 'app.zip') $app
    Archive-Exact $GodotSource $Godot (Join-Path $root 'engine.zip') $engine
} finally {
    $env:GIT_NO_LAZY_FETCH=$noFetch; $env:GIT_TERMINAL_PROMPT=$noPrompt
}
Expand-Archive -LiteralPath $EditorZip -DestinationPath $editorRoot
$editors=@(Get-ChildItem -LiteralPath $editorRoot -Recurse -Filter '*_console.exe')
Need ($editors.Count -eq 1) 'Missing unambiguous pinned Godot console editor.'
$editor=$editors[0].FullName
Need ((& $editor --version) -cmatch '^4\.7\.1\.stable\.official\.a13da4feb$') 'Wrong official editor version.'
$project=Join-Path $app 'project.godot'
$sourceProjectSha=Sha $project
$config=[IO.File]::ReadAllText($project)
Need ($config -cmatch '(?m)^config/version="1\.5\.0\.5"\r?$' -and
      $config -cmatch '(?m)^run/main_scene\.windows="res://startup/windows_generation_boot\.tscn"\r?$' -and
      $config -cmatch '(?m)^renderer/rendering_method="gl_compatibility"\r?$' -and
      $config -cnotmatch 'TrenvoqFixture|StaticProductProviderProbe|EmbeddedDispatcherProbe') 'Wrong or fixture-mutated application config.'
$moduleBase=Join-Path $app 'native/godot_modules'
$module=Join-Path $moduleBase 'trenvoq_windows_managed_native'
$moduleFiles=@('SCsub','config.py','register_types.cpp','register_types.h','managed_inventory.cpp','managed_inventory.h','release_trust.cpp','release_trust.h')
$moduleHashes=[ordered]@{}
foreach($name in $moduleFiles) { $moduleHashes[$name]=Sha (Join-Path $module $name) }
$sc=[IO.File]::ReadAllText((Join-Path $module 'SCsub'))
Need ($sc -cnotmatch 'CPPDEFINES|FIXTURE|CXXFLAGS' -and $sc -cmatch 'register_types\.cpp.*release_trust\.cpp.*managed_inventory\.cpp') 'Unexpected module compile configuration.'
Need ([IO.File]::ReadAllText((Join-Path $module 'register_types.cpp')) -cmatch 'bool managed_update_ready\(\) const \{ return false; \}') 'Provider readiness changed.'
$args=@('-I','-m','SCons','platform=windows','arch=x86_64','target=template_release','d3d12=no',"custom_modules=$moduleBase","-j$Jobs")
$null=Invoke-Bounded $Python $args $engine (Join-Path $logs 'scons-release.log') 7200
$template=Join-Path $engine 'bin/godot.windows.template_release.x86_64.exe'
Need ([IO.File]::Exists($template)) 'No real module-linked release template.'
$objects=[ordered]@{}
foreach($unit in @('register_types','release_trust','managed_inventory')) {
    $hits=@(Get-ChildItem -LiteralPath (Join-Path $engine 'bin/obj') -File -Recurse |
        Where-Object { $_.Name -cmatch ('^'+$unit+'\.windows\.template_release\.x86_64\.(o|obj)$') -and $_.FullName -match 'trenvoq_windows_managed_native' })
    Need ($hits.Count -eq 1 -and $hits[0].Length -gt 0) "No unique native release object: $unit"
    $objects[$unit]=Sha $hits[0].FullName
}
$moduleHead=[IO.File]::ReadAllText((Join-Path $engine 'modules/modules_enabled.gen.h'))
Need ($moduleHead -cmatch '(?m)^#define MODULE_TRENVOQ_WINDOWS_MANAGED_NATIVE_ENABLED\b') 'Module absent from generated registration.'
# This step modifies a fresh copy, before Godot appends the embedded PCK.
# The same numeric reader is used for readback from the final exported image.
Need ((Sha $Dotnet) -ceq $DotnetSha256) 'Wrong offline SDK host SHA256.'
Need ((Sha $PackageInventory) -ceq $PackageInventorySha256) 'Wrong offline package inventory SHA256.'
$helperProject=Join-Path $app 'update/native/dispatcher/trenvoq_ordinary_retained_dispatcher.csproj'
$helperProjectSha=Sha $helperProject
$xml=[IO.File]::ReadAllText($helperProject)
foreach($expected in @('<TargetFramework>net10.0-windows10.0.17763.0</TargetFramework>',
    '<RuntimeIdentifier>win-x64</RuntimeIdentifier>','<PublishAot>true</PublishAot>',
    '<AssemblyName>TrenvoqManagedDispatcher</AssemblyName>',
    '<StartupObject>Trenvoq.Update.Dispatcher.OrdinarySealedDispatcherEntry</StartupObject>')) {
    Need ($xml.Contains($expected,[StringComparison]::Ordinal)) "Missing ordinary helper property: $expected"
}
Assert-OrdinaryDispatcherProject $xml
# Provision the same exact offline restore graph into scratch. Use fresh
# caches and a NuGet configuration that cannot address a remote.
$publicFeed=Join-Path $root 'pinned-local-nupkgs';[void][IO.Directory]::CreateDirectory($publicFeed)
$rows=@(Get-Content -LiteralPath $PackageInventory)
Need ($rows.Count -gt 0 -and $rows.Count -le 128) 'Unexpected offline dependency count.'
$seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach($row in $rows) {
    $m=[regex]::Match($row,'^([a-f0-9]{64})  ([a-z0-9][a-z0-9.\-]{1,140}\.nupkg)$')
    Need ($m.Success -and $seen.Add($m.Groups[2].Value)) 'Invalid/duplicate package feed inventory row.'
    $from=Join-Path $PackageFeed $m.Groups[2].Value
    $to=Join-Path $publicFeed $m.Groups[2].Value
    Need ((Sha $from) -ceq $m.Groups[1].Value) 'Offline dependency package hash mismatch.'
    [IO.File]::Copy($from,$to,$false)
    Need ((Sha $to) -ceq $m.Groups[1].Value) 'Scratch dependency package hash mismatch.'
}
$cfg=Join-Path $root 'NuGet.Config'
$safeFeed=[Security.SecurityElement]::Escape($publicFeed)
[IO.File]::WriteAllText($cfg,'<configuration><packageSources><clear/><add key="pinned" value="'+$safeFeed+'"/></packageSources><auditSources><clear/></auditSources></configuration>')
[IO.File]::WriteAllText((Join-Path $root 'global.json'),'{"sdk":{"version":"10.0.405","rollForward":"disable","allowPrerelease":false}}')
$helperOut=Join-Path $root 'ordinary-dispatcher'
$pkgCache=Join-Path $root 'fresh-packages'
$oldCache=$env:NUGET_PACKAGES; $oldCli=$env:DOTNET_CLI_HOME; $oldTelemetry=$env:DOTNET_CLI_TELEMETRY_OPTOUT
try {
    $env:NUGET_PACKAGES=$pkgCache; $env:DOTNET_CLI_HOME=Join-Path $root 'dotnet-home'
    $env:DOTNET_CLI_TELEMETRY_OPTOUT='1'
    $null=Invoke-Bounded $Dotnet @('restore',$helperProject,'--runtime','win-x64','--configfile',$cfg,'--no-http-cache','-p:NuGetAudit=true') $root (Join-Path $logs 'helper-restore.log') 480
    $null=Invoke-Bounded $Dotnet @('publish',$helperProject,'-c','Release','-r','win-x64','--self-contained','--no-restore','-o',$helperOut) $root (Join-Path $logs 'helper-publish.log') 1800
} finally {
    $env:NUGET_PACKAGES=$oldCache; $env:DOTNET_CLI_HOME=$oldCli; $env:DOTNET_CLI_TELEMETRY_OPTOUT=$oldTelemetry
}
$DispatcherExe=Join-Path $helperOut 'TrenvoqManagedDispatcher.exe'
$DispatcherSha256=Sha $DispatcherExe
Offline
Add-Type -Path (Join-Path $PSScriptRoot 'ordinary_bridge_resource.cs')
$helper=[Trenvoq.Packaging.OrdinaryBridgeResource]::ReadPinnedHelper(
    [IO.Path]::GetFullPath($DispatcherExe),$DispatcherSha256)
$originalTemplate=$template
$template=Join-Path $root 'ordinary-linked-template.exe'
[IO.File]::Copy($originalTemplate,$template,$false)
[Trenvoq.Packaging.OrdinaryBridgeResource]::EmbedBeforeExport($template,$helper,$DispatcherSha256)
$exe=Join-Path $drop 'AuroraFox.exe'
$preset=Join-Path $app 'export_presets.cfg'
$originalPreset=Sha $preset
Use-ReleaseTemplate $preset $template
$null=Invoke-Bounded $editor @('--headless','--path',$app,'--editor','--import','--quit') $app (Join-Path $logs 'app-import.log') 900 (Join-Path $root 'editor-profile')
$null=Invoke-Bounded $editor @('--headless','--path',$app,'--export-release','Windows Desktop',$exe) $app (Join-Path $logs 'app-export.log') 300 (Join-Path $root 'editor-profile')
Need ([IO.File]::Exists($exe) -and -not [IO.File]::Exists((Join-Path $drop 'AuroraFox.pck'))) 'Expected embedded PCK.'
Need ((Sha $project) -ceq $sourceProjectSha) 'Application config changed.'
[Trenvoq.Packaging.OrdinaryBridgeResource]::AssertExactResourceAndVersion($exe,$helper.Length,$DispatcherSha256)

$ver=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
Need (((Get-AuthenticodeSignature -LiteralPath $exe).Status -eq 'NotSigned') -and $ver.FileVersion -match '^1\.5\.0\.5$') 'Unexpected signed image or Win32 version.'
Offline
$peScript=Join-Path $root 'compare_pe_text.py'
@'
import hashlib, struct, sys
def text_hash(p):
    with open(p,"rb") as f:
        assert f.read(2)==b"MZ"
        f.seek(60); where=int.from_bytes(f.read(4),"little")
        assert 64<=where<1048576
        f.seek(where)
        sig,machine,n,_,_,_,opt,_=struct.unpack("<4sHHIIIHH",f.read(24))
        assert sig==b"PE\0\0" and machine==0x8664 and 0<n<=32
        f.seek(where+24+opt)
        match=[]
        for _ in range(n):
            name,_,_,size,offset,*_=struct.unpack("<8sIIIIIIHHI",f.read(40))
            if name.rstrip(b"\0")==b".text": match.append((size,offset))
        assert len(match)==1
        size,where=match[0]
        assert 0<size<536870912 and where>0
        f.seek(where)
        h=hashlib.sha256()
        while size:
            b=f.read(min(size,1048576))
            assert b
            h.update(b); size-=len(b)
        return h.hexdigest()
t=[text_hash(p) for p in sys.argv[1:]]
assert len(set(t))==1, t
print(t[0])
'@ | Set-Content -LiteralPath $peScript -Encoding utf8NoBOM
$textHash=(& $Python -I $peScript $template $exe).Trim()
Need ($LASTEXITCODE -eq 0 -and $textHash -cmatch '^[a-f0-9]{64}\z') 'Packaged native executable section differs.'
$probe=Join-Path $root 'separate-link-probe'
$null=[IO.Directory]::CreateDirectory($probe)
# Independently inspect the release module, with no review fixture scripts or
# trust substitution. The control PCK is not the application PCK.
@'
extends Node
func _ready() -> void:
	var release := Engine.has_singleton("TrenvoqWindowsManagedNative") and ClassDB.class_exists("TrenvoqWindowsManagedNative")
	var fixture := Engine.has_singleton("TrenvoqFixtureOwnedMainNative") or ClassDB.class_exists("TrenvoqFixtureOwnedMainNative")
	if not release or fixture:
		get_tree().quit(4)
		return
	var expected: Array = %ORDINARY_METHODS%
	var own_methods: Array[String] = []
	for method in ClassDB.class_get_method_list("TrenvoqWindowsManagedNative", true):
		own_methods.append(str(method.get("name", "")))
	own_methods.sort()
	if own_methods != expected:
		get_tree().quit(6)
		return
	var provider: TrenvoqWindowsManagedNative = Engine.get_singleton("TrenvoqWindowsManagedNative")
	if provider.managed_update_ready() or not provider.scan_managed_install().is_empty() or provider.verify_release_signature(PackedByteArray(), PackedByteArray()):
		get_tree().quit(5)
		return
	print("TRENVOQ_STATIC_NATIVE_PROVIDER_OK pid=%s engine=%s singleton=true typed=true ready=false fixture=false methods=%d" % [OS.get_process_id(), Engine.get_version_info().hash, own_methods.size()])
	get_tree().quit(0)
'@ | ForEach-Object {
    $approved=@($ApprovedOrdinaryMethods | Sort-Object -CaseSensitive -Unique)
    Need ($approved.Count -eq $ApprovedOrdinaryMethods.Count -and $approved.Count -ge 3 -and $approved.Count -le 16) 'An exact approved ordinary Godot ClassDB surface is required.'
    foreach($name in $approved) { Need ($name -cmatch '^[a-z][a-z0-9_]{2,63}$' -and $name -cnotmatch 'proof|fixture|review') 'Unexpected method in approved surface.' }
    foreach($name in 'managed_update_ready','scan_managed_install','verify_release_signature') { Need ($name -cin $approved) 'Core provider surface missing.' }
    $_.Replace('%ORDINARY_METHODS%',(ConvertTo-Json -InputObject $approved -Compress))
} | Set-Content -LiteralPath (Join-Path $probe 'probe.gd') -Encoding utf8NoBOM
@'
config_version=5
[application]
config/name="Portable isolated native-link control"
run/main_scene="res://main.tscn"
[rendering]
renderer/rendering_method="gl_compatibility"
'@ | Set-Content -LiteralPath (Join-Path $probe 'project.godot') -Encoding utf8NoBOM
@'
[gd_scene load_steps=2 format=3]

[ext_resource type="Script" path="res://probe.gd" id="1"]

[node name="LinkProbe" type="Node"]
script=ExtResource("1")
'@ | Set-Content -LiteralPath (Join-Path $probe 'main.tscn') -Encoding utf8NoBOM
$probePreset=Join-Path $probe 'export_presets.cfg'
@'
[preset.0]
name="Windows Desktop"
platform="Windows Desktop"
runnable=true
custom_features=""
export_filter="all_resources"
include_filter=""
exclude_filter=""
[preset.0.options]
custom_template/debug=""
custom_template/release=""
debug/export_console_wrapper=0
binary_format/embed_pck=true
binary_format/architecture="x86_64"
codesign/enable=false
'@ | Set-Content -LiteralPath $probePreset -Encoding utf8NoBOM
Use-ReleaseTemplate $probePreset $template
# The probe does not alter application files or use fixture C++ flags.
# It is separately exported with the exact same release template.
$probeExe=Join-Path $root 'link-control.exe'
$null=Invoke-Bounded $editor @('--headless','--path',$probe,'--editor','--import','--quit') $probe (Join-Path $logs 'probe-import.log') 180 (Join-Path $root 'editor-profile')
$null=Invoke-Bounded $editor @('--headless','--path',$probe,'--export-release','Windows Desktop',$probeExe) $probe (Join-Path $logs 'probe-export.log') 100 (Join-Path $root 'editor-profile')
$probeRun=Invoke-Bounded $probeExe @('--headless') $root (Join-Path $logs 'probe-process.log') 35 (Join-Path $root 'probe-profile')
$probeLog=$probeRun.stdout+[Environment]::NewLine+$probeRun.stderr
Need ($probeLog -match ('TRENVOQ_STATIC_NATIVE_PROVIDER_OK pid='+$probeRun.pid+' engine=(?:a13da4feb|'+$Godot+') singleton=true typed=true ready=false fixture=false methods='+$ApprovedOrdinaryMethods.Count)) 'Static release probe did not observe the native ready=false singleton in its direct process.'
$controlText=(& $Python -I $peScript $template $exe $probeExe).Trim()
Need ($LASTEXITCODE -eq 0 -and $controlText -ceq $textHash) 'Control, executable and template native code differ.'
$start=Invoke-Bounded $exe @('--headless','--quit-after','120','--log-file',(Join-Path $logs 'actual-app-godot.log')) $drop (Join-Path $logs 'actual-app.log') 90 (Join-Path $root 'app-profile')
Offline
# An ordinary legacy-root portable launch is not a signed installed update.
# The same exact PE must explicitly refuse a reserved generation path.
$heldRoot=Join-Path $root '.tq-generations/held'
$null=[IO.Directory]::CreateDirectory($heldRoot)
$heldExe=Join-Path $heldRoot 'AuroraFox.exe'
Copy-Item -LiteralPath $exe -Destination $heldExe
Need ((Sha $heldExe) -ceq (Sha $exe)) 'Hold test did not use the exact packaged application.'
$held=Invoke-Bounded $heldExe @('--headless','--log-file',(Join-Path $logs 'held-app-godot.log')) $heldRoot (Join-Path $logs 'held-app.log') 45 (Join-Path $root 'held-profile') 78
Need (($held.stdout+$held.stderr) -cmatch 'TRENVOQ_WINDOWS_STARTUP_HELD') 'Expected installed startup denial marker not observed.'
Offline
$provenance=[ordered]@{
  schema='trenvoq.windows.unsigned.local-review.v1'; ordinary_native_methods=$approved; helper_project_sha256=$helperProjectSha; sdk_version="10.0.405"; offline_package_inventory_sha256=$PackageInventorySha256; source_commit=$Exact; godot_commit=$Godot;
  editor_zip_sha256=$EditorSha; editor_sha256=(Sha $editor); python_scons=$guard;
  compile_args=$args; module_sources=$moduleHashes; module_objects=$objects;
  template_sha256=(Sha $template); unmodified_template_sha256=(Sha $originalTemplate); pre_pck_resource='10:21585:0409'; dispatcher_sha256=$DispatcherSha256; dispatcher_bytes=$helper.Length; original_preset_sha256=$originalPreset; scratch_preset_sha256=(Sha $preset);
  linked_pe_text_sha256=$textHash; control_pid=$probeRun.pid; control_provider_ready=$false;
  executable_sha256=(Sha $exe); executable_bytes=(Get-Item -LiteralPath $exe).Length; win32_file_version=$ver.FileVersion;
  product_outbound='disconnected_interfaces_pre_post'; startup_pid=$start.pid; ready_flag='source_pinned_false';
  compile_log_sha256=(Sha (Join-Path $logs 'scons-release.log')); actual_startup_log_sha256=(Sha (Join-Path $logs 'actual-app.log'));
  control_log_sha256=(Sha (Join-Path $logs 'probe-process.log'));
  held_exact_executable_exit=78; hold_log_sha256=(Sha (Join-Path $logs 'held-app.log'));
  fixture_singleton=$false; signed_installed_go=$false; ordinary_signed_switch_rollback='not_exercised';
  signed=$false; upload=$false; helper_launched=$false; weights_bundled=$false; full_setup=$false
}
$provenance | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $drop 'provenance.json') -Encoding utf8NoBOM
Write-Host "TRENVOQ_UNSIGNED_WINDOWS_LOCAL_REVIEW_OK root=$drop sha256=$($provenance.executable_sha256) process=$($start.pid) no_upload=true release_ready=false"
[ordered]@{candidate_root=$drop}
