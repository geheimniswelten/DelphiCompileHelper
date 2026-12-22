unit RegisterModel;

interface

uses
  System.Classes, DelphiCompileHelper.Installations, DelphiCompileHelper.Packages;

type
  TPackageRowKind = (rkPackage, rkMissingPackage, rkMissingInstallation, rkFileError);
  TPackageRow = record
    Kind: TPackageRowKind;
    Title, FileName, ErrorText, Status, VersionKey, Profile: string;
    Target: TPackageTarget;
    Info: TPackageInfo;
    Registration: TPackageRegistration;
    CanRegister, CanUnregister: Boolean;
  end;

procedure ParseRegisterArguments(Args, Files: TStrings; out Versions: string);
function BuildRegistrationRows(Files: TStrings; const Catalog: TArray<TDelphi>; const Versions: string): TArray<TPackageRow>;

implementation

uses
  System.SysUtils, System.StrUtils, System.Math, System.Generics.Collections,
  System.Generics.Defaults;

type
  TVersionRequest = record
    Delphi: TDelphi;
    Architecture: Integer;  // -1: both, 0: x86, 1: x64
  end;

procedure ParseRegisterArguments(Args, Files: TStrings; out Versions: string);
var
  Specs: TStringList;
  I, Separator: Integer;
  Arg, Option, Value: string;
  Options: Boolean;
begin
  Versions := '';
  Options := True;
  Specs := TStringList.Create;
  try
    I := 0;
    while I < Args.Count do begin
      Arg := Args[I];
      if Options and (Arg = '--') then
        Options := False
      else if Options and StartsStr('-', Arg) then begin
        Option := Copy(Arg, 2);
        Value := '';
        Separator := 1;
        while (Separator <= Length(Option)) and not CharInSet(Option[Separator], ['=', ':']) do
          Inc(Separator);
        if Separator <= Length(Option) then begin
          Value := Copy(Option, Separator + 1);
          SetLength(Option, Separator - 1);
        end;
        if not MatchText(Option, ['Version', 'Versions']) then
          raise EArgumentException.Create('Unbekannter Parameter: ' + Arg + '. Verwenden Sie -Versions 11,13 und BPL-Pfade.');
        if Value = '' then begin
          Inc(I);
          if I < Args.Count then
            Value := Args[I];
        end;
        if (Trim(Value) = '') or StartsStr('-', Value) then
          raise EArgumentException.Create('Wert für -Versions fehlt.');
        if Versions <> '' then
          Versions := Versions + ',';
        Versions := Versions + Value;
      end else if Options and (I = 0) and IsDelphiVersionList(Arg) then
        Versions := Arg
      else
        Specs.Add(Arg);
      Inc(I);
    end;
    ExpandPackageSpecs(Specs, Files);
  finally
    Specs.Free;
  end;
end;

function BaseName(const D: TDelphi): string;
begin
  Result := D.Name;
  if D.X64 and EndsText(':x64', Result) then
    SetLength(Result, Length(Result) - 4);
  if (D.Profile <> '') and EndsText('-' + D.Profile, Result) then
    SetLength(Result, Length(Result) - Length(D.Profile) - 1);
end;

function RowFor(const D: TDelphi; IncludeArchitecture: Boolean = True): TPackageRow;
var
  ProfileName: string;
begin
  Result := Default(TPackageRow);
  Result.Target.Key := D.Key;
  Result.Target.App := D.App;
  Result.Target.Root := D.Root;
  Result.Target.Compiler := D.Compiler;
  Result.Target.X64 := D.X64;
  Result.VersionKey := D.IDE;
  Result.Profile := D.Profile;
  Result.Target.Name := 'Delphi ' + BaseName(D);
  if D.Marketing <> '' then
    Result.Target.Name := Result.Target.Name + ' (' + D.Marketing + ')';
  if IncludeArchitecture then
    if D.X64 then
      Result.Target.Name := Result.Target.Name + ' · IDE x64'
    else
      Result.Target.Name := Result.Target.Name + ' · IDE x86';
  if D.Key <> '' then begin
    ProfileName := D.Profile;
    if ProfileName = '' then
      ProfileName := ExtractFileName(ExtractFileDir(D.Key));
    Result.Target.Name := Result.Target.Name + ' · Profil: ' + ProfileName;
  end;
