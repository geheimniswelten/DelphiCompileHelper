unit DelphiCompileHelper.VersionProject;

interface

uses
  System.SysUtils;

function ReadProjectVersions(const FileName: string; out FileVersion, ProductVersion: string): Boolean;
function EditProjectVersions(const FileName, FileVersion, ProductVersion: string): TBytes;

implementation

uses
  System.Classes, System.IOUtils, System.RegularExpressions, System.StrUtils, System.Variants,
  Xml.XMLDoc, Xml.XMLIntf, Xml.Win.msxmldom;

const
  MSBuildNamespace = 'http://schemas.microsoft.com/developer/msbuild/2003';
  KeysProperty = 'VerInfo_Keys';
  UnknownValue = #1;
  DefaultVersion = '1.0.0.0';

type
  TCondition = (coFalse, coTrue, coUnknown);

  TProjectVersionInfo = record
    Document: IXMLDocument;
    KeysNode, LastGroup: IXMLNode;
    Config, Platform, Keys, FileVersion, ProductVersion: string;
    AutoGenerate, Active: Boolean;
  end;

function IsElement(const Parent, Node: IXMLNode; const Name: string): Boolean;
begin
  Result := (Node.NodeType = ntElement) and (Node.NamespaceURI = Parent.NamespaceURI)
    and (Node.LocalName = Name);
end;

function ExpandProperties(const Value: string; Properties: TStrings; KeepMissing: Boolean): string;
var
  Offset, Index: Integer;
begin
  if not ContainsStr(Value, '$(') then
    Exit(Value);
  Result := '';
  Offset := 1;
  for var M in TRegEx.Matches(Value, '\$\(([A-Za-z0-9._-]+)\)') do begin
    Result := Result + Copy(Value, Offset, M.Index - Offset);
    Index := Properties.IndexOfName(M.Groups[1].Value);
    if Index >= 0 then
      Result := Result + Properties.ValueFromIndex[Index]
    else if KeepMissing then
      Result := Result + M.Value;
    Offset := M.Index + M.Length;
  end;
  Result := Result + Copy(Value, Offset, MaxInt);
end;

function AndCondition(Left, Right: TCondition): TCondition;
begin
  if (Left = coFalse) or (Right = coFalse) then
    Exit(coFalse);
  if (Left = coUnknown) or (Right = coUnknown) then
    Exit(coUnknown);
  Result := coTrue;
end;

function OrCondition(Left, Right: TCondition): TCondition;
begin
  if (Left = coTrue) or (Right = coTrue) then
    Exit(coTrue);
  if (Left = coUnknown) or (Right = coUnknown) then
    Exit(coUnknown);
  Result := coFalse;
end;

// Evaluate the comparisons and grouping emitted by Delphi for project properties.
// Other MSBuild predicates are unknown and may not override version metadata.
function EvaluateCondition(const Condition: string; Properties: TStrings): TCondition;
var
  Rest: string;

  function Take(const Token: string): Boolean;
  begin
    Rest := TrimLeft(Rest);
    Result := StartsText(Token, Rest);
    if Result then
      Delete(Rest, 1, Length(Token));
  end;

  function ParseOr: TCondition; forward;

  function ParseAtom: TCondition;
  var
    Compare: TMatch;
    Left, Right: string;
  begin
    if Take('(') then begin
      Result := ParseOr;
      if not Take(')') then
        Result := coUnknown;
      Exit;
    end;
    Compare := TRegEx.Match(Rest, '^([''"])(.*?)\1\s*(==|!=)\s*([''"])(.*?)\4', [roSingleLine]);
    if not Compare.Success then
      Exit(coUnknown);
    Delete(Rest, 1, Compare.Length);
    Left := ExpandProperties(Compare.Groups[2].Value, Properties, False);
    Right := ExpandProperties(Compare.Groups[5].Value, Properties, False);
    if ContainsStr(Left + Right, '$(') or ContainsStr(Left + Right, UnknownValue)
        or ContainsStr(Left + Right, '@(') or ContainsStr(Left + Right, '%(') then
      Exit(coUnknown);
    if SameText(Left, Right) = (Compare.Groups[3].Value = '==') then
      Result := coTrue
    else
      Result := coFalse;
  end;

  function ParseAnd: TCondition;
  begin
    Result := ParseAtom;
    while Take('and') do
      Result := AndCondition(Result, ParseAtom);
  end;

  function ParseOr: TCondition;
  begin
    Result := ParseAnd;
    while Take('or') do
      Result := OrCondition(Result, ParseAnd);
  end;

