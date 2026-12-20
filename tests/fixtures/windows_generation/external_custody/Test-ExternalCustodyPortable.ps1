param([Parameter(Mandatory)][string]$Base)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$utf8=[Text.UTF8Encoding]::new($false)
$invoke=[IO.File]::ReadAllText((Join-Path $root 'Invoke-ExternalCustodyFixture.ps1'))
$build=[IO.File]::ReadAllText((Join-Path $root 'Build-ExternalCustodyApphosts.ps1'))
$controller=[IO.File]::ReadAllText((Join-Path $Base 'tests/windows_owned_bootstrap_native_fixture.ps1'))
function Cut([string]$raw,[string]$start,[string]$end){
    $a=$raw.IndexOf($start,[StringComparison]::Ordinal)
    if($a -lt 0){throw "Missing exact source anchor $start"}
    $z=$raw.IndexOf($end,$a,[StringComparison]::Ordinal)
    if($z -le $a){throw "Missing exact end anchor $end"}
    $raw.Substring($a,$z-$a)
}
$priv=[Security.Cryptography.RSA]::Create(4096)
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('tq-auth-portable-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($tmp)
try{
    $FixturePublicSpkiBase64=[Convert]::ToBase64String($priv.ExportSubjectPublicKeyInfo())
    . ([scriptblock]::Create((Cut $invoke '    function Sign(' '    $public=')))
    . ([scriptblock]::Create((Cut $controller '        $rows=@(' '        $externalCustody=')))
    [byte[]]$ManagedTargetBytes=$joinedTarget
    $owner=[pscustomobject]@{Leaf='AuroraFox.exe';Bytes=100;Sha256=('1'*64)}
    $helper=[pscustomobject]@{Leaf='TrenvoqManagedDispatcher.exe';Bytes=200;Sha256=('2'*64)}
    . ([scriptblock]::Create((Cut $invoke '    $targetHash=' '    $priv.Dispose();')))
    if($envelopes.Count -ne 6 -or $envelopes[1].Length -ne 512 -or $envelopes[3].Length -ne 512 -or $envelopes[5].Length -ne 512){
        throw 'PowerShell did not produce six independent envelope fields'
    }

    $inv=Join-Path $Base 'update/native/windows_generation_signed_inventory.cs'
    $raw=[IO.File]::ReadAllText($inv)
    . ([scriptblock]::Create((Cut $build '    $pattern=' '    [IO.File]::WriteAllText($inv,$updated')))
    $patched=Join-Path $tmp 'windows_generation_signed_inventory.cs'
    [IO.File]::WriteAllText($patched,$updated,$utf8)
    . ([scriptblock]::Create((Cut $build '$names=@(' '$paths=@(')))
    $p=@($names | ForEach-Object {Join-Path $root $_})
    $native=Join-Path $Base 'update/native'
    $p+=@($approved | Where-Object {$_ -ne 'windows_generation_signed_inventory.cs'} | ForEach-Object {Join-Path $native $_})
    $p+=@((Join-Path $root 'ExternalCustodyFixtureEntry.cs'),$patched)
    $asm=(Add-Type -PassThru -Path $p)[0].Assembly
    $inventory=$asm.GetType('Trenvoq.Update.Native.WindowsGenerationSignedInventory')
    $flags=[Reflection.BindingFlags]'Static,NonPublic'
    $bridgeRow=$inventory.GetMethod('ReadSignedBridge05',$flags).Invoke($null,[object[]]@($envelopes[0],$envelopes[1]))
    $next=$inventory.GetMethod('ReadSignedManagedTarget',$flags).Invoke($null,[object[]]@($envelopes[2],$envelopes[3],[Version]$targetVersion))
    $null=$inventory.GetMethod('ReadSignedExternalDispatcherBundle',$flags).Invoke($null,[object[]]@($envelopes[4],$envelopes[5],$bridgeRow,$next))
    $ctorFlags=[Reflection.BindingFlags]'Instance,Public,NonPublic'
    $channel=$asm.GetType('Trenvoq.Tests.ExternalCustodyFixtureChannels')
    $packetType=$channel.GetNestedType('Bootstrap',[Reflection.BindingFlags]::NonPublic)
    $ctor=@($packetType.GetConstructors($ctorFlags)|Where-Object {$_.GetParameters().Length -eq 5})[0]
    $packet=$ctor.Invoke([object[]]@([uint32]44,[uint64]55,[uint64[]]@(4,8,12,16,20),$envelopes,[Version]$targetVersion))
    $out=[IO.MemoryStream]::new()
    $stop=[Threading.CancellationToken]::None
    $channel.GetMethod('Send',$flags).Invoke($null,[object[]]@($out,$packet,$stop)).GetAwaiter().GetResult()
    $out.Position=0
    $read=$channel.GetMethod('Receive',$flags)
    $decoded=$read.Invoke($null,[object[]]@($out,$stop)).GetAwaiter().GetResult()
    if($decoded.Owner -ne 44 -or $decoded.Born -ne 55 -or $decoded.Pins[3] -ne 16 -or
       ![Linq.Enumerable]::SequenceEqual([byte[]]$decoded.Envelopes[4],[byte[]]$envelopes[4])){
        throw 'Actual frame proof run produced mismatched authority-free data'
    }
    $wire=$out.ToArray()
    foreach($kind in @('truncated','malformed')){
        if($kind -eq 'truncated'){$bad=$wire[0..($wire.Length-2)]}
        else { $bad=$wire.Clone(); $bad[0]=0 }
        $denied=$false
        $stream=[IO.MemoryStream]::new([byte[]]$bad)
        try { $null=$read.Invoke($null,[object[]]@($stream,$stop)).GetAwaiter().GetResult() }
        catch { for($err=$_.Exception;$null -ne $err;$err=$err.InnerException) { if($err -is [IO.IOException]){$denied=$true} } }
        finally {$stream.Dispose()}
        if(!$denied){throw "Actual native-helper fixture decoder accepted $kind"}
    }
    'EXACT_EXTERNAL_CUSTODY_PKI_WIRE_PORTABLE_OK real_parser=true key_isolated=true native_jobs_not_run=true'
}finally{
    $priv.Dispose()
    Remove-Item -LiteralPath $tmp -Recurse -Force
}