end;

function ResolveVersion(Selector: string; const Catalog: TArray<TDelphi>): TVersionRequest;
var
  D: TDelphi;
  Name, Product, IDE: string;
  Parts: TArray<string>;
  Major, Minor, ProductMajor, Position: Integer;
begin
  Result := Default(TVersionRequest);
  Result.Architecture := -1;
  Selector := Trim(Selector);
  var Architecture := TakeIDEArchitecture(Selector);
  if Architecture <> '' then
    Result.Architecture := Ord(SameText(Architecture, 'x64'));
  if SameText(Selector, 'Newest') then begin
    for D in Catalog do
      if (D.App <> '') and ((Result.Architecture < 0) or (Ord(D.X64) = Result.Architecture)) and (D.Compiler > Result.Delphi.Compiler) then
        Result.Delphi := D;
    if Result.Delphi.Compiler = 0 then
      Result.Delphi.Name := 'Newest';
    Exit;
  end;
  for D in Catalog do begin
    Name := BaseName(D);
    if MatchText(Selector, [Name, ReplaceText(Name, '.x', '')]) then begin
      Result.Delphi := D;
      Result.Delphi.Name := Name;
      Result.Delphi.Profile := '';
      Result.Delphi.X64 := False;
      Exit;
    end;
  end;
  { Unknown future versions must also be selectable before they are installed. }
  Product := Selector;
  Position := Pos('-IDE', UpperCase(Product));
  IDE := '';
  if Position > 0 then begin
    IDE := Copy(Product, Position + 4);
    SetLength(Product, Position - 1);
  end;
  if EndsText('.x', Product) then
    SetLength(Product, Length(Product) - 2);
  if not TryStrToInt(Product, ProductMajor) or (ProductMajor < 13) or (ProductMajor > 9975) then
    raise EArgumentException.Create('Unbekannte Delphi-Version: ' + Selector);
  Major := ProductMajor + 24;
  Minor := 0;
  if IDE <> '' then begin
    Parts := IDE.Split(['.']);
    if (Length(Parts) <> 2) or not TryStrToInt(Parts[0], Major) or not TryStrToInt(Parts[1], Minor)
        or (Major <> ProductMajor + 24) or (Minor < 0) or (Minor > 9) then
      raise EArgumentException.Create('Ungültige Delphi-/IDE-Version: ' + Selector);
  end;
  Result.Delphi.Compiler := Major * 10 + Minor;
  Result.Delphi.IDE := Format('%d.%d', [Major, Minor]);
  Result.Delphi.Name := IntToStr(ProductMajor) + '.x';
  if Minor <> 0 then
    Result.Delphi.Name := Result.Delphi.Name + '-IDE' + Result.Delphi.IDE;
end;

function DelphiForCompiler(Compiler: Integer; const Catalog: TArray<TDelphi>): TDelphi;
begin
  for var D in Catalog do
    if D.Compiler = Compiler then begin
      Result := D;
      Result.Name := BaseName(D);
      Result.Profile := '';
      Result.Key := '';
      Result.App := '';
      Exit;
    end;
  Result := Default(TDelphi);
  Result.Compiler := Compiler;
  Result.IDE := Format('%d.%d', [Compiler div 10, Compiler mod 10]);
  if Compiler >= 370 then begin
    Result.Name := IntToStr(Compiler div 10 - 24) + '.x';
    if Compiler mod 10 <> 0 then
      Result.Name := Result.Name + '-IDE' + Result.IDE;
  end else
    Result.Name := 'Compiler ' + Result.IDE;
end;

