[Setup]
AppId={{APP_ID}}
AppVersion={{APP_VERSION}}
AppName={{DISPLAY_NAME}}
AppPublisher={{PUBLISHER_NAME}}
AppPublisherURL={{PUBLISHER_URL}}
AppSupportURL={{PUBLISHER_URL}}
AppUpdatesURL={{PUBLISHER_URL}}
DefaultDirName={{INSTALL_DIR_NAME}}
DisableProgramGroupPage=yes
OutputDir=.
OutputBaseFilename={{OUTPUT_BASE_FILENAME}}
Compression=lzma
SolidCompression=yes
SetupIconFile={{SETUP_ICON_FILE}}
WizardStyle=modern
PrivilegesRequired=admin
ArchitecturesAllowed={{ARCH}}
ArchitecturesInstallIn64BitMode={{ARCH}}
CloseApplications=no
RestartApplications=no

[Code]
const
  SYNCHRONIZE = $00100000;
  WAIT_OBJECT_0 = 0;
  WAIT_ABANDONED = $80;
  ERROR_FILE_NOT_FOUND = 2;
  ERROR_PATH_NOT_FOUND = 3;
  ERROR_ACCESS_DENIED = 5;
  ERROR_SHARING_VIOLATION = 32;
  ERROR_LOCK_VIOLATION = 33;
  ERROR_INVALID_PARAMETER = 87;
  ERROR_USER_MAPPED_FILE = 1224;
  ERROR_SERVICE_DOES_NOT_EXIST = 1060;
  ERROR_SERVICE_NOT_ACTIVE = 1062;
  ERROR_SERVICE_MARKED_FOR_DELETE = 1072;
  INVALID_FILE_ATTRIBUTES = $FFFFFFFF;
  GENERIC_WRITE = $40000000;
  FILE_SHARE_ALL = $00000007;
  OPEN_EXISTING = 3;
  FILE_FLAG_BACKUP_SEMANTICS = $02000000;
  SC_MANAGER_CONNECT = $0001;
  SERVICE_QUERY_STATUS = $0004;
  SERVICE_STOP = $0020;
  DELETE_ACCESS = $00010000;
  SERVICE_CONTROL_STOP = 1;
  SERVICE_STOPPED = 1;
  SERVICE_STOP_PENDING = 3;
  SERVICE_OPERATION_TIMEOUT = 10000;
  SERVICE_POLL_INTERVAL = 100;
  ServiceKey = 'SYSTEM\CurrentControlSet\Services\FlClashHelperService';
  ServiceName = 'FlClashHelperService';
  LifecycleMutexName = 'Global\FlClashHelperServiceLifecycleLock';
  HelperExeName = 'FlClashHelperService.exe';

type
  TMutexSecurity = record
    Length: DWORD;
    Descriptor: THandle;
    Inherit: BOOL;
  end;
  THelperServiceStatus = record
    ServiceType, CurrentState, ControlsAccepted, Win32ExitCode,
    ServiceSpecificExitCode, Checkpoint, WaitHint: DWORD;
  end;

function OpenProcess(dwDesiredAccess: DWORD; bInheritHandle: BOOL; dwProcessId: DWORD): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(hHandle: THandle; dwMilliseconds: DWORD): DWORD;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(hObject: THandle): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';
function CreateFile(lpFileName: String; dwDesiredAccess, dwShareMode: DWORD;
  lpSecurityAttributes: THandle; dwCreationDisposition, dwFlagsAndAttributes: DWORD;
  hTemplateFile: THandle): THandle;
  external 'CreateFileW@kernel32.dll stdcall';
function GetFileAttributes(FileName: String): DWORD;
  external 'GetFileAttributesW@kernel32.dll stdcall';
function GetFinalPathName(Handle: THandle; FileName: String; FileNameSize, Flags: DWORD): DWORD;
  external 'GetFinalPathNameByHandleW@kernel32.dll stdcall';
function ExpandEnvironment(Source, Destination: String; Size: DWORD): DWORD;
  external 'ExpandEnvironmentStringsW@kernel32.dll stdcall';
function ConvertSecurityDescriptor(Sddl: String; Revision: DWORD; var Descriptor: THandle;
  Size: THandle): BOOL;
  external 'ConvertStringSecurityDescriptorToSecurityDescriptorW@advapi32.dll stdcall';
