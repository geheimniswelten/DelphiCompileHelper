program DelphiCompileHelper;

{$APPTYPE CONSOLE}
{$R *.res}

uses
  Winapi.Windows, Winapi.ShellAPI, Winapi.ActiveX,
  System.SysUtils, System.Classes, System.StrUtils, System.IOUtils,
  System.Variants, System.Win.Registry, System.Win.ComObj,
  DelphiCompileHelper.DFM in 'DelphiCompileHelper.DFM.pas',
  DelphiCompileHelper.DirectOptions in 'DelphiCompileHelper.DirectOptions.pas',
  DelphiCompileHelper.Environment in 'DelphiCompileHelper.Environment.pas',
  DelphiCompileHelper.ExitCodes in 'DelphiCompileHelper.ExitCodes.pas',
  DelphiCompileHelper.Installations in 'DelphiCompileHelper.Installations.pas',
  DelphiCompileHelper.Packages in 'DelphiCompileHelper.Packages.pas',
  DelphiCompileHelper.SourceResources in 'DelphiCompileHelper.SourceResources.pas',
  DelphiCompileHelper.Version in 'DelphiCompileHelper.Version.pas',
  DelphiCompileHelper.VersionBinary in 'DelphiCompileHelper.VersionBinary.pas',
  DelphiCompileHelper.VersionFiles in 'DelphiCompileHelper.VersionFiles.pas',
  DelphiCompileHelper.VersionProject in 'DelphiCompileHelper.VersionProject.pas',
  DelphiCompileHelper.VersionRC in 'DelphiCompileHelper.VersionRC.pas';

type
  TWideArgs = array[0..32767] of PWideChar;
  PWideArgs = ^TWideArgs;
  TBuildVerbosity = (bvQuiet, bvMinimal, bvNormal, bvDetailed, bvDiagnostic);

const
  BuildVerbosityNames: array[TBuildVerbosity] of string = ('quiet', 'minimal', 'normal', 'detailed', 'diagnostic');
  ListCommands: array[0..2] of string = ('list', 'detaillist', 'fulllist');
  StandaloneIDECommands: array[0..1] of string = ('isinstalled', 'syncenvfiles');
  PackageRegistryCommands: array[0..4] of string = ('unregister', 'enable', 'disable', 'isregistered', 'isenabled');
  SyncEnvironmentValues: array[0..3] of string = ('true', 'false', '1', '0');

var
  SyncEnvironmentFiles: Boolean=True;
  BuildVerbosity: TBuildVerbosity = bvNormal;

{$REGION 'Project and Build'}

procedure ReadProject(FileName: string; Configs, Platforms: TStrings; out Config, &Platform, ProjectVersion: string);
var
  XML, Nodes, Node, KeyNode: OleVariant;
  Name, Key: string;
begin
  RequireInputFile(FileName);
  XML := CreateOleObject('Msxml2.DOMDocument.6.0');
  XML.async := False;
  XML.resolveExternals := False;
  XML.validateOnParse := False;
  XML.setProperty('ProhibitDTD', True);
  if not Boolean(XML.load(FileName)) then
    Fail('Invalid DPROJ: ' + VarToStr(XML.parseError.reason));
  if not SameText(VarToStr(XML.documentElement.baseName), 'Project') then
    Fail('No MSBuild project file: ' + FileName);
  Nodes := XML.selectNodes('/*[local-name()="Project"]/*[local-name()="ItemGroup"]/*[local-name()="BuildConfiguration"]');
  for var i := 0 to Integer(Nodes.length) - 1 do begin
    Node := Nodes.item[i];
    Name := Trim(VarToStr(Node.getAttribute('Include')));
    KeyNode := Node.selectNodes('*[local-name()="Key"]');
    Key := '';
    if Integer(KeyNode.length) > 0 then
      Key := VarToStr(KeyNode.item[0].text);
    if (Name <> '') and not MatchText(Name, ['Base', 'Basis']) and not SameText(Key, 'Base') and (Configs.IndexOf(Name) < 0) then
      Configs.Add(Name);
  end;
  Nodes := XML.selectNodes('/*[local-name()="Project"]/*[local-name()="ProjectExtensions"]'
    + '/*[local-name()="BorlandProject"]/*[local-name()="Platforms"]/*[local-name()="Platform"]');
  for var i := 0 to Integer(Nodes.length) - 1 do begin
    Node := Nodes.item[i];
    Name := Trim(VarToStr(Node.getAttribute('value')));
    if (Name <> '') and MatchText(Trim(VarToStr(Node.text)), ['true', '1']) and (Platforms.IndexOf(Name) < 0) then
      Platforms.Add(Name);
  end;
  Config := '';
  &Platform := '';
  ProjectVersion := '';
  Nodes := XML.selectNodes('/*[local-name()="Project"]/*[local-name()="PropertyGroup"][not(@Condition) or @Condition=""]/*');
  for var i := 0 to Integer(Nodes.length) - 1 do begin
    Node := Nodes.item[i];
    Name := Trim(VarToStr(Node.text));
    if SameText(VarToStr(Node.baseName), 'ProjectVersion') then
      ProjectVersion := Name;
    if (Name = '') or ContainsStr(Name, '$(') then
      Continue;
    if (Config = '') and SameText(VarToStr(Node.baseName), 'Config') then
      Config := Name;
    if (&Platform = '') and SameText(VarToStr(Node.baseName), 'Platform') then
      &Platform := Name;
  end;
  if Config = '' then
    Config := 'Debug';
  if &Platform = '' then
    &Platform := 'Win32';
  // Delphi 2007 predates the Platforms metadata.
  Nodes := XML.selectNodes('/*[local-name()="Project"]/*[local-name()="ProjectExtensions"]'
    + '/*[local-name()="BorlandProject"]/*[local-name()="Platforms"]');
  if Integer(Nodes.length) = 0 then
    Platforms.Add(&Platform);
end;

function RunProcess(Exe, Parameters, Directory: string; Environment: Pointer; Output: THandle;
  Hidden: Boolean; ErrorOutput: THandle=0; Timeout: DWORD=INFINITE): DWORD;
var
  SI: TStartupInfo;
  PI: TProcessInformation;
  Command: string;
  Flags: DWORD;
begin
  SI            := Default(TStartupInfo);
  SI.cb         := SizeOf(SI);
  SI.dwFlags    := STARTF_USESTDHANDLES;
  SI.hStdInput  := GetStdHandle(STD_INPUT_HANDLE);
  SI.hStdOutput := Output;
  SI.hStdError  := ErrorOutput;
  if SI.hStdError = 0 then
    SI.hStdError := GetStdHandle(STD_ERROR_HANDLE);
  Flags := CREATE_UNICODE_ENVIRONMENT;
  if Hidden then
    Flags := Flags or CREATE_NO_WINDOW;
  Command := QuoteArg(Exe) + ' ' + Parameters;
  UniqueString(Command);
  if not CreateProcess(PChar(Exe), PChar(Command), nil, nil, True, Flags, Environment, PChar(Directory), SI, PI) then
    RaiseLastOSError;
  try
    case WaitForSingleObject(PI.hProcess, Timeout) of
      WAIT_TIMEOUT: begin
        TerminateProcess(PI.hProcess, ERROR_TIMEOUT);
        RaiseLastOSError(ERROR_TIMEOUT);
      end;
      WAIT_FAILED:
        RaiseLastOSError;
    end;
    if not GetExitCodeProcess(PI.hProcess, Result) then
      RaiseLastOSError;
  finally
    CloseHandle(PI.hThread);
    CloseHandle(PI.hProcess);
  end;
end;

procedure DeleteOldBinaries(const BaseName: string);
var
  Search: TSearchRec;
  Prefix: string;
  Number: Integer;
begin
  // A lower slot may have been freed while a higher one was still in use.
  if FindFirst(BaseName + '*', faAnyFile, Search) <> 0 then
    Exit;
  try
    Prefix := ExtractFileName(BaseName);
    repeat
      if SameText(Search.Name, Prefix)
        or (TryStrToInt(Copy(Search.Name, Length(Prefix) + 1), Number) and (Number >= 2)
          and SameText(Search.Name, Prefix + IntToStr(Number))) then
        Winapi.Windows.DeleteFile(PChar(ExtractFilePath(BaseName) + Search.Name));
    until FindNext(Search) <> 0;
  finally
    System.SysUtils.FindClose(Search);
  end;
end;

procedure PrepareBinary(const FileName: string; Renamed: TStrings);
var
  Handle: THandle;
  BaseName, Deleted: string;
  Number: Integer;
begin
  if not MatchText(ExtractFileExt(FileName), ['.exe', '.dll', '.bpl']) then
    Exit;
  BaseName := FileName + '.deleted';
  DeleteOldBinaries(BaseName);
  Handle := CreateFile(PChar(FileName), GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE,
    nil, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0);
  if Handle <> INVALID_HANDLE_VALUE then begin
    CloseHandle(Handle);
    Exit;
  end;
  if GetLastError <> ERROR_SHARING_VIOLATION then
    Exit;
  // MoveFile never overwrites an occupied name. Retry only when the target is taken.
  Deleted := BaseName;
  Number := 1;
  while not MoveFile(PChar(FileName), PChar(Deleted)) do begin
    var Error := GetLastError;
    if (Error <> ERROR_ALREADY_EXISTS) and (Error <> ERROR_FILE_EXISTS)
        and (GetFileAttributes(PChar(Deleted)) = INVALID_FILE_ATTRIBUTES) then
      Exit;
    Inc(Number);
    Deleted := BaseName + IntToStr(Number);
  end;
  Renamed.Add(Deleted);
  if BuildVerbosity >= bvNormal then begin
    WriteLn('@> Renamed locked output to ', Deleted);
    Flush(Output);
  end;
end;

procedure FinishBinary(const Deleted: string);
var
  FileName: string;
  Error: DWORD;
begin
  FileName := ChangeFileExt(Deleted, '');
  if FileExists(FileName) then begin
    Winapi.Windows.DeleteFile(PChar(Deleted));
    Exit;
  end;

  // Restore each missing output independently. MoveFile never replaces a late build output.
  if MoveFile(PChar(Deleted), PChar(FileName)) then begin
    if BuildVerbosity >= bvNormal then
      WriteLn('@> Restored locked output to ', FileName);
  end else begin
    Error := GetLastError;
    WriteLn(ErrOutput, 'DelphiCompileHelper: Cannot restore "', Deleted, '" to "', FileName,
      '" (', Error, '): ', SysErrorMessage(Error));
  end;
end;

function RunBuildProcess(const Exe, Parameters, Directory: string; Environment: Pointer;
  const Binaries: TArray<string>): DWORD;
var
  Renamed: TStringList;
begin
  Renamed := TStringList.Create;
  try
    for var FileName in Binaries do
      PrepareBinary(FileName, Renamed);
    Result := RunProcess(Exe, Parameters, Directory, Environment, GetStdHandle(STD_OUTPUT_HANDLE), False);
  finally
    for var Deleted in Renamed do
      FinishBinary(Deleted);
    Renamed.Free;
  end;
