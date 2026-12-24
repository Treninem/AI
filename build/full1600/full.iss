#define MyAppName "TRENVOQ AI"
#define MyAppVersion "1.6.0.0"
#ifndef PayloadRoot
  #error "Exact staging root required"
#endif
#ifndef CandidateHash
  #error "Exact candidate executable hash required"
#endif
#define MyAppPublisher "TRENVOQ AI"
#define MyAppExeName "AuroraFox.exe"

[Setup]
AppId={{8C21F024-53DE-4FA3-A150-78C80829B6BF}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={code:ChooseInstallDir}
UsePreviousAppDir=no
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
OutputDir=out
OutputBaseFilename=TRENVOQ-1.6.0.0-Windows-Full-Setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\..\assets\ui\trenvoq_windows.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
SetupLogging=yes
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Создать ярлык на рабочем столе"; GroupDescription: "Ярлыки:"; Flags: checkedonce

[Files]
; The API environment is generated after installation by api\install_api.ps1.
; It can be created by the exported-app smoke immediately before ISCC runs, so
; never race it while recursively enumerating the stable package payload.
Source: "{#PayloadRoot}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "api\.venv\*,unins*.exe,unins*.dat,unins*.msg"

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Запустить {#MyAppName}"; Flags: nowait postinstall skipifsilent

[Code]
var
  JournalLease: LongWord;
  OldExeLease: LongWord;

function GetFileAttributesW(lpFileName: String): LongWord;
  external 'GetFileAttributesW@kernel32.dll stdcall';
{ Inno Setup 6 is a 32-bit installer even in 64-bit install mode. The security pointer is always NULL. }
function CreateFileW(lpFileName: String; DesiredAccess, ShareMode: LongWord; Security: LongWord; CreationDisposition, Flags: LongWord; Template: LongWord): LongWord;
  external 'CreateFileW@kernel32.dll stdcall';
function CloseHandle(Handle: LongWord): LongWord;
  external 'CloseHandle@kernel32.dll stdcall';

function OldRoot(): String;
begin
  Result := ExpandConstant('{localappdata}\Programs\AuroraFox');
end;

function RecoveryRoot(): String;
begin
  Result := ExpandConstant('{localappdata}\Programs\TRENVOQ AI');
end;

function JournalFor(InstallRoot: String): String;
begin
  Result := ExtractFileDir(InstallRoot) + '\.tq-upd-' +
    Copy(GetSHA256OfString(Utf8Encode(LowerCase(InstallRoot))), 1, 32);
end;

function JournalRoot(): String;
begin
  Result := JournalFor(OldRoot());
end;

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

function MatchesHash(Path, Hash: String): Boolean;
begin
  Result := False;
  if not FileExists(Path) or not PlainPath(Path) then Exit;
  try
    Result := CompareText(GetSHA256OfFile(Path), Hash) = 0;
  except
    Result := False;
  end;
end;

function IsLowerHex(S: String; Count: Integer): Boolean;
var I: Integer;
begin
  Result := False;
  if Length(S) <> Count then Exit;
  for I := 1 to Count do begin
    if Pos(S[I], '0123456789abcdef') = 0 then Exit;
  end;
  Result := True;
end;

function EscapedPath(S: String): String;
begin
  StringChangeEx(S, '\', '\\', True);
  Result := S;
end;

function MatchesClaim(Tx, ManifestHash, Target, NewBytes, FailedHash: String): Boolean;
var Raw: AnsiString; Body, Prefix, Nonce, Middle, StagePrefix, StageSuffix, StageName: String;
    N: Int64; Posn: Integer;
begin
  Result := False;
  if not FileSize64(Tx + '\prepared.json', N) or (N < 1) or (N > 8192) then Exit;
  if not LoadStringFromFile(Tx + '\prepared.json', Raw) then Exit;
  Body := Utf8Decode(Raw);
  if Utf8Encode(Body) <> Raw then Exit;
  Prefix := '{"manifest":"' + ManifestHash + '","base":"1.5.1.0","target":"' + Target + '","nonce":"';
  if Copy(Body, 1, Length(Prefix)) <> Prefix then Exit;
  Nonce := Copy(Body, Length(Prefix) + 1, 64);
  if not IsLowerHex(Nonce, 64) then Exit;
  Middle := '","old":"107715992:8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185","new":"' + NewBytes + ':' + FailedHash +
    '","live":"' + EscapedPath(OldRoot() + '\AuroraFox.exe') + '","stage":"';
  Posn := Length(Prefix) + 65;
  if CompareText(Copy(Body, Posn, Length(Middle)), Middle) <> 0 then Exit;
  Posn := Posn + Length(Middle);
  StagePrefix := EscapedPath(ExtractFileDir(OldRoot()) + '\.trenvoq-staging-');
  StageSuffix := '\\AuroraFox.exe"}';
  if CompareText(Copy(Body, Posn, Length(StagePrefix)), StagePrefix) <> 0 then Exit;
  Posn := Posn + Length(StagePrefix);
  StageName := Copy(Body, Posn, 32);
  if not IsLowerHex(StageName, 32) then Exit;
  Posn := Posn + 32;
  if CompareText(Copy(Body, Posn, Length(StageSuffix)), StageSuffix) <> 0 then Exit;
  if Length(Body) <> (Posn + Length(StageSuffix) - 1) then Exit;
  Result := GetFileAttributesW(ExtractFileDir(OldRoot()) + '\.trenvoq-staging-' + StageName + '\AuroraFox.exe') = $FFFFFFFF;
end;

function IsExactTerminal(): Boolean;
var Tx, FailedHash, EnvelopeHash, ManifestHash, Target, NewBytes: String; F: TFindRec;
begin
  Result := False;
  Tx := JournalRoot();
  if not DirExists(Tx) or not PlainPath(Tx) or not PlainPath(OldRoot()) then Exit;
  if not MatchesHash(OldRoot() + '\AuroraFox.exe', '8c0d6ab1e11a6740219d0f5291a9df181f0a7b5ede60e600f03224a18e1c2185') then Exit;
  if FileExists(Tx + '\committed.json') or FileExists(Tx + '\previous.exe') then Exit;
  if FindFirst(Tx + '\generation-*', F) then begin
    FindClose(F);
    Exit;
  end;
  if not PlainPath(Tx + '\prepared.json') or not PlainPath(Tx + '\restored.json') or
    not PlainPath(Tx + '\signed-input.bin') then Exit;
  try
    if CompareText(GetSHA256OfFile(Tx + '\prepared.json'), GetSHA256OfFile(Tx + '\restored.json')) <> 0 then Exit;
    EnvelopeHash := GetSHA256OfFile(Tx + '\signed-input.bin');
    if CompareText(EnvelopeHash, '1a9ba6e536614e0578c5798e7b2d7bb5caa90253e5730cdfe484e1acba713b4d') = 0 then begin
      FailedHash := '8a96eed13a63b918c3a5416f0fd65662b40c0b078a15554d1cb64feecf31db99';
      ManifestHash := '98d24b59273df96ffdd41b7001a283a32257eef4646a35224f5bc7f1080031ba';
      Target := '1.5.1.1'; NewBytes := '107720480';
    end else if CompareText(EnvelopeHash, '616c3ea669ad5b0f348b15491f7dd54ac4ddb1a2abbf6231f9c342739c183dee') = 0 then begin
      FailedHash := 'afbb033d4847c752dff70f3266a321d683aa3ad2872bfad0eb49261bf7d37254';
      ManifestHash := '74fac99026fc044285fa1451e2eb68edc81840c061f4904ada8a059412af861a';
      Target := '1.5.1.2'; NewBytes := '107724088';
    end else Exit;
    Result := MatchesHash(Tx + '\failed.exe', FailedHash) and MatchesClaim(Tx, ManifestHash, Target, NewBytes, FailedHash);
  except
    Result := False;
  end;
end;

function RegisteredRecoveryRoot(): Boolean;
var Registered: String;
begin
  Result := False;
  if RegQueryStringValue(HKCU64, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{8C21F024-53DE-4FA3-A150-78C80829B6BF}_is1', 'InstallLocation', Registered) then
    Result := CompareText(RemoveBackslashUnlessRoot(Registered), RecoveryRoot()) = 0;
end;

function ChooseInstallDir(Param: String): String;
begin
  Result := OldRoot();
  if RegisteredRecoveryRoot() then begin
    Result := RecoveryRoot();
    Exit;
  end;
  if IsExactTerminal() then Result := RecoveryRoot();
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var Dest, Tx: String;
begin
  if OldExeLease <> $FFFFFFFF then begin CloseHandle(OldExeLease); OldExeLease := $FFFFFFFF; end;
  if JournalLease <> $FFFFFFFF then begin CloseHandle(JournalLease); JournalLease := $FFFFFFFF; end;
  Result := 'Установка остановлена: состояние старого обновления не подтверждено. Исходные файлы и журнал сохранены. Если версия была установлена через кнопку, продолжайте обновление через кнопку.';
  Dest := ExpandConstant('{app}');
  Tx := JournalRoot();
  if GetFileAttributesW(ExpandConstant('{localappdata}\TRENVOQ.ManagedUpdate')) <> $FFFFFFFF then Exit;
  if not PlainPath(ExpandConstant('{localappdata}')) then Exit;
  if DirExists(ExtractFileDir(Dest)) and not PlainPath(ExtractFileDir(Dest)) then Exit;
  if CompareText(Dest, ChooseInstallDir('')) <> 0 then Exit;
  if CompareText(Dest, RecoveryRoot()) = 0 then begin
    if DirExists(Dest) then begin
      { An exact already-recovered installation can be reinstalled but not downgraded or
        redirected to an arbitrary tree; the new transaction namespace must remain clean. }
      if not RegisteredRecoveryRoot() or not PlainPath(Dest) or
        (not MatchesHash(Dest + '\AuroraFox.exe', '{#CandidateHash}') and
         not MatchesHash(Dest + '\AuroraFox.exe', '1c957d5cc7574aa98deb101d4cf3c0f456155d2618f28333af86faec7b35fae8')) or
        (GetFileAttributesW(JournalFor(Dest)) <> $FFFFFFFF) then Exit;
    end;
    if not IsExactTerminal() then Exit;
    if not PlainPath(Tx + '\lease') then Exit;
    JournalLease := CreateFileW(Tx + '\lease', $C0000000, 0, 0, 3, $00200000, 0);
    if JournalLease = $FFFFFFFF then Exit;
    if not IsExactTerminal() then Exit;
    { Open the old executable exclusively so it cannot be started during installation. }
    OldExeLease := CreateFileW(OldRoot() + '\AuroraFox.exe', $80000000, 0, 0, 3, $00200000, 0);
    if OldExeLease = $FFFFFFFF then Exit;
    Log('Full recovery installs to a separate registered path; original install and update journal untouched.');
  end else begin
    if GetFileAttributesW(Tx) <> $FFFFFFFF then Exit;
    if DirExists(Dest) and not PlainPath(Dest) then Exit;
  end;
  Result := '';
end;

procedure DeinitializeSetup();
begin
  if OldExeLease <> $FFFFFFFF then CloseHandle(OldExeLease);
  if JournalLease <> $FFFFFFFF then CloseHandle(JournalLease);
end;

function InitializeSetup(): Boolean;
begin
  OldExeLease := $FFFFFFFF;
  JournalLease := $FFFFFFFF;
  Result := True;
end;
