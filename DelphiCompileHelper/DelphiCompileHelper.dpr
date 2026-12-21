program DelphiCompileHelper;

{$APPTYPE CONSOLE}
{$R *.res}

uses
  Winapi.Windows,
  Winapi.ShellAPI,
  Winapi.ActiveX,
  System.Math,
  System.SysUtils,
  System.Classes,
  System.StrUtils,
  System.IOUtils,
  System.Variants,
  System.Win.Registry,
  System.Win.ComObj,
  DelphiCompileHelper.DFM in 'DelphiCompileHelper.DFM.pas',
  DelphiCompileHelper.DirectOptions in 'DelphiCompileHelper.DirectOptions.pas',
  DelphiCompileHelper.Environment in 'DelphiCompileHelper.Environment.pas',
  DelphiCompileHelper.Installations in 'DelphiCompileHelper.Installations.pas',
  DelphiCompileHelper.Packages in 'DelphiCompileHelper.Packages.pas',
  DelphiCompileHelper.Version in 'DelphiCompileHelper.Version.pas',
  DelphiCompileHelper.VersionFiles in 'DelphiCompileHelper.VersionFiles.pas';

type
  TWideArgs = array[0..32767] of PWideChar;
  PWideArgs = ^TWideArgs;

var
  SyncEnvironmentFiles: Boolean=True;

{$REGION 'Project and Build'}

procedure ReadProject(FileName: string; Configs, Platforms: TStrings; out Config, &Platform, ProjectVersion: string);
var
  XML, Nodes, Node, KeyNode: OleVariant;
  Name, Key: string;
