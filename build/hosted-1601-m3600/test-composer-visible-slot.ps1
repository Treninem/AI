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