end;

procedure BuildEnvironment(const D: TDelphi; Env: TStrings);
var
  ReadPipe, WritePipe: THandle;
  SA: TSecurityAttributes;
  SI: TStartupInfo;
  PI: TProcessInformation;
  Data: TMemoryStream;
  Buffer: array[0..4095] of Byte;
  ReadCount, Code: DWORD;
  Command, Script, Cmd: string;
  SystemDir: array[0..MAX_PATH] of Char;
begin
  Script := EnvironmentScript(D);
  if not FileExists(Script) then
    Fail('rsvars.bat not found: ' + Script, False);
  GetSystemDirectory(SystemDir, Length(SystemDir));
  Cmd := IncludeTrailingPathDelimiter(SystemDir) + 'cmd.exe';
  SA := Default(TSecurityAttributes);
  SA.nLength := SizeOf(SA);
  SA.bInheritHandle := True;
  if not CreatePipe(ReadPipe, WritePipe, @SA, 0) then
    RaiseLastOSError;
  try
    if not SetHandleInformation(ReadPipe, HANDLE_FLAG_INHERIT, 0) then
      RaiseLastOSError;
    SI            := Default(TStartupInfo);
    SI.cb         := SizeOf(SI);
    SI.dwFlags    := STARTF_USESTDHANDLES;
    SI.hStdInput  := GetStdHandle(STD_INPUT_HANDLE);
    SI.hStdOutput := WritePipe;
    SI.hStdError  := GetStdHandle(STD_ERROR_HANDLE);
    Command := QuoteArg(Cmd) + ' /d /u /v:off /s /c "call ' + QuoteArg(Script) + ' >nul && set"';
    UniqueString(Command);
    if not CreateProcess(PChar(Cmd), PChar(Command), nil, nil, True, CREATE_NO_WINDOW, nil, PChar(D.Root), SI, PI) then
      RaiseLastOSError;
    CloseHandle(WritePipe);
    WritePipe := 0;
    Data := TMemoryStream.Create;
    try
      while ReadFile(ReadPipe, Buffer, SizeOf(Buffer), ReadCount, nil) and (ReadCount > 0) do
        Data.WriteBuffer(Buffer, ReadCount);
      WaitForSingleObject(PI.hProcess, INFINITE);
      if not GetExitCodeProcess(PI.hProcess, Code) then
        RaiseLastOSError;
      if Code <> 0 then
        Fail('rsvars.bat failed (ExitCode ' + UIntToStr(Code) + ').', False);
      SetString(Command, PChar(Data.Memory), Data.Size div SizeOf(Char));
      Env.Text := Command;
    finally
      Data.Free;
      CloseHandle(PI.hThread);
      CloseHandle(PI.hProcess);
    end;
  finally
    CloseHandle(ReadPipe);
    if WritePipe <> 0 then
      CloseHandle(WritePipe);
  end;
end;

procedure SetEnvironmentValue(Env: TStrings; const Name, Value: string);
var
  Index: Integer;
begin
  Index := Env.IndexOfName(Name);
  if Index < 0 then
    Env.Add(Name + '=' + Value)
  else
    Env[Index] := Name + '=' + Value;
end;

function MSBuildUnescape(const Value: string): string;
var
  I, Code: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(Value) do begin
    if (Value[I] = '%') and (I + 2 <= Length(Value))
        and TryStrToInt('$' + Copy(Value, I + 1, 2), Code) then begin
      Result := Result + Char(Code);
      Inc(I, 3);
    end else begin
      Result := Result + Value[I];
      Inc(I);
    end;
  end;
end;

function TryMSBuildPropertyArgument(const Arg: string; out Payload: string): Boolean;
begin
  Result := True;
  if StartsText('/p:', Arg) or StartsText('-p:', Arg) then
    Payload := Copy(Arg, 4, MaxInt)
  else if StartsText('/property:', Arg) or StartsText('-property:', Arg) then
    Payload := Copy(Arg, 11, MaxInt)
  else begin
    Payload := '';
    Result := False;
  end;
end;

procedure ReadMSBuildProperties(Args, Properties: TStrings);
var
  Payload, Pair, Name, Value: string;
  Quoted: Boolean;

  procedure AddProperty;
  var
    Equal: Integer;
  begin
    Equal := Pos('=', Pair);
    if Equal > 1 then begin
      Name := Trim(Copy(Pair, 1, Equal - 1));
      Value := MSBuildUnescape(Unquote(Trim(Copy(Pair, Equal + 1))));
      SetEnvironmentValue(Properties, Name, Value);
    end;
    Pair := '';
  end;
begin
  for var Arg in Args do begin
    if not TryMSBuildPropertyArgument(Arg, Payload) then
      Continue;
    Pair := '';
    Quoted := False;
    for var C in Payload do
      if C = '"' then begin
        Quoted := not Quoted;
        Pair := Pair + C
      end else if CharInSet(C, [';', ',']) and not Quoted then
        AddProperty
      else
        Pair := Pair + C;
    AddProperty;
  end;
end;

function EnvironmentContext(const D: TDelphi; Properties: TStrings): TDelphi;
var
  Profile: string;
