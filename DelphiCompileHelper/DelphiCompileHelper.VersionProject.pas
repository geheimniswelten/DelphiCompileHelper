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
  ModuleVersionProperties: array[0..3] of string =
    ('VerInfo_MajorVer', 'VerInfo_MinorVer', 'VerInfo_Release', 'VerInfo_Build');
  UnknownValue = #1;
  DefaultVersion = '1.0.0.0';

type
  TCondition = (coFalse, coTrue, coUnknown);

  TProjectVersionInfo = record
    Document: IXMLDocument;
    KeysNode, LastGroup: IXMLNode;
    ModuleNodes: array[0..3] of IXMLNode;
    ModuleParts: array[0..3] of string;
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
  ModuleIndex: Integer;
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
      ModuleIndex := IndexText(Name, ModuleVersionProperties);
      if ModuleIndex >= 0 then
        Info.ModuleNodes[ModuleIndex] := Node;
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
      for var I := Low(ModuleVersionProperties) to High(ModuleVersionProperties) do
        Result.ModuleNodes[I] := nil;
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

    for var I := Low(ModuleVersionProperties) to High(ModuleVersionProperties) do
      Result.ModuleParts[I] := Properties.Values[ModuleVersionProperties[I]];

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

function FindPropertyGroup(const Root: IXMLNode; const Condition: string): IXMLNode;
begin
  for var I := Root.ChildNodes.Count - 1 downto 0 do begin
    var Group := Root.ChildNodes[I];
    if IsElement(Root, Group, 'PropertyGroup')
        and SameText(Trim(VarToStr(Group.Attributes['Condition'])), Condition) then
      Exit(Group);
  end;
  Result := nil;
end;

function FindNativeVersionGroup(const Info: TProjectVersionInfo; const Root: IXMLNode): IXMLNode;
begin
  for var I := 0 to Root.ChildNodes.Count - 1 do begin
    var Group := Root.ChildNodes[I];
    if not IsElement(Root, Group, 'ItemGroup') then
      Continue;
    for var J := 0 to Group.ChildNodes.Count - 1 do begin
      var Config := Group.ChildNodes[J];
      if IsElement(Group, Config, 'BuildConfiguration')
          and SameText(VarToStr(Config.Attributes['Include']), Info.Config) then begin
        var Key := Config.ChildNodes.FindNode('Key');
        if (Key <> nil) and (Trim(Key.Text) <> '') then
          Exit(FindPropertyGroup(Root, '''$(' + Trim(Key.Text) + '_' + Info.Platform + ')''!='''''));
      end;
    end;
  end;
  Result := nil;
end;