begin
  if not FileExists(FileName) then
    Fail('Project not found: ' + FileName);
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
    if (Name <> '') and not SameText(Name, 'Base') and not SameText(Name, 'Basis')
        and not SameText(Key, 'Base') and (Configs.IndexOf(Name) < 0) then
      Configs.Add(Name);
  end;
  Nodes := XML.selectNodes('/*[local-name()="Project"]/*[local-name()="ProjectExtensions"]'
    + '/*[local-name()="BorlandProject"]/*[local-name()="Platforms"]/*[local-name()="Platform"]');
  for var i := 0 to Integer(Nodes.length) - 1 do begin
    Node := Nodes.item[i];
    Name := Trim(VarToStr(Node.getAttribute('value')));
    if (Name <> '') and (SameText(Trim(VarToStr(Node.text)), 'true')
        or (Trim(VarToStr(Node.text)) = '1')) and (Platforms.IndexOf(Name) < 0) then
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
    Pair := ''; Quoted := False;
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
  if (Profile = '') or (Profile = '.') or (Profile = '..') or (Pos('\', Profile) > 0) or (Pos('/', Profile) > 0) or (Pos(':', Profile) > 0) then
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

function Compile(const D: TDelphi; ProjectFile, Mode, &Platform, Config: string; Extra: TStrings; WorkingDirectory: string=''): DWORD;
var
  Env, Properties: TStringList;
  BuildD: TDelphi;
  Block, MSBuild, Parameters: string;
begin
  if D.Compiler < 185 then
    Fail('MSBuild is supported only from Delphi 2007 onwards.');
  Env := TStringList.Create;
  Properties := TStringList.Create;
  try
    ReadMSBuildProperties(Extra, Properties);
    BuildD := EnvironmentContext(D, Properties);
    PrepareIDEEnvironment(BuildD, Env);
    // These are MSBuild lookup properties as well as environment properties.
    for var Name in ['APPDATA', 'BDSAppDataBaseDir', 'ProductVersion'] do
      if Properties.IndexOfName(Name) >= 0 then
        SetEnvironmentValue(Env, Name, Properties.Values[Name]);
    if SyncEnvironmentFiles and (Mode <> 'DCHPackageOutput') then begin
      if (Properties.IndexOfName('BDS') >= 0) and not SameText(
          ExcludeTrailingPathDelimiter(Properties.Values['BDS']), ExcludeTrailingPathDelimiter(BuildD.Root)) then
        Fail('The BDS override selects a different installation. Select it with -Compile or use -NoSyncEnvFiles.');
      if (Properties.IndexOfName('ProductVersion') >= 0) and not SameText(
          Properties.Values['ProductVersion'], BuildD.IDE) then
        Fail('The ProductVersion override selects a different IDE cache. Select its Delphi version with -Compile or use -NoSyncEnvFiles.');
      SyncEnvironmentExports(BuildD, Env, Properties);
    end;
    MSBuild := IncludeTrailingPathDelimiter(Env.Values['FrameworkDir']) + 'MSBuild.exe';
    if Mode = 'DCHPackageOutput' then
      MSBuild := TPath.Combine(GetEnvironmentVariable('WINDIR'), 'Microsoft.NET\Framework\v4.0.30319\MSBuild.exe');
    if not FileExists(MSBuild) then
      Fail('MSBuild.exe not found: ' + MSBuild, False);
    Block := EnvironmentBlock(Env);
    if MatchStr(Mode, ['make', 'compile', 'build', 'clean']) then
      case IndexStr(Mode, ['make', 'compile', 'build', 'clean']) of
        2:   Mode := 'Build';
        3:   Mode := 'Clean';
        else Mode := 'Make';
      end;
    Parameters := QuoteArg(ProjectFile) + ' /nologo /t:' + Mode;
    if &Platform <> '' then
      Parameters := Parameters + ' ' + QuoteArg('/p:Platform=' + &Platform);
    if Config <> '' then
      Parameters := Parameters + ' ' + QuoteArg('/p:Config=' + Config);
    Parameters := Parameters + ' ' + QuoteArg('/p:BDSAppDataBaseDir=' + Env.Values['BDSAppDataBaseDir']);
    if D.x64 then
      Parameters := Parameters + ' ' + QuoteArg('/p:DCC_PreferredToolArchitecture=x64');
    for var E in Extra do
      Parameters := Parameters + ' ' + QuoteArg(E);
    WriteLn('@> ', MSBuild, ' ' + Parameters);
    Flush(Output);
    if WorkingDirectory = '' then WorkingDirectory := ExtractFilePath(ProjectFile);
    Result := RunProcess(MSBuild, Parameters, WorkingDirectory, PChar(Block), GetStdHandle(STD_OUTPUT_HANDLE), False);
  finally
    Properties.Free;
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
    WriteLn('@> ', D.App, ' ', Parameters);
    Flush(Output);
    Result := RunProcess(D.App, Parameters, ExtractFileDir(ProjectFile), nil, GetStdHandle(STD_OUTPUT_HANDLE), False);
    if FileExists(LogFile) then
      Write(TFile.ReadAllText(LogFile));
  finally
    System.SysUtils.DeleteFile(LogFile);
  end;
end;

function CompileSource(const D: TDelphi; const SourceFile, Mode, Platform, Config: string;
  Extra: TStrings; KeepCFG: Boolean; out BplOutput: string): DWORD;
var
  Env, NativeArgs, Properties, Options: TStringList;
  CompilerName, Compiler, Payload, CfgFile, Parameters, Block: string;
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
    PrepareDirectOptions(D, SourceFile, Platform, Config, Mode, Env, NativeArgs, Properties, Options, BplOutput);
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
      WriteLn('@> ', Compiler, ' ', Parameters);
      Flush(Output);
      Result := RunProcess(Compiler, Parameters, ExtractFileDir(SourceFile), PChar(Block), GetStdHandle(STD_OUTPUT_HANDLE), False);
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

function ResolveProjectFile(FileName: string): string;
begin
  Result := ExpandFileName(FileName);
  if MatchText(ExtractFileExt(Result), ['.dpr', '.dpk']) then begin
    Result := ChangeFileExt(Result, '.dproj');
    if not FileExists(Result) then
      Fail('No .dproj file with the same name found for ' + FileName + ': ' + Result);
  end;
  if not MatchText(ExtractFileExt(Result), ['.dproj', '.groupproj']) or not FileExists(Result) then
    Fail('Project not found: ' + Result);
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

function SelectTargets(Versions, Profiles, Architecture: string): TPackageTargets;
var
  ProfileList: TArray<string>;
  ProfileFound, Selected: TArray<Boolean>;
  CandidateIndices: TArray<Integer>;
  UsesProfileList, FoundVersion, HasProfile, ProfileMatch, IsNewest, AnyVersion: Boolean;
  Version, IDEArchitecture: string;
  CandidateCount, LatestCompiler: Integer;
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
    IsNewest := SameText(Version, 'Newest');
    AnyVersion := IsNewest or SameText(Version, 'All');
    FoundVersion := False;
    CandidateCount := 0;
    LatestCompiler := 0;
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
        LatestCompiler := Max(LatestCompiler, D.Compiler);
      end;
    end;
    if not FoundVersion then
      Fail('Delphi version/architecture not installed: ' + Trim(Selector));
    for var i := 0 to CandidateCount - 1 do begin
      var Index := CandidateIndices[i];
      if not IsNewest or (Delphis[Index].Compiler = LatestCompiler) then
        Selected[Index] := True;
    end;
  end;
  if UsesProfileList then
    for var i := 0 to High(ProfileList) do
      if not ProfileFound[i] then
        Fail('Registry profile not found for the selected versions/architecture: ' + ProfileList[i]);
  for var i := 0 to High(Delphis) do
    if Selected[i] then begin
      var D := Delphis[i];
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)].Name := D.Name;
      Result[High(Result)].Key := D.Key;
      Result[High(Result)].Compiler := D.Compiler;
      Result[High(Result)].X64 := D.X64;
      Result[High(Result)].App := D.App;
      Result[High(Result)].Root := D.Root;
    end;
  if Length(Result) = 0 then
    Fail('No Delphi installations match the package selection.');