begin
  Rest := Trim(Condition);
  if Rest = '' then
    Exit(coTrue);
  Result := ParseOr;
  if Trim(Rest) <> '' then
    Result := coUnknown;
end;

procedure ApplyProperty(Properties: TStrings; const Name, Value: string);
var
  Index: Integer;
begin
  Index := Properties.IndexOfName(Name);
  if Index < 0 then
    Properties.Add(Name + '=' + Value)
  else
    Properties.ValueFromIndex[Index] := Value;
end;

procedure CollectProperties(var Info: TProjectVersionInfo; Properties: TStrings);
var
  Root, Group, Node: IXMLNode;
  GroupCondition, Condition: TCondition;
  Name, Value: string;
begin
  Root := Info.Document.DocumentElement;
  for var I := 0 to Root.ChildNodes.Count - 1 do begin
    Group := Root.ChildNodes[I];
    if not IsElement(Root, Group, 'PropertyGroup') then
      Continue;
    Info.LastGroup := Group;
    GroupCondition := EvaluateCondition(VarToStr(Group.Attributes['Condition']), Properties);
    if GroupCondition = coFalse then
      Continue;
    for var J := 0 to Group.ChildNodes.Count - 1 do begin
      Node := Group.ChildNodes[J];
      if (Node.NodeType <> ntElement) or (Node.NamespaceURI <> Root.NamespaceURI) then
        Continue;
      Name := Node.LocalName;
      Condition := AndCondition(GroupCondition,
        EvaluateCondition(VarToStr(Node.Attributes['Condition']), Properties));
      if Condition = coFalse then
        Continue;
      if Condition = coUnknown then
        Value := UnknownValue
      else if SameText(Name, KeysProperty) then begin
        Info.KeysNode := Node;
        Value := ReplaceText(Node.Text, '$(' + KeysProperty + ')', Properties.Values[KeysProperty]);
      end else
        Value := ExpandProperties(Trim(Node.Text), Properties, True);
      ApplyProperty(Properties, Name, Value);
    end;
  end;
end;

function KeyName(const Item: string): string;
var
  Separator: Integer;
begin
  Separator := Pos('=', Item);
  Result := Trim(Copy(Item, 1, Separator - 1));
end;

function ReadVersionKey(const Keys, Name: string; Properties: TStrings): string;
var
  Value: string;
begin
  for var Item in Keys.Split([';']) do
    if SameText(KeyName(Item), Name) then begin
      Value := Trim(Copy(Item, Pos('=', Item) + 1, MaxInt));
      Value := ExpandProperties(Value, Properties, True);
      if ContainsStr(Value, '$(') or ContainsStr(Value, UnknownValue)
          or ContainsStr(Value, '@(') or ContainsStr(Value, '%(') then
        raise EArgumentException.Create('Cannot resolve ' + Name + ' in the DPROJ: ' + Value);
      if Value <> '' then
        Exit(Value);
      Break;
    end;
  Result := DefaultVersion;
end;

function LoadProject(const Data: TBytes; const FileName: string): TProjectVersionInfo;
var
  Input: TBytesStream;
  Root: IXMLNode;
  Properties: TStringList;
  Enabled: string;
