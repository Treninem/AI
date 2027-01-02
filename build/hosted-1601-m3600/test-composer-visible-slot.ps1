$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'composer-visible-slot.ps1')
function Need([bool]$ok,[string]$why){if(!$ok){throw $why}}
$data=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'composer-native-mask-fixture.json') -Raw|ConvertFrom-Json
Need (@($data).Count -eq 3) 'Genuine native mask fixture count differs.'
foreach($r in $data){foreach($k in @('voice','send','stop')){$got=[bool](Test-ComposerGlyph $r.pts 32 30 $k);Need ($got -eq ($k -ceq $r.kind)) "Wrong glyph classification $($r.kind) as $k"}}
function MakeRow($kind,$id,$x,$control=$true,$enabled=$true,$focus=$true,$invoke=$true,$offscreen=$false){[pscustomobject]@{kind=$kind;id=$id;rect=@($x,0,32,30);control=$control;enabled=$enabled;focusable=$focus;invoke=$invoke;offscreen=$offscreen;empty=$false}}
$mic=MakeRow mic m 0;$send=MakeRow send s 38;$voice=MakeRow voice v 38
$shadow=MakeRow voice v 38 $false $false $false $false
$off=MakeRow voice v 70 $true $true $true $true $true
$extra=MakeRow voice v 70 $false $false $false $false
$disabledFocusable=MakeRow voice v 38 $false $false $true $false
$enabledInvoke=MakeRow voice v 38 $false $true $false $true
Need ([bool](Select-ComposerSlot @($mic,$send) send)) 'Valid exact slot refused.'
Need (!(Select-ComposerSlot @($mic,$send,$shadow) send)) 'Extra visible co-located shadow admitted despite single physical product node.'
Need ([bool](Select-ComposerSlot @($mic,$send,$off) send)) 'Clearly offscreen node refused.'
Need (!(Select-ComposerSlot @($mic,$send,$voice) send)) 'Actionable competing slot admitted.'
Need (!(Select-ComposerSlot @($mic,$send,$extra) send)) 'Distinct visible second position admitted.'
Need (!(Select-ComposerSlot @($mic,$send,$disabledFocusable) send)) 'Focusable extra admitted.'
Need (!(Select-ComposerSlot @($mic,$send,$enabledInvoke) send)) 'Invokable enabled extra admitted.'
Need (!(Select-ComposerSlot @($mic,$send,$send) send)) 'Ambiguous duplicate ID admitted.'
Need (!(Select-ComposerSlot @($mic,$voice) send)) 'Wrong expected action admitted.'
Write-Host 'TQ1610_NATIVE_COMPOSER_SLOT_FIXTURES_OK strict_cases=9 actual_mask_classification=9 NO_INPUT_SENT'

# Pure file/scope regression using the exact current reader AST and a newly
# generated synthetic JSON under a unique temporary directory; no UI/app,
# network, installed profile, signing key or product action is invoked.
$pilotPath=Join-Path $PSScriptRoot '../hosted-1601-full-m3750/pilot.ps1'
$readerTokens=$null;$readerErrors=$null
$readerAst=[Management.Automation.Language.Parser]::ParseFile($pilotPath,[ref]$readerTokens,[ref]$readerErrors)
Need (!$readerErrors.Count) 'Pilot source parse failed before history-scope regression.'
$readFns=@($readerAst.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Read-Chat'},$true))
Need ($readFns.Count -eq 1) 'Exact history reader is not unique.'
. ([scriptblock]::Create($readFns[0].Extent.Text))
$fixtureHome=Join-Path ([IO.Path]::GetTempPath()) ('tq-history-scope-fixture-'+[guid]::NewGuid().ToString('N'))
Need (!(Test-Path -LiteralPath $fixtureHome)) 'Synthetic history fixture collision.'
[void][IO.Directory]::CreateDirectory($fixtureHome)
try{
 $fixtureHistory=[IO.Path]::GetFullPath((Join-Path $fixtureHome 'synthetic.json'))
 [IO.File]::WriteAllText($fixtureHistory,'{"active_chat_id":"fixture-only","chats":[{"id":"fixture-only","messages":[{"id":"fixture-user","role":"user","content":"synthetic-only"}]}]}')
 Set-Variable -Scope Script -Name qualificationHistoryPath -Value $fixtureHistory -Option ReadOnly
 # Exact old reader body and nested local shape reproduce the terminal null path.
 function Read-LegacyHistoryScope {
   if(!(Test-Path -LiteralPath $history -PathType Leaf)){return $null}
   try {return (Get-Content -LiteralPath $history -Raw -Encoding utf8 | ConvertFrom-Json -ErrorAction Stop)} catch{return $null}
 }
 $history=$fixtureHistory
 function Invoke-LegacyHistoryShadow {
   $history=$null
   Read-LegacyHistoryScope
 }
 $legacyRefused=$false
 try {$null=Invoke-LegacyHistoryShadow}catch{$legacyRefused=$_.Exception.Message -match '(?i)null|empty'}
 Need $legacyRefused 'Original nested history-null collision was not reproduced.'
 function Invoke-ExactHistoryShadow {
   $history=$null
   $qualificationHistoryPath='caller-shadow-not-a-file'
   $historyObservation=[pscustomobject]@{kind='pending'}
   Read-Chat -HistoryFilePath $script:qualificationHistoryPath
 }
 $corrected=Invoke-ExactHistoryShadow
 Need ($corrected.active_chat_id -ceq 'fixture-only' -and @($corrected.chats).Count -eq 1 -and $corrected.chats[0].messages[0].id -ceq 'fixture-user') 'Corrected nested call did not read exact real synthetic JSON.'
 $other=Join-Path $fixtureHome 'wrong-path.json'
 $wrongRefused=$false;try{$null=Read-Chat -HistoryFilePath $other}catch{$wrongRefused=$_.Exception.Message -match 'immutable qualification history path'}
 Need $wrongRefused 'Wrong absolute pathname admitted.'
 $relativeRefused=$false;try{$null=Read-Chat -HistoryFilePath 'synthetic.json'}catch{$relativeRefused=$_.Exception.Message -match 'immutable qualification history path'}
 Need $relativeRefused 'Relative history pathname admitted.'
 $nullRefused=$false;try{$null=Read-Chat -HistoryFilePath $null}catch{$nullRefused=$true}
 Need $nullRefused 'Null history pathname admitted.'
 $readonlyRefused=$false;try{Set-Variable -Scope Script -Name qualificationHistoryPath -Value $other -ErrorAction Stop}catch{$readonlyRefused=$true}
 Need ($readonlyRefused -and $script:qualificationHistoryPath -ceq $fixtureHistory) 'Immutable script pathname unexpectedly writable.'
 [IO.File]::WriteAllText($fixtureHistory,'{broken synthetic JSON')
 Need ($null -eq (Read-Chat -HistoryFilePath $script:qualificationHistoryPath)) 'Invalid JSON must not look like persisted history.'
 [IO.File]::Delete($fixtureHistory)
 Need ($null -eq (Read-Chat -HistoryFilePath $script:qualificationHistoryPath)) 'Absent history must not look like persisted history.'
 Write-Host 'TQ1610_HISTORY_SCOPE_REGRESSION_OK cases=8 actual_synthetic_file=true original_collision_reproduced=true no_input_sent'
}finally{
 Remove-Variable -Scope Script -Name qualificationHistoryPath -Force -ErrorAction SilentlyContinue
 if(Test-Path -LiteralPath $fixtureHome){Remove-Item -LiteralPath $fixtureHome -Recurse -Force}
}