end;

function SingleCompiler(const Targets: TPackageTargets; Versions: string): Integer;
begin
  Result := 0;
  if (Versions = '') or SameText(Versions, 'All') then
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

// Evaluate the actual DPROJ with MSBuild, including imports and inherited options.
// This probe executes no project targets and does not compile or edit the DPROJ.
procedure ProjectPackageSpecs(const D: TDelphi; ProjectFile, &Platform, Config: string; Extra, Specs: TStrings; FolderPackages: Boolean=True);
var
  Probe, Properties, Values, ProbeArgs: TStringList;
  TempDir, ProbeFile, ValuesFile, BplDir, Item, Name, EffectivePlatform, MainName, FinalOutput: string;
  PackageProject: Boolean;
  Equal: Integer;
  Code: DWORD;
begin
  Probe := TStringList.Create;
  Properties := TStringList.Create;
  Values := TStringList.Create;
  ProbeArgs := TStringList.Create;
  TempDir := TPath.Combine(TPath.GetTempPath, 'DelphiCompileHelper-' + TGUID.NewGuid.ToString);
  try
    ForceDirectories(TempDir);
    ProbeFile := TPath.Combine(TempDir, 'PackageOutput.proj');
    ValuesFile := TPath.Combine(TempDir, 'PackageOutput.txt');
    Properties.Add('Config');
    Properties.Add('Platform');
    Properties.Add('BDSAppDataBaseDir');
    Properties.Add('DCC_PreferredToolArchitecture');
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
            Fail('Unsupported MSBuild property name for package output evaluation: ' + Name);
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
    Probe.Add('foreach (var name in new [] { "AppType", "FinalOutput", "DCC_BplOutput", "DCC_ExeOutput", "Platform", "MainSource" }) result.Add(name + "=" + project.GetPropertyValue(name));');
    Probe.Add('File.WriteAllLines(ResultFile, result.ToArray(), new System.Text.UTF8Encoding(true)); }');
    Probe.Add(']]></Code></Task></UsingTask><ItemGroup>');
    for Name in Properties do
      Probe.Add('<DCHProperty Include="' + Name + '"><Value>$(' + Name + ')</Value></DCHProperty>');
    Probe.Add('</ItemGroup><Target Name="DCHPackageOutput"><DCHReadOutput ProjectFile="'
      + XMLText(ProjectFile) + '" ResultFile="' + XMLText(ValuesFile) + '" Properties="@(DCHProperty)"/></Target></Project>');
    Probe.SaveToFile(ProbeFile, TEncoding.UTF8);
    ProbeArgs.Add('/verbosity:quiet');
    Code := Compile(D, ProbeFile, 'DCHPackageOutput', &Platform, Config, ProbeArgs, ExtractFilePath(ProjectFile));
    if Code <> 0 then
      Fail('MSBuild package output evaluation failed for ' + ProjectFile + ' (ExitCode ' + UIntToStr(Code) + ').', False);
    Values.LoadFromFile(ValuesFile, TEncoding.UTF8);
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
    // Only this invocation's private scratch directory is removed.
    if DirectoryExists(TempDir) and SameText(ExtractFileDir(TempDir), ExcludeTrailingPathDelimiter(TPath.GetTempPath))
      and StartsText('DelphiCompileHelper-', ExtractFileName(TempDir))
    then
      TDirectory.Delete(TempDir, True);
    ProbeArgs.Free;
    Values.Free;
    Properties.Free;
    Probe.Free;
  end;
