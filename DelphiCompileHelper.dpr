program DelphiCompileHelper;

{$APPTYPE CONSOLE}
{$R *.res}

uses
  Winapi.Windows, Winapi.ShellAPI, Winapi.ActiveX,
  System.SysUtils, System.Classes, System.StrUtils, System.Math,
  System.Variants, System.Win.Registry, System.Win.ComObj;

{$REGION 'Types'}

type
  TDelphi = record
    Compiler: Integer;
    IDE, Name, Marketing, Key, Profile: string;
    App, Root, Framework, MSBuild: string;
    x64: Boolean;
  end;
  TKnown = record
    Compiler: Integer;
    IDE, Name, Marketing, Key: string;
  end;
  TProjectFormat = record
    Compiler, First, Last: Integer; // ProjectVersion encoded as major * 1000 + minor.
  end;
  TWideArgs = array[0..32767] of PWideChar;
  PWideArgs = ^TWideArgs;

{$ENDREGION}

const
  Known: array[0..27] of TKnown = (
    (Compiler: 80;  IDE: '1.0';  Name: '1';    Marketing: ''; Key: ''),
    (Compiler: 90;  IDE: '2.0';  Name: '2';    Marketing: ''; Key: 'Software\Borland\Delphi\2.0'),
    (Compiler: 100; IDE: '3.0';  Name: '3';    Marketing: ''; Key: 'Software\Borland\Delphi\3.0'),
    (Compiler: 120; IDE: '4.0';  Name: '4';    Marketing: ''; Key: 'Software\Borland\Delphi\4.0'),
    (Compiler: 130; IDE: '5.0';  Name: '5';    Marketing: ''; Key: 'Software\Borland\Delphi\5.0'),
    (Compiler: 140; IDE: '6.0';  Name: '6';    Marketing: ''; Key: 'Software\Borland\Delphi\6.0'),
    (Compiler: 150; IDE: '7.0';  Name: '7';    Marketing: ''; Key: 'Software\Borland\Delphi\7.0'),
    (Compiler: 160; IDE: '2.0';  Name: '8';    Marketing: ''; Key: 'Software\Borland\BDS\2.0'),
    (Compiler: 170; IDE: '3.0';  Name: '2005'; Marketing: ''; Key: 'Software\Borland\BDS\3.0'),
    (Compiler: 180; IDE: '4.0';  Name: '2006'; Marketing: ''; Key: 'Software\Borland\BDS\4.0'),
    (Compiler: 185; IDE: '5.0';  Name: '2007'; Marketing: ''; Key: 'Software\Borland\BDS\5.0'),
    (Compiler: 200; IDE: '6.0';  Name: '2009'; Marketing: ''; Key: 'Software\CodeGear\BDS\6.0'),
    (Compiler: 210; IDE: '7.0';  Name: '2010'; Marketing: ''; Key: 'Software\CodeGear\BDS\7.0'),
    (Compiler: 220; IDE: '8.0';  Name: 'XE';   Marketing: ''; Key: 'Software\Embarcadero\BDS\8.0'),
    (Compiler: 230; IDE: '9.0';  Name: 'XE2';  Marketing: ''; Key: 'Software\Embarcadero\BDS\9.0'),
    (Compiler: 240; IDE: '10.0'; Name: 'XE3';  Marketing: ''; Key: 'Software\Embarcadero\BDS\10.0'),
    (Compiler: 250; IDE: '11.0'; Name: 'XE4';  Marketing: ''; Key: 'Software\Embarcadero\BDS\11.0'),
    (Compiler: 260; IDE: '12.0'; Name: 'XE5';  Marketing: ''; Key: 'Software\Embarcadero\BDS\12.0'),
    (Compiler: 270; IDE: '14.0'; Name: 'XE6';  Marketing: ''; Key: 'Software\Embarcadero\BDS\14.0'),
    (Compiler: 280; IDE: '15.0'; Name: 'XE7';  Marketing: ''; Key: 'Software\Embarcadero\BDS\15.0'),
    (Compiler: 290; IDE: '16.0'; Name: 'XE8';  Marketing: ''; Key: 'Software\Embarcadero\BDS\16.0'),
    (Compiler: 300; IDE: '17.0'; Name: '10';   Marketing: 'Seattle';    Key: 'Software\Embarcadero\BDS\17.0'),
    (Compiler: 310; IDE: '18.0'; Name: '10.1'; Marketing: 'Berlin';     Key: 'Software\Embarcadero\BDS\18.0'),
    (Compiler: 320; IDE: '19.0'; Name: '10.2'; Marketing: 'Tokyo';      Key: 'Software\Embarcadero\BDS\19.0'),
    (Compiler: 330; IDE: '20.0'; Name: '10.3'; Marketing: 'Rio';        Key: 'Software\Embarcadero\BDS\20.0'),
    (Compiler: 340; IDE: '21.0'; Name: '10.4'; Marketing: 'Sydney';     Key: 'Software\Embarcadero\BDS\21.0'),
    (Compiler: 350; IDE: '22.0'; Name: '11.x'; Marketing: 'Alexandria'; Key: 'Software\Embarcadero\BDS\22.0'),
    (Compiler: 360; IDE: '23.0'; Name: '12.x'; Marketing: 'Athens';     Key: 'Software\Embarcadero\BDS\23.0')
    //(Compiler: 370; IDE: '37.0'; Name: '13.x'; Marketing: 'Florence';   Key: 'Software\Embarcadero\BDS\37.0')
  );
  Vendors: array[0..2] of string = ('Software\Borland', 'Software\CodeGear', 'Software\Embarcadero');
  // Format ranges can overlap: keep every matching compiler as a candidate.
  ProjectFormats: array[0..18] of TProjectFormat = (
    (Compiler: 185; First:     0; Last:     0), // Delphi 2007: no ProjectVersion.
    (Compiler: 200; First: 11001; Last: 12000),
    (Compiler: 210; First: 12000; Last: 12000),
    (Compiler: 220; First: 12002; Last: 12003),
    (Compiler: 230; First: 13004; Last: 13004),
    (Compiler: 240; First: 14003; Last: 14004),
    (Compiler: 250; First: 14004; Last: 14006),
    (Compiler: 260; First: 15000; Last: 15003),
    (Compiler: 270; First: 15004; Last: 15004),
    (Compiler: 280; First: 16000; Last: 16001),
    (Compiler: 290; First: 17000; Last: 17002),
    (Compiler: 300; First: 18000; Last: 18001),
    (Compiler: 310; First: 18001; Last: 18002),
    (Compiler: 320; First: 18002; Last: 18004),
    (Compiler: 330; First: 18005; Last: 18008),
    (Compiler: 340; First: 19000; Last: 19002),
    (Compiler: 350; First: 19003; Last: 19005),
    (Compiler: 360; First: 20001; Last: 20003),
    (Compiler: 370; First: 20003; Last: 20005)
  );