function SetScopedVersion(const Info: TProjectVersionInfo; const Keys, ModuleVersion: string): Boolean;
var
  CombinedCondition: string;
  Root, NativeGroup, CombinedGroup: IXMLNode;
  NativeIndex: Integer;
  Changed: Boolean;

  function IndentOf(const Group: IXMLNode): string;
  begin
    var Index := Root.ChildNodes.IndexOf(Group);
    if Index > 0 then begin
      var Previous := Root.ChildNodes[Index - 1];
      if (Previous.NodeType = ntText) and (Trim(Previous.Text) = '') and (Pos(#10, Previous.Text) > 0) then
        Exit(Previous.Text);
    end;
    Result := sLineBreak + '    ';
  end;

  procedure SetProperty(const Group: IXMLNode; const Name, Value: string);
  var
    Node: IXMLNode;
    InsertAt: Integer;
    GroupIndent, PropertyIndent: string;
  begin
    for var I := Group.ChildNodes.Count - 1 downto 0 do begin
      Node := Group.ChildNodes[I];
      if (Node.NodeType <> ntElement) or (Node.NamespaceURI <> Group.NamespaceURI)
          or not SameText(Node.LocalName, Name) then
        Continue;
      if VarToStr(Node.Attributes['Condition']) = '' then begin
        if Node.Text <> Value then begin
          Node.Text := Value;
          Changed := True;
        end;
        Exit;
      end;
      Break;
    end;

    GroupIndent := IndentOf(Group);
    PropertyIndent := GroupIndent + Copy(GroupIndent, LastDelimiter(#10, GroupIndent) + 1, MaxInt);
    InsertAt := Group.ChildNodes.Count;
    if (InsertAt > 0) and (Group.ChildNodes[InsertAt - 1].NodeType = ntText)
        and (Trim(Group.ChildNodes[InsertAt - 1].Text) = '') then
      Dec(InsertAt)
    else
      Group.ChildNodes.Add(Info.Document.CreateNode(GroupIndent, ntText));
    Group.ChildNodes.Insert(InsertAt, Info.Document.CreateNode(PropertyIndent, ntText));
    Group.AddChild(Name, InsertAt + 1).Text := Value;
    Changed := True;
  end;

  procedure WriteProperty(const Name, Value, OldValue: string; const EffectiveNode: IXMLNode);
  var
    EffectiveIndex, InsertAt: Integer;
  begin
    if NativeGroup <> nil then
      SetProperty(NativeGroup, Name, Value);
    if Value = OldValue then
      Exit;
    EffectiveIndex := -1;
    if EffectiveNode <> nil then
      EffectiveIndex := Root.ChildNodes.IndexOf(EffectiveNode.ParentNode);
    if (NativeGroup <> nil) and (EffectiveIndex <= NativeIndex) then
      Exit;

    // A later MSBuild property may hide the native Delphi setting.
    if (CombinedGroup = nil) or (Root.ChildNodes.IndexOf(CombinedGroup) < EffectiveIndex) then begin
      InsertAt := Root.ChildNodes.IndexOf(Info.LastGroup) + 1;
      Root.ChildNodes.Insert(InsertAt, Info.Document.CreateNode(IndentOf(Info.LastGroup), ntText));
      CombinedGroup := Root.AddChild('PropertyGroup', InsertAt + 1);
      CombinedGroup.Attributes['Condition'] := CombinedCondition;
    end;
    SetProperty(CombinedGroup, Name, Value);
  end;

begin
  if (Pos('''', Info.Config) > 0) or (Pos('|', Info.Config) > 0)
      or ContainsStr(Info.Config, '$(') then
    raise EArgumentException.Create('Cannot write a DPROJ condition for configuration: ' + Info.Config);
  CombinedCondition := '''$(Config)|$(Platform)''==''' + Info.Config + '|' + Info.Platform + '''';

  Changed := False;
  Root := Info.Document.DocumentElement;
  NativeGroup := FindNativeVersionGroup(Info, Root);
  NativeIndex := -1;
  if NativeGroup <> nil then
    NativeIndex := Root.ChildNodes.IndexOf(NativeGroup);
  CombinedGroup := FindPropertyGroup(Root, CombinedCondition);

  if (Keys <> Info.Keys) or ((ModuleVersion <> '') and (NativeGroup <> nil)) then
    WriteProperty(KeysProperty, Keys, Info.Keys, Info.KeysNode);
  if ModuleVersion <> '' then begin
    var Parts := ModuleVersion.Split(['.']);
    for var I := Low(ModuleVersionProperties) to High(ModuleVersionProperties) do
      WriteProperty(ModuleVersionProperties[I], Parts[I], Info.ModuleParts[I], Info.ModuleNodes[I]);
  end;
  Result := Changed;
end;

function HasUTF8BOM(const Data: TBytes): Boolean;
begin
  Result := (Length(Data) >= 3) and (Data[0] = $EF) and (Data[1] = $BB) and (Data[2] = $BF);
end;

function EditProjectVersions(const FileName, FileVersion, ProductVersion: string): TBytes;
var
  Info: TProjectVersionInfo;
  Keys, NewFileVersion: string;
  Output: TBytesStream;
  Bytes: TBytes;
begin
  Result := TFile.ReadAllBytes(FileName);
  Info := LoadProject(Result, FileName);
  if not Info.Active then
    raise EArgumentException.Create('Windows version information is disabled in the active DPROJ configuration: ' + FileName);
  if Info.AutoGenerate and (FileVersion <> '') then
    raise EArgumentException.Create('The active DPROJ configuration generates FileVersion automatically: ' + FileName);
  NewFileVersion := DecimalVersion(FileVersion);
  Keys := SetVersionKey(Info.Keys, 'FileVersion', NewFileVersion);
  Keys := SetVersionKey(Keys, 'ProductVersion', DecimalVersion(ProductVersion));
  if (Trim(Info.Keys) = '') and (Trim(Keys) <> '') then begin
    if FileVersion = '' then
      Keys := SetVersionKey(Keys, 'FileVersion', Info.FileVersion);
    if ProductVersion = '' then
      Keys := SetVersionKey(Keys, 'ProductVersion', Info.ProductVersion);
  end;
  if not SetScopedVersion(Info, Keys, NewFileVersion) then
    Exit;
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