end;

procedure ResolvePackageInputs(Inputs, Specs: TStrings; const Targets: TPackageTargets;
  &Platform, Config: string; NameOnly: Boolean);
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
              if not MatchText(P, ['Win32', 'Win64']) then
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
        Fail('No compatible design-time BPLs for the project in its selected output directory: ' + ProjectFile);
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
  WriteLn('Delphi catalog:  -List | -DetailList | -FullList');
  WriteLn('ProjectInfos:    -Configs | -Platforms | -ActiveConfig <projekt.dproj>');
  WriteLn('Start IDE:       -StartIDE <DelphiVersion> [IDE arguments ...]');
  WriteLn('                 -StartIDE [-Profile <name>] -Version|-Versions <DelphiVersion> [IDE arguments ...]');
  WriteLn('BuildProject:    -Compile [DelphiVersion] [-Platform|-P <Platform>] [-Config|-C <Config>] <project.dproj|group.groupproj> [...]');
  WriteLn('                 Select a version directly or with -Version/-Versions, and a profile with -Profile/-Profiles.');
  WriteLn('                 Build defaults: Newest in BDS. A selector such as 13-Test includes its own profile.');
  WriteLn('                         -Make | -Compile | -Build | -Clean (Compile=Make)');
  WriteLn('                         ... = further MSBuild or, for direct builds, DCC arguments');
  WriteLn('                         -PARAM=VALUE can be separated by a space, =, or :.');
  WriteLn;
  WriteLn('A matching .dproj takes precedence over .dpr/.dpk files in the same directory.');
  WriteLn('Direct .dpr/.dpk builds use DCC for Win32/Win64, defaulting to Win32 and Release.');
  WriteLn('Use an installed Delphi version or Newest for direct builds.');
  WriteLn('Use -KeepCFG before the project to keep the generated DCC configuration file.');
  WriteLn('Direct outputs default to Build\<Platform>_<Config> for DCUs and Build\<Platform> for binaries.');
  WriteLn('Example: -Build 13 -P Win64 -C Debug "MyProject.dpr" "-E.\Other Output"');
  WriteLn('For group builds, -P/-C override the group defaults.');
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
  WriteLn('EnvFiles:        -SyncEnvFiles <DelphiVersion>|Newest (Delphi XE+, no project or MSBuild).');
  WriteLn('Detail-/FullList: tab-separated catalog. Available is true when the IDE is selectable.');
  WriteLn;
  WriteLn('DFM syntax:      -CheckDFM <file.dfm|unit.pas>');
  WriteLn('DFM formatting:  -FormatDFM <file.dfm|unit.pas> (text or binary DFM to Delphi-formatted text).');
  WriteLn('DFM input encoding is detected automatically. -Encoding ANSI|UTF8 can override text without BOM.');
  WriteLn;
  WriteLn('Packages: -Register [All|13,12] [-Profiles BDS,Test] [-P Win32|Win64] [-C Release] [-DryRun] <BPLs, patterns, or projects>');
  WriteLn('Query:    -IsRegistered [All|13,12] [-Profiles BDS,Test|All] [-P Win32|Win64] <BPL names, paths, patterns, or projects>');
  WriteLn('Remove:   -Unregister [All|13,12] [-Profiles BDS,Test] [-P Win32|Win64] [-DryRun] <BPL names, paths, patterns, or projects>');
  WriteLn('Package version lists can also be supplied with -Version or -Versions.');
  WriteLn('Build + register: -Compile [version] -Register [versions] [-Profiles BDS] <project> [MSBuild arguments]');
  WriteLn('Package versions default to All compatible. Bare selectors use -Profiles, defaulting to BDS.');
  WriteLn('Use 13-Test to select that profile directly or -Profiles All to include all profiles for bare selectors.');
  WriteLn('With build + register, profile options apply to the command they follow.');
  WriteLn('For queries, full paths validate the BPL and bare names search the registry.');
  WriteLn('Registration takes effect on the next IDE start. -DryRun previews registry changes.');
  WriteLn('ExitCode: build process exit code unchanged; 1 = runtime/registration failure or query not found; 2 = invocation error.');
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