function BuildRegistrationRows(Files: TStrings; const Catalog: TArray<TDelphi>; const Versions: string): TArray<TPackageRow>;
var
  Rows: TList<TPackageRow>;
  Requests: TList<TVersionRequest>;
  MatchedTargets: TDictionary<string, Boolean>;
  IncludeAll, Found, Duplicate: Boolean;
  Request, Existing: TVersionRequest;
  D: TDelphi;
  FileName, ErrorText, Selector: string;
  Info: TPackageInfo;
  R: TPackageRow;

  function MatchesRequest(const Req: TVersionRequest; Compiler: Integer; X64: Boolean): Boolean;
  begin
    Result := (Req.Delphi.Compiler = Compiler) and ((Req.Architecture < 0) or (Req.Architecture = Ord(X64)));
  end;

  function Selected(Compiler: Integer; X64: Boolean): Boolean;
  begin
    if IncludeAll then
      Exit(True);
    for var Req in Requests do
      if MatchesRequest(Req, Compiler, X64) then
        Exit(True);
    Result := False;
  end;

  function IsInstalled(const Req: TVersionRequest): Boolean;
  begin
    for var Installation in Catalog do
      if (Installation.App <> '') and MatchesRequest(Req, Installation.Compiler, Installation.X64) then
        Exit(True);
    Result := False;
  end;

  function MissingRequestCovers(Compiler: Integer; X64: Boolean): Boolean;
  begin
    for var Req in Requests do
      if MatchesRequest(Req, Compiler, X64) and not IsInstalled(Req) then
        Exit(True);
    Result := False;
  end;

  function TargetKey(const Installation: TDelphi): string;
  begin
    Result := LowerCase(Installation.Key) + '|' + IntToStr(Ord(Installation.X64));
  end;

  function AddFileRow(const Installation: TDelphi; OnlyRegistered: Boolean): Boolean;
  var
    Row: TPackageRow;
  begin
    Result := False;
    Row := RowFor(Installation);
    Row.FileName := FileName;
    Row.Info := Info;
    Row.ErrorText := ErrorText;
    Row.Kind := rkPackage;
    try
      Row.Registration := ReadPackageRegistration(Row.Target, FileName, True);
      if OnlyRegistered and (Row.Registration.RegisteredPath = '') then
        Exit;
      Row.CanUnregister := Row.Registration.RegisteredPath <> '';
      Row.CanRegister := (ErrorText = '') and Info.DesignTime and (Info.Compiler <> 0)
        and (Info.Compiler = Installation.Compiler) and (Info.X64 = Installation.X64);
      if not FileExists(FileName) then begin
        Row.Kind := rkFileError;
        Row.Status := 'Package fehlt';
      end else if ErrorText <> '' then begin
        Row.Kind := rkFileError;
        Row.Status := 'Fehler: ' + ErrorText;
      end else if not Info.DesignTime then
        Row.Status := 'Nur Laufzeit-Package'
      else if Info.Compiler = 0 then
        Row.Status := 'Compiler-Version nicht erkennbar'
      else if Row.Registration.Registered then begin
        if not SameText(Row.Registration.RegisteredPath, FileName) then
          Row.Status := 'Anderer Pfad registriert: ' + Row.Registration.RegisteredPath
        else if Row.Registration.Enabled then
          Row.Status := 'Registriert'
        else
          Row.Status := 'Registriert, deaktiviert';
      end else
        Row.Status := 'Nicht registriert';
    except
      on E: Exception do begin
        Row.Status := 'Registry-Fehler: ' + E.Message;
        Row.CanRegister := False;
        Row.CanUnregister := False;
      end;
    end;
    Rows.Add(Row);
    MatchedTargets.AddOrSetValue(TargetKey(Installation), True);
    Result := True;
  end;

