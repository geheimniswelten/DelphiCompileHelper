unit DelphiCompileHelper.VersionFiles;

interface

uses
  System.Classes;

procedure ProcessVersionCommand(Args: TStrings);

implementation

uses
  Winapi.Windows, System.IOUtils, System.RegularExpressions, System.StrUtils,
  System.SysUtils, System.Variants, System.Win.ComObj,
  DelphiCompileHelper.VersionBinary, DelphiCompileHelper.VersionRC,
  DelphiCompileHelper.VersionProject;

type
  TVersionField = (vfFile, vfProduct);
  TVersionSelection = set of TVersionField;
  TVersionParts = array[0..3] of Word;

const
  BothVersions: TVersionSelection = [vfFile, vfProduct];

function ParseVersion(const Value: string; out Parts: TVersionParts): Boolean;
begin
  if not TRegEx.IsMatch(Value, '\A[0-9]+(?:\.[0-9]+){3}\z') then
    Exit(False);
  var Fields := Value.Split(['.']);
  for var I := Low(Parts) to High(Parts) do begin
    var Number: Integer;
    if not TryStrToInt(Fields[I], Number) or (Number < 0) or (Number > High(Word)) then
      Exit(False);
    Parts[I] := Number;
  end;
  Result := True;
end;

function SameVersion(const A, B: string): Boolean;
var
  PartsA, PartsB: TVersionParts;
begin
  if (A = '') or (B = '') then
    Exit(False);
  if A = B then
    Exit(True);
  Result := ParseVersion(A, PartsA) and ParseVersion(B, PartsB)
    and CompareMem(@PartsA, @PartsB, SizeOf(TVersionParts));
end;

function IncrementVersion(const Value, FieldName: string; const Increments: TVersionParts): string;
var
  Parts: TVersionParts;
begin
  if not ParseVersion(Value, Parts) then
    raise EInvalidOpException.Create('Cannot increment ' + FieldName + ': ' + Value);
  var Fields := Value.Split(['.']);
  for var I := Low(Parts) to High(Parts) do begin
    var Updated := Integer(Parts[I]) + Increments[I];
    if Updated > High(Word) then
      raise EInvalidOpException.Create(FieldName + ' would exceed 65535 in component ' + IntToStr(I + 1) + '.');
    var Digits := IntToStr(Updated);
    if Length(Digits) < Length(Fields[I]) then
      Digits := StringOfChar('0', Length(Fields[I]) - Length(Digits)) + Digits;
    Fields[I] := Digits;
  end;
  Result := string.Join('.', Fields);
end;

function ResolveSetVersion(const Value, Previous, FieldName: string; Timestamp: TDateTime): string;
var
  NewParts, OldParts: TVersionParts;
  Fields: TArray<string>;
  BuildCounter, DailyCounter: Boolean;
begin
  Fields := Value.Split(['.']);
  if Length(Fields) <> Length(NewParts) then
    raise EArgumentException.Create('Expected four components in the version or date template: ' + Value);

  BuildCounter := MatchText(Fields[3], ['build', 'b']);
  DailyCounter := MatchText(Fields[3], ['count', 'c']);
  if BuildCounter or DailyCounter then
    Fields[3] := '0';

  for var I := Low(Fields) to High(Fields) do begin
    var Field := LowerCase(Fields[I]);
    if Field = 'y' then
      Field := 'yyyy'
    else if MatchStr(Field, ['mm', 'dd', 'hh', 'nn', 'ss', 'zzz']) then
      Field := Copy(Field, 1, 1);
    // Format components separately so m always denotes the month, even after h.
    if MatchStr(Field, ['yyyy', 'yy', 'm', 'd', 'h', 'n', 's', 'z']) then
      Fields[I] := FormatDateTime(Field, Timestamp);
  end;

  Result := string.Join('.', Fields);
  if not ParseVersion(Result, NewParts) then
    raise EArgumentException.Create('Invalid version or date template: ' + Value);

  if not (BuildCounter or DailyCounter) then
    Exit;
  if not ParseVersion(Previous, OldParts) then begin
    if DailyCounter then
      Exit;
    raise EInvalidOpException.Create('Cannot increment the build component of ' + FieldName + ': ' + Previous);
  end;
  if DailyCounter and not CompareMem(@OldParts, @NewParts, 3 * SizeOf(Word)) then
    Exit;
  if OldParts[3] = High(Word) then
    raise EInvalidOpException.Create(FieldName + ' would exceed 65535 in component 4.');

  Fields[3] := IntToStr(Integer(OldParts[3]) + 1);
  Result := string.Join('.', Fields);
end;

