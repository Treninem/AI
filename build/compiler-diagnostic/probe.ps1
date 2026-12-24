param([Parameter(Mandatory)][ValidateSet('normal','portable')][string]$Mode)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
function Need([bool]$ok,[string]$why){if(-not $ok){throw $why}}
function Sha([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
Need ($env:GITHUB_ACTIONS -ceq 'true' -and $env:RUNNER_ENVIRONMENT -ceq 'github-hosted' -and $env:RUNNER_OS -ceq 'Windows' -and $env:GITHUB_REPOSITORY -ceq 'Treninem/AI' -and $env:GITHUB_REF -ceq 'refs/heads/work/trenvoq-inno671-diagnostic') 'Disposable exact diagnostic only'
Remove-Item Env:GH_TOKEN -ErrorAction SilentlyContinue
Remove-Item Env:GITHUB_TOKEN -ErrorAction SilentlyContinue
Need (-not(Test-Path Env:GH_TOKEN) -and -not(Test-Path Env:GITHUB_TOKEN)) 'Unexpected GitHub token'
$work=Join-Path $env:RUNNER_TEMP ('trenvoq-inno671-diagnostic-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
$requested=Join-Path $work 'inno'
$default=Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6'
$defaultUser=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'Programs/Inno Setup 6'
$known=[ordered]@{requested=$requested;default32=$default;defaultUser=$defaultUser}
function Inspect([string]$stage){
 foreach($k in $known.Keys){
  $d=$known[$k]
  Write-Host ('INNO_PATH '+(@{stage=$stage;label=$k;path=$d;exists=(Test-Path -LiteralPath $d -PathType Container)}|ConvertTo-Json -Compress))
  foreach($name in @('ISCC.exe','ISCmplr.dll')){
   $file=Join-Path $d $name
   if(-not(Test-Path -LiteralPath $file -PathType Leaf)){Write-Host ('INNO_FILE '+(@{stage=$stage;label=$k;name=$name;exists=$false}|ConvertTo-Json -Compress));continue}
   $item=Get-Item -LiteralPath $file
   if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){Write-Host "INNO_FILE stage=$stage label=$k name=$name reparse=true";continue}
   $v=[Diagnostics.FileVersionInfo]::GetVersionInfo($file)
   $sig=Get-AuthenticodeSignature -LiteralPath $file
   $publisher=if($null -eq $sig.SignerCertificate){''}else{$sig.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false)}
   Write-Host ('INNO_FILE '+(@{stage=$stage;label=$k;name=$name;exists=$true;bytes=$item.Length;sha256=(Sha $file);fileVersion=$v.FileVersion;productVersion=$v.ProductVersion;fileNumeric=('{0}.{1}.{2}.{3}' -f $v.FileMajorPart,$v.FileMinorPart,$v.FileBuildPart,$v.FilePrivatePart);productNumeric=('{0}.{1}.{2}.{3}' -f $v.ProductMajorPart,$v.ProductMinorPart,$v.ProductBuildPart,$v.ProductPrivatePart);signature=[string]$sig.Status;publisher=$publisher}|ConvertTo-Json -Compress))
  }
 }
 foreach($key in @('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Inno Setup 6_is1')){
  if(Test-Path -LiteralPath $key){
   $r=Get-ItemProperty -LiteralPath $key
   if($r.Publisher -ceq 'jrsoftware.org' -and [string]$r.DisplayName -match '^Inno Setup(?: version)? 6(?:\.\d+){1,2}$'){
    Write-Host ('INNO_REG '+(@{stage=$stage;key=$key;displayName=$r.DisplayName;displayVersion=$r.DisplayVersion;installLocation=$r.InstallLocation;publisher=$r.Publisher}|ConvertTo-Json -Compress))
   }else{Write-Host "INNO_REG stage=$stage key=$key skipped=unmatched"}
  }
 }
}
Inspect 'before'
Need (-not(Test-Path -LiteralPath $requested)) 'Requested target not fresh'
$installer=Join-Path $work 'innosetup-6.7.1.exe'
Invoke-WebRequest -Uri 'https://github.com/jrsoftware/issrc/releases/download/is-6_7_1/innosetup-6.7.1.exe' -MaximumRedirection 5 -TimeoutSec 300 -OutFile $installer
Need ((Sha $installer) -ceq '4d11e8050b6185e0d49bd9e8cc661a7a59f44959a621d31d11033124c4e8a7b0') 'Unexpected official installer SHA'
$sig=Get-AuthenticodeSignature -LiteralPath $installer
Need ($sig.Status -eq [System.Management.Automation.SignatureStatus]::Valid -and $sig.SignerCertificate -ne $null -and $sig.SignerCertificate.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false) -ceq 'Pyrsys B.V.') 'Official installer publisher/signature invalid'
$log=Join-Path $work 'install.log'
$argv=@('/VERYSILENT','/SUPPRESSMSGBOXES','/NORESTART','/NOICONS',('/DIR="'+$requested+'"'),('/LOG="'+$log+'"'))
if($Mode -eq 'portable'){$argv+= '/PORTABLE=1'}
Write-Host "INNO_DIAG_INSTALL mode=$Mode requested=$requested pinned_sha=true signature=Valid publisher=Pyrsys B.V."
$p=Start-Process -FilePath $installer -ArgumentList $argv -PassThru
try{
 if(-not $p.WaitForExit(300000)){throw 'Installer timeout'}
 $p.Refresh();$exit=$p.ExitCode
}finally{
 if(-not $p.HasExited){$p.Kill();[void]$p.WaitForExit(5000)}
 $p.Dispose()
}
Write-Host "INNO_DIAG_EXIT mode=$Mode code=$exit"
Inspect 'after'
if(Test-Path -LiteralPath $log){
 Select-String -LiteralPath $log -Pattern 'Dest filename:.*\\ISCC\.exe$','Directory:.*Inno Setup 6$','Directory:.*trenvoq-inno671-diagnostic-'|ForEach-Object {Write-Host ('INNO_LOG_PATH '+$_.Line)}
}
Need ($exit -eq 0) 'Official compiler installer exited nonzero'
Write-Host "INNO_DIAGNOSTIC_COMPLETE mode=$Mode package_created=false compiler_executed=false"