procedure PrintList(Mode: string);
var
  i: Integer;
begin
  if Mode <> 'list' then begin
    Write('CompilerVersion', #9, 'IDEVersion', #9, 'DelphiVersion', #9, 'MarketingName', #9, 'RegistryPath', #9, 'Available');
    if Mode = 'fulllist' then
      Write(#9, 'BDSExe', #9, 'FrameworkDir', #9, 'MSBuildExe');
    WriteLn;
  end;
  for i := 0 to High(Delphis) do
    PrintRow(Delphis[i], Delphis[i].Name, Mode);
  i := Newest;
  if i >= 0 then
    PrintRow(Delphis[i], 'Newest', Mode);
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

function OptionalCommandVersion(Args: TStrings; var Index: Integer; Value: string): string;
begin
  if (Value <> '') or ((Index + 1 < Args.Count) and
      (IsDelphiVersionList(Args[Index + 1]) or StartsStr('=', Args[Index + 1]) or StartsStr(':', Args[Index + 1]))) then
    Exit(OptionValue(Args, Index, Value));
  Result := '';
end;

function RequiredCommandVersion(Args: TStrings; var Index: Integer; Value: string): string;
var
  Name, NextValue: string;
begin
  if (Value = '') and (Index + 1 < Args.Count) and StartsStr('-', Args[Index + 1]) then begin
    SplitOption(Args[Index + 1], Name, NextValue);
    if MatchStr(Name, ['version', 'versions']) then begin
      Inc(Index);
      Value := NextValue;
    end;
  end;
  Result := OptionValue(Args, Index, Value);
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
    if MatchStr(Name, ['profile', 'profiles', 'registryprofiles']) then begin
      Inc(Index);
      Profiles := OptionValue(Args, Index, Value);
    end;
  end;
  Version := RequiredCommandVersion(Args, Index, Version);

  LoadDelphis;
  DelphiIndex := FindDelphi(Version, Profiles);
  if DelphiIndex < 0 then
    Fail('Delphi installation not found: ' + Version);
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

function Main: DWORD;
var
  Args, Extra, Configs, Platforms, Inputs, Specs, Files: TStringList;
  Mode, Option, Value, Version, &Platform, Config, ProjectFile, ActiveConfig, ActivePlatform, ProjectVersion: string;
  Versions, Profiles, BuildProfiles, DFMEncoding, BplOutput: string;
  i, Index, Override: Integer;
  AfterRegister, DryRun, EnvironmentSwitch, BuildMode, GroupProject, IDEBuild, DirectSource, KeepCFG: Boolean;
  SelectingBuildVersion: Boolean;
  BuildDelphi: TDelphi;
  Targets: TPackageTargets;
begin
  Result := 0;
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
    if (Args.Count = 0) or ((Args.Count = 1) and ((Args.IndexOf('-?') >= 0) or (Args.IndexOf('-help') >= 0))) then begin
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
    SelectingBuildVersion := False;
    DryRun := False;
    EnvironmentSwitch := False;
    IDEBuild := False;
    KeepCFG := False;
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
        if MatchStr(Option, ['make', 'compile', 'build', 'clean', 'list', 'detaillist', 'fulllist',
            'configs', 'platforms', 'activeconfig', 'isregistered', 'unregister', 'checkdfm', 'formatdfm']) then begin
          if (Mode = 'register') and MatchStr(Option, ['make', 'compile', 'build']) then begin
            Mode := '';
            AfterRegister := True;
          end;
          if Mode <> '' then
            Fail('Only one command per call is permitted.');
          Mode := Option;
          if MatchStr(Mode, ['make', 'compile', 'build', 'clean']) then begin
            Version := OptionalCommandVersion(Args, i, Value);
            SelectingBuildVersion := True;
          end else if MatchStr(Mode, ['isregistered', 'unregister']) then begin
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
          SelectingBuildVersion := False;
          Value := OptionalCommandVersion(Args, i, Value);
          if Value <> '' then
            Versions := Value;
        end else if MatchStr(Option, ['version', 'versions']) then begin
          Value := OptionValue(Args, i, Value);
          if SelectingBuildVersion and (Version = '') then
            Version := Value
          else
            Versions := Value;
        end else if MatchStr(Option, ['profiles', 'profile', 'registryprofiles']) then begin
          Value := OptionValue(Args, i, Value);
          if SelectingBuildVersion or (Mode = 'syncenvfiles') then
            BuildProfiles := Value
          else
            Profiles := Value;
        end else if MatchStr(Option, ['platform', 'p']) then
          &Platform := OptionValue(Args, i, Value)
        else if MatchStr(Option, ['config', 'c']) then
          Config := OptionValue(Args, i, Value)
        else if Option = 'encoding' then
          DFMEncoding := OptionValue(Args, i, Value)
        else if Option = 'ide' then begin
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
          Value := RequiredCommandVersion(Args, i, Value);
          if MatchText(Value, ['true', 'false', '1', '0']) then begin
            SyncEnvironmentFiles := MatchText(Value, ['true', '1']);
            EnvironmentSwitch := True;
          end else begin
            if Mode <> '' then
              Fail('Only one command per call is permitted.');
            Mode := Option;
            Version := Value;
          end;
        end else if Option = 'dryrun' then begin
          if Value <> '' then
            Fail('-DryRun has no value.');
          DryRun := True;
        end else Extra.Add(Args[i]);
      end else if MatchStr(Mode, ['make', 'compile', 'build', 'clean']) and (ProjectFile = '') and MatchText(ExtractFileExt(Option), ['.dproj', '.dpr', '.dpk', '.groupproj']) then
        ProjectFile := ExpandFileName(Option)
      else
        Inputs.Add(Option);
      Inc(i);
    end;
    if Mode = '' then
      Fail('Command missing. Help: -Help');
    BuildMode := MatchStr(Mode, ['make', 'compile', 'build', 'clean']);
    if (BuildMode or (Mode = 'syncenvfiles')) and not AfterRegister and (Profiles <> '') then begin
      if BuildProfiles = '' then
        BuildProfiles := Profiles;
      Profiles := '';
    end;
    if BuildMode and (Version = '') then begin
      if not AfterRegister and (Versions <> '') then begin
        Version := Versions;
        Versions := '';
      end else
        Version := 'Newest';
    end;
    if BuildMode and (Pos(',', Version) > 0) then
      Fail('Specify one Delphi version for a build.');
    if IDEBuild and (not BuildMode or (Mode = 'clean')) then
      Fail('-IDE requires -Build, -Compile, or -Make.');
    if EnvironmentSwitch and not BuildMode then
      Fail('-NoSyncEnvFiles and boolean -SyncEnvFiles values require a compilation command.');
    if KeepCFG and not BuildMode then
      Fail('-KeepCFG requires a compilation command.');
    if (DFMEncoding <> '') and not MatchStr(Mode, ['checkdfm', 'formatdfm']) then
      Fail('-Encoding requires -CheckDFM or -FormatDFM.');
    if MatchStr(Mode, ['register', 'isregistered', 'unregister']) then begin
      if (Inputs.Count = 0) or (Extra.Count <> 0) then
        Fail('Specify BPL names/paths/patterns or projects. Help: -Help');
      if DryRun and (Mode = 'isregistered') then
        Fail('-DryRun requires registration or deregistration.');
      &Platform := WindowsPlatform(&Platform);
      LoadDelphis;
      Targets := SelectTargets(Versions, Profiles, &Platform);
      Override := SingleCompiler(Targets, Versions);
      ResolvePackageInputs(Inputs, Specs, Targets, &Platform, Config, Mode = 'unregister');
      if Mode = 'isregistered' then begin
        if not QueryPackages(Specs, Targets, Override) then
          Result := 1;
      end else if Mode = 'unregister' then
        UnregisterPackages(Specs, Targets, DryRun)
      else begin
        ExpandPackageSpecs(Specs, Files);
        RegisterPackages(Files, Targets, DryRun, Override);
      end;
      Exit;
    end;
    if not AfterRegister and ((Versions <> '') or (Profiles <> '') or DryRun) then
      Fail('Package options require -Register, -IsRegistered, or -Unregister.');
    if not BuildMode then
      if (Extra.Count <> 0) or (&Platform <> '') or (Config <> '') then
        Fail('Unexpected arguments for -' + Mode);
    if MatchStr(Mode, ['checkdfm', 'formatdfm']) then begin
      if (Inputs.Count <> 1) or not MatchText(TPath.GetExtension(Inputs[0]), ['.dfm', '.pas']) then
        Fail('Specify one .dfm or .pas file for -CheckDFM or -FormatDFM.');
      if (DFMEncoding <> '') and not MatchText(DFMEncoding, ['ANSI', 'UTF8']) then
        Fail('-Encoding expects ANSI or UTF8.');
      ProjectFile := ResolveDFMFile(Inputs[0]);
      if ProcessDFM(ProjectFile, DFMEncoding, Mode = 'formatdfm') then
        WriteLn('@> Formatted DFM ', ProjectFile)
      else if Mode = 'formatdfm' then
        WriteLn('@> DFM is already formatted ', ProjectFile)
      else
        WriteLn('@> DFM syntax OK ', ProjectFile);
      Exit;
    end;
    if Mode = 'syncenvfiles' then begin
      if Inputs.Count <> 0 then
        Fail('-SyncEnvFiles expects only a Delphi version.');
      if SameText(Version, 'Project') then
        Fail('-SyncEnvFiles requires an installed Delphi version or Newest.');
      LoadDelphis;
      Index := FindDelphi(Version, BuildProfiles);
      if Index < 0 then
        Fail('Delphi installation not found: ' + Version);
      SyncEnvironmentOnly(Delphis[Index]);
      Exit;
    end;
    if MatchStr(Mode, ['list', 'detaillist', 'fulllist']) then begin
      if Inputs.Count <> 0 then
        Fail('List commands do not expect a project file.');
      LoadDelphis;
      PrintList(Mode);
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
      and not FileExists(ChangeFileExt(ProjectFile, '.dproj'))
      and MatchText(&Platform, ['', 'Win32', 'Win64', 'x86', 'x64']);
    if not DirectSource then
      ProjectFile := ResolveProjectFile(ProjectFile);
    GroupProject := SameText(ExtractFileExt(ProjectFile), '.groupproj');
    if DirectSource then begin
      if not FileExists(ProjectFile) then
        Fail('Source file not found: ' + ProjectFile);
      if SameText(Version, 'Project') then
        Fail('A direct build requires an explicit Delphi version or Newest.');
      if AfterRegister and not SameText(ExtractFileExt(ProjectFile), '.dpk') then
        Fail('Build + register requires an individual package project.');
      if &Platform = '' then
        &Platform := 'Win32';
      if (Config = '') or SameText(Config, 'Release') then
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
      Index := ProjectDelphi(ProjectVersion, BuildProfiles)
    else
      Index := FindDelphi(Version, BuildProfiles);
    if Index < 0 then
      Fail('Delphi installation not found: ' + Version);
    BuildDelphi := Delphis[Index];
    if not IDEBuild and (Mode <> 'clean') and RequiresIDEBuild(BuildDelphi) then begin
      WriteLn('@> The selected Delphi installation requires an IDE build.');
      IDEBuild := True;
    end;
    if IDEBuild then begin
      if DirectSource then
        Fail('The selected IDE build requires a .dproj file for ' + ProjectFile + '.');
      if AfterRegister then
        Fail('After an IDE build, register the resulting BPL separately.');
      if (&Platform <> '') or (Config <> '') or (Extra.Count <> 0) then
        Fail('IDE builds use stored IDE settings. Omit -P, -C, and extra MSBuild arguments.');
      if EnvironmentSwitch and SyncEnvironmentFiles then
        Fail('-SyncEnvFiles=true requires an MSBuild build.');
      Exit(CompileInIDE(BuildDelphi, ProjectFile, Mode));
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
      // Validate selectors before starting a potentially expensive build.
      WindowsPlatform(&Platform);
      Targets := SelectTargets(Versions, Profiles, '');
    end;
    if DirectSource then begin
      if EnvironmentSwitch and SyncEnvironmentFiles then
        Fail('-SyncEnvFiles=true requires an MSBuild build.');
      Result := CompileSource(BuildDelphi, ProjectFile, Mode, &Platform, Config, Extra, KeepCFG, BplOutput);
    end else
      Result := Compile(BuildDelphi, ProjectFile, Mode, &Platform, Config, Extra);
    if AfterRegister and (Result = 0) then begin
      if DirectSource then begin
        CollectPackageSpecs(BuildDelphi, BplOutput, &Platform, ChangeFileExt(ExtractFileName(ProjectFile), ''), '', True, Specs);
        if Specs.Count > 1 then
          Fail('Multiple matching design-time BPLs found. Register the intended BPL separately.', False);
      end else
        ProjectPackageSpecs(BuildDelphi, ProjectFile, &Platform, Config, Extra, Specs, False);
      if Specs.Count = 0 then
        Fail('No compatible design-time BPLs in the project output directory.', False);
      ExpandPackageSpecs(Specs, Files);
      RegisterPackages(Files, Targets, DryRun, BuildDelphi.Compiler);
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
      ExitCode := Integer(Main);
    except
      on E: Exception do begin
        WriteLn(ErrOutput, 'DelphiCompileHelper: ', E.Message);
        ExitCode := 1;
        if E is EArgumentException then
          ExitCode := 2;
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