function LocalFree(Memory: THandle): THandle;
  external 'LocalFree@kernel32.dll stdcall';
function CreateLifecycleMutex(var Security: TMutexSecurity; InitialOwner: BOOL; Name: String): THandle;
  external 'CreateMutexW@kernel32.dll stdcall';
function ReleaseLifecycleMutex(Handle: THandle): BOOL;
  external 'ReleaseMutex@kernel32.dll stdcall';
function OpenServiceManager(Machine, Database: THandle; Access: DWORD): THandle;
  external 'OpenSCManagerW@advapi32.dll stdcall';
function OpenHelperService(Manager: THandle; Name: String; Access: DWORD): THandle;
  external 'OpenServiceW@advapi32.dll stdcall';
function CloseService(Handle: THandle): BOOL;
  external 'CloseServiceHandle@advapi32.dll stdcall';
function ControlHelperService(Handle: THandle; Control: DWORD; var Status: THelperServiceStatus): BOOL;
  external 'ControlService@advapi32.dll stdcall';
function QueryHelperStatus(Handle: THandle; var Status: THelperServiceStatus): BOOL;
  external 'QueryServiceStatus@advapi32.dll stdcall';
function DeleteHelperService(Handle: THandle): BOOL;
  external 'DeleteService@advapi32.dll stdcall';
function ServiceTickCount: Int64;
  external 'GetTickCount64@kernel32.dll stdcall';

// The app passes /updatefrom=<pid> (windowsUpdateArguments in lib/common)
// and exits on its own, stopping the Core and clearing the system proxy.
function UpdatingAppPid: Integer;
begin
  Result := StrToIntDef(ExpandConstant('{param:updatefrom|0}'), 0);
end;

function IsAppUpdate: Boolean;
begin
  Result := UpdatingAppPid > 0;
end;

function WaitForUpdatingApp: Boolean;
var
  Handle: THandle;
begin
  Result := True;
  if not IsAppUpdate then
    Exit;
  Handle := OpenProcess(SYNCHRONIZE, False, UpdatingAppPid);
  if Handle = 0 then
  begin
    Result := DLLGetLastError = ERROR_INVALID_PARAMETER;
    Exit;
  end;
  Result := WaitForSingleObject(Handle, 15000) = WAIT_OBJECT_0;
  CloseHandle(Handle);
end;