var
  Delphis: array of TDelphi;

{$REGION 'Helper'}

procedure Fail(&Message: string; Argument: Boolean=True); noreturn;
begin
  if Argument then
    raise EArgumentException.Create(&Message) at ReturnAddress
  else
    raise Exception.Create(&Message) at ReturnAddress;
end;

function ExpandVars(Value: string): string;
var
  Size: DWORD;
begin
  Size := ExpandEnvironmentStrings(PChar(Value), nil, 0);
  if Size = 0 then
    RaiseLastOSError;
  SetLength(Result, Size);
  ExpandEnvironmentStrings(PChar(Value), PChar(Result), Size);
  SetLength(Result, Size - 1);
end;

function Unquote(Value: string): string;
begin
  Result := Trim(Value);
  if StartsStr('"', Result) and EndsStr('"', Result) then
    Result := Copy(Result, 2, Length(Result) - 2);
end;

function QuoteArg(Value: string): string;
var
  C: Char;
  Slashes: Integer;
begin
  Result := '"';
  Slashes := 0;
  for C in Value do
    if C = '\' then
      Inc(Slashes)
    else  begin
      if C = '"' then
        Result := Result + StringOfChar('\', Slashes * 2 + 1) + C
      else
        Result := Result + StringOfChar('\', Slashes) + C;
      Slashes := 0;
    end;
  Result := Result + StringOfChar('\', Slashes * 2) + '"';
end;

{$ENDREGION}
{$REGION 'Registry'}

function RegText(Key, Value: string; ExistingFile: Boolean=False): string;
var
  R: TRegistry;
begin
  Result := '';
  if Key = '' then
    Exit;
  for var i := 0 to 2 do begin
    R := TRegistry.Create(KEY_READ or LongWord(IfThen(i = 2, KEY_WOW64_64KEY, KEY_WOW64_32KEY)));
    try
      R.RootKey := HKEY(IfThen(i = 0, HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE));
      if R.OpenKeyReadOnly(Key) and R.ValueExists(Value) and (R.GetDataType(Value) in [rdString, rdExpandString]) then
        Result := R.ReadString(Value);
    finally
      R.Free;
    end;
    if ExistingFile then begin
      Result := Unquote(ExpandVars(Result));
      if not FileExists(Result) then
        Result := '';
    end;
    if Result <> '' then
      Exit;
  end;
end;

procedure RegKeys(Key: string; Names: TStrings; Values: Boolean=False);
var
  R: TRegistry;
  L: TStringList;
begin
  L := TStringList.Create;
  try
    for var i := 0 to 2 do begin
      R := TRegistry.Create(KEY_READ or LongWord(IfThen(i = 2, KEY_WOW64_64KEY, KEY_WOW64_32KEY)));
      try
        R.RootKey := HKEY(IfThen(i = 0, HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE));
        L.Clear;
        if R.OpenKeyReadOnly(Key) then
          if Values then
            R.GetValueNames(L)
          else
            R.GetKeyNames(L);
        for var i2 := 0 to L.Count - 1 do
          if Names.IndexOf(L[i2]) < 0 then
            Names.Add(L[i2]);
      finally
        R.Free;
      end;
    end;
  finally
    L.Free;
  end;
end;

{$ENDREGION}
{$REGION 'Batch (rsvars)'}

function BatchValue(FileName, Name, Root: string): string;
var
  Lines: TStringList;
  Line: string;
begin
  Result := '';
  if not FileExists(FileName) then
    Exit;
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(FileName);
    for var i := 0 to Lines.Count - 1 do begin
      Line := TrimLeft(Lines[i]);
      if StartsStr('@', Line) then
        Delete(Line, 1, 1);
      if not StartsText('set ', Line) then
        Continue;
      Line := Unquote(Trim(Copy(Line, 5)));
      if StartsText(Name + '=', Line) then
        Result := Copy(Line, Length(Name) + 2);
    end;
    Result := ExpandVars(ReplaceText(Result, '%BDS%', Root));
  finally
    Lines.Free;
  end;
end;

function EnvironmentScript(const D: TDelphi): string;
begin
  Result := IncludeTrailingPathDelimiter(D.Root) + 'bin\rsvars.bat';
  if D.x64 and FileExists(IncludeTrailingPathDelimiter(D.Root) + 'bin64\rsvars64.bat') then
    Result := IncludeTrailingPathDelimiter(D.Root) + 'bin64\rsvars64.bat';
end;

{$ENDREGION}
{$REGION 'Versions'}

procedure Locate(var D: TDelphi; X64: Boolean);
var
  Script: string;
begin
  D.x64  := x64;
  D.App  := RegText(D.Key, IfThen(x64, 'App x64', 'App'), True);
  D.Root := Unquote(ExpandVars(RegText(D.Key, 'RootDir')));
  if not DirectoryExists(D.Root) and (D.App <> '') then
    D.Root := ExtractFileDir(ExtractFileDir(D.App));
  Script := EnvironmentScript(D);
  D.Framework := RegText(D.Key + '\Environment Variables', 'FrameworkDir');
  if D.Framework = '' then
    D.Framework := RegText(D.Key, 'FrameworkDir');
  if D.Framework = '' then
    D.Framework := BatchValue(Script, 'FrameworkDir', D.Root);
  D.Framework := ReplaceText(D.Framework, '%BDS%', D.Root);
  D.Framework := Unquote(ExpandVars(D.Framework));
  D.MSBuild := '';
  if D.Framework <> '' then
    D.MSBuild := IncludeTrailingPathDelimiter(D.Framework) + 'MSBuild.exe';
  if not FileExists(D.MSBuild) then
    D.MSBuild := '';
end;

procedure Append(const D: TDelphi);
begin
  SetLength(Delphis, Length(Delphis) + 1);
  Delphis[High(Delphis)] := D;
end;

procedure AddInstallation(Index: Integer; Key, Profile: string);
var
  D: TDelphi;
begin
  D := Delphis[Index];
  D.Key := Key;
  D.Profile := Profile;
  D.Name := D.Name + IfThen(Profile <> '', '-' + Profile);
  Locate(D, False);
  if Profile = '' then
    Delphis[Index] := D
  else if D.App <> '' then
    Append(D);
  Locate(D, True);
  if D.App <> '' then begin
    D.Name := D.Name + ':x64';
    Append(D);
  end;
end;

function IDECode(Version: string): Integer;
var
  Parts: TArray<string>;
  Major, Minor: Integer;
begin
  Result := 0;
  Parts := Version.Split(['.']);
  if (Length(Parts) <> 2) or not TryStrToInt(Parts[0], Major) or not TryStrToInt(Parts[1], Minor) then
    Exit;
  if (Major > 0) and (Major < 10000) and (Minor >= 0) and (Minor <= 9) then
    Result := Major * 10 + Minor;
end;

function LatestKnownCompiler: Integer;
begin
  Result := 0;
  for var K in Known do
    Result := Max(Result, K.Compiler);
end;

function CatalogIndex(const Vendor, Profile, Version: string): Integer;
var
  i, Code: Integer;
  Key: string;
  D: TDelphi;
begin
  if SameText(Vendor, Vendors[0]) and SameText(Profile, 'Delphi') then
    Key := Vendor + '\Delphi\' + Version
  else
    Key := Vendor + '\BDS\' + Version;
  for i := 0 to High(Delphis) do
    if (Delphis[i].Profile = '') and not Delphis[i].x64 and SameText(Delphis[i].Key, Key) then
      Exit(i);
  Result := -1;
  Code := IDECode(Version);
  if not SameText(Vendor, Vendors[2]) or (Code <= LatestKnownCompiler) then
    Exit;
  D := Default(TDelphi);
  D.Compiler := Code;
  D.IDE := Version;
  D.Name := IntToStr(Code div 10 - 24) + '.x'; // Future naming inferred from Florence.
  if Code mod 10 <> 0 then
    D.Name := D.Name + '-IDE' + Version;
  D.Key := Key;
  Append(D);
  Result := High(Delphis);
  AddInstallation(Result, Key, '');
end;

procedure LoadDelphis;
var
  Index: Integer;
  Profiles, Versions: TStringList;
begin
  SetLength(Delphis, Length(Known));
  for var i := 0 to High(Known) do begin
    Delphis[i].Compiler  := Known[i].Compiler;
    Delphis[i].IDE       := Known[i].IDE;
    Delphis[i].Name      := Known[i].Name;
    Delphis[i].Marketing := Known[i].Marketing;
    Delphis[i].Key       := Known[i].Key;
  end;
  for var i := 0 to High(Known) do
    if Known[i].Key <> '' then
      AddInstallation(i, Known[i].Key, '');
  Profiles := TStringList.Create;
  Versions := TStringList.Create;
  try
    Profiles.Sorted := True;
    for var V := 0 to High(Vendors) do begin
      Profiles.Clear;
      RegKeys(Vendors[V], Profiles);
      for var Profile in Profiles do begin
        Versions.Clear;
        RegKeys(Vendors[V] + '\' + Profile, Versions);
        for var Version in Versions do begin
          if IDECode(Version) = 0 then
            Continue;
          // Ignore unrelated product branches and stale profile registrations.
          if not SameText(Profile, 'BDS') and not SameText(Profile, 'Delphi')
              and (RegText(Vendors[V] + '\' + Profile + '\' + Version, 'App') = '')
              and (RegText(Vendors[V] + '\' + Profile + '\' + Version, 'App x64') = '') then
            Continue;
          Index := CatalogIndex(Vendors[V], Profile, Version);
          if Index < 0 then
            Continue;
          if SameText(Profile, 'BDS') or (SameText(Vendors[V], Vendors[0]) and SameText(Profile, 'Delphi')) then
            Continue;
          AddInstallation(Index, Vendors[V] + '\' + Profile + '\' + Version, Profile);
        end;
      end;
    end;
  finally
    Versions.Free;
    Profiles.Free;
  end;
end;

function Newest: Integer;
begin
  Result := -1;
  for var i := 0 to High(Delphis) do
    if Delphis[i].App <> '' then
      if (Result < 0) or (Delphis[i].Compiler > Delphis[Result].Compiler) then
        Result := i;
end;

function FindDelphi(Name: string): Integer;
var
  Alias: string;
begin
  if SameText(Name, 'Newest') then
    Exit(Newest);
  for var i := 0 to High(Delphis) do begin
    Alias := StringReplace(Delphis[i].Name, '.x', '', [rfIgnoreCase]);
    if (Delphis[i].App <> '') and (SameText(Name, Delphis[i].Name) or SameText(Name, Alias)) then
      Exit(i);
  end;
  Result := -1;
end;

function ProjectCode(Version: string): Integer;
var
  Parts: TArray<string>;
  Major, Minor: Integer;
begin
  Result := 0;
  Version := Trim(Version);
  if Version = '' then
    Exit;
  for var C in Version do
    if not CharInSet(C, ['0'..'9', '.']) then
      Fail('Invalid ProjectVersion: ' + Version);
  Parts := Version.Split(['.']);
  if (Length(Parts) <> 2) or not TryStrToInt(Parts[0], Major)
      or not TryStrToInt(Parts[1], Minor) then
    Fail('Invalid ProjectVersion: ' + Version);
  if (Major < 1) or (Major > 100000) or (Minor < 0) or (Minor > 999) then
    Fail('Invalid ProjectVersion: ' + Version);
  Result := Major * 1000 + Minor;
end;

function FormatDistance(Code: Integer; const F: TProjectFormat): Integer;
begin
  Result := Max(0, Max(F.First - Code, Code - F.Last));
end;

function ProjectDelphi(ProjectVersion: string): Integer;
var
  Code, NearestFormat, Distance, BestDistance: Integer;
begin
  Code := ProjectCode(ProjectVersion);
  NearestFormat := MaxInt;
  for var F in ProjectFormats do
    NearestFormat := Min(NearestFormat, FormatDistance(Code, F));
  Result := -1;
  BestDistance := MaxInt;
  for var i := 0 to High(Delphis) do
    if (Delphis[i].App <> '') and (Delphis[i].Compiler >= 185) then begin
      Distance := MaxInt;
      for var F in ProjectFormats do
        if FormatDistance(Code, F) = NearestFormat then
          Distance := Min(Distance, Abs(Delphis[i].Compiler - F.Compiler));
      if (Distance < BestDistance) or ((Distance = BestDistance)
          and ((Result < 0) or (Delphis[i].Compiler > Delphis[Result].Compiler))) then begin
        Result := i;
        BestDistance := Distance;
      end;
    end;
end;

{$ENDREGION}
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

function RunProcess(Exe, Parameters, Directory: string; Environment: Pointer; Output: THandle; Hidden: Boolean): DWORD;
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
  SI.hStdError  := GetStdHandle(STD_ERROR_HANDLE);
  Flags         := CREATE_UNICODE_ENVIRONMENT;
  if Hidden then
    Flags := Flags or CREATE_NO_WINDOW;
  Command := QuoteArg(Exe) + ' ' + Parameters;
  UniqueString(Command);
  if not CreateProcess(PChar(Exe), PChar(Command), nil, nil, True, Flags, Environment, PChar(Directory), SI, PI) then
    RaiseLastOSError;
  try
    WaitForSingleObject(PI.hProcess, INFINITE);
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

procedure ProfileEnvironment(const D: TDelphi; Env: TStrings);
var
  Names: TStringList;
  Value, Expanded: string;
begin
  Names := TStringList.Create;
  try
    RegKeys(D.Key + '\Environment Variables', Names, True);
    for var Name in Names do begin
      Value := RegText(D.Key + '\Environment Variables', Name);
      Value := ReplaceText(Value, '%' + Name + '%', Env.Values[Name]);
      Value := ReplaceText(Value, '$(' + Name + ')', Env.Values[Name]);
      Env.Values[Name] := Value;
    end;
    for var Pass := 1 to 8 do
      for var Name in Names do begin
        Value := Env.Values[Name];
        Expanded := Value;
        for var i := 0 to Env.Count - 1 do
          if not SameText(Name, Env.Names[i]) then begin
            Expanded := ReplaceText(Expanded, '%' + Env.Names[i] + '%', Env.ValueFromIndex[i]);
            Expanded := ReplaceText(Expanded, '$(' + Env.Names[i] + ')', Env.ValueFromIndex[i]);
          end;
        if Expanded <> Value then
          Env.Values[Name] := Expanded;
      end;
  finally
    Names.Free;
  end;
end;

function Compile(const D: TDelphi; ProjectFile, Mode, &Platform, Config: string; Extra: TStrings): DWORD;
var
  Env: TStringList;
  Block, MSBuild, Parameters: string;
begin
  if D.Compiler < 185 then
    Fail('MSBuild is supported only from Delphi 2007 onwards.');
  Env := TStringList.Create;
  try
    BuildEnvironment(D, Env);
    Env.Values['BDS'] := D.Root;
    Env.Values['BDSBIN'] := ExcludeTrailingPathDelimiter(ExtractFilePath(D.App));
    ProfileEnvironment(D, Env);
    MSBuild := IncludeTrailingPathDelimiter(Env.Values['FrameworkDir']) + 'MSBuild.exe';
    if not FileExists(MSBuild) then
      Fail('MSBuild.exe not found: ' + MSBuild, False);
    Env.Sort;
    Block := '';
    for var E in Env do
      if Pos('=', E) > 1 then
        Block := Block + E + #0;
    Block := Block + #0;
    case IndexStr(Mode, ['make', 'compile', 'build', 'clean']) of
      2:   Mode := 'Build';
      3:   Mode := 'Clean';
      else Mode := 'Make';
    end;
    Parameters := QuoteArg(ProjectFile) + ' /nologo /t:' + Mode + ' '
      + QuoteArg('/p:Platform=' + &Platform) + ' ' + QuoteArg('/p:Config=' + Config);
    if D.Profile <> '' then
      Parameters := Parameters + ' ' + QuoteArg('/p:BDSAppDataBaseDir=' + D.Profile);
    if D.x64 then
      Parameters := Parameters + ' ' + QuoteArg('/p:DCC_PreferredToolArchitecture=x64');
    for var E in Extra do
      Parameters := Parameters + ' ' + QuoteArg(E);
    WriteLn('@> ', MSBuild, ' ' + Parameters);
    Flush(Output);
    Result := RunProcess(MSBuild, Parameters, ExtractFilePath(ProjectFile), PChar(Block), GetStdHandle(STD_OUTPUT_HANDLE), False);
  finally
    Env.Free;
  end;
end;

{$ENDREGION}
{$REGION 'Output'}

procedure Help;
begin
  WriteLn('DelphiCompileHelper v1.0');
  WriteLn;
  WriteLn('DelphiVersions:  -List | -DetailList | -FullList');
  WriteLn('ProjectInfos:    -Configs | -Platforms | -ActiveConfig <projekt.dproj>');
  WriteLn('BildProject:     -Compile <DelphiVersion>|Newest|Project [-Platform|-P <Plattform>] [-Config|-C <Config>] <project.dproj> [...]');
  WriteLn('                         -Make | -Compile | -Build | -Clean (Compile=Make)');
  WriteLn('                         ... = further MSBuild arguments');
  WriteLn('                         -PARAM=VALUE can be separated by a space, =, or :.');
  WriteLn;
  WriteLn('Also applies to .dpr/.dpk files: the corresponding .dproj file in the same directory is used.');
  WriteLn('DelphiVersion: 13.x, 13.x-profile, 13.x:x64, 13.x-profile:x64, Newest, Project');
  WriteLn('Project: nearest installed Delphi for ProjectVersion; newer Delphi wins ties.');
  WriteLn('Detail-/FullList: tab-separated list, including versions that are not installed.');
  WriteLn('ExitCode: MSBuild remains unchanged; 1 = startup/runtime error, 2 = invocation error.');
end;

procedure PrintRow(const D: TDelphi; Name, Mode: string);
begin
  if Mode = 'list' then begin
    if D.App <> '' then
      WriteLn(Name);
    Exit;
  end;
  Write(D.Compiler, #9, D.IDE, #9, Name, #9, D.Marketing, #9, D.Key);
  if Mode = 'fulllist' then
    if D.MSBuild <> '' then
      Write(#9, D.App, #9, D.MSBuild)
    else
      Write(#9, D.App, #9, IncludeTrailingPathDelimiter(D.Framework));
  WriteLn;
end;

procedure PrintList(Mode: string);
var
  i: Integer;
begin
  if Mode <> 'list' then begin
    Write('CompilerVersion', #9, 'IDEVersion', #9, 'DelphiVersion', #9, 'MarketingName', #9, 'RegistryPath');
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

function Main: DWORD;
var
  Args, Extra, Configs, Platforms: TStringList;
  Mode, Option, Value, Version, &Platform, Config, ProjectFile, ActiveConfig, ActivePlatform, ProjectVersion: string;
  i, Separator, Index: Integer;
begin
  Result := 0;
  Args      := TStringList.Create;
  Extra     := TStringList.Create;
  Configs   := TStringList.Create;
  Platforms := TStringList.Create;
  try
    GetArguments(Args);
    if (Args.Count = 0) or ((Args.Count = 1) and ((Args.IndexOf('-?') >= 0) or (Args.IndexOf('-help') >= 0))) then begin
      Help;
      Exit;
    end;
    Mode := '';
    i := 0;
    while i < Args.Count do begin
      if MatchStr(Mode, ['make', 'compile', 'build', 'clean']) and (ProjectFile <> '') then begin
        Extra.Add(Args[i]);
        Inc(i);
        Continue;
      end;
      Option := Args[i];
      Value := '';
      if StartsStr('-', Option) then begin
        Delete(Option, 1, 1);
        Separator := 1;
        while (Separator <= Length(Option)) and not CharInSet(Option[Separator], ['=', ':']) do
          Inc(Separator);
        if Separator <= Length(Option) then begin
          Value := Copy(Option, Separator + 1);
          SetLength(Option, Separator - 1);
        end;
        Option := LowerCase(Option);
        if MatchStr(Option, ['make', 'compile', 'build', 'clean', 'list', 'detaillist', 'fulllist', 'configs', 'platforms', 'activeconfig']) then begin
          if Mode <> '' then
            Fail('Only one command per call is permitted.');
          Mode := Option;
          if MatchStr(Mode, ['make', 'compile', 'build', 'clean']) then
            Version := OptionValue(Args, i, Value)
          else if Value <> '' then
            Fail('This command has no option value: ' + Option);
        end else if MatchStr(Option, ['platform', 'p']) then
          &Platform := OptionValue(Args, i, Value)
        else if MatchStr(Option, ['config', 'c']) then
          Config := OptionValue(Args, i, Value)
        else
          Extra.Add(Args[i]);
      end else
        if (ProjectFile = '') and MatchText(ExtractFileExt(Option), ['.dproj', '.dpr', '.dpk']) then
          ProjectFile := ExpandFileName(Option)
        else
          Extra.Add(Args[i]);
      Inc(i);
    end;
    if Mode = '' then
      Fail('Command missing. Help: -Help');
    if not MatchStr(Mode, ['make', 'compile', 'build', 'clean']) then
      if (Extra.Count <> 0) or (&Platform <> '') or (Config <> '') then
        Fail('Unexpected arguments for -' + Mode);
    if MatchStr(Mode, ['list', 'detaillist', 'fulllist']) then begin
      if ProjectFile <> '' then
        Fail('List commands do not expect a project file.');
      LoadDelphis;
      PrintList(Mode);
      Exit;
    end;
    if ProjectFile = '' then
      Fail('A .dproj, .dpr, or .dpk project file is missing.');
    if MatchText(ExtractFileExt(ProjectFile), ['.dpr', '.dpk']) then begin
      Option := ProjectFile;
      ProjectFile := ChangeFileExt(ProjectFile, '.dproj');
      if not FileExists(ProjectFile) then
        Fail('No .dproj file with the same name found for ' + Option + ': ' + ProjectFile);
    end;
    ReadProject(ProjectFile, Configs, Platforms, ActiveConfig, ActivePlatform, ProjectVersion);
    if Mode = 'configs' then
      for i := 0 to Configs.Count - 1 do
        WriteLn(Configs[i]);
    if Mode = 'platforms' then
      for i := 0 to Platforms.Count - 1 do
        WriteLn(Platforms[i]);
    if Mode = 'activeconfig' then
      WriteLn(ActivePlatform, ' ', ActiveConfig);
    if MatchStr(Mode, ['make', 'compile', 'build', 'clean']) then begin
      if &Platform = '' then
        &Platform := ActivePlatform;
      if Config = '' then
        Config := ActiveConfig;
      Index := Platforms.IndexOf(&Platform);
      if Index < 0 then
        Fail('Platform not activated in the project: ' + &Platform);
      &Platform := Platforms[Index];
      Index := Configs.IndexOf(Config);
      if Index >= 0 then
        Config := Configs[Index]
      else if not SameText(Config, ActiveConfig) then
        Fail('Configuration not found: ' + Config);
      LoadDelphis;
      if SameText(Version, 'Project') then
        Index := ProjectDelphi(ProjectVersion)
      else
        Index := FindDelphi(Version);
      if Index < 0 then
        Fail('Delphi installation not found: ' + Version);
      Result := Compile(Delphis[Index], ProjectFile, Mode,&Platform, Config, Extra);
    end;
  finally
    Platforms.Free;
    Configs.Free;
    Extra.Free;
    Args.Free;
  end;
end;

{$ENDREGION}

var
  COMResult: HRESULT;
  P: PChar;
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