begin
  Rows := TList<TPackageRow>.Create;
  Requests := TList<TVersionRequest>.Create;
  MatchedTargets := TDictionary<string, Boolean>.Create;
  try
    IncludeAll := Trim(Versions) = '';
    if not IncludeAll then
      for Selector in Versions.Split([',']) do begin
        if Trim(Selector) = '' then
          raise EArgumentException.Create('Leere Delphi-Version in -Versions.');
        if SameText(Trim(Selector), 'All') then begin
          IncludeAll := True;
          Continue
        end;
        Request := ResolveVersion(Selector, Catalog);
        Duplicate := False;
        for Existing in Requests do
          if (Existing.Delphi.Compiler = Request.Delphi.Compiler) and (Existing.Architecture = Request.Architecture) then
            Duplicate := True;
        if not Duplicate then
          Requests.Add(Request);
      end;

    { One missing requested IDE is enough, independent of the number of BPLs. }
    for Request in Requests do
      if not IsInstalled(Request) then begin
        Duplicate := False;
        if Request.Architecture >= 0 then
          for Existing in Requests do
            if (Existing.Delphi.Compiler = Request.Delphi.Compiler) and (Existing.Architecture < 0) then
              Duplicate := True;
        if Duplicate then
          Continue;
        D := Request.Delphi;
        D.Key := '';
        D.Profile := '';
        D.X64 := Request.Architecture = 1;
        R := RowFor(D, Request.Architecture >= 0);
        R.Kind := rkMissingInstallation;
        R.Title := 'Angeforderte Delphi-IDE';
        R.Status := 'Installation fehlt';
        Rows.Add(R);
      end;

    for var Spec in Files do begin
      FileName := ExpandFileName(Spec);
      ErrorText := '';
      Info := Default(TPackageInfo);
      try
        Info := ReadPackageInfo(FileName)
      except
        on E: Exception do
          ErrorText := E.Message
      end;
      Found := False;
      if (ErrorText <> '') or (Info.Compiler = 0) then begin
        { Missing/broken files still need their existing registrations for removal. }
        for D in Catalog do
          if (D.App <> '') and Selected(D.Compiler, D.X64) then
            if AddFileRow(D, True) then Found := True;
        if not Found then begin
          R := Default(TPackageRow);
          R.Kind := rkFileError;
          R.FileName := FileName;
          R.ErrorText := ErrorText;
          R.Info := Info;
          R.Target.Name := 'Zuordnung nicht möglich';
          if not FileExists(FileName) then
            R.Status := 'Package fehlt'
          else if ErrorText <> '' then
            R.Status := 'Fehler: ' + ErrorText
          else
            R.Status := 'Compiler-Version nicht erkennbar';
          Rows.Add(R);
        end;
        Continue;
      end;
      if not Selected(Info.Compiler, Info.X64) then
        Continue;
      for D in Catalog do
        if (D.App <> '') and (D.Compiler = Info.Compiler) and (D.X64 = Info.X64) then
          if AddFileRow(D, False) then
            Found := True;
      if not Found and not MissingRequestCovers(Info.Compiler, Info.X64) then begin
        D := DelphiForCompiler(Info.Compiler, Catalog);
        D.X64 := Info.X64;
        R := RowFor(D);
        R.Kind := rkMissingInstallation;
        R.FileName := FileName;
        R.Info := Info;
        R.Status := 'Installation fehlt';
        Rows.Add(R);
      end;
    end;

    for D in Catalog do
      if (D.App <> '') and Selected(D.Compiler, D.X64) and not MatchedTargets.ContainsKey(TargetKey(D)) then begin
        R := RowFor(D);
        R.Kind := rkMissingPackage;
        R.Title := 'Kein passendes Package';
        R.Status := 'Package fehlt';
        Rows.Add(R);
      end;
    Rows.Sort(TComparer<TPackageRow>.Construct(
      function(const Left, Right: TPackageRow): Integer
      begin
        Result := CompareValue(Left.Target.Compiler, Right.Target.Compiler);
        if Result = 0 then Result := CompareText(Left.VersionKey, Right.VersionKey);
        if Result = 0 then Result := CompareText(Left.FileName, Right.FileName);
        if Result = 0 then Result := CompareText(Left.Profile, Right.Profile);
        if Result = 0 then Result := CompareValue(Ord(Left.Target.X64), Ord(Right.Target.X64));
        if Result = 0 then Result := CompareText(Left.Target.Key, Right.Target.Key);
      end));
    Result := Rows.ToArray;
  finally
    MatchedTargets.Free;
    Requests.Free;
    Rows.Free;
  end;
end;

end.