function LexicalPath(Path: String): String;
begin
  Result := '';
  if Pos('\\?\', Path) = 1 then Delete(Path, 1, 4);
  StringChangeEx(Path, '/', '\', True);
  if Length(Path) < 3 then Exit;
  if Copy(Path, 2, 2) <> ':\' then Exit;
  Result := RemoveBackslashUnlessRoot(ExpandFileName(Path));
end;

function NormalizedPath(Path: String): String;
var
  Handle: THandle;
  Buffer: String;
  Count: DWORD;
begin
  Result := '';
  Path := LexicalPath(Path);
  if Path = '' then Exit;
  Handle := CreateFile(Path, 0, FILE_SHARE_ALL, 0, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, 0);
  if Handle = THandle(-1) then Exit;
  SetLength(Buffer, 32768);
  Count := GetFinalPathName(Handle, Buffer, Length(Buffer), 0);
  CloseHandle(Handle);
  if (Count = 0) or (Count >= DWORD(Length(Buffer))) then Exit;
  Result := Copy(Buffer, 1, Count);
  if Pos('\\?\', Result) = 1 then Delete(Result, 1, 4);
  Result := RemoveBackslashUnlessRoot(Result);
end;

function SameInstallationDir(Left, Right: String): Boolean;
var
  NormalLeft: String;
begin
  NormalLeft := LexicalPath(Left);
  Result := (NormalLeft <> '') and (CompareText(NormalLeft, LexicalPath(Right)) = 0);
  if Result then Exit;
  NormalLeft := NormalizedPath(Left);
  Result := (NormalLeft <> '') and (CompareText(NormalLeft, NormalizedPath(Right)) = 0);
end;

function ServiceExecutable(Command: String): String;
var
  Expanded, Candidate, FirstExe: String;
  Count: DWORD;
  I: Integer;
begin
  Result := '';
  SetLength(Expanded, 32768);
  Count := ExpandEnvironment(Command, Expanded, Length(Expanded));
  if (Count = 0) or (Count > DWORD(Length(Expanded))) then Exit;
  Command := Trim(Copy(Expanded, 1, Count - 1));
  if Copy(Command, 1, 1) = '"' then
  begin
    Delete(Command, 1, 1);
    I := Pos('"', Command);
    if I > 1 then Result := Copy(Command, 1, I - 1);
    Exit;
  end;
  FirstExe := '';
  for I := 1 to Length(Command) + 1 do
  begin
    if (I <= Length(Command)) and (Copy(Command, I, 1) <> ' ') and
       (Copy(Command, I, 1) <> #9) then Continue;
    Candidate := Trim(Copy(Command, 1, I - 1));
    if CompareText(ExtractFileExt(Candidate), '.exe') = 0 then
    begin
      if FirstExe = '' then FirstExe := Candidate;
      if FileExists(Candidate) then
      begin
        Result := Candidate;
        Exit;
      end;
    end
    // An earlier executable can win when an ImagePath with spaces is unquoted.
    else if FileExists(Candidate) or FileExists(Candidate + '.exe') then Exit;
  end;
  Result := FirstExe;
end;

function LockHelperLifecycle: THandle;
var
  Security: TMutexSecurity;
  WaitStatus: DWORD;
begin
  Result := 0;
  if not ConvertSecurityDescriptor('D:P(A;;GA;;;SY)(A;;GA;;;BA)', 1, Security.Descriptor, 0) then Exit;
  Security.Length := SizeOf(Security);
  Security.Inherit := False;
  Result := CreateLifecycleMutex(Security, False, LifecycleMutexName);
  LocalFree(Security.Descriptor);
  if Result = 0 then Exit;
  WaitStatus := WaitForSingleObject(Result, SERVICE_OPERATION_TIMEOUT);
  if (WaitStatus <> WAIT_OBJECT_0) and (WaitStatus <> WAIT_ABANDONED) then
  begin
    CloseHandle(Result);
    Result := 0;
  end;
end;

function WaitForHelperDeletion(Manager: THandle): Boolean;
var
  Service: THandle;
  Deadline: Int64;
  ErrorCode: LongInt;
begin
  Result := False;
  Deadline := ServiceTickCount + SERVICE_OPERATION_TIMEOUT;
  repeat
    Service := OpenHelperService(Manager, ServiceName, SERVICE_QUERY_STATUS);
    if Service <> 0 then
      CloseService(Service)
    else
    begin
      ErrorCode := DLLGetLastError;
      if ErrorCode = ERROR_SERVICE_DOES_NOT_EXIST then
      begin
        Result := True;
        Exit;
      end;
      if ErrorCode <> ERROR_SERVICE_MARKED_FOR_DELETE then Exit;
    end;
    if ServiceTickCount >= Deadline then Exit;
    Sleep(SERVICE_POLL_INTERVAL);
  until False;
end;

function OwnsHelper(Command: String; var Directory, Root: String): Boolean;
var
  Image, Origin, AppDir, SharedDir, LegacyDir: String;
begin
  Result := False;
  Root := '';
  Image := LexicalPath(ServiceExecutable(Command));
  if CompareText(ExtractFileName(Image), HelperExeName) <> 0 then Exit;
  Directory := ExtractFileDir(Image);
  AppDir := ExpandConstant('{app}');
  SharedDir := LexicalPath(ExpandConstant('{commonpf64}\FlClashHelperService'));
  LegacyDir := LexicalPath(ExpandConstant('{commoncf64}\FlClashHelper'));
  if CompareText(Directory, SharedDir) = 0 then
    Root := SharedDir
  else if (CompareText(Directory, LegacyDir) = 0) or
          ((CompareText(ExtractFileDir(Directory), LegacyDir) = 0) and
           (Pos('v-', ExtractFileName(Directory)) = 1)) then
    Root := LegacyDir
  else
  begin
    Result := SameInstallationDir(Directory, AppDir);
    Exit;
  end;

  // The shared 0.9.6 service's --owner-sid identifies an account, not an installation.
  if not RegQueryStringValue(HKLM, ServiceKey + '\ManagedSource', 'InstallOriginDir', Origin) then Exit;
  Result := SameInstallationDir(Origin, AppDir);
end;

procedure RemoveManagedFile(Directory, Name: String);
var
  Path: String;
  Attributes: DWORD;
begin
  Path := AddBackslash(Directory) + Name;
  Attributes := GetFileAttributes(Path);
  if Attributes = INVALID_FILE_ATTRIBUTES then Exit;
  if (Attributes and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then Exit;
  if not DeleteFile(Path) then Log('Helper file could not be removed: ' + Path);
end;

procedure CleanManagedCopy(Directory, Root: String);
begin
  if Root = '' then Exit;
  if (GetFileAttributes(Root) and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then Exit;
  if (GetFileAttributes(Directory) and FILE_ATTRIBUTE_REPARSE_POINT) <> 0 then Exit;
  if CompareText(Directory, NormalizedPath(Directory)) <> 0 then Exit;
  RemoveManagedFile(Directory, 'FlClashCore.exe');
  RemoveManagedFile(Directory, 'concord_tsnet.dll');
  RemoveManagedFile(Directory, HelperExeName);
  RemoveDir(Directory);
  if CompareText(Directory, Root) <> 0 then RemoveDir(Root);
end;

function StopAndDeleteHelper(RegisteredCommand: String): Boolean;
var
  Manager, Service: THandle;
  Status: THelperServiceStatus;
  CurrentCommand, Directory, Root: String;
  ErrorCode: LongInt;
  Deadline: Int64;
begin
  Result := False;
  Manager := OpenServiceManager(0, 0, SC_MANAGER_CONNECT);
  if Manager = 0 then Exit;
  try
    Service := OpenHelperService(Manager, ServiceName, SERVICE_QUERY_STATUS or SERVICE_STOP or DELETE_ACCESS);
    if Service = 0 then
    begin
      ErrorCode := DLLGetLastError;
      if ErrorCode = ERROR_SERVICE_DOES_NOT_EXIST then Result := True
      else if ErrorCode = ERROR_SERVICE_MARKED_FOR_DELETE then Result := WaitForHelperDeletion(Manager);
      Exit;
    end;
    try
      // Keep the service handle open through deletion so a new registration
      // cannot replace the one whose image and origin were just verified.
      if not RegQueryStringValue(HKLM, ServiceKey, 'ImagePath', CurrentCommand) or
         (CurrentCommand <> RegisteredCommand) or not OwnsHelper(CurrentCommand, Directory, Root) then
      begin
        Log(CustomMessage('HelperNotOwned'));
        Result := True;
        Exit;
      end;
      if not ControlHelperService(Service, SERVICE_CONTROL_STOP, Status) then
      begin
        ErrorCode := DLLGetLastError;
        if ErrorCode <> ERROR_SERVICE_NOT_ACTIVE then
        begin
          if not QueryHelperStatus(Service, Status) then Exit;
          if (Status.CurrentState <> SERVICE_STOP_PENDING) and (Status.CurrentState <> SERVICE_STOPPED) then Exit;
        end;
      end;
      Deadline := ServiceTickCount + SERVICE_OPERATION_TIMEOUT;
      repeat
        if not QueryHelperStatus(Service, Status) then Exit;
        if Status.CurrentState = SERVICE_STOPPED then Break;
        if ServiceTickCount >= Deadline then Exit;
        Sleep(SERVICE_POLL_INTERVAL);
      until False;
      if not DeleteHelperService(Service) then
        if DLLGetLastError <> ERROR_SERVICE_MARKED_FOR_DELETE then Exit;
      CleanManagedCopy(Directory, Root);
    finally
      CloseService(Service);
    end;
    Result := WaitForHelperDeletion(Manager);
  finally
    CloseService(Manager);
  end;
end;

function UnregisterHelperService: Boolean;
var
  RegisteredCommand, Directory, Root: String;
  Mutex: THandle;
begin
  Result := True;
  if not RegKeyExists(HKLM, ServiceKey) then Exit;
  if not RegQueryStringValue(HKLM, ServiceKey, 'ImagePath', RegisteredCommand) or
     not OwnsHelper(RegisteredCommand, Directory, Root) then
  begin
    Log(CustomMessage('HelperNotOwned'));
    Exit;
  end;
  Result := False;
  Mutex := LockHelperLifecycle;
  if Mutex = 0 then Exit;
  try
    Result := StopAndDeleteHelper(RegisteredCommand);
  finally
    ReleaseLifecycleMutex(Mutex);
    CloseHandle(Mutex);
  end;
end;

function FileWritable(FilePath: String): String;
var
  Handle: THandle;
  ErrorCode: LongInt;
  Attributes: DWORD;
begin
  Result := '';
  Handle := CreateFile(FilePath, GENERIC_WRITE, FILE_SHARE_ALL, 0, OPEN_EXISTING, 0, 0);
  if Handle <> THandle(-1) then
  begin
    CloseHandle(Handle);
    Exit;
  end;
  ErrorCode := DLLGetLastError;
  if (ErrorCode = ERROR_FILE_NOT_FOUND) or (ErrorCode = ERROR_PATH_NOT_FOUND) then Exit;
  if (ErrorCode = ERROR_SHARING_VIOLATION) or (ErrorCode = ERROR_LOCK_VIOLATION) or
     (ErrorCode = ERROR_USER_MAPPED_FILE) then
  begin
    Result := CustomMessage('CloseAppFirst');
    Exit;
  end;
  Attributes := GetFileAttributes(FilePath);
  if (ErrorCode = ERROR_ACCESS_DENIED) and (Attributes <> INVALID_FILE_ATTRIBUTES) and
     ((Attributes and FILE_ATTRIBUTE_READONLY) <> 0) then
    Result := FmtMessage(CustomMessage('InstallFileReadOnly'), [FilePath])
  else
    Result := FmtMessage(CustomMessage('InstallFileWriteFailed'), [FilePath]);
end;

function InstalledAppClosed: String;
begin
  Result := FileWritable(ExpandConstant('{app}\{{EXECUTABLE_NAME}}'));
  if Result = '' then Result := FileWritable(ExpandConstant('{app}\FlClashCore.exe'));
  if Result = '' then Result := FileWritable(ExpandConstant('{app}\concord_tsnet.dll'));
end;

function PrepareInstalledFiles: String;
begin
  Result := InstalledAppClosed;
  if Result <> '' then Exit;
  if not UnregisterHelperService then
    Result := CustomMessage('HelperStopFailed')
  else
    Result := FileWritable(ExpandConstant('{app}\FlClashHelperService.exe'));
end;

procedure ClearStaleProxy;
var
  AppPath: String;
  ResultCode: Integer;
begin
  AppPath := ExpandConstant('{app}\{{EXECUTABLE_NAME}}');
  if FileExists(AppPath) then
  begin
    if IsUninstaller then
      Exec(AppPath, '--clear-stale-proxy', '', SW_HIDE, ewWaitUntilTerminated, ResultCode)
    else
      ExecAsOriginalUser(AppPath, '--clear-stale-proxy', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  end;
end;

function PointsIntoApp(Value: String): Boolean;
begin
  Result := SameInstallationDir(ExtractFileDir(ServiceExecutable(Value)), ExpandConstant('{app}'));
end;

// The value name is appName, which DISPLAY_NAME follows, and the schemes are
// protocolSchemes, both in lib/common.
function ProtocolSchemes: TArrayOfString;
begin
  Result := ['clash', 'clashmeta', 'flclash'];
end;

// Formats match run_value and url_command in plugins/native; the app rewrites
// both on its next start, this covers a reboot before that.
procedure RepointUserRegistrations;
var
  AppPath: String;
  Schemes: TArrayOfString;
  Value: String;
  i: Integer;
begin
  AppPath := ExpandConstant('{app}\{{EXECUTABLE_NAME}}');
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{DISPLAY_NAME}}', Value) and PointsIntoApp(Value) then
  begin
    RegWriteStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{DISPLAY_NAME}}', AppPath);
  end;

  Schemes := ProtocolSchemes;
  for i := 0 to GetArrayLength(Schemes)-1 do
  begin
    if RegQueryStringValue(HKCU, 'Software\Classes\' + Schemes[i] + '\shell\open\command', '', Value) and PointsIntoApp(Value) then
    begin
      RegWriteStringValue(HKCU, 'Software\Classes\' + Schemes[i] + '\shell\open\command', '', '"' + AppPath + '" "%1"');
    end;
  end;
end;

procedure RemoveUserRegistrations;
var
  Schemes: TArrayOfString;
  Value: String;
  i: Integer;
begin
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{DISPLAY_NAME}}', Value) and PointsIntoApp(Value) then
  begin
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{DISPLAY_NAME}}');
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', '{{DISPLAY_NAME}}');
  end;

  Schemes := ProtocolSchemes;
  for i := 0 to GetArrayLength(Schemes)-1 do
  begin
    if RegQueryStringValue(HKCU, 'Software\Classes\' + Schemes[i] + '\shell\open\command', '', Value) and PointsIntoApp(Value) then
    begin
      RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\' + Schemes[i]);
    end;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  if not WaitForUpdatingApp then
    Result := CustomMessage('UpdateAppStillRunning')
  else
    Result := InstalledAppClosed;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Failure: String;
begin
  if CurStep = ssInstall then
  begin
    Failure := PrepareInstalledFiles;
    if Failure <> '' then RaiseException(Failure);
  end;
  if CurStep = ssPostInstall then
  begin
    ClearStaleProxy;
    RepointUserRegistrations;
  end;
end;

function InitializeUninstall(): Boolean;
var
  Failure: String;
begin
  Failure := InstalledAppClosed;
  Result := Failure = '';
  if not Result then
    SuppressibleMsgBox(Failure, mbError, MB_OK, IDOK);
end;

// path_provider names these folders after CompanyName and ProductName in
// windows/runner/Runner.rc.
procedure RemoveUserData;
begin
  DelTree(ExpandConstant('{userappdata}\com.follow\clash'), True, True, True);
  DelTree(ExpandConstant('{localappdata}\com.follow\clash'), True, True, True);
  RemoveDir(ExpandConstant('{userappdata}\com.follow'));
  RemoveDir(ExpandConstant('{localappdata}\com.follow'));
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Failure: String;
begin
  if CurUninstallStep = usUninstall then
  begin
    Failure := PrepareInstalledFiles;
    if Failure <> '' then RaiseException(Failure);
    ClearStaleProxy;
  end;
  if CurUninstallStep = usPostUninstall then
  begin
    RemoveUserRegistrations;
    if not UninstallSilent and (MsgBox(CustomMessage('RemoveUserData'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES) then
    begin
      RemoveUserData;
    end;
  end;
end;

[Languages]
Name: "chineseSimplified"; MessagesFile: "{{CHINESE_SIMPLIFIED_MESSAGES}}"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
english.RemoveUserData=Also delete your profiles and settings?
english.UpdateAppStillRunning=FlClash did not exit. Close it and try again.
chineseSimplified.UpdateAppStillRunning=FlClash 尚未退出。请关闭后重试。
english.CloseAppFirst=Close FlClash and try again.
chineseSimplified.CloseAppFirst=请关闭 FlClash 后重试。
english.InstallFileReadOnly=The installation file is read-only. Clear its read-only attribute and try again.%n%1
chineseSimplified.InstallFileReadOnly=安装目录中的文件为只读。请取消只读属性后重试。%n%1
english.InstallFileWriteFailed=Could not write the installation file. Check folder permissions and security software.%n%1
chineseSimplified.InstallFileWriteFailed=无法写入安装目录中的文件。请检查目录权限和安全软件是否拦截。%n%1
english.HelperStopFailed=Could not stop the FlClash helper service.
chineseSimplified.HelperStopFailed=无法停止 FlClash 辅助服务。
english.HelperNotOwned=The helper service could not be matched to this installation and was left unchanged.
chineseSimplified.HelperNotOwned=无法确认辅助服务属于当前安装，已保留该服务。

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
[InstallDelete]
Type: files; Name: "{app}\\rust_api.dll"
[Files]
Source: "{{SOURCE_DIR}}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; NOTE: Don't use "Flags: ignoreversion" on any shared system files

[Icons]
Name: "{autoprograms}\{{DISPLAY_NAME}}"; Filename: "{app}\{{EXECUTABLE_NAME}}"
Name: "{autodesktop}\{{DISPLAY_NAME}}"; Filename: "{app}\{{EXECUTABLE_NAME}}"; Tasks: desktopicon
[Run]
Filename: "{app}\{{EXECUTABLE_NAME}}"; Description: "{cm:LaunchProgram,{{DISPLAY_NAME}}}"; Flags: runasoriginaluser nowait postinstall skipifsilent
Filename: "{app}\{{EXECUTABLE_NAME}}"; Flags: runasoriginaluser nowait; Check: IsAppUpdate