begin
  Result := D;
  if Properties.IndexOfName('BDSAppDataBaseDir') < 0 then
    Exit;
  Profile := Properties.Values['BDSAppDataBaseDir'];
  if MatchStr(Profile, ['', '.', '..']) or ContainsStr(Profile, '\') or ContainsStr(Profile, '/') or ContainsStr(Profile, ':') then
    Fail('BDSAppDataBaseDir must be a nonempty registry profile name.');
  Result.Key := ExtractFileDir(ExtractFileDir(D.Key)) + '\' + Profile + '\' + D.IDE;
  if SameText(Profile, 'BDS') then
    Result.Profile := ''
  else
    Result.Profile := Profile;
end;

function ConfigurationFile(Properties, Env: TStrings; const Name, DefaultFile, ProjectDir: string): string;
var
  Previous: string;
begin
  Result := DefaultFile;
  if Properties.IndexOfName(Name) >= 0 then
    Result := Properties.Values[Name];
  if Result = '' then
    Exit;
  for var Pass := 1 to 16 do begin
    Previous := Result;
    for var I := 0 to Env.Count - 1 do
      if Env.Names[I] <> '' then
        Result := ReplaceText(Result, '$(' + Env.Names[I] + ')', Env.ValueFromIndex[I]);
    if Previous = Result then
      Break;
  end;
  if ContainsStr(Result, '$(') then
    Fail('Unresolved MSBuild property in ' + Name + '.');
  if not TPath.IsPathRooted(Result) then
    Result := TPath.Combine(ProjectDir, Result);
  Result := ExpandFileName(Result);
end;

procedure PrepareIDEEnvironment(const D: TDelphi; Env: TStrings; const Platform: string=''; const Config: string='');
begin
  BuildEnvironment(D, Env);
  SetEnvironmentValue(Env, 'BDS', D.Root);
  if Platform <> '' then begin
    SetEnvironmentValue(Env, 'Platform', Platform);
    SetEnvironmentValue(Env, 'Config', Config);
    SetIDEBuildDirectories(D, Env);
  end;
  SetEnvironmentValue(Env, 'BDSBIN', ExcludeTrailingPathDelimiter(ExtractFilePath(D.App)));
  SetEnvironmentValue(Env, 'BDSAppDataBaseDir', IfThen(D.Profile = '', 'BDS', D.Profile));
  SetEnvironmentValue(Env, 'ProductVersion', D.IDE);
  ApplyRegistryEnvironment(D, Env);
  // Selected installation/profile determine these reserved IDE lookup properties.
  SetEnvironmentValue(Env, 'BDSAppDataBaseDir', IfThen(D.Profile = '', 'BDS', D.Profile));
  SetEnvironmentValue(Env, 'ProductVersion', D.IDE);
  if Platform <> '' then begin
    SetEnvironmentValue(Env, 'Platform', Platform);
    SetEnvironmentValue(Env, 'Config', Config);
  end;
end;

function EnvironmentBlock(Env: TStringList): string;
begin
  Env.Sort;
  Result := '';
  for var Entry in Env do
    if Pos('=', Entry) > 1 then
      Result := Result + Entry + #0;
  Result := Result + #0;
end;

procedure SyncEnvironmentExports(const D: TDelphi; Env, Properties: TStrings; ReportUnchanged: Boolean=False);
var
  Directory, SettingsFile, OptionsFile: string;
  SettingsChanged, OptionsChanged: Boolean;
begin
  Directory := IDEEnvironmentDirectory(D, Env);
  SettingsFile := ConfigurationFile(Properties, Env, 'EnvironmentSettings',
    TPath.Combine(Directory, 'environment.proj'), TPath.Combine(D.Root, 'bin'));
  OptionsFile := ConfigurationFile(Properties, Env, 'EnvOptions',
    TPath.Combine(Directory, 'EnvOptions.proj'), TPath.Combine(D.Root, 'bin'));
  if SameText(Properties.Values['ImportEnvOptions'], 'false') then
    OptionsFile := '';
  SyncIDEEnvironment(D, Env, SettingsFile, OptionsFile, SettingsChanged, OptionsChanged);
  if BuildVerbosity < bvNormal then
    Exit;
  if SettingsChanged then
    WriteLn('@> Updated ', SettingsFile);
  if OptionsChanged then
    WriteLn('@> Updated ', OptionsFile);
  if ReportUnchanged and not (SettingsChanged or OptionsChanged) then
    WriteLn('@> Delphi environment files are up to date in ', Directory);
end;

procedure SyncEnvironmentOnly(const D: TDelphi);
var
  Env, Properties: TStringList;
begin
  if D.Compiler < 220 then
    Fail('Synchronizing Delphi environment files requires Delphi XE or newer.');
  Env := TStringList.Create;
  Properties := TStringList.Create;
  try
    PrepareIDEEnvironment(D, Env);
    SyncEnvironmentExports(D, Env, Properties, True);
  finally
    Properties.Free;
    Env.Free;
  end;
end;

procedure PrepareMSBuildEnvironment(const D: TDelphi; Extra: TStrings; Env: TStringList; SyncFiles: Boolean);
var
  Properties: TStringList;
  BuildD: TDelphi;
begin
  Properties := TStringList.Create;
  try
    ReadMSBuildProperties(Extra, Properties);
    BuildD := EnvironmentContext(D, Properties);
    PrepareIDEEnvironment(BuildD, Env);
    // These are MSBuild lookup properties as well as environment properties.
    for var Name in ['APPDATA', 'BDSAppDataBaseDir', 'ProductVersion'] do
      if Properties.IndexOfName(Name) >= 0 then
        SetEnvironmentValue(Env, Name, Properties.Values[Name]);
    if SyncFiles then begin
      if (Properties.IndexOfName('BDS') >= 0) and not SameText(
          ExcludeTrailingPathDelimiter(Properties.Values['BDS']), ExcludeTrailingPathDelimiter(BuildD.Root)) then
        Fail('The BDS override selects a different installation. Select it with -Compile or use -NoSyncEnvFiles.');
      if (Properties.IndexOfName('ProductVersion') >= 0) and not SameText(
          Properties.Values['ProductVersion'], BuildD.IDE) then
        Fail('The ProductVersion override selects a different IDE cache. Select its Delphi version with -Compile or use -NoSyncEnvFiles.');
      SyncEnvironmentExports(BuildD, Env, Properties);
    end;
  finally
    Properties.Free;
  end;
end;

function ExecuteMSBuild(const D: TDelphi; const ProjectFile, Target, &Platform, Config, Directory: string; Env: TStringList; Extra: TStrings; const Binaries: TArray<string>): DWORD;
var
  Block, MSBuild, Parameters: string;
begin
  MSBuild := IncludeTrailingPathDelimiter(Env.Values['FrameworkDir']) + 'MSBuild.exe';
  if Target = 'DCHPackageOutput' then
    MSBuild := TPath.Combine(GetEnvironmentVariable('WINDIR'), 'Microsoft.NET\Framework\v4.0.30319\MSBuild.exe');
  if not FileExists(MSBuild) then
    Fail('MSBuild.exe not found: ' + MSBuild, False);
  Block := EnvironmentBlock(Env);
  Parameters := QuoteArg(ProjectFile) + ' /nologo /t:' + Target;
  if &Platform <> '' then
    Parameters := Parameters + ' ' + QuoteArg('/p:Platform=' + &Platform);
  if Config <> '' then
    Parameters := Parameters + ' ' + QuoteArg('/p:Config=' + Config);
  Parameters := Parameters + ' ' + QuoteArg('/p:BDSAppDataBaseDir=' + Env.Values['BDSAppDataBaseDir']);
  if D.x64 then
    Parameters := Parameters + ' ' + QuoteArg('/p:DCC_PreferredToolArchitecture=x64');
  for var E in Extra do
    Parameters := Parameters + ' ' + QuoteArg(E);
  if (BuildVerbosity >= bvNormal) and ((Target <> 'DCHPackageOutput') or (BuildVerbosity >= bvDetailed)) then begin
    WriteLn('@> ', MSBuild, ' ' + Parameters);
    Flush(Output);
  end;
  Result := RunBuildProcess(MSBuild, Parameters, Directory, PChar(Block), Binaries);
end;

function ProjectBinaries(const D: TDelphi; const ProjectFile, &Platform, Config: string; Extra: TStrings; Env: TStringList): TArray<string>;
  forward;

function Compile(const D: TDelphi; const ProjectFile, Mode, &Platform, Config: string; Extra: TStrings): DWORD;
var
  Env: TStringList;
  Target: string;
  Binaries: TArray<string>;
begin
  if D.Compiler < 185 then
    Fail('MSBuild is supported only from Delphi 2007 onwards.');
  Env := TStringList.Create;
  try
    PrepareMSBuildEnvironment(D, Extra, Env, SyncEnvironmentFiles);
    if Mode = 'build' then
      Target := 'Build'
    else if Mode = 'clean' then
      Target := 'Clean'
    else
      Target := 'Make';
    if Target <> 'Clean' then
      Binaries := ProjectBinaries(D, ProjectFile, &Platform, Config, Extra, Env);
    Result := ExecuteMSBuild(D, ProjectFile, Target, &Platform, Config, ExtractFilePath(ProjectFile), Env, Extra, Binaries);
  finally
    Env.Free;
  end;
end;

function RequiresIDEBuild(const D: TDelphi): Boolean;
const
  CompilerDisabled = 'This version of the product does not support command line compiling.';
var
  Edition, Compiler, LogFile: string;
  Security: TSecurityAttributes;
  Capture: THandle;
begin
  Edition := DelphiEdition(D);
  if SameText(Edition, 'Community') then
    Exit(True);
  if not SameText(Edition, 'Starter') then
    Exit(False);
  // From Rio onward, Starter is the internal Community Edition SKU.
  if D.Compiler >= 330 then
    Exit(True);

  Compiler := TPath.Combine(ExtractFileDir(D.App), 'dcc32.exe');
  if not FileExists(Compiler) then
    Exit(True);

  // Older Starter installations can differ. The diagnostic is more reliable than the exit code.
  try
    LogFile := TPath.GetTempFileName;
    try
      Security := Default(TSecurityAttributes);
      Security.nLength := SizeOf(Security);
      Security.bInheritHandle := True;
      Capture := CreateFile(PChar(LogFile), GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_DELETE,
        @Security, TRUNCATE_EXISTING, FILE_ATTRIBUTE_TEMPORARY, 0);
      if Capture = INVALID_HANDLE_VALUE then
        RaiseLastOSError;
      try
        RunProcess(Compiler, '-h', TPath.GetTempPath, nil, Capture, True, Capture, 3000);
      finally
        CloseHandle(Capture);
      end;
      Result := ContainsText(TFile.ReadAllText(LogFile), CompilerDisabled);
    finally
      System.SysUtils.DeleteFile(LogFile);
    end;
  except
    // An inconclusive probe leaves the regular MSBuild path available.
    Result := False;
  end;
end;

function IDEProfileArgument(const D: TDelphi): string;
begin
  Result := '';
  if D.Profile <> '' then
    Result := ' ' + QuoteArg('-r' + D.Profile);
end;

function CompileInIDE(const D: TDelphi; const ProjectFile, Mode: string): DWORD;
var
  LogFile, Parameters: string;
begin
  if D.Compiler < 185 then
    Fail('IDE builds of .dproj and .groupproj require Delphi 2007 or newer.');
  LogFile := TPath.GetTempFileName;
  try
    Parameters := IfThen(Mode = 'build', '-b', '-m') + IDEProfileArgument(D);
    Parameters := Parameters + ' ' + QuoteArg('-o' + LogFile) + ' ' + QuoteArg(ProjectFile);
    if BuildVerbosity >= bvNormal then begin
      WriteLn('@> ', D.App, ' ', Parameters);
      Flush(Output);
    end;
    Result := RunBuildProcess(D.App, Parameters, ExtractFileDir(ProjectFile), nil, ProjectBinaries(D, ProjectFile, '', '', nil, nil));
    if FileExists(LogFile) then
      Write(TFile.ReadAllText(LogFile));
  finally
    System.SysUtils.DeleteFile(LogFile);
  end;
end;

function CompileSource(const D: TDelphi; const SourceFile, Mode, Platform, Config: string; Extra: TStrings; KeepCFG: Boolean; out BplOutput: string): DWORD;
var
  Env, NativeArgs, Properties, Options: TStringList;
  CompilerName, Compiler, Payload, CfgFile, Parameters, Block, BinaryOutput: string;
begin
  if D.Compiler < 185 then
    Fail('Direct builds require Delphi 2007 or newer.');
  CompilerName := IfThen(SameText(Platform, 'Win64'), 'dcc64.exe', 'dcc32.exe');
  Compiler := TPath.Combine(ExtractFileDir(D.App), CompilerName);
  if not FileExists(Compiler) then
    Compiler := TPath.Combine(TPath.Combine(D.Root, 'bin'), CompilerName);
  if not FileExists(Compiler) then
    Fail('Compiler for ' + Platform + ' not found: ' + Compiler, False);

  Env := TStringList.Create;
  NativeArgs := TStringList.Create;
  Properties := TStringList.Create;
  Options := TStringList.Create;
  try
    if BuildVerbosity = bvQuiet then
      NativeArgs.Add('-Q');
    if BuildVerbosity <= bvMinimal then
      NativeArgs.Add('-H-');
    if BuildVerbosity = bvQuiet then
      NativeArgs.Add('-W-');
    for var Arg in Extra do
      if not TryMSBuildPropertyArgument(Arg, Payload) then
        NativeArgs.Add(Arg)
      else if Pos('=', Payload) <= 1 then
        Fail('Invalid output property for a direct build: ' + Arg);
    ReadMSBuildProperties(Extra, Properties);
    for var I := 0 to Properties.Count - 1 do
      if not MatchText(Properties.Names[I], ['DCC_ExeOutput', 'DCC_BplOutput', 'DCC_DcpOutput', 'DCC_DcuOutput']) then
        Fail('This MSBuild property requires a .dproj file: ' + Properties.Names[I]);

    PrepareIDEEnvironment(D, Env, Platform, Config);
    PrepareDirectOptions(D, SourceFile, Platform, Config, Mode, Env, NativeArgs, Properties, Options, BplOutput, BinaryOutput);
    CfgFile := TPath.Combine(TPath.GetTempPath, 'DelphiCompileHelper-' + TGUID.NewGuid.ToString + '.cfg');
    try
      Options.WriteBOM := D.Compiler >= 200;
      if Options.WriteBOM then
        Options.SaveToFile(CfgFile, TEncoding.UTF8)
      else
        Options.SaveToFile(CfgFile, TEncoding.Default);
      if KeepCFG then
        WriteLn('@> Keeping DCC config: ', CfgFile);
      Parameters := QuoteArg('@' + CfgFile) + ' ' + QuoteArg(SourceFile);
      Block := EnvironmentBlock(Env);
      if BuildVerbosity >= bvNormal then
        WriteLn('@> ', Compiler, ' ', Parameters);
      if (BuildVerbosity >= bvNormal) or KeepCFG then
        Flush(Output);
      Result := RunBuildProcess(Compiler, Parameters, ExtractFileDir(SourceFile), PChar(Block), [BinaryOutput]);
    finally
      if not KeepCFG then
        System.SysUtils.DeleteFile(CfgFile);
    end;
  finally
    Options.Free;
    Properties.Free;
    NativeArgs.Free;
    Env.Free;
  end;
end;

function NormalizeBuildResult(Code: DWORD): Integer;
begin
  if Code > HelperError then
    WriteLn(ErrOutput, 'DelphiCompileHelper: Build process failed (ExitCode ', Code, ').');
  if (Code >= HelperNoMatch) and (Code <= HelperLastReservedExitCode) then
    Exit(HelperError);
  Result := Integer(Code);
end;

function ResolveProjectFile(FileName: string): string;
begin
  Result := ExpandFileName(FileName);
  if MatchText(ExtractFileExt(Result), ['.dpr', '.dpk']) then begin
    RequireInputFile(Result);
    Result := ChangeFileExt(Result, '.dproj');
    if not InputFileExists(Result) then
      FailWithExit('No .dproj file with the same name found for ' + FileName + ': ' + Result, HelperInputNotFound);
  end else begin
    if not MatchText(ExtractFileExt(Result), ['.dproj', '.groupproj']) then
      Fail('Expected a Delphi project or project group file: ' + Result);
    RequireInputFile(Result);
  end;
end;

function WindowsPlatform(Value: string): string;
begin
  Result := Value;
  if MatchText(Value, ['x86', 'Win32']) then
    Result := 'Win32'
  else if MatchText(Value, ['x64', 'Win64']) then
    Result := 'Win64'
  else if Value <> '' then
    Fail('Package platform must be Win32/x86 or Win64/x64: ' + Value);
end;

function PackageTarget(const D: TDelphi): TPackageTarget;
begin
  Result.Name := D.Name;
  Result.Key := D.Key;
  Result.App := D.App;
  Result.Root := D.Root;
  Result.IDE := D.IDE;
  Result.Compiler := D.Compiler;
  Result.X64 := D.X64;
end;

function BuildPackageTargets(const D: TDelphi; Extra: TStrings): TPackageTargets;
var
  Context: TDelphi;
  Properties: TStringList;
begin
  Context := D;
  if Assigned(Extra) then begin
    Properties := TStringList.Create;
    try
      ReadMSBuildProperties(Extra, Properties);
      Context := EnvironmentContext(D, Properties);
    finally
      Properties.Free;
    end;
  end;
  Result := nil;
  for var Other in Delphis do
    if (Other.App <> '') and SameText(Other.Key, Context.Key) and SameText(Other.Root, Context.Root)
        and (CompareDelphiVersions(Other, Context) = 0) then begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := PackageTarget(Other);
    end;
  if Length(Result) = 0 then
    FailWithExit('No installed Delphi IDE matches the profile used for the build: ' + DelphiProfileName(Context),
      HelperIDENotFound);
end;

function SelectTargets(Versions, Profiles, Architecture: string): TPackageTargets;
var
  ProfileList: TArray<string>;
  ProfileFound, Selected: TArray<Boolean>;
  CandidateIndices: TArray<Integer>;
  UsesProfileList, FoundVersion, HasProfile, ProfileMatch, IsNewest, AnyVersion: Boolean;
  Version, IDEArchitecture: string;
  CandidateCount, Latest: Integer;
begin
  Result := nil;
  if Versions = '' then
    Versions := 'All';
  ProfileList := DelphiProfileList(Profiles);
  SetLength(ProfileFound, Length(ProfileList));
  SetLength(Selected, Length(Delphis));
  SetLength(CandidateIndices, Length(Delphis));
  UsesProfileList := False;
  for var Selector in Versions.Split([',']) do begin
    Version := Trim(Selector);
    if Version = '' then
      Fail('Empty Delphi version in -Versions.');
    IDEArchitecture := TakeIDEArchitecture(Version);
    IsNewest := SameText(Version, DefaultDelphiVersion);
    AnyVersion := IsNewest or SameText(Version, 'All');
    FoundVersion := False;
    CandidateCount := 0;
    Latest := -1;
    for var i := 0 to High(Delphis) do begin
      var D := Delphis[i];
      if (D.App = '') or ((Architecture <> '') and (D.X64 <> SameText(Architecture, 'Win64')))
                   or ((IDEArchitecture <> '') and (D.X64 <> SameText(IDEArchitecture, 'x64'))) then
        Continue;
      HasProfile := False;
      if not (AnyVersion or MatchesDelphiVersion(D, Version, HasProfile)) then
        Continue;
      FoundVersion := True;
      ProfileMatch := HasProfile;
      if not HasProfile then begin
        UsesProfileList := True;
        for var P := 0 to High(ProfileList) do
          if SameText(ProfileList[P], 'All') or SameText(ProfileList[P], DelphiProfileName(D)) then begin
            ProfileMatch := True;
            ProfileFound[P] := True;
          end;
      end;
      if ProfileMatch then begin
        CandidateIndices[CandidateCount] := i;
        Inc(CandidateCount);
        if (Latest < 0) or (CompareDelphiVersions(D, Delphis[Latest]) > 0) then
          Latest := i;
      end;
    end;
    if not FoundVersion then
      FailWithExit('Delphi version/architecture not installed: ' + Trim(Selector), HelperIDENotFound);
    if CandidateCount = 0 then
      FailWithExit('No registry profile matches the selected Delphi version: ' + Trim(Selector), HelperIDENotFound);
    for var i := 0 to CandidateCount - 1 do begin
      var Index := CandidateIndices[i];
      if not IsNewest or (CompareDelphiVersions(Delphis[Index], Delphis[Latest]) = 0) then
        Selected[Index] := True;
    end;
  end;
  if UsesProfileList then
    for var i := 0 to High(ProfileList) do
      if not ProfileFound[i] then
        FailWithExit('Registry profile not found for the selected versions/architecture: ' + ProfileList[i], HelperIDENotFound);
  for var i := 0 to High(Delphis) do
    if Selected[i] then begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := PackageTarget(Delphis[i]);
    end;
  if Length(Result) = 0 then
    FailWithExit('No Delphi installations match the package selection.', HelperIDENotFound);
end;

function SingleCompiler(const Targets: TPackageTargets; Versions: string): Integer;
begin
  Result := 0;
  if MatchText(Versions, ['', 'All']) then
    Exit;
  for var T in Targets do
    if Result = 0 then
      Result := T.Compiler
    else if Result <> T.Compiler then
      Exit(0);
end;

function XMLText(Value: string): string;
begin
  Result := StringReplace(Value, '%', '%25', [rfReplaceAll]);
  Result := StringReplace(Result, '$', '%24', [rfReplaceAll]);
  Result := StringReplace(Result, '@', '%40', [rfReplaceAll]);
  Result := StringReplace(Result, '&', '&amp;', [rfReplaceAll]);
  Result := StringReplace(Result, '<', '&lt;', [rfReplaceAll]);
  Result := StringReplace(Result, '"', '&quot;', [rfReplaceAll]);
end;

procedure CollectPackageSpecs(const D: TDelphi; const BplDir, Platform, MainName, FinalOutput: string; PackageProject: Boolean; Specs: TStrings);
begin
  if DirectoryExists(BplDir) then
    for var FileName in TDirectory.GetFiles(BplDir, '*.bpl') do begin
      var Info := ReadPackageInfo(FileName);
      if Info.DesignTime and (Info.Compiler = D.Compiler) and (Info.X64 = SameText(Platform, 'Win64'))
        and (not PackageProject or SameText(Info.PackageName, MainName) or SameText(FileName, FinalOutput))
        and (Specs.IndexOf(FileName) < 0)
      then
        Specs.Add(FileName);
    end;
end;

// Evaluate imports and inherited properties without running project targets.
procedure ReadProjectOutputs(const D: TDelphi; const ProjectFile, &Platform, Config: string; Extra, Values: TStrings; BinariesOnly: Boolean; Env: TStringList=nil);
var
  Probe, Properties, ProbeArgs, ProbeEnv: TStringList;
  TempDir, ProbeFile, ValuesFile, Item, Name: string;
  Equal: Integer;
  Code: DWORD;
begin
  Probe := TStringList.Create;
  Properties := TStringList.Create;
  ProbeArgs := TStringList.Create;
  ProbeEnv := nil;
  TempDir := TPath.Combine(TPath.GetTempPath, 'DelphiCompileHelper-' + TGUID.NewGuid.ToString);
  try
    ForceDirectories(TempDir);
    ProbeFile := TPath.Combine(TempDir, 'PackageOutput.proj');
    ValuesFile := TPath.Combine(TempDir, 'PackageOutput.txt');
    Properties.Add('Config');
    Properties.Add('Platform');
    Properties.Add('BDSAppDataBaseDir');
    Properties.Add('DCC_PreferredToolArchitecture');
    if Extra <> nil then
      for var Arg in Extra do begin
        if not TryMSBuildPropertyArgument(Arg, Item) then
          Continue;
        ProbeArgs.Add(Arg);
        for var Pair in Item.Split([';']) do begin
          Equal := Pos('=', Pair);
          if Equal <= 1 then
            Continue;
          Name := Copy(Pair, 1, Equal - 1);
          for var C in Name do
            if not CharInSet(C, ['A'..'Z', 'a'..'z', '0'..'9', '_']) then
              Fail('Unsupported MSBuild property name for output evaluation: ' + Name);
          if Properties.IndexOf(Name) < 0 then
            Properties.Add(Name);
        end;
      end;
    Probe.Add('<Project ToolsVersion="4.0" xmlns="http://schemas.microsoft.com/developer/msbuild/2003">');
    Probe.Add('<UsingTask TaskName="DCHReadOutput" TaskFactory="CodeTaskFactory" AssemblyFile="$(MSBuildToolsPath)\Microsoft.Build.Tasks.v4.0.dll">');
    Probe.Add('<ParameterGroup><ProjectFile ParameterType="System.String" Required="true"/><ResultFile ParameterType="System.String" Required="true"/>'
      + '<Properties ParameterType="Microsoft.Build.Framework.ITaskItem[]"/></ParameterGroup>');
    Probe.Add('<Task><Reference Include="Microsoft.Build"/><Reference Include="System.Xml"/><Using Namespace="System"/><Using Namespace="System.IO"/>'
      + '<Using Namespace="System.Collections.Generic"/><Using Namespace="Microsoft.Build.Evaluation"/><Code Type="Fragment" Language="cs"><![CDATA[');
    Probe.Add('var globals = new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase);');
    Probe.Add('foreach (var item in Properties) if (item.GetMetadata("Value") != "") globals[item.ItemSpec] = item.GetMetadata("Value");');
    Probe.Add('using (var projects = new ProjectCollection(globals)) {');
    Probe.Add('var project = projects.LoadProject(ProjectFile); var result = new List<string>();');
    if BinariesOnly then begin
      Probe.Add('var pending = new Queue<Project>(); pending.Enqueue(project);');
      Probe.Add('var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);');
      Probe.Add('while (pending.Count != 0) {');
      Probe.Add('  var p = pending.Dequeue(); if (!seen.Add(p.FullPath)) continue;');
      Probe.Add('  if (p.FullPath.EndsWith(".groupproj", StringComparison.OrdinalIgnoreCase)) {');
      Probe.Add('    foreach (var item in p.GetItems("Projects")) {');
      Probe.Add('      var file = item.GetMetadataValue("FullPath");');
      Probe.Add('      if ((file.EndsWith(".dproj", StringComparison.OrdinalIgnoreCase) || file.EndsWith(".groupproj", StringComparison.OrdinalIgnoreCase)) && File.Exists(file))');
      Probe.Add('        pending.Enqueue(projects.LoadProject(file));');
      Probe.Add('    }');
      Probe.Add('    continue;');
      Probe.Add('  }');
      Probe.Add('  var output = p.GetPropertyValue("FinalOutput");');
      Probe.Add('  if (output.Length == 0) continue;');
      Probe.Add('  var main = p.GetPropertyValue("MainSource");');
      Probe.Add('  result.Add(Path.GetFullPath(Path.Combine(p.DirectoryPath, output)));');
      Probe.Add('  result.Add(main.Length == 0 ? "" : Path.GetFullPath(Path.Combine(p.DirectoryPath, main)));');
      Probe.Add('}');
    end else
      Probe.Add('foreach (var name in new [] { "AppType", "FinalOutput", "DCC_BplOutput", "DCC_ExeOutput", "Platform", "MainSource" }) result.Add(name + "=" + project.GetPropertyValue(name));');
    Probe.Add('File.WriteAllLines(ResultFile, result.ToArray(), new System.Text.UTF8Encoding(true)); }');
    Probe.Add(']]></Code></Task></UsingTask><ItemGroup>');
    for Name in Properties do
      Probe.Add('<DCHProperty Include="' + Name + '"><Value>$(' + Name + ')</Value></DCHProperty>');
    Probe.Add('</ItemGroup><Target Name="DCHPackageOutput"><DCHReadOutput ProjectFile="'
      + XMLText(ProjectFile) + '" ResultFile="' + XMLText(ValuesFile) + '" Properties="@(DCHProperty)"/></Target></Project>');
    Probe.SaveToFile(ProbeFile, TEncoding.UTF8);
    ProbeArgs.Add('/verbosity:quiet');
    if BinariesOnly then
      ProbeArgs.Add('/noconsolelogger');
    // A normal MSBuild invocation already has the selected Delphi environment.
    if Env = nil then begin
      if D.Compiler < 185 then
        Fail('MSBuild is supported only from Delphi 2007 onwards.');
      ProbeEnv := TStringList.Create;
      PrepareMSBuildEnvironment(D, ProbeArgs, ProbeEnv, False);
      Env := ProbeEnv;
    end;
    Code := ExecuteMSBuild(D, ProbeFile, 'DCHPackageOutput', &Platform, Config, ExtractFilePath(ProjectFile),
      Env, ProbeArgs, nil);
    if Code <> 0 then
      Fail('MSBuild output evaluation failed for ' + ProjectFile + ' (ExitCode ' + UIntToStr(Code) + ').', False);
    Values.LoadFromFile(ValuesFile, TEncoding.UTF8);
  finally
    if DirectoryExists(TempDir) and SameText(ExtractFileDir(TempDir), ExcludeTrailingPathDelimiter(TPath.GetTempPath))
      and StartsText('DelphiCompileHelper-', ExtractFileName(TempDir))
    then
      TDirectory.Delete(TempDir, True);
    ProbeEnv.Free;
    ProbeArgs.Free;
    Properties.Free;
    Probe.Free;
  end;
end;

function ProjectBinaries(const D: TDelphi; const ProjectFile, &Platform, Config: string; Extra: TStrings; Env: TStringList): TArray<string>;
var
  Values, Files: TStringList;
  OutputFile, SourceFile, Name: string;
begin
  Result := nil;
  Values := TStringList.Create;
  Files := TStringList.Create;
  try
    try
      ReadProjectOutputs(D, ProjectFile, &Platform, Config, Extra, Values, True, Env);
      for var I := 0 to Values.Count div 2 - 1 do begin
        OutputFile := Values[I * 2];
        SourceFile := Values[I * 2 + 1];
        // The compiler can add a suffix such as {$LIBSUFFIX AUTO} missing from FinalOutput.
        if (SourceFile <> '') and SameText(ChangeFileExt(ExtractFileName(OutputFile), ''), ChangeFileExt(ExtractFileName(SourceFile), '')) and MatchText(ExtractFileExt(OutputFile), ['.bpl', '.dll']) then begin
          Name := SourceBinaryName(D, SourceFile, ExtractFileExt(OutputFile));
          if Name <> '' then
            OutputFile := TPath.Combine(ExtractFilePath(OutputFile), Name);
        end;
        if Files.IndexOf(OutputFile) < 0 then
          Files.Add(OutputFile);
      end;
      Result := Files.ToStringArray;
    except
      // An optional lookup must never prevent the actual builder from running.
      on E: Exception do
        if BuildVerbosity >= bvDetailed then
          WriteLn('@> Cannot determine build outputs: ', E.Message);
    end;
  finally
    Files.Free;
    Values.Free;
  end;
end;

procedure ProjectPackageSpecs(const D: TDelphi; ProjectFile, &Platform, Config: string; Extra, Specs: TStrings; FolderPackages: Boolean=True);
var
  Values: TStringList;
  BplDir, EffectivePlatform, MainName, FinalOutput: string;
  PackageProject: Boolean;
begin
  Values := TStringList.Create;
  try
    ReadProjectOutputs(D, ProjectFile, &Platform, Config, Extra, Values, False);
    PackageProject := SameText(Values.Values['AppType'], 'Package');
    if not PackageProject and not FolderPackages then
      Fail('Automatic registration requires a Package project. Use standalone -Register to select output-directory packages.');
    EffectivePlatform := WindowsPlatform(Values.Values['Platform']);
    MainName := ChangeFileExt(ExtractFileName(StringReplace(Values.Values['MainSource'], '/', '\', [rfReplaceAll])), '');
    FinalOutput := Values.Values['FinalOutput'];
    if (FinalOutput <> '') and not TPath.IsPathRooted(FinalOutput) then
      FinalOutput := TPath.Combine(ExtractFilePath(ProjectFile), FinalOutput);
    if FinalOutput <> '' then
      FinalOutput := ExpandFileName(FinalOutput);
    BplDir := Values.Values['DCC_BplOutput'];
    if BplDir = '' then
      BplDir := Values.Values['DCC_ExeOutput'];
    if BplDir = '' then
      BplDir := '.';
    if not TPath.IsPathRooted(BplDir) then
      BplDir := TPath.Combine(ExtractFilePath(ProjectFile), BplDir);
    BplDir := ExpandFileName(BplDir);
    CollectPackageSpecs(D, BplDir, EffectivePlatform, MainName, FinalOutput, PackageProject, Specs);
  finally
    Values.Free;
  end;
end;

procedure ResolvePackageInputs(Inputs, Specs: TStrings; const Targets: TPackageTargets; &Platform, Config: string; NameOnly: Boolean);
var
  Seen, Configs, Platforms, Empty, ProjectSpecs: TStringList;
  ProjectFile, ActiveConfig, ActivePlatform, ProjectVersion, SelectedConfig, Key: string;
begin
  Seen := TStringList.Create;
  Configs := TStringList.Create;
  Platforms := TStringList.Create;
  Empty := TStringList.Create;
  ProjectSpecs := TStringList.Create;
  try
    for var Input in Inputs do begin
      if not MatchText(ExtractFileExt(Input), ['.dproj', '.dpr', '.dpk']) then begin
        Specs.Add(Input);
        Continue;
      end;
      ProjectFile := ResolveProjectFile(Input);
      Configs.Clear;
      Platforms.Clear;
      ReadProject(ProjectFile, Configs, Platforms, ActiveConfig, ActivePlatform, ProjectVersion);
      SelectedConfig := Config;
      if SelectedConfig = '' then
        SelectedConfig := ActiveConfig;
      if (Configs.IndexOf(SelectedConfig) < 0) and not SameText(SelectedConfig, ActiveConfig) then
        Fail('Configuration not found: ' + SelectedConfig);
      Seen.Clear;
      ProjectSpecs.Clear;
      for var Target in Targets do
        for var D in Delphis do
          if SameText(D.Name, Target.Name) then
            for var P in Platforms do begin
              if not MatchText(P, ['Win32', 'Win64']) or (Target.X64 <> SameText(P, 'Win64')) then
                Continue;
              if (&Platform <> '') and not SameText(P, &Platform) then
                Continue;
              // Evaluate once for each selected installation/profile and target platform.
              Key := ProjectFile + '|' + D.Key + '|' + P;
              if Seen.IndexOf(Key) >= 0 then
                Continue;
              Seen.Add(Key);
              ProjectPackageSpecs(D, ProjectFile, P, SelectedConfig, Empty, ProjectSpecs);
            end;
      if ProjectSpecs.Count = 0 then
        FailWithExit('No compatible design-time BPLs for the project in its selected output directory: ' + ProjectFile, HelperNoMatch);
      for var FileName in ProjectSpecs do
        if Specs.IndexOf(FileName) < 0 then
          Specs.Add(FileName);
    end;
    if NameOnly then
      for var i := 0 to Specs.Count - 1 do
        Specs[i] := ExtractFileName(Specs[i]);
  finally
    ProjectSpecs.Free;
    Empty.Free;
    Platforms.Free;
    Configs.Free;
    Seen.Free;
  end;
end;

{$ENDREGION}
{$REGION 'Output'}

procedure Help;
begin
  WriteLn('DelphiCompileHelper ', HelperVersion);
  WriteLn;
  WriteLn('Helper version:  -Version (when used alone)');
  WriteLn('File versions:   -GetVersion <file> [selection]');
  WriteLn('                 -SetVersion <version> [product version] <file> [selection]');
  WriteLn('                 -SetVersion -Date <file> [selection] (yyyy.mm.dd.build)');
  WriteLn('                 -IncVersion [mask [product mask]] <file> [selection] (default mask 0.1.0.0)');
  WriteLn('                 Select -File, -Product or -Both. -File and -Product can be combined.');
  WriteLn('                 Aliases: -FileVersion, -ProductVersion. Two values select file, then product.');
  WriteLn('                 Date templates accept build (b) or count (c) as the last component.');
  WriteLn('                 Read EXE/DLL/BPL, RC, RES/DRES, DPROJ and project sources.');
  WriteLn('                 Edit project sources/resources. If both versions match, edit both by default.');
  WriteLn('Delphi catalog:  -List [-CSV [separator]] | -DetailList | -FullList');
  WriteLn('                 All three accept -Profile or -Profiles [BDS,Test|All]. Omit the switch for all profiles.');
  WriteLn('                 -Profile alone or -Profile "" selects BDS. Each IDE variant appears once.');
  WriteLn('                 -List -CSV prints one line, separated by commas. Use -CSV " " for spaces.');
  WriteLn('IDE check:       -IsInstalled [DelphiVersion] [-Profile <name>] (default: Newest in BDS)');
  WriteLn('                 Silent check. Exit 0 = available, 4 = unavailable. Examples: 13, Newest:x64, 13-Test.');
  WriteLn('ProjectInfos:    -Configs | -Platforms | -ActiveConfig <projekt.dproj>');
  WriteLn('Start IDE:       -StartIDE [-Profile <name>] [DelphiVersion] [IDE arguments ...]');
  WriteLn('                 A version may also follow -Version or -Versions. Default: Newest in the selected profile.');
  WriteLn('BuildProject:    -Compile [DelphiVersion] [-Platform|-P <Platform>] [-Config|-C <Config>] <project.dproj|group.groupproj> [...]');
  WriteLn('                 Select a version directly or with -Version/-Versions, and a profile with -Profile/-Profiles.');
  WriteLn('                 Build defaults: Newest in BDS. A selector such as 13-Test includes its own profile.');
  WriteLn('                         -Make | -Compile | -Build | -Clean (Compile=Make)');
  WriteLn('                         ... = further MSBuild or, for direct builds, DCC arguments');
  WriteLn('                         -PARAM=VALUE can be separated by a space, =, or :.');
  WriteLn('Build output:    -Quiet | -Minimal | -Detailed | -Diagnostic (before the project)');
  WriteLn('                 -Quiet suppresses compiler hints and warnings. -Minimal suppresses hints.');
  WriteLn('                 -Detailed and -Diagnostic print the helper version.');
  WriteLn;
  WriteLn('A matching .dproj takes precedence over .dpr/.dpk files in the same directory.');
  WriteLn('Direct .dpr/.dpk builds use DCC for Win32/Win64, defaulting to Win32 and Release.');
  WriteLn('Use an installed Delphi version or Newest for direct builds.');
  WriteLn('Use -KeepCFG before the project to keep the generated DCC configuration file.');
  WriteLn('Direct outputs default to Build\<Platform>_<Config> for DCUs and Build\<Platform> for binaries.');
  WriteLn('Example: -Build 13 -P Win64 -C Debug "MyProject.dpr" "-E.\Other Output"');
  WriteLn('For group builds, -P/-C override the group defaults.');
  WriteLn('On a sharing violation, locked EXE/DLL/BPL outputs move to <file>.deleted, .deleted2, .deleted3, etc.');
  WriteLn('If the build leaves the output missing, the helper restores the original filename.');
  WriteLn('Build + register requires an individual package project.');
  WriteLn('Community Edition and Starter without a command-line compiler use bds.exe automatically.');
  WriteLn('Use -IDE before the project to request this build path explicitly.');
  WriteLn('IDE builds use the stored IDE settings. -P, -C, -Clean and extra MSBuild arguments require MSBuild.');
  WriteLn('After an IDE build, use a separate -Register command with the built BPL.');
  WriteLn('Example: -Build 13 -IDE "MyProject.dproj"');
  WriteLn('DelphiVersion: 13.x, 13.x-profile, 13.x:x64, 13.x-profile:x64, Newest, Project');
  WriteLn('Project: nearest installed Delphi for ProjectVersion; newer Delphi wins ties.');
  WriteLn('Before compilation (Delphi XE+): synchronize environment.proj and EnvOptions.proj from available registry settings.');
  WriteLn('Disable with -NoSyncEnvFiles or -SyncEnvFiles=false before the project; missing registry values preserve XML fallbacks.');
  WriteLn('EnvFiles:        -SyncEnvFiles [DelphiVersion] [-Profile <name>] (Delphi XE+, no project or MSBuild).');
  WriteLn('                 Default: Newest in the selected profile.');
  WriteLn('Detail-/FullList: tab-separated catalog. Available is true when the IDE is selectable.');
  WriteLn;
  WriteLn('Form syntax:     -CheckDFM <file.dfm|file.fmx|unit.pas>');
  WriteLn('Form formatting: -FormatDFM <file.dfm|file.fmx|unit.pas> (text or binary forms to Delphi-formatted text).');
  WriteLn('Form input encoding is detected automatically. -Encoding ANSI|UTF8 can override text without BOM.');
  WriteLn;
  WriteLn('Packages: -Register [versions] [-Profiles BDS,Test] [-IDEPackage] [-Force] [-DryRun] <BPLs, patterns, or projects>');
  WriteLn('          -IDEPackage registers in Known IDE Packages. Default: Known Packages.');
  WriteLn('          -Force replaces an old file path in the requested key. Another key is a conflict.');
  WriteLn('Query:    -IsRegistered | -IsEnabled [versions] [-Profiles BDS,Test|All] <BPL names, paths, patterns, or projects>');
  WriteLn('Change:   -Unregister | -Enable | -Disable [versions] [-Profiles BDS,Test] [-DryRun] <BPL names, patterns, or projects>');
  WriteLn('Package version lists can also be supplied with -Version or -Versions.');
  WriteLn('Build + register: -Compile [version] [-Profile <name>] -Register [-IDEPackage] [-Force] [-DryRun] <project> [MSBuild arguments]');
  WriteLn('After a build, registration uses its Delphi version/profile and the BPL architecture.');
  WriteLn('Standalone -Register defaults to compatible IDEs for each BPL. Other package commands default to Newest.');
  WriteLn('Bare selectors use BDS by default. Use 13-Test, -Profile Test, or -Profiles All to select profiles.');
  WriteLn('For queries, full paths validate the BPL and bare names search the registry.');
  WriteLn('The Type column identifies User and IDE packages.');
  WriteLn('-IsRegistered also matches disabled packages. -IsEnabled requires an enabled registration.');
  WriteLn('-Enable and -Disable preserve the registration. -Register clears matching disabled entries.');
  WriteLn('Package changes take effect on the next IDE start. -DryRun previews registry changes.');
  WriteLn('Exit codes: 0 = success, 1 = error, 2 = one or more matches missing,');
  WriteLn('            3 = input file missing, 4 = Delphi version or profile unavailable.');
  WriteLn('Build process exit codes 2-5 are mapped to 1. Code 5 is reserved.');
  WriteLn('All other build process exit codes are passed through.');
end;

procedure PrintRow(const D: TDelphi; Name, Mode: string);
begin
  if Mode = 'list' then begin
    if D.App <> '' then
      WriteLn(Name);
    Exit;
  end;
  Write(D.Compiler, #9, D.IDE, #9, Name, #9, D.Marketing, #9, D.Key, #9, IfThen(D.App <> '', 'true', 'false'));
  if Mode = 'fulllist' then begin
    Write(#9, D.App, #9);
    if D.Framework <> '' then
      Write(IncludeTrailingPathDelimiter(D.Framework));
    Write(#9, D.MSBuild);
  end;
  WriteLn;
end;

procedure PrintList(const Mode, Profiles, CSVSeparator: string);
var
  Filter: TArray<string>;
  AllProfiles, WroteCSV: Boolean;
begin
  Filter := DelphiProfileList(IfThen(Profiles = '', 'All', Profiles));
  AllProfiles := MatchText('All', Filter);
  WroteCSV := False;
  if Mode <> 'list' then begin
    Write('CompilerVersion', #9, 'IDEVersion', #9, 'DelphiVersion', #9, 'MarketingName', #9, 'RegistryPath', #9, 'Available');
    if Mode = 'fulllist' then
      Write(#9, 'BDSExe', #9, 'FrameworkDir', #9, 'MSBuildExe');
    WriteLn;
  end;
  for var D in Delphis do begin
    if not AllProfiles and not MatchText(DelphiProfileName(D), Filter) then
      Continue;
    if CSVSeparator = '' then
      PrintRow(D, D.Name, Mode)
    else if D.App <> '' then begin
      if WroteCSV then
        Write(CSVSeparator);
      if ContainsStr(D.Name, CSVSeparator) or ContainsStr(D.Name, '"') then
        Write(D.Name.QuotedString('"'))
      else
        Write(D.Name);
      WroteCSV := True;
    end;
  end;
  if WroteCSV then
    WriteLn;
end;

{$ENDREGION}
{$REGION 'Input'}

procedure GetArguments(Args: TStrings);
var
  Values: PWideArgs;
  Count: Integer;
begin
  Values := PWideArgs(CommandLineToArgvW(GetCommandLineW, Count));
  if Values = nil then
    RaiseLastOSError;
  try
    for var i := 1 to Count - 1 do
      Args.Add(Values^[i]);
  finally
    LocalFree(HLOCAL(Values));
  end;
end;

procedure SplitOption(const Argument: string; out Name, Value: string);
var
  Separator: Integer;
begin
  Name := Copy(Argument, 2, MaxInt);
  Value := '';
  Separator := 1;
  while (Separator <= Length(Name)) and not CharInSet(Name[Separator], ['=', ':']) do
    Inc(Separator);
  if Separator <= Length(Name) then begin
    Value := Copy(Name, Separator + 1, MaxInt);
    SetLength(Name, Separator - 1);
  end;
  Name := LowerCase(Name);
end;

function OptionValue(Args: TStrings; var Index: Integer; Value: string): string;
begin
  if Value = '' then begin
    Inc(Index);
    if Index >= Args.Count then
      Fail('Wert fuer ' + Args[Index - 1] + ' fehlt.');
    Value := Args[Index];
    if (Value <> '') and CharInSet(Value[1], ['=', ':']) then
      Delete(Value, 1, 1);
    if Value = '' then begin
      Inc(Index);
      if Index < Args.Count then
        Value := Args[Index];
    end;
  end;
  if (Value = '') or StartsStr('-', Value) then
    Fail('Option value missing.');
  Result := Value;
end;

function ListOptionValue(Args: TStrings; var Index: Integer; Value: string; const DefaultValue: string): string;
begin
  // Leave the next switch for the parser and preserve literal separators such as " ".
  if (Value = '') and (Index + 1 < Args.Count) and not StartsStr('-', Args[Index + 1]) then begin
    Inc(Index);
    Value := Args[Index];
  end;
  Result := IfThen(Value = '', DefaultValue, Value);
end;

function OptionalCommandVersion(Args: TStrings; var Index: Integer; Value: string): string;
begin
  if (Value <> '') or ((Index + 1 < Args.Count) and (IsDelphiVersionList(Args[Index + 1])
      or StartsStr('=', Args[Index + 1]) or StartsStr(':', Args[Index + 1]))) then
    Exit(OptionValue(Args, Index, Value));
  Result := '';
end;

function OptionalIDECommandVersion(Args: TStrings; var Index: Integer; Value: string; AllowBoolean: Boolean = False): string;
var
  Name, Next, NextValue: string;
begin
  if (Value = '') and (Index + 1 < Args.Count) then begin
    Next := Args[Index + 1];
    if StartsStr('-', Next) then begin
      SplitOption(Next, Name, NextValue);
      if MatchStr(Name, ['version', 'versions']) then begin
        Inc(Index);
        Exit(OptionValue(Args, Index, NextValue));
      end;
    end;
    if AllowBoolean and MatchText(Next, SyncEnvironmentValues) then
      Exit(OptionValue(Args, Index, Value));
  end;
  Result := OptionalCommandVersion(Args, Index, Value);
end;

procedure StartIDE(Args: TStrings; Version: string);
var
  Index, DelphiIndex: Integer;
  Command, Name, Value, Profiles: string;
  Startup: TStartupInfo;
  ProcessInfo: TProcessInformation;
begin
  Index := 0;
  if (Version = '') and (Args.Count > 1) and StartsStr('-', Args[1]) then begin
    SplitOption(Args[1], Name, Value);
    if MatchStr(Name, ['profile', 'profiles']) then begin
      Inc(Index);
      Profiles := OptionValue(Args, Index, Value);
    end;
  end;
  Version := OptionalIDECommandVersion(Args, Index, Version);
  if Version = '' then
    Version := DefaultDelphiVersion;

  LoadDelphis;
  DelphiIndex := FindDelphi(Version, Profiles);
  if DelphiIndex < 0 then
    FailWithExit('Delphi installation not found: ' + Version + IfThen(Profiles <> '', ' (profiles: ' + Profiles + ')'), HelperIDENotFound);
  var D := Delphis[DelphiIndex];
  Command := QuoteArg(D.App) + IDEProfileArgument(D);
  for var I := Index + 1 to Args.Count - 1 do
    Command := Command + ' ' + QuoteArg(Args[I]);
  UniqueString(Command);

  Startup := Default(TStartupInfo);
  Startup.cb := SizeOf(Startup);
  if not CreateProcess(PChar(D.App), PChar(Command), nil, nil, False, 0, nil, nil, Startup, ProcessInfo) then
    RaiseLastOSError;
  CloseHandle(ProcessInfo.hThread);
  CloseHandle(ProcessInfo.hProcess);
end;

function Main: Integer;
var
  Args, Extra, Configs, Platforms, Inputs, Specs, Files: TStringList;
  Mode, Option, Value, Version, &Platform, Config, ProjectFile, ActiveConfig, ActivePlatform, ProjectVersion: string;
  Versions, Profiles, CSVSeparator, DFMEncoding, BplOutput: string;
  i, Index, Override: Integer;
  AfterRegister, DryRun, EnvironmentSwitch, BuildMode, GroupProject, IDEBuild, DirectSource, KeepCFG: Boolean;
  ForceRegistration: Boolean;
  RegistryKind: TPackageRegistryKind;
  BuildDelphi: TDelphi;
  Targets: TPackageTargets;
begin
  Result := HelperSuccess;
  Args := TStringList.Create;
  Extra := TStringList.Create;
  Configs := TStringList.Create;
  Platforms := TStringList.Create;
  Inputs := TStringList.Create;
  Specs := TStringList.Create;
  Files := TStringList.Create;
  try
    GetArguments(Args);
    if (Args.Count = 1) and SameText(Args[0], '-Version') then begin
      WriteLn(HelperVersion);
      Exit;
    end;
    if (Args.Count > 0) and MatchText(Args[0], ['-GetVersion', '-SetVersion', '-IncVersion']) then begin
      ProcessVersionCommand(Args);
      Exit;
    end;
    if (Args.Count = 0) or ((Args.Count = 1) and MatchText(Args[0], ['-?', '-Help'])) then begin
      Help;
      Exit;
    end;
    if StartsStr('-', Args[0]) then begin
      SplitOption(Args[0], Option, Value);
      if Option = 'startide' then begin
        StartIDE(Args, Value);
        Exit;
      end;
    end;
    Mode := '';
    AfterRegister := False;
    DryRun := False;
    EnvironmentSwitch := False;
    IDEBuild := False;
    KeepCFG := False;
    RegistryKind := prUser;
    ForceRegistration := False;
    SyncEnvironmentFiles := True;
    i := 0;
    while i < Args.Count do begin
      if MatchStr(Mode, ['make', 'compile', 'build', 'clean']) and (ProjectFile <> '') then begin
        Extra.Add(Args[i]);
        Inc(i);
        Continue;
      end;
      Option := Args[i];
      if StartsStr('-', Option) then begin
        SplitOption(Args[i], Option, Value);
        if MatchStr(Option, ['make', 'compile', 'build', 'clean', 'configs', 'platforms', 'activeconfig', 'checkdfm', 'formatdfm', 'isinstalled'])
          or MatchStr(Option, ListCommands) or MatchStr(Option, PackageRegistryCommands)
        then begin
          if (Mode = 'register') and MatchStr(Option, ['make', 'compile', 'build']) then begin
            if Versions <> '' then
              Fail('Select the Delphi version with the build command.');
            Mode := '';
            AfterRegister := True;
          end;
          if Mode <> '' then
            Fail('Only one command per call is permitted.');
          Mode := Option;
          if MatchStr(Mode, ['make', 'compile', 'build', 'clean', 'isinstalled']) then
            Version := OptionalCommandVersion(Args, i, Value)
          else if MatchStr(Mode, PackageRegistryCommands) then begin
            Value := OptionalCommandVersion(Args, i, Value);
            if Value <> '' then
              Versions := Value;
          end else if Value <> '' then begin
            if MatchStr(Mode, ['checkdfm', 'formatdfm']) then
              Inputs.Add(Value)
            else
              Fail('This command has no option value: ' + Option);
          end;
        end else if Option = 'register' then begin
          if Mode = '' then
            Mode := 'register'
          else if MatchStr(Mode, ['make', 'compile', 'build']) then
            AfterRegister := True
          else
            Fail('-Register can only be combined with -Make/-Compile/-Build.');
          Value := OptionalCommandVersion(Args, i, Value);
          if Value <> '' then begin
            if AfterRegister then
              Fail('Select the Delphi version with the build command.');
            Versions := Value;
          end;
        end else if MatchStr(Option, ['version', 'versions']) then
          Versions := OptionValue(Args, i, Value)
        else if MatchStr(Option, ['profiles', 'profile']) then begin
          if MatchStr(Mode, ListCommands) then
            Profiles := ListOptionValue(Args, i, Value, 'BDS')
          else
            Profiles := OptionValue(Args, i, Value);
        end else if Option = 'csv' then
          CSVSeparator := ListOptionValue(Args, i, Value, ',')
        else if MatchStr(Option, ['platform', 'p']) then
          &Platform := OptionValue(Args, i, Value)
        else if MatchStr(Option, ['config', 'c']) then
          Config := OptionValue(Args, i, Value)
        else if Option = 'encoding' then
          DFMEncoding := OptionValue(Args, i, Value)
        else if MatchStr(Option, ['quiet', 'minimal', 'detailed', 'diagnostic']) then begin
          if Value <> '' then
            Fail('The build verbosity switch takes no value: ' + Args[i]);
          BuildVerbosity := TBuildVerbosity(IndexStr(Option, BuildVerbosityNames));
        end else if Option = 'ide' then begin
          if Value <> '' then
            Fail('-IDE has no value.');
          IDEBuild := True;
        end else if Option = 'keepcfg' then begin
          if Value <> '' then
            Fail('-KeepCFG has no value.');
          KeepCFG := True;
        end else if Option = 'nosyncenvfiles' then begin
          if Value <> '' then
            Fail('-NoSyncEnvFiles has no value.');
          SyncEnvironmentFiles := False;
          EnvironmentSwitch := True;
        end else if Option = 'syncenvfiles' then begin
          Value := OptionalIDECommandVersion(Args, i, Value, True);
          if MatchText(Value, SyncEnvironmentValues) then begin
            SyncEnvironmentFiles := MatchText(Value, ['true', '1']);
            EnvironmentSwitch := True;
          end else begin
            if Mode <> '' then
              Fail('Only one command per call is permitted.');
            Mode := Option;
            Version := Value;
          end;
        end else if MatchStr(Option, ['idepackage', 'force']) then begin
          if Value <> '' then
            Fail('The registration switch takes no value: ' + Args[i]);
          if Option = 'idepackage' then
            RegistryKind := prIDE
          else
            ForceRegistration := True;
        end else if Option = 'dryrun' then begin
          if Value <> '' then
            Fail('-DryRun has no value.');
          DryRun := True;
        end else
          Extra.Add(Args[i]);
      end else if MatchStr(Mode, StandaloneIDECommands) and (Version = '') and IsDelphiVersionList(Option) then
        Version := Option
      else if MatchStr(Mode, ['make', 'compile', 'build', 'clean']) and (ProjectFile = '') and MatchText(ExtractFileExt(Option), ['.dproj', '.dpr', '.dpk', '.groupproj']) then
        ProjectFile := ExpandFileName(Option)
      else
        Inputs.Add(Option);
      Inc(i);
    end;
    if Mode = '' then
      Fail('Command missing. Help: -Help');
    BuildMode := MatchStr(Mode, ['make', 'compile', 'build', 'clean']);
    var ListMode := MatchStr(Mode, ListCommands);
    if (CSVSeparator <> '') and (Mode <> 'list') then
      Fail('-CSV requires -List.');
    var StandaloneIDE := MatchStr(Mode, StandaloneIDECommands);
    if BuildMode or StandaloneIDE then begin
      if (Version <> '') and (Versions <> '') then
        Fail('Specify the Delphi version only once.');
      if Version = '' then
        Version := IfThen(Versions <> '', Versions, DefaultDelphiVersion);
      Versions := '';
    end;
    if BuildMode and ContainsStr(Version, ',') then
      Fail('Specify one Delphi version for a build.');
    if (BuildVerbosity <> bvNormal) and not BuildMode then
      Fail('Build verbosity requires -Build, -Compile, -Make, or -Clean.');
    if IDEBuild and (not BuildMode or (Mode = 'clean')) then
      Fail('-IDE requires -Build, -Compile, or -Make.');
    if EnvironmentSwitch and not BuildMode then
      Fail('-NoSyncEnvFiles and boolean -SyncEnvFiles values require a compilation command.');
    if KeepCFG and not BuildMode then
      Fail('-KeepCFG requires a compilation command.');
    if ((RegistryKind = prIDE) or ForceRegistration) and (Mode <> 'register') and not AfterRegister then
      Fail('-IDEPackage and -Force require -Register.');
    if (DFMEncoding <> '') and not MatchStr(Mode, ['checkdfm', 'formatdfm']) then
      Fail('-Encoding requires -CheckDFM or -FormatDFM.');
    if (Mode = 'register') or MatchStr(Mode, PackageRegistryCommands) then begin
      if (Inputs.Count = 0) or (Extra.Count <> 0) then
        Fail('Specify BPL names/paths/patterns or projects. Help: -Help');
      var Query := MatchStr(Mode, ['isregistered', 'isenabled']);
      if DryRun and Query then
        Fail('-DryRun requires -Register, -Unregister, -Enable, or -Disable.');
      &Platform := WindowsPlatform(&Platform);
      LoadDelphis;
      var Selector := Versions;
      if (Selector = '') and (Mode <> 'register') then
        Selector := DefaultDelphiVersion;
      Targets := SelectTargets(Selector, Profiles, &Platform);
      Override := SingleCompiler(Targets, Versions);
      ResolvePackageInputs(Inputs, Specs, Targets, &Platform, Config, not Query and (Mode <> 'register'));
      if Query then begin
        if not QueryPackages(Specs, Targets, Override, Mode = 'isenabled') then
          Result := HelperNoMatch;
      end else if Mode = 'unregister' then
        UnregisterPackages(Specs, Targets, DryRun)
      else if MatchStr(Mode, ['enable', 'disable']) then
        SetPackagesEnabled(Specs, Targets, Mode = 'enable', DryRun)
      else begin
        ExpandPackageSpecs(Specs, Files);
        RegisterPackages(Files, Targets, DryRun, Override, False, RegistryKind, ForceRegistration);
      end;
      Exit;
    end;
    if (Versions <> '') or ((Profiles <> '') and not (BuildMode or ListMode or StandaloneIDE)) or (DryRun and not AfterRegister) then
      Fail('Unexpected version, profile or package option for -' + Mode + '.');
    if not BuildMode then
      if (Extra.Count <> 0) or (&Platform <> '') or (Config <> '') then
        Fail('Unexpected arguments for -' + Mode);
    if MatchStr(Mode, ['checkdfm', 'formatdfm']) then begin
      if (Inputs.Count <> 1) or not MatchText(TPath.GetExtension(Inputs[0]), ['.dfm', '.fmx', '.pas']) then
        Fail('Specify one .dfm, .fmx or .pas file for -CheckDFM or -FormatDFM.');
      if (DFMEncoding <> '') and not MatchText(DFMEncoding, ['ANSI', 'UTF8']) then
        Fail('-Encoding expects ANSI or UTF8.');
      ProjectFile := ResolveDFMFile(Inputs[0]);
      var FormKind := IfThen(SameText(ExtractFileExt(ProjectFile), '.fmx'), 'FMX', 'DFM');
      if ProcessDFM(ProjectFile, DFMEncoding, Mode = 'formatdfm') then
        WriteLn('@> Formatted ', FormKind, ' ', ProjectFile)
      else if Mode = 'formatdfm' then
        WriteLn('@> ', FormKind, ' is already formatted ', ProjectFile)
      else
        WriteLn('@> ', FormKind, ' syntax OK ', ProjectFile);
      Exit;
    end;
    if StandaloneIDE then begin
      if Inputs.Count <> 0 then
        Fail('-' + Mode + ' accepts only an optional Delphi version and profile.');
      if Mode = 'isinstalled' then begin
        var Selector := Trim(Version);
        TakeIDEArchitecture(Selector);
        if ContainsStr(Version, ',') or MatchText(Selector, ['All', 'Project']) or not IsDelphiVersionList(Version) then
          Fail('-IsInstalled requires one Delphi version or Newest.');
      end else if SameText(Version, 'Project') then
        Fail('-SyncEnvFiles requires an installed Delphi version or Newest.');
      LoadDelphis;
      Index := FindDelphi(Version, Profiles);
      if Mode = 'isinstalled' then begin
        if Index < 0 then
          Result := HelperIDENotFound;
        Exit;
      end;
      if Index < 0 then
        FailWithExit('Delphi installation not found: ' + Version
          + IfThen(Profiles <> '', ' (profiles: ' + Profiles + ')'), HelperIDENotFound);
      SyncEnvironmentOnly(Delphis[Index]);
      Exit;
    end;
    if ListMode then begin
      if Inputs.Count <> 0 then
        Fail('List commands do not expect a project file.');
      LoadDelphis;
      PrintList(Mode, Profiles, CSVSeparator);
      Exit;
    end;
    if ProjectFile = '' then begin
      if Inputs.Count <> 1 then
        Fail('A project or project group file is missing.');
      ProjectFile := Inputs[0];
    end else if Inputs.Count <> 0 then
      Fail('Unexpected argument before the build project: ' + Inputs[0]);
    ProjectFile := ExpandFileName(ProjectFile);
    DirectSource := BuildMode and (Mode <> 'clean')
      and MatchText(ExtractFileExt(ProjectFile), ['.dpr', '.dpk'])
      and MatchText(&Platform, ['', 'Win32', 'Win64', 'x86', 'x64'])
      and not InputFileExists(ChangeFileExt(ProjectFile, '.dproj'));
    if not DirectSource then
      ProjectFile := ResolveProjectFile(ProjectFile);
    GroupProject := SameText(ExtractFileExt(ProjectFile), '.groupproj');
    if DirectSource then begin
      RequireInputFile(ProjectFile);
      if SameText(Version, 'Project') then
        Fail('A direct build requires an explicit Delphi version or Newest.');
      if AfterRegister and not SameText(ExtractFileExt(ProjectFile), '.dpk') then
        Fail('Build + register requires an individual package project.');
      if &Platform = '' then
        &Platform := 'Win32';
      if MatchText(Config, ['', 'Release']) then
        Config := 'Release'
      else if SameText(Config, 'Debug') then
        Config := 'Debug';
    end else if GroupProject then begin
      if not BuildMode then
        Fail('Project information commands require an individual project file.');
      if AfterRegister then
        Fail('Build + register requires an individual package project.');
      if SameText(Version, 'Project') then
        Fail('A .groupproj requires an explicit Delphi version or Newest.');
    end else begin
      ReadProject(ProjectFile, Configs, Platforms, ActiveConfig, ActivePlatform, ProjectVersion);
      if Mode = 'configs' then
        for i := 0 to Configs.Count - 1 do
          WriteLn(Configs[i]);
      if Mode = 'platforms' then
        for i := 0 to Platforms.Count - 1 do
          WriteLn(Platforms[i]);
      if Mode = 'activeconfig' then
        WriteLn(ActivePlatform, ' ', ActiveConfig);
      if not BuildMode then
        Exit;
    end;
    LoadDelphis;
    if SameText(Version, 'Project') then
      Index := ProjectDelphi(ProjectVersion, Profiles)
    else
      Index := FindDelphi(Version, Profiles);
    if Index < 0 then
      FailWithExit('Delphi installation not found: ' + Version
        + IfThen(Profiles <> '', ' (profiles: ' + Profiles + ')'), HelperIDENotFound);
    BuildDelphi := Delphis[Index];
    if BuildVerbosity >= bvDetailed then
      WriteLn('DelphiCompileHelper ', HelperVersion)
    else if BuildVerbosity = bvMinimal then
      WriteLn('@> ', IfThen(Mode = 'clean', 'Cleaning ', 'Building '), ExtractFileName(ProjectFile));
    Flush(Output);
    if not IDEBuild and (Mode <> 'clean') and RequiresIDEBuild(BuildDelphi) then begin
      if BuildVerbosity >= bvNormal then
        WriteLn('@> The selected Delphi installation requires an IDE build.');
      IDEBuild := True;
    end;
    if IDEBuild then begin
      if DirectSource then
        FailWithExit('The selected IDE build requires a .dproj file: ' + ChangeFileExt(ProjectFile, '.dproj'), HelperInputNotFound);
      if AfterRegister then
        Fail('After an IDE build, register the resulting BPL separately.');
      if (&Platform <> '') or (Config <> '') or (Extra.Count <> 0) then
        Fail('IDE builds use stored IDE settings. Omit -P, -C, and extra MSBuild arguments.');
      if EnvironmentSwitch and SyncEnvironmentFiles then
        Fail('-SyncEnvFiles=true requires an MSBuild build.');
      Exit(NormalizeBuildResult(CompileInIDE(BuildDelphi, ProjectFile, Mode)));
    end;
    if not (GroupProject or DirectSource) then begin
      if &Platform = '' then
        &Platform := ActivePlatform;
      if Config = '' then
        Config := ActiveConfig;
    end;
    if DirectSource or MatchText(&Platform, ['x86', 'x64']) then
      &Platform := WindowsPlatform(&Platform);
    if not (GroupProject or DirectSource) then begin
      Index := Platforms.IndexOf(&Platform);
      if Index < 0 then
        Fail('Platform not activated in the project: ' + &Platform);
      &Platform := Platforms[Index];
      Index := Configs.IndexOf(Config);
      if Index >= 0 then
        Config := Configs[Index]
      else if not SameText(Config, ActiveConfig) then
        Fail('Configuration not found: ' + Config);
    end;
    if AfterRegister then begin
      WindowsPlatform(&Platform);
      if DirectSource then
        Targets := BuildPackageTargets(BuildDelphi, nil)
      else
        Targets := BuildPackageTargets(BuildDelphi, Extra);
    end;
    if DirectSource then begin
      if EnvironmentSwitch and SyncEnvironmentFiles then
        Fail('-SyncEnvFiles=true requires an MSBuild build.');
      Result := NormalizeBuildResult(CompileSource(BuildDelphi, ProjectFile, Mode, &Platform, Config, Extra, KeepCFG, BplOutput));
    end else begin
      if BuildVerbosity <> bvNormal then begin
        // Explicit backend arguments follow the preset and can override it.
        Extra.Insert(0, '/verbosity:' + BuildVerbosityNames[BuildVerbosity]);
        if BuildVerbosity <= bvMinimal then
          Extra.Insert(1, '/p:DCC_Hints=false');
        if BuildVerbosity = bvQuiet then
          Extra.Insert(2, '/p:DCC_Warnings=false');
      end;
      Result := NormalizeBuildResult(Compile(BuildDelphi, ProjectFile, Mode, &Platform, Config, Extra));
    end;
    if AfterRegister and (Result = HelperSuccess) then begin
      if DirectSource then begin
        CollectPackageSpecs(BuildDelphi, BplOutput, &Platform, ChangeFileExt(ExtractFileName(ProjectFile), ''), '', True, Specs);
        if Specs.Count > 1 then
          Fail('Multiple matching design-time BPLs found. Register the intended BPL separately.', False);
      end else
        ProjectPackageSpecs(BuildDelphi, ProjectFile, &Platform, Config, Extra, Specs, False);
      if Specs.Count = 0 then
        FailWithExit('No compatible design-time BPLs in the project output directory.', HelperNoMatch);
      ExpandPackageSpecs(Specs, Files);
      RegisterPackages(Files, Targets, DryRun, BuildDelphi.Compiler, (BuildVerbosity = bvQuiet) and not DryRun,
        RegistryKind, ForceRegistration);
    end;
  finally
    Files.Free;
    Specs.Free;
    Inputs.Free;
    Platforms.Free;
    Configs.Free;
    Extra.Free;
    Args.Free;
  end;
end;

{$ENDREGION}

var
  COMResult: HRESULT;
begin
  SetTextCodePage(Output,    CP_UTF8);
  SetTextCodePage(ErrOutput, CP_UTF8);
  COMResult := CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
  try
    try
      if IsDebuggerPresent then begin
        WriteLn('CMD> ', ReplaceText(GetCommandLine, '"' + ParamStr(0) + '"', 'DelphiCompileHelper'));
        WriteLn;
      end;
      ExitCode := Main;
    except
      on E: Exception do begin
        WriteLn(ErrOutput, 'DelphiCompileHelper: ', E.Message);
        ExitCode := HelperExitCode(E);
      end;
    end;
  finally
    if Succeeded(COMResult) then
      CoUninitialize;
    if IsDebuggerPresent then begin
      WriteLn;
      WriteLn('ExitCode: ', ExitCode);
      // Read(Char) mit nur einem Char - nicht auf Enter warten.
      var HInput := GetStdHandle(STD_INPUT_HANDLE);
      var CmdMode: DWORD;
      var WaitChar: Char;
      GetConsoleMode(HInput, CmdMode);
      SetConsoleMode(HInput, CmdMode and not ENABLE_LINE_INPUT);
      FlushConsoleInputBuffer(HInput);
      Read(WaitChar);
    end;
  end;
end.

