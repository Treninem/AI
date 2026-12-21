[CmdletBinding()]
param([string]$Builder,[string]$Preset)
$ErrorActionPreference='Stop'
$t=$null;$e=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($Builder,[ref]$t,[ref]$e)
if($e.Count){throw "$e"}
foreach($name in 'Need','Use-ReleaseTemplate'){
    $found=@($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$false))
    if($found.Count -ne 1){throw "Missing $name"}
    . ([ScriptBlock]::Create($found[0].Extent.Text))
}
$p=Join-Path ([IO.Path]::GetTempPath()) ('tq-preset-'+[Guid]::NewGuid().ToString('N')+'.cfg')
$raw=[IO.File]::ReadAllText($Preset)
function Reject([string]$text) {
    [IO.File]::WriteAllText($p,$text)
    try {Use-ReleaseTemplate $p 'C:\script path\candidate.exe'} catch {return}
    throw 'Unsafe Windows preset unexpectedly accepted.'
}
try {
    [IO.File]::WriteAllText($p,$raw)
    Use-ReleaseTemplate $p 'C:\script path\candidate.exe'
    $edited=[IO.File]::ReadAllText($p)
    if($edited -cnotmatch '(?m)^custom_template/release="C:/script path/candidate.exe"\r?$' -or
       $edited -cnotmatch '(?m)^application/modify_resources=false\r?$' -or
       $edited.Substring($edited.IndexOf('[preset.1]')) -cne $raw.Substring($raw.IndexOf('[preset.1]'))) {
        throw 'Mutation escaped the exact Windows release option slots.'
    }
    Reject ($raw.Replace('custom_features=""','custom_features="trenvoq_component_candidate"'))
    Reject ($raw.Replace('custom_template/release=""','custom_template/release="unexpected"'))
    Reject ($raw.Replace('binary_format/embed_pck=true','binary_format/embed_pck=false'))
    Reject ($raw.Replace('codesign/enable=false','codesign/enable=true'))
    Write-Output 'ORDINARY_OFFLINE_WIN_PRESET_PASS exact edit + 4 unsafe refusals + Android unchanged'
} finally { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