begin
  Result := Default(TProjectVersionInfo);
  Result.Document := TXMLDocument.Create(nil);
  Result.Document.ParseOptions := [poPreserveWhiteSpace];
  Input := TBytesStream.Create(Data);
  try
    Result.Document.LoadFromStream(Input);
  finally
    Input.Free;
  end;
  Root := Result.Document.DocumentElement;
  if (Root = nil) or (Root.LocalName <> 'Project') or
    ((Root.NamespaceURI <> MSBuildNamespace) and (Root.NamespaceURI <> '')) then
    raise EArgumentException.Create('Expected an MSBuild Project: ' + FileName);

  Properties := TStringList.Create;
  try
    Properties.CaseSensitive := False;
    Properties.Values['MSBuildProjectName'] := ChangeFileExt(ExtractFileName(FileName), '');
    CollectProperties(Result, Properties);
    if (Properties.Values['Config'] = '') or (Properties.Values['Platform'] = '') then begin
      Result.Config := Properties.Values['Config'];
      Result.Platform := Properties.Values['Platform'];
      if Result.Config = '' then Result.Config := 'Debug';
      if Result.Platform = '' then Result.Platform := 'Win32';
      Properties.Clear;
      Properties.Values['MSBuildProjectName'] := ChangeFileExt(ExtractFileName(FileName), '');
      Properties.Values['Config'] := Result.Config;
      Properties.Values['Platform'] := Result.Platform;
      Result.KeysNode := nil;
      CollectProperties(Result, Properties);
    end;
    Result.Config := Properties.Values['Config'];
    Result.Platform := Properties.Values['Platform'];
    if ContainsStr(Result.Config + Result.Platform, UnknownValue)
        or ContainsStr(Result.Config + Result.Platform, '$(') then
      raise EArgumentException.Create('Cannot determine the saved DPROJ configuration or platform: ' + FileName);
    if not MatchText(Result.Platform, ['Win32', 'Win64', 'WinARM64', 'WinARM64EC']) then
      Exit;

    Enabled := Properties.Values['VerInfo_IncludeVerInfo'];
    Result.Keys := Properties.Values[KeysProperty];
    if ContainsStr(Enabled, UnknownValue) or ContainsStr(Enabled, '$(') then
      raise EArgumentException.Create('Cannot evaluate the version information conditions in the DPROJ: ' + FileName);
    Result.Active := MatchText(Enabled, ['true', '1']);
    if not Result.Active then
      Exit;

    if ContainsStr(Result.Keys, UnknownValue) then
      raise EArgumentException.Create('Cannot evaluate the version keys in the DPROJ: ' + FileName);
    Enabled := Properties.Values['VerInfo_AutoGenVersion'];
    if ContainsStr(Enabled, UnknownValue) or ContainsStr(Enabled, '$(') then
      raise EArgumentException.Create('Cannot evaluate the FileVersion generation setting in the DPROJ: ' + FileName);
    Result.AutoGenerate := MatchText(Enabled, ['true', '1'])
      or MatchText(Properties.Values['VerInfo_AutoIncBuild'], ['true', '1']);
    if Trim(Result.Keys) = '' then begin
      // CodeGear's VERSIONINFO contains no fixed version directives when all keys are absent.
      Result.FileVersion := '0.0.0.0';
      Result.ProductVersion := '0.0.0.0';
    end else begin
      Result.FileVersion := ReadVersionKey(Result.Keys, 'FileVersion', Properties);
      Result.ProductVersion := ReadVersionKey(Result.Keys, 'ProductVersion', Properties);
    end;
  finally
    Properties.Free;
  end;
end;

function ReadProjectVersions(const FileName: string; out FileVersion, ProductVersion: string): Boolean;
var
  Info: TProjectVersionInfo;
begin
  Info := LoadProject(TFile.ReadAllBytes(FileName), FileName);
  FileVersion := Info.FileVersion;
  ProductVersion := Info.ProductVersion;
  Result := Info.Active;
end;

// CodeGear copies the key's components into the RC compiler's numeric directives.
function DecimalVersion(const Value: string): string;
var
  Parts: TArray<string>;
begin
  if Value = '' then
    Exit('');
  Parts := Value.Split(['.']);
  for var I := 0 to High(Parts) do
    Parts[I] := IntToStr(StrToInt(Parts[I]));
  Result := string.Join('.', Parts);
end;

function SetVersionKey(const Keys, Name, Value: string): string;
var
  Items: TArray<string>;
  Found: Boolean;
begin
  if Value = '' then
    Exit(Keys);
  Items := Keys.Split([';']);
  Found := False;
  for var I := 0 to High(Items) do
    if SameText(KeyName(Items[I]), Name) then begin
      Items[I] := Copy(Items[I], 1, Pos('=', Items[I])) + Value;
      Found := True;
    end;
  if Found then
    Exit(string.Join(';', Items));
  Result := Keys;
  if (Result <> '') and not EndsStr(';', Result) then
    Result := Result + ';';
  Result := Result + Name + '=' + Value;
