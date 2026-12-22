#define BaseHash "3bb536dc6be8c0544b371221fee59edbc6fe19fcf9ebe8c36371b3bbe8ec8ebe"
#define NewHash "4cdb0b3ccda01aec1af4e98085fbd68e603455cf4371c2dac6c73cadcba5b3b0"
#define ModelHash "d2387ca2dbfee2ffabce7120d3770dadca0b293052bc2f0e138fdc940d9bc7b5"
[Setup]
AppId={{B1E4F569-63C2-481F-A905-6D25D0769585}
AppName=TRENVOQ AI 1.5.1.0 (maintenance)
AppVersion=1.5.1.0
AppPublisher=TRENVOQ AI
DefaultDirName={localappdata}\Programs\AuroraFox
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
Uninstallable=no
CreateUninstallRegKey=no
OutputDir=out
OutputBaseFilename=TRENVOQ-1.5.1.0-Windows-Maintenance
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
SetupLogging=yes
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
function ValidOriginal(): Boolean;
var Root, Exe, Model: String;
begin
  Result := False;
  Root := ExpandConstant('{app}');
  if CompareText(Root, ExpandConstant('{localappdata}\Programs\AuroraFox')) <> 0 then Exit;
  Exe := AddBackslash(Root) + 'AuroraFox.exe';
  Model := AddBackslash(Root) + 'core_runtime\engine\aurorafox-core.gguf';
  if not FileExists(Exe) or not FileExists(Model) then Exit;
  if not PlainPath(Exe) or not PlainPath(Model) then Exit;
  try
    Result := (CompareText(GetSHA256OfFile(Exe), '{#BaseHash}') = 0) and
      (CompareText(GetSHA256OfFile(Model), '{#ModelHash}') = 0);
  except
    Result := False;
  end;
end;
function PrepareToInstall(var NeedsRestart: Boolean): String;
var Exe, Backup: String;
begin
  Result := 'Требуется исходная установленная версия 1.5.0.5 с неизменёнными файлами. Ничего не заменено.';
  if not ValidOriginal() then Exit;
  Exe := ExpandConstant('{app}\AuroraFox.exe');
  Backup := ExpandConstant('{localappdata}\TRENVOQ-1.5.0.5-before-1.5.1.0.exe');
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