function ReadVersions(const FileName: string; out FileVersion, ProductVersion: string): Boolean;
begin
  var Ext := ExtractFileExt(FileName);
  if SameText(Ext, '.rc') then
    Result := ReadRCVersions(FileName, FileVersion, ProductVersion)
  else if SameText(Ext, '.dproj') then
    Result := ReadProjectVersions(FileName, FileVersion, ProductVersion)
  else if MatchText(Ext, ['.exe', '.dll', '.bpl', '.res', '.dres']) then
    Result := ReadBinaryVersions(FileName, FileVersion, ProductVersion)
  else
    raise EArgumentException.Create('Unsupported version file type: ' + Ext);
end;

function ResourcePath(const Name, Owner: string): string;
begin
  Result := Name;
  if (Length(Result) >= 2) and CharInSet(Result[1], ['''', '"'])
      and (Result[1] = Result[Length(Result)]) then
    Result := Copy(Result, 2, Length(Result) - 2);
  if Result = '' then
    Exit;
  var BaseName := ChangeFileExt(ExtractFileName(Owner), '');
  Result := ReplaceText(Result, '$(MSBuildProjectName)', BaseName);
  if StartsText('*.', Result) then
    Result := BaseName + Copy(Result, 2, MaxInt);
  if ContainsText(Result, '$(') then
    Exit('');
  if not TPath.IsPathRooted(Result) then
    Result := TPath.Combine(ExtractFilePath(Owner), Result);
  Result := ExpandFileName(Result);
end;

procedure AddResource(const Path: string; Scripts, Resources: TStrings);
begin
  if (Path = '') or not FileExists(Path) then
    Exit;
  var Ext := ExtractFileExt(Path);
  if SameText(Ext, '.rc') and (Scripts.IndexOf(Path) < 0) then
    Scripts.Add(Path)
  else if MatchText(Ext, ['.res', '.dres']) and (Resources.IndexOf(Path) < 0) then
    Resources.Add(Path);
end;

function ReadProjectSources(const Project: string; Scripts, Resources: TStrings): string;
var
  Doc, Nodes, Node: OleVariant;
  Name: string;
begin
  Result := '';
  Doc := CreateOleObject('Msxml2.DOMDocument.6.0');
  Doc.async := False;
  Doc.resolveExternals := False;
  if not Doc.load(Project) then
    raise EInvalidOpException.Create('Cannot read ' + Project + ': ' + VarToStr(Doc.parseError.reason));
  Nodes := Doc.selectNodes('/*/*[local-name()="PropertyGroup" and not(@Condition)]'
    + '/*[local-name()="MainSource" and not(@Condition)]');
  for var I := 0 to Integer(Nodes.length) - 1 do
    Result := ResourcePath(Trim(VarToStr(Nodes.item(I).text)), Project);

  Nodes := Doc.selectNodes('/*/*[local-name()="ItemGroup" and not(@Condition)]'
    + '/*[local-name()="RcCompile" and not(@Condition)]');
  for var I := 0 to Integer(Nodes.length) - 1 do begin
    Node := Nodes.item(I);
    Name := ResourcePath(Trim(VarToStr(Node.getAttribute('Include'))), Project);
    AddResource(Name, Scripts, Resources);
  end;
end;

procedure ReadSourceResources(const Source: string; Scripts, Resources: TStrings);
const
  PascalToken = '''(?:''''|[^''])*''|//[^\r\n]*|\{[^}]*\}|\(\*[\s\S]*?\*\)';
  ResourceName = '(?:''(?:''''|[^''])*''|"[^"]*"|[^\s]+)';
  ResourceDirective = '\A\s*(?:R|RESOURCE)\s+(' + ResourceName
    + ')(?:\s+(' + ResourceName + '))?\s*\z';
var
  Directive: string;
  Match: TMatch;
  Depth: Integer;
begin
  Depth := 0;
  for var Token in TRegEx.Matches(TFile.ReadAllText(Source), PascalToken) do begin
    if StartsStr('{$', Token.Value) then
      Directive := Copy(Token.Value, 3, Token.Length - 3)
    else if StartsStr('(*$', Token.Value) then
      Directive := Copy(Token.Value, 4, Token.Length - 5)
    else
      Continue;
    if TRegEx.IsMatch(Directive, '\A\s*(?:IF|IFDEF|IFNDEF|IFOPT)\b', [roIgnoreCase]) then
      Inc(Depth)
    else if TRegEx.IsMatch(Directive, '\A\s*(?:ENDIF|IFEND)\b', [roIgnoreCase]) then begin
      if Depth > 0 then Dec(Depth);
    end else if Depth = 0 then begin
      Match := TRegEx.Match(Directive, ResourceDirective, [roIgnoreCase]);
      if not Match.Success then
        Continue;
      var Compiled := ResourcePath(Match.Groups[1].Value, Source);
      var Script := '';
      if Match.Groups.Count > 2 then
        Script := ResourcePath(Match.Groups[2].Value, Source);
      if Script <> '' then
        AddResource(Script, Scripts, Resources)
      else begin
        AddResource(Compiled, Scripts, Resources);
        if MatchText(ExtractFileExt(Compiled), ['.res', '.dres']) then
          AddResource(ChangeFileExt(Compiled, '.rc'), Scripts, Resources);
      end;
    end;
  end;
end;

function OnlyVersionResource(Candidates: TStrings; out FileVersion, ProductVersion: string): string;
var
  CurrentFile, CurrentProduct: string;
begin
  Result := '';
  for var Candidate in Candidates do
    if ReadVersions(Candidate, CurrentFile, CurrentProduct) then begin
      if Result <> '' then
        raise EInvalidOpException.Create('Multiple project resources contain version information. Specify a resource directly.');
      Result := Candidate;
      FileVersion := CurrentFile;
      ProductVersion := CurrentProduct;
    end;
end;

function FindVersionSource(const Input: string; out FileVersion, ProductVersion: string): string;
var
  Project, Source, Ext: string;
  Scripts, Resources: TStringList;
begin
  Ext := ExtractFileExt(Input);
  if not MatchText(Ext, ['.dproj', '.dpr', '.dpk']) then begin
    if ReadVersions(Input, FileVersion, ProductVersion) then
      Exit(Input);
    Exit('');
  end;

  Project := ChangeFileExt(Input, '.dproj');
  if FileExists(Project) and ReadVersions(Project, FileVersion, ProductVersion) then
    Exit(Project);

  Scripts := TStringList.Create;
  Resources := TStringList.Create;
  try
    Source := '';
    if FileExists(Project) then
      Source := ReadProjectSources(Project, Scripts, Resources);
    if MatchText(Ext, ['.dpr', '.dpk']) then
      Source := Input
    else if Source = '' then begin
      Source := ChangeFileExt(Input, '.dpr');
      if not FileExists(Source) then
        Source := ChangeFileExt(Input, '.dpk');
    end;
    if FileExists(Source) then
      ReadSourceResources(Source, Scripts, Resources)
    else
      for var ResourceExt in ['.rc', '.res', '.dres'] do
        AddResource(ChangeFileExt(Input, ResourceExt), Scripts, Resources);

    Result := OnlyVersionResource(Scripts, FileVersion, ProductVersion);
    if Result = '' then
      Result := OnlyVersionResource(Resources, FileVersion, ProductVersion)
    else begin
      var ScriptBase := ChangeFileExt(Result, '');
      for var I := Resources.Count - 1 downto 0 do
        if SameText(ChangeFileExt(Resources[I], ''), ScriptBase) then
          Resources.Delete(I);
      var OtherFile, OtherProduct: string;
      if OnlyVersionResource(Resources, OtherFile, OtherProduct) <> '' then
        raise EInvalidOpException.Create('Multiple project resources contain version information. Specify a resource directly.');
    end;
  finally
    Resources.Free;
    Scripts.Free;
  end;
end;

function SameBytes(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) = Length(B)) and CompareMem(Pointer(A), Pointer(B), Length(A));
end;

procedure ChangeVersions(const FileName, FileVersion, ProductVersion: string; const Original: TBytes);
var
  Updated: TBytes;
  Temp: string;
begin
  var Ext := ExtractFileExt(FileName);
  if SameText(Ext, '.dproj') then
    Updated := EditProjectVersions(FileName, FileVersion, ProductVersion)
  else if SameText(Ext, '.rc') then
    Updated := EditRCVersions(FileName, FileVersion, ProductVersion)
  else
    Updated := EditBinaryVersions(FileName, FileVersion, ProductVersion);
  if SameBytes(Original, Updated) then
    Exit;
  Temp := TPath.Combine(ExtractFilePath(FileName), TGUID.NewGuid.ToString + '.tmp');
  try
    TFile.WriteAllBytes(Temp, Updated);
    if not SameBytes(Original, TFile.ReadAllBytes(FileName)) then
      raise EInvalidOpException.Create('Version file changed during the operation: ' + FileName);
    if not ReplaceFile(PChar(FileName), PChar(Temp), nil, 0, nil, nil) then
      RaiseLastOSError;
  finally
    if FileExists(Temp) then
      TFile.Delete(Temp);
  end;
end;

procedure WriteVersions(Selection: TVersionSelection; const FileVersion, ProductVersion: string);
begin
  if (vfFile in Selection) and (FileVersion = '') then
    raise EInvalidOpException.Create('FileVersion is not present.');
  if (vfProduct in Selection) and (ProductVersion = '') then
    raise EInvalidOpException.Create('ProductVersion is not present.');
  if Selection = BothVersions then begin
    WriteLn('FileVersion=', FileVersion);
    WriteLn('ProductVersion=', ProductVersion);
  end else if vfFile in Selection then
    WriteLn(FileVersion)
  else
    WriteLn(ProductVersion);
end;

procedure ProcessVersionCommand(Args: TStrings);
var
  Input, Source, FileVersion, ProductVersion, Arg: string;
  Selection: TVersionSelection;
  GetOnly, Increment, UseDate: Boolean;
  Positionals: TArray<string>;
  Values: array[TVersionField] of string;
  Parts: array[TVersionField] of TVersionParts;
  Original: TBytes;
begin
  GetOnly := SameText(Args[0], '-GetVersion');
  Increment := SameText(Args[0], '-IncVersion');
  UseDate := False;
  Selection := [];
  for var I := 1 to Args.Count - 1 do begin
    Arg := Args[I];
    if not StartsStr('-', Arg) then
      Positionals := Positionals + [Arg]
    else if MatchText(Arg, ['-File', '-FileVersion']) then
      Include(Selection, vfFile)
    else if MatchText(Arg, ['-Product', '-ProductVersion']) then
      Include(Selection, vfProduct)
    else if SameText(Arg, '-Both') then
      Selection := BothVersions
    else if SameText(Arg, '-Date') and not (GetOnly or Increment) then
      UseDate := True
    else
      raise EArgumentException.Create('Unknown version option: ' + Arg);
  end;

  var Count := Length(Positionals);
  if (Count = 0) or (Count > 3) or ((GetOnly or UseDate) and (Count <> 1))
      or (not (GetOnly or Increment or UseDate) and (Count < 2)) then
    raise EArgumentException.Create('Expected -GetVersion <file>, -SetVersion <version> [product version] <file>,'
      + ' -SetVersion -Date <file> or -IncVersion [mask [product mask]] <file>.');

  if not GetOnly then begin
    if UseDate then
      Values[vfFile] := 'yyyy.mm.dd.build'
    else if Count = 1 then
      Values[vfFile] := '0.1.0.0'
    else
      Values[vfFile] := Positionals[0];
    Values[vfProduct] := Values[vfFile];
    if Count = 3 then begin
      if (Selection <> []) and (Selection <> BothVersions) then
        raise EArgumentException.Create('Two values select both FileVersion and ProductVersion.');
      Selection := BothVersions;
      Values[vfProduct] := Positionals[1];
    end;
    if Increment then
      for var Field := Low(TVersionField) to High(TVersionField) do
        if not ParseVersion(Values[Field], Parts[Field]) then
          raise EArgumentException.Create('Expected four decimal version components between 0 and 65535: ' + Values[Field]);
  end;

  Input := ExpandFileName(Positionals[Count - 1]);
  if not FileExists(Input) then
    raise EArgumentException.Create('File not found: ' + Input);
  if not GetOnly and MatchText(ExtractFileExt(Input), ['.exe', '.dll', '.bpl']) then
    raise EArgumentException.Create('Specify the project, RC, RES or DRES file to change a version.');

  Source := FindVersionSource(Input, FileVersion, ProductVersion);
  if Source = '' then
    raise EInvalidOpException.Create('No version information found in ' + Input + '.');

  if GetOnly then begin
    if Selection = [] then Selection := [vfFile];
    WriteVersions(Selection, FileVersion, ProductVersion);
    Exit;
  end;

  Original := TFile.ReadAllBytes(Source);
  if not ReadVersions(Source, FileVersion, ProductVersion) then
    raise EInvalidOpException.Create('No version information found in ' + Source + '.');
  if Selection = [] then begin
    if SameVersion(FileVersion, ProductVersion) then Selection := BothVersions
    else Selection := [vfFile];
  end;
  var Timestamp := Now;
  if vfFile in Selection then begin
    if Increment then
      FileVersion := IncrementVersion(FileVersion, 'FileVersion', Parts[vfFile])
    else FileVersion := ResolveSetVersion(Values[vfFile], FileVersion, 'FileVersion', Timestamp);
  end else FileVersion := '';
  if vfProduct in Selection then begin
    if Increment then
      ProductVersion := IncrementVersion(ProductVersion, 'ProductVersion', Parts[vfProduct])
    else ProductVersion := ResolveSetVersion(Values[vfProduct], ProductVersion, 'ProductVersion', Timestamp);
  end else ProductVersion := '';
  ChangeVersions(Source, FileVersion, ProductVersion, Original);
  if not ReadVersions(Source, FileVersion, ProductVersion) then
    raise EInvalidOpException.Create('Cannot read the updated version information in ' + Source + '.');
  WriteVersions(Selection, FileVersion, ProductVersion);
end;

end.