end;

procedure SetScopedKeys(var Info: TProjectVersionInfo; const Keys: string);
var
  Condition, GroupIndent, PropertyIndent: string;
  Root, Group, Node, Previous: IXMLNode;
  Index: Integer;
begin
  if (Pos('''', Info.Config) > 0) or (Pos('|', Info.Config) > 0)
      or ContainsStr(Info.Config, '$(') then
    raise EArgumentException.Create('Cannot write a DPROJ condition for configuration: ' + Info.Config);
  Condition := '''$(Config)|$(Platform)''==''' + Info.Config + '|' + Info.Platform + '''';

  if (Info.KeysNode <> nil) and
      SameText(VarToStr(Info.KeysNode.ParentNode.Attributes['Condition']), Condition) and
      (VarToStr(Info.KeysNode.Attributes['Condition']) = '') then begin
    Info.KeysNode.Text := Keys;
    Exit;
  end;

  Root := Info.Document.DocumentElement;
  Index := Root.ChildNodes.IndexOf(Info.LastGroup) + 1;
  GroupIndent := sLineBreak + '    ';
  PropertyIndent := GroupIndent + '    ';
  if Index > 1 then begin
    Previous := Root.ChildNodes[Index - 2];
    if (Previous.NodeType = ntText) and (Trim(Previous.Text) = '') and
        (Pos(#10, Previous.Text) > 0) then begin
      GroupIndent := Previous.Text;
      PropertyIndent := GroupIndent + Copy(GroupIndent, LastDelimiter(#10, GroupIndent) + 1, MaxInt);
    end;
  end;
  Root.ChildNodes.Insert(Index, Info.Document.CreateNode(GroupIndent, ntText));
  Group := Root.AddChild('PropertyGroup', Index + 1);
  Group.Attributes['Condition'] := Condition;
  Group.ChildNodes.Add(Info.Document.CreateNode(PropertyIndent, ntText));
  Node := Group.AddChild(KeysProperty);
  Node.Text := Keys;
  Group.ChildNodes.Add(Info.Document.CreateNode(GroupIndent, ntText));
end;

function HasUTF8BOM(const Data: TBytes): Boolean;
begin
  Result := (Length(Data) >= 3) and (Data[0] = $EF) and (Data[1] = $BB) and (Data[2] = $BF);
end;

function EditProjectVersions(const FileName, FileVersion, ProductVersion: string): TBytes;
var
  Info: TProjectVersionInfo;
  Keys: string;
  Output: TBytesStream;
  Bytes: TBytes;
begin
  Result := TFile.ReadAllBytes(FileName);
  Info := LoadProject(Result, FileName);
  if not Info.Active then
    raise EArgumentException.Create('Windows version information is disabled in the active DPROJ configuration: ' + FileName);
  if Info.AutoGenerate and (FileVersion <> '') then
    raise EArgumentException.Create('The active DPROJ configuration generates FileVersion automatically: ' + FileName);
  Keys := SetVersionKey(Info.Keys, 'FileVersion', DecimalVersion(FileVersion));
  Keys := SetVersionKey(Keys, 'ProductVersion', DecimalVersion(ProductVersion));
  if (Trim(Info.Keys) = '') and (Trim(Keys) <> '') then begin
    if FileVersion = '' then
      Keys := SetVersionKey(Keys, 'FileVersion', Info.FileVersion);
    if ProductVersion = '' then
      Keys := SetVersionKey(Keys, 'ProductVersion', Info.ProductVersion);
  end;
  if Keys = Info.Keys then
    Exit;

  SetScopedKeys(Info, Keys);
  Output := TBytesStream.Create;
  try
    Info.Document.SaveToStream(Output);
    Bytes := Copy(Output.Bytes, 0, Output.Size);
  finally
    Output.Free;
  end;
  if HasUTF8BOM(Result) and not HasUTF8BOM(Bytes) then
    Result := TEncoding.UTF8.GetPreamble + Bytes
  else if not HasUTF8BOM(Result) and HasUTF8BOM(Bytes) then
    Result := Copy(Bytes, 3, MaxInt)
  else
    Result := Bytes;
end;

end.
