# No input: reject every extra visible position or actionable control.
function Select-ComposerSlot([object[]]$rows,[string]$expected){
    $visible=@($rows | Where-Object {!$_.offscreen -and !$_.empty})
    if($visible.Count -ne 2){return $null}
    $live=@($visible | Where-Object {$_.control -and $_.kind -ceq $expected})
    $mic=@($visible | Where-Object {$_.control -and $_.kind -ceq 'mic'})
    if($live.Count -ne 1 -or $mic.Count -ne 1){return $null}
    $a=$live[0];$m=$mic[0]
    if(@($rows.id|Sort-Object -Unique).Count -ne @($rows).Count){return $null}
    if(!$a.enabled -or !$a.focusable -or !$a.invoke){return $null}
    if(!$m.enabled){return $null}
    foreach($r in $visible){
        if($r.id -ceq $a.id -or $r.id -ceq $m.id){continue}
        $reference=if($r.kind -ceq 'mic'){$m}else{$a}
        for($i=0;$i -lt 4;$i++){if([math]::Abs($r.rect[$i]-$reference.rect[$i]) -gt 1){return $null}}
        # Only a genuinely non-actionable co-located shadow is tolerated.
        if($r.focusable -or ($r.enabled -and $r.invoke)){return $null}
    }
    return [pscustomobject]@{action=$a;mic=$m;raw_count=@($rows).Count}
}
function Read-ComposerSlotRecords($root,[int]$pidExpected){
    $rows=[Collections.Generic.List[object]]::new()
    foreach($e in $root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
        try{
            $c=$e.Current;if($c.ProcessId -ne $pidExpected -or $c.ControlType -ne [Windows.Automation.ControlType]::Button){continue}
            $k=$null
            if($c.AutomationId -ceq 'VoiceMicButton' -or $c.Name -cin @('Начать диктовку','Нажмите, чтобы разрешить одну голосовую отправку') -or $c.HelpText -cin @('Начать диктовку','Нажмите, чтобы разрешить одну голосовую отправку')){$k='mic'}
            elseif($c.Name -cin @('Голосовой чат','Начать голосовой чат') -or $c.HelpText -cin @('Голосовой чат','Начать голосовой чат')){$k='voice'}
            elseif($c.Name -ceq 'Отправить' -or $c.HelpText -ceq 'Отправить'){$k='send'}
            elseif($c.Name -cin @('Остановить ответ','Запрос выполняется; остановка недоступна','Завершить голосовой чат','Останавливаю…','Останавливаю микрофон…','Повторить остановку микрофона') -or $c.HelpText -cin @('Остановить ответ','Запрос выполняется; остановка недоступна','Завершить голосовой чат','Останавливаю…','Останавливаю микрофон…','Повторить остановку микрофона')){$k='stop'}
            if(!$k -and $c.AutomationId -ceq 'ComposerActionButton'){$k='unknown'}
            if(!$k){continue}
            $b=$c.BoundingRectangle;$inv=$null;$canInvoke=$e.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$inv)
            $id=$e.GetRuntimeId() -join ',';if(!$id){throw 'Missing UIA runtime identity for composer button.'}
            $coords=if($b.IsEmpty){@(0,0,0,0)}else{@($b.Left,$b.Top,$b.Width,$b.Height)}
            $rows.Add([pscustomobject]@{kind=$k;id=$id;automation_id=$c.AutomationId;name=$c.Name;control=$c.IsControlElement;enabled=$c.IsEnabled;focusable=$c.IsKeyboardFocusable;invoke=$canInvoke;offscreen=$c.IsOffscreen;empty=$b.IsEmpty;rect=$coords;element=$e})
        }catch [Windows.Automation.ElementNotAvailableException]{continue}
    }
    return $rows.ToArray()
}
function Write-ComposerSlotRecords([object[]]$rows,[string]$state){
    $safe=@($rows | Select-Object kind,id,automation_id,name,control,enabled,focusable,invoke,offscreen,empty,rect)
    Write-Host ('TQ1610_UIA_COMPOSER_SLOT state='+$state+' '+(ConvertTo-Json -InputObject $safe -Compress -Depth 4))
}

# Pure glyph-mask classifier: voice requires a long central vertical stroke and
# symmetrical bar layout; paper plane requires a horizontal rightward nose,
# short central vertical run and compact hollow outline; stop is a compact fill.
function Test-ComposerGlyph([object[]]$pts,[int]$w,[int]$h,[string]$kind){
    if($pts.Count -lt 12){return $null}
    $l=($pts.x|Measure-Object -Minimum).Minimum;$r=($pts.x|Measure-Object -Maximum).Maximum
    $t=($pts.y|Measure-Object -Minimum).Minimum;$b=($pts.y|Measure-Object -Maximum).Maximum
    $bw=$r-$l+1;$bh=$b-$t+1;$cy=($h-1)/2;$cx=($w-1)/2
    $middle=@($pts|Where-Object {[math]::Abs($_.x-$cx) -le 1})
    $centralRows=@($middle.y|Sort-Object -Unique).Count
    $tipY=($pts|Where-Object {$_.x -eq $r}|Measure-Object y -Average).Average
    $center=@($pts|Where-Object {[math]::Abs($_.y-$tipY) -le 2})
    $span=($center.x|Measure-Object -Maximum).Maximum-($center.x|Measure-Object -Minimum).Minimum+1
    $density=$pts.Count/($bw*$bh)
    $scale=$h/30.0
    if($kind -ceq 'send'){
        if($bw -lt 10*$scale -or $bw -gt 18*$scale -or $bh -lt 10*$scale -or $bh -gt 18*$scale -or [math]::Abs($tipY-$cy) -gt 3*$scale -or $span -lt 6*$scale -or $centralRows -gt 9*$scale -or $density -gt 0.65){return $null}
    }elseif($kind -ceq 'voice'){
        if($bw -lt 10*$scale -or $bw -gt 20*$scale -or $bh -lt 12*$scale -or $bh -gt 20*$scale -or $centralRows -lt 12*$scale -or [math]::Abs(($l+$r)/2-$cx) -gt 2*$scale){return $null}
    }elseif($kind -ceq 'stop'){
        if($bw -lt 6*$scale -or $bw -gt 13*$scale -or $bh -lt 6*$scale -or $bh -gt 13*$scale -or $density -lt 0.65){return $null}
    }else{return $null}
    return [ordered]@{bounds=@($l,$t,$bw,$bh);tipY=$tipY;centralRows=$centralRows;density=$density;centerSpan=$span}
}
function Measure-ComposerGlyph($bitmap,[double[]]$rect,[double]$ox,[double]$oy,[string]$kind){
    $x0=[int][math]::Round($rect[0]-$ox);$y0=[int][math]::Round($rect[1]-$oy);$w=[int][math]::Round($rect[2]);$h=[int][math]::Round($rect[3])
    if($x0 -lt 0 -or $y0 -lt 0 -or $x0+$w -gt $bitmap.Width -or $y0+$h -gt $bitmap.Height){return $null}
    $pts=[Collections.Generic.List[object]]::new()
    for($y=3;$y -lt $h-3;$y++){for($x=3;$x -lt $w-3;$x++){$c=$bitmap.GetPixel($x0+$x,$y0+$y);if($c.R -gt 170 -and $c.G -gt 125 -and $c.B -gt 170){$pts.Add([pscustomobject]@{x=$x;y=$y})}}}
    return Test-ComposerGlyph $pts.ToArray() $w $h $kind
}
