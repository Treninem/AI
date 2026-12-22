$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../update/windows_component_replace.ps1')
$p=@{manifest_sha256='0'*64; old_sha256='1'*64; new_sha256='2'*64; nonce='a'*64; old_bytes=8;new_bytes=12;base_version='1.5.1.0';target_version='1.5.1.1'}
$n=$p.Clone(); $n.nonce='b'*64
$c=Get-TrenvoqComponentClaimJson $p 'C:\app\AuroraFox.exe' 'C:\.trenvoq-staging-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\AuroraFox.exe'
$old="8:$($p.old_sha256)"; $new="12:$($p.new_sha256)"
if (-not (Test-TrenvoqRestoredPredecessor $p $n $c $c $null $c $old '' $new '')) { throw 'Exact restored retry rejected.' }
foreach ($bad in @(
    @($p,$n,$c,$c,$c,$c,$old,'',$new,''),
    @($p,$p,$c,$c,$null,$c,$old,'',$new,''),
    @($p,$n,$c,$c,$null,$c,$new,'',$new,''),
    @($p,$n,$c,$c,$null,$c,$old,$old,$new,''),
    @($p,$n,$c,$c,$null,$c,$old,'','',''),
    @($p,$n,$c,$c,$null,$c,$old,'',$new,$new),
    @($p,$n,$c,'tampered',$null,$c,$old,'',$new,'')
)) {
    if (Test-TrenvoqRestoredPredecessor @bad) { throw 'Unsafe retry accepted.' }
}
$n2=$n.Clone(); $n2.target_version='1.5.1.2';$n2.manifest_sha256='3'*64;$n2.new_sha256='4'*64
if (-not (Test-TrenvoqRestoredPredecessor $p $n2 $c $c $null $c $old '' $new '')) { throw 'Direct latest retry rejected.' }
'native-independent retry guards: PASS 9 checks'
