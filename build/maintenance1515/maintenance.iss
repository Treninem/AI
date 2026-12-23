#define BaseHash "5322d31fdd42d59ca190013aa40f0dbde40b3acfcfb97a63a8b5595355d5b99a"
#ifndef NewHash
  #error "Exact verified candidate SHA256 is required"
#endif
#define ModelHash "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"
[Setup]
AppId={{B1E4F569-63C2-481F-A905-6D25D0769585}
AppName=TRENVOQ AI 1.5.1.5 (maintenance)
AppVersion=1.5.1.5
AppPublisher=TRENVOQ AI
DefaultDirName={code:ChooseInstallDir}
UsePreviousAppDir=no
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
Uninstallable=no
CreateUninstallRegKey=no
OutputDir=out
OutputBaseFilename=TRENVOQ-1.5.1.5-Windows-Maintenance
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
SetupLogging=yes
SetupIconFile=..\..\assets\ui\trenvoq_windows.ico
[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"
[Files]
Source: "payload\AuroraFox.exe"; DestDir: "{app}"; Flags: ignoreversion; BeforeInstall: VerifyBeforeCopy; AfterInstall: VerifyAfterCopy
[Run]
Filename: "{app}\AuroraFox.exe"; Description: "Запустить TRENVOQ AI"; Flags: nowait postinstall skipifsilent
[Code]
function GetFileAttributesW(lpFileName: String): LongWord;
  external 'GetFileAttributesW@kernel32.dll stdcall';
function PlainPath(Path: String): Boolean;
var A: LongWord; Parent: String;
begin
  Result := False;
  while Path <> '' do begin
    A := GetFileAttributesW(Path);
    if (A = $FFFFFFFF) or ((A and $400) <> 0) then Exit;
    Parent := ExtractFileDir(Path);
    if (Parent = Path) or (Parent = '') then Break;
    Path := Parent;
  end;
  Result := True;
end;
function ChooseInstallDir(Param: String): String;
var Registered, DefaultRoot, RecoveryRoot: String;
begin
  Result := ExpandConstant('{localappdata}\Programs\AuroraFox');
  DefaultRoot := Result;
  RecoveryRoot := ExpandConstant('{localappdata}\Programs\TRENVOQ AI');
  if RegQueryStringValue(HKCU64, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1', 'InstallLocation', Registered) then begin
    Registered := RemoveBackslashUnlessRoot(Registered);
    if CompareText(Registered, RecoveryRoot) = 0 then Result := RecoveryRoot
    else if CompareText(Registered, DefaultRoot) = 0 then Result := DefaultRoot;
  end;
end;
function ExactlyAbsent(Path: String): Boolean;
begin
  Result := False;
  if GetFileAttributesW(Path) <> $FFFFFFFF then Exit;
  Result := DLLGetLastError = 2;
end;
function CleanTransaction(Root: String): Boolean;
var Journal: String;
begin
  Journal := ExtractFileDir(Root) + '\.tq-upd-' + Copy(GetSHA256OfString(Utf8Encode(LowerCase(Root))), 1, 32);
  Result := ExactlyAbsent(Journal) and
    ExactlyAbsent(ExpandConstant('{localappdata}\TRENVOQ.ManagedUpdate'));
end;
function ValidOriginal(): Boolean;
var Root, Exe, Model, Engine, Registered: String;
begin
  Result := False;
  Root := ExpandConstant('{app}');
  if not RegQueryStringValue(HKCU64, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1', 'InstallLocation', Registered) then Exit;
  if (CompareText(Root, ChooseInstallDir('')) <> 0) or (CompareText(Root, RemoveBackslashUnlessRoot(Registered)) <> 0) then Exit;
  if not CleanTransaction(Root) then Exit;
  Exe := AddBackslash(Root) + 'AuroraFox.exe';
  Model := AddBackslash(Root) + 'core_runtime\engine\aurorafox-core.gguf';
  Engine := AddBackslash(Root) + 'core_runtime\engine\llama-server.exe';
  if not FileExists(Exe) or not FileExists(Model) or not FileExists(Engine) then Exit;
  if not PlainPath(Exe) or not PlainPath(Model) or not PlainPath(Engine) then Exit;
  try
    Result := (CompareText(GetSHA256OfFile(Exe), '{#BaseHash}') = 0) and
      (CompareText(GetSHA256OfFile(Model), '{#ModelHash}') = 0) and
      (CompareText(GetSHA256OfFile(Engine), '489ac235aecb3e3778bc2d42dec27d9eb06079cffbd9471a3d20dc97dd68fae2') = 0);
  except
    Result := False;
  end;
end;
function PrepareToInstall(var NeedsRestart: Boolean): String;
var Exe, Backup: String;
begin
  Result := 'Требуется установленная версия 1.5.1.4 с неизменёнными файлами и без журнала обновления. Если версия была установлена кнопкой обновления, используйте эту же кнопку. Ничего не заменено.';
  if not ValidOriginal() then Exit;
  Exe := ExpandConstant('{app}\AuroraFox.exe');
  Backup := ExpandConstant('{localappdata}\TRENVOQ-1.5.1.4-before-1.5.1.5.exe');
  try
    if not PlainPath(ExpandConstant('{localappdata}')) then Exit;
    if not FileExists(Backup) then begin
      if not FileCopy(Exe, Backup, True) then Exit;
    end;
    if not PlainPath(Backup) or (CompareText(GetSHA256OfFile(Backup), '{#BaseHash}') <> 0) then Exit;
  except
    Exit;
  end;
  Result := '';
end;
procedure VerifyBeforeCopy();
begin
  if not ValidOriginal() then RaiseException('Исходные файлы изменились; обновление отменено.');
end;
procedure VerifyAfterCopy();
begin
  if CompareText(GetSHA256OfFile(ExpandConstant('{app}\AuroraFox.exe')), '{#NewHash}') <> 0 then
    RaiseException('Контрольная сумма нового файла не совпала.');
end;
