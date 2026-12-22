unit DelphiCompileHelper.Installations;

interface

uses
  System.Classes;

const
  DefaultDelphiVersion = 'Newest';

type
  TDelphi = record
    Compiler: Integer;
    IDE, Name, Marketing, Key, Profile: string;
    App, Root, Framework, MSBuild: string;
    x64: Boolean;
  end;

var
  Delphis: TArray<TDelphi>;

procedure Fail(&Message: string; Argument: Boolean=True); noreturn;
function  ExpandVars(Value: string): string;
function  Unquote(Value: string): string;
function  QuoteArg(Value: string): string;
function  RegText(Key, Value: string; ExistingFile: Boolean=False): string;
procedure RegKeys(Key: string; Names: TStrings; Values: Boolean=False);
function  EnvironmentScript(const D: TDelphi): string;
procedure LoadDelphis;
function  CompareDelphiVersions(const Left, Right: TDelphi): Integer;
function  DelphiEdition(const D: TDelphi): string;
function  Newest: Integer;
function  FindDelphi(Name: string; const Profiles: string = ''): Integer;
function  DelphiProfileName(const D: TDelphi): string;
function  DelphiProfileList(Value: string): TArray<string>;
function  TakeIDEArchitecture(var Name: string): string;
function  MatchesDelphiVersion(const D: TDelphi; const Name: string; out HasProfile: Boolean): Boolean;
function  IsDelphiVersionList(const Value: string): Boolean;
function  ProjectDelphi(ProjectVersion: string; const Profiles: string = ''): Integer;

implementation

uses
  Winapi.Windows, System.SysUtils, System.StrUtils, System.Math, System.RegularExpressions, System.Win.Registry;

type
  TKnown = record
    Compiler: Integer;
    IDE, Name, Marketing, Key: string;
  end;
  TProjectFormat = record
    Compiler, First, Last: Integer;  // ProjectVersion encoded as major * 1000 + minor.
  end;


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

{$REGION 'Helper'}

procedure Fail(&Message: string; Argument: Boolean);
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
    else begin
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

function RegText(Key, Value: string; ExistingFile: Boolean): string;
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

procedure RegKeys(Key: string; Names: TStrings; Values: Boolean);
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

function CompareDelphiVersions(const Left, Right: TDelphi): Integer;
begin
  Result := CompareValue(Left.Compiler, Right.Compiler);
  if Result = 0 then
    Result := CompareValue(IDECode(Left.IDE), IDECode(Right.IDE));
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
  Delphis := nil;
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
          if not MatchText(Profile, ['BDS', 'Delphi'])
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

function DelphiEdition(const D: TDelphi): string;
var
  StandardKey: string;
begin
  Result := Trim(RegText(D.Key, 'Edition'));
  if (Result = '') and (D.Profile <> '') then begin
    StandardKey := ExtractFileDir(ExtractFileDir(D.Key)) + '\BDS\' + D.IDE;
    Result := Trim(RegText(StandardKey, 'Edition'));
  end;
end;

function DelphiProfileName(const D: TDelphi): string;
begin
  Result := IfThen(D.Profile = '', 'BDS', D.Profile);
end;

function DelphiProfileList(Value: string): TArray<string>;
begin
  if Value = '' then
    Value := 'BDS';
  Result := Value.Split([',']);
  for var i := 0 to High(Result) do begin
    Result[i] := Trim(Result[i]);
    if Result[i] = '' then
      Fail('Empty registry profile in -Profiles.');
  end;
end;

function TakeIDEArchitecture(var Name: string): string;
begin
  Result := '';
  if EndsText(':x64', Name) or EndsText(':x86', Name) then begin
    Result := Copy(Name, Length(Name) - 2, 3);
    SetLength(Name, Length(Name) - 4);
  end;
end;

function MatchesDelphiVersion(const D: TDelphi; const Name: string; out HasProfile: Boolean): Boolean;
var
  VersionName, ShortName, Suffix: string;
begin
  VersionName := D.Name;
  TakeIDEArchitecture(VersionName);
  if D.Profile <> '' then
    SetLength(VersionName, Length(VersionName) - Length(D.Profile) - 1);
  ShortName := ReplaceText(VersionName, '.x', '');
  Suffix := '-' + DelphiProfileName(D);
  HasProfile := SameText(Name, VersionName + Suffix) or SameText(Name, ShortName + Suffix);
  Result := HasProfile or MatchText(Name, [VersionName, ShortName]);
end;

function FindDelphi(Name: string; const Profiles: string): Integer;
var
  RequestedProfiles: TArray<string>;
  Architecture: string;
  IsNewest, HasProfile: Boolean;
begin
  Name := Trim(Name);
  Architecture := TakeIDEArchitecture(Name);
  IsNewest := SameText(Name, DefaultDelphiVersion);
  RequestedProfiles := DelphiProfileList(Profiles);
  Result := -1;
  for var i := 0 to High(Delphis) do begin
    var D := Delphis[i];
    if (D.App = '') or ((Architecture <> '') and (D.X64 <> SameText(Architecture, 'x64'))) then
      Continue;
    HasProfile := False;
    if not (IsNewest or MatchesDelphiVersion(D, Name, HasProfile)) then
      Continue;
    if not (HasProfile or MatchText('All', RequestedProfiles) or MatchText(DelphiProfileName(D), RequestedProfiles)) then
      Continue;
    if not IsNewest then
      Exit(i);
    if (Result < 0) or (CompareDelphiVersions(D, Delphis[Result]) > 0) then
      Result := i;
  end;
end;

function Newest: Integer;
begin
  Result := FindDelphi(DefaultDelphiVersion);
end;

function IsDelphiVersionList(const Value: string): Boolean;
const
  Selector = '\A(?:All|Newest|Project|(?:XE[0-9]*|[0-9]+(?:\.(?:[0-9]+|x))?)(?:-[^:\\/*?]+)?)(?::x(?:86|64))?\z';
begin
  // Distinguish an optional positional version from the first filename or pattern.
  for var Item in Value.Split([',']) do
    if MatchText(ExtractFileExt(Trim(Item)), ['.bpl', '.dproj', '.dpr', '.dpk', '.groupproj'])
      or not TRegEx.IsMatch(Trim(Item), Selector, [roIgnoreCase]) then
      Exit(False);
  Result := Value <> '';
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

function ProjectDelphi(ProjectVersion: string; const Profiles: string): Integer;
var
  Code, NearestFormat, Distance, BestDistance: Integer;
  RequestedProfiles: TArray<string>;
begin
  RequestedProfiles := DelphiProfileList(Profiles);
  Code := ProjectCode(ProjectVersion);
  NearestFormat := MaxInt;
  for var F in ProjectFormats do
    NearestFormat := Min(NearestFormat, FormatDistance(Code, F));
  Result := -1;
  BestDistance := MaxInt;
  for var i := 0 to High(Delphis) do
    if (Delphis[i].App <> '') and (Delphis[i].Compiler >= 185) and (MatchText('All', RequestedProfiles) or MatchText(DelphiProfileName(Delphis[i]), RequestedProfiles)) then begin
      Distance := MaxInt;
      for var F in ProjectFormats do
        if FormatDistance(Code, F) = NearestFormat then
          Distance := Min(Distance, Abs(Delphis[i].Compiler - F.Compiler));
      if (Distance < BestDistance) or ((Distance = BestDistance) and ((Result < 0) or (CompareDelphiVersions(Delphis[i], Delphis[Result]) > 0))) then begin
        Result := i;
        BestDistance := Distance;
      end;
    end;
end;

{$ENDREGION}

end.

