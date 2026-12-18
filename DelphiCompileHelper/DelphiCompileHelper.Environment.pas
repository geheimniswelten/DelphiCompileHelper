unit DelphiCompileHelper.Environment;

interface

uses
  System.Classes, DelphiCompileHelper.Installations;

function IDEEnvironmentDirectory(const D: TDelphi; Env: TStrings): string;
procedure ApplyRegistryEnvironment(const D: TDelphi; Env: TStrings);
procedure ReadIDELibraryOptions(const D: TDelphi; const Platform: string; Values: TStrings);
function ExpandIDEValue(const Value: string; Env: TStrings): string;
procedure SetIDEBuildDirectories(const D: TDelphi; Env: TStrings);
procedure SyncIDEEnvironment(const D: TDelphi; Env: TStrings; const SettingsFile, OptionsFile: string; out SettingsChanged, OptionsChanged: Boolean);

implementation

uses
  Winapi.Windows, Winapi.ActiveX, System.SysUtils, System.StrUtils, System.Variants,
  System.Hash, System.IOUtils, System.Win.ComObj, System.Win.Registry,
  Xml.xmldom, Xml.XMLIntf, Xml.XMLDoc, Xml.Win.msxmldom;

const
  MSBuildNamespace = 'http://schemas.microsoft.com/developer/msbuild/2003';
  BackupSuffix = '.DelphiCompileHelper.bak';
  IDEVariables: array[0..17] of string = (
    'BDS', 'BCB', 'DELPHI', 'BDSAppDataBaseDir', 'ProductVersion', 'BDSBIN',
    'BDSINCLUDE', 'BDSLIB', 'BDSCOMMONDIR', 'BDSUSERDIR', 'BDSPROJECTSDIR',
    'BDSCatalogRepository', 'BDSCatalogRepositoryAllUsers', 'BDSPLATFORMSDKSDIR',
    'BDSPROFILESDIR', 'DEMOSDIR', 'IBREDISTDIR', 'LANGDIR'
  );
  LibraryValues: array[0..9] of string = (
    'Package DCP Output', 'Search Path', 'Browsing Path', 'Namespace Search Path',
    'Debug DCU Path', 'Package DPL Output', 'HPP Output Directory',
    'Translated Library Path', 'Translated Debug Library Path', 'Translated Resource Path'
  );
  LibraryProperties: array[0..9] of string = (
    'DelphiDCPOutput', 'DelphiLibraryPath', 'DelphiBrowsingPath', 'DelphiNamespaceSearchPath',
    'DelphiDebugDCUPath', 'DelphiDLLOutputPath', 'DelphiHPPOutputPath',
    'DelphiTranslatedLibraryPath', 'DelphiTranslatedDebugLibraryPath', 'DelphiTranslatedResourcePath'
  );

type
  TExport = record
    FileName, OriginalHash, TempFile: string;
    Document: IXMLDocument;
    Changed, UTF8BOM: Boolean;
  end;

function PathComponent(const Value: string): string;
begin
  if (Value = '') or (Value.Trim <> Value) or Value.EndsWith('.') or
    (TPath.GetFileName(Value) <> Value) or not TPath.HasValidFileNameChars(Value, False) then
    Fail('Invalid Delphi profile or product version in the environment.', False);
  Result := Value;
end;

function IDEEnvironmentDirectory(const D: TDelphi; Env: TStrings): string;
var
  AppData, Profile, Version: string;
begin
  AppData := Env.Values['APPDATA'];
  if AppData = '' then
    AppData := GetEnvironmentVariable('APPDATA');
  if AppData = '' then
    Fail('APPDATA is required to locate the Delphi environment files.', False);
  Profile := Env.Values['BDSAppDataBaseDir'];
  if Profile = '' then
    Profile := D.Profile;
  if Profile = '' then
    Profile := 'BDS';
  Version := Env.Values['ProductVersion'];
  if Version = '' then
    Version := D.IDE;
  Result := TPath.Combine(TPath.Combine(TPath.Combine(AppData, 'Embarcadero'),
    PathComponent(Profile)), PathComponent(Version));
end;

function ReadRegistryString(const Key, Name: string; out Value: string): Boolean;
var
  Registry: TRegistry;
  Access: LongWord;
begin
  Result := False;
  Value := '';
  for var Source := 0 to 2 do begin
    if Source = 2 then
      Access := KEY_READ or KEY_WOW64_64KEY
    else
      Access := KEY_READ or KEY_WOW64_32KEY;
    Registry := TRegistry.Create(Access);
    try
      if Source = 0 then
        Registry.RootKey := HKEY_CURRENT_USER
      else
        Registry.RootKey := HKEY_LOCAL_MACHINE;
      if Registry.OpenKeyReadOnly(Key) and Registry.ValueExists(Name) and (Registry.GetDataType(Name) in [rdString, rdExpandString]) then begin
        Value := Registry.ReadString(Name);
        Exit(True);
      end;
    finally
      Registry.Free;
    end;
  end;
end;

procedure StoreEnvironmentValue(Env: TStrings; const Name, Value: string);
var
  Index: Integer;
begin
  Index := Env.IndexOfName(Name);
  if Index < 0 then
    Env.Add(Name + '=' + Value)
  else
    Env[Index] := Name + '=' + Value;
end;

procedure ReadIDELibraryOptions(const D: TDelphi; const Platform: string; Values: TStrings);
var
  LibraryKey, PlatformKey, Value: string;
  Found: Boolean;
begin
  if D.Key = '' then
    Exit;
  LibraryKey := D.Key + '\Library';
  PlatformKey := LibraryKey + '\' + Platform;
  for var Index := Low(LibraryValues) to High(LibraryValues) do begin
    Found := ReadRegistryString(PlatformKey, LibraryValues[Index], Value);
    if not Found and SameText(Platform, 'Win32') then
      Found := ReadRegistryString(LibraryKey, LibraryValues[Index], Value);
    if Found then
      StoreEnvironmentValue(Values, LibraryProperties[Index], Value);
  end;
end;

procedure ReadRegistryEnvironment(const D: TDelphi; Values: TStrings);
var
  Key, Value: string;
  Names: TStringList;
begin
  if D.Key = '' then
    Exit;
  Key := D.Key + '\Environment Variables';
  Names := TStringList.Create;
  try
    RegKeys(Key, Names, True);
    for var Name in Names do
      if ReadRegistryString(Key, Name, Value) then
        StoreEnvironmentValue(Values, Name, Value);
  finally
    Names.Free;
  end;
end;

function ExpandRegistryValue(const RawValue, Name: string; Initial, Current: TStrings): string;
var
  Start, NameStart, Stop, ValueIndex: Integer;
  MacroName: string;
  Values: TStrings;
begin
  Result := '';
  Start := 1;
  while Start <= Length(RawValue) do begin
    NameStart := Start + 1;
    Stop := 0;
    if RawValue[Start] = '%' then
      Stop := PosEx('%', RawValue, NameStart)
    else if (RawValue[Start] = '$') and (Start < Length(RawValue)) and (RawValue[Start + 1] = '(') then begin
      Inc(NameStart);
      Stop := PosEx(')', RawValue, NameStart);
    end;
    if Stop = 0 then begin
      Result := Result + RawValue[Start];
      Inc(Start);
      Continue;
    end;
    MacroName := Copy(RawValue, NameStart, Stop - NameStart);
    Values := Current;
    if SameText(Name, MacroName) then
      Values := Initial;
    ValueIndex := Values.IndexOfName(MacroName);
    if ValueIndex < 0 then
      Result := Result + Copy(RawValue, Start, Stop - Start + 1)
    else
      Result := Result + Values.ValueFromIndex[ValueIndex];
    Start := Stop + 1;
  end;
end;

function ExpandIDEValue(const Value: string; Env: TStrings): string;
var
  Expanded: string;
begin
  Result := Value;
  for var Pass := 1 to 8 do begin
    Expanded := ExpandRegistryValue(Result, '', Env, Env);
    if Expanded = Result then
      Break;
    Result := Expanded;
  end;
end;

procedure ApplyRegistryEnvironment(const D: TDelphi; Env: TStrings);
var
  Overrides, Initial, Previous: TStringList;
  Name, Value: string;
  Changed: Boolean;
begin
  Overrides := TStringList.Create;
  Initial := nil;
  Previous := nil;
  try
    ReadRegistryEnvironment(D, Overrides);
    if Overrides.Count = 0 then
      Exit;
    Initial := TStringList.Create;
    Previous := TStringList.Create;
    Initial.Assign(Env);
    for var Index := 0 to Overrides.Count - 1 do
      StoreEnvironmentValue(Env, Overrides.Names[Index], Overrides.ValueFromIndex[Index]);
    // Re-expand the original values on each pass. Self-references always use rsvars.
    for var Pass := 1 to 8 do begin
      Previous.Assign(Env);
      Changed := False;
      for var Index := 0 to Overrides.Count - 1 do begin
        Name := Overrides.Names[Index];
        Value := ExpandRegistryValue(Overrides.ValueFromIndex[Index], Name, Initial, Previous);
        if Value <> Previous.Values[Name] then begin
          StoreEnvironmentValue(Env, Name, Value);
          Changed := True;
        end;
      end;
      if not Changed then
        Break;
    end;
  finally
    Previous.Free;
    Initial.Free;
    Overrides.Free;
  end;
end;

function DefaultIDEBuildDirectory(const D: TDelphi; const Name: string): string;
begin
  Result := '';
  if (Name = 'BDSLIB') and (D.Root <> '') then
    Result := TPath.Combine(D.Root, 'lib')
  else if Name = 'BDSUSERDIR' then
    Result := TPath.Combine(TPath.GetDocumentsPath, 'Embarcadero\Studio\' + D.IDE);
end;

procedure SetIDEBuildDirectories(const D: TDelphi; Env: TStrings);
var
  Value: string;
begin
  for var Name in ['BDSLIB', 'BDSUSERDIR'] do
    if Env.IndexOfName(Name) < 0 then begin
      Value := DefaultIDEBuildDirectory(D, Name);
      if Value <> '' then
        StoreEnvironmentValue(Env, Name, Value);
    end;
end;

function PropertyName(const Name: string): string;
begin
  Result := Name;
  for var Index := 1 to Length(Result) do
    if not CharInSet(Result[Index], ['A'..'Z', 'a'..'z', '0'..'9', '_']) or ((Index = 1) and CharInSet(Result[Index], ['0'..'9'])) then
      Result[Index] := '_';
end;

function IsElement(const Parent, Node: IXMLNode; const Name: string): Boolean;
begin
  Result := (Node.NodeType = ntElement) and (Node.NamespaceURI = Parent.NamespaceURI) and SameText(Node.LocalName, Name);
end;

function NormalizeCondition(Condition: string): string;
begin
  Condition := StringReplace(Condition, ' ', '', [rfReplaceAll]);
  Condition := StringReplace(Condition, #9, '', [rfReplaceAll]);
  Result := StringReplace(Condition, '"', '''', [rfReplaceAll]);
end;

function FindGroup(const Root: IXMLNode; const Condition: string): IXMLNode;
var
  Node: IXMLNode;
begin
  Result := nil;
  for var Index := 0 to Root.ChildNodes.Count - 1 do begin
    Node := Root.ChildNodes[Index];
    if IsElement(Root, Node, 'PropertyGroup') and
      SameText(NormalizeCondition(VarToStr(Node.Attributes['Condition'])), Condition) then
    begin
      Result := Node;
      if Condition = '' then
        Exit;
    end;
  end;
end;

function FindProperty(const Group: IXMLNode; const Name, Condition: string): IXMLNode;
var
  Node: IXMLNode;
  NodeCondition: string;
begin
  Result := nil;
  if Group = nil then
    Exit;
  for var Index := 0 to Group.ChildNodes.Count - 1 do begin
    Node := Group.ChildNodes[Index];
    if not IsElement(Group, Node, Name) then
      Continue;
    NodeCondition := NormalizeCondition(VarToStr(Node.Attributes['Condition']));
    if (NodeCondition = '') or SameText(NodeCondition, Condition) then
      Result := Node;
  end;
end;

function AppendElement(const Parent: IXMLNode; const Name: string; Indent: Integer): IXMLNode;
var
  Document: IXMLDocument;
  LastNode: IXMLNode;
  InsertAt: Integer;
begin
  Document := Parent.OwnerDocument;
  InsertAt := Parent.ChildNodes.Count;
  if InsertAt > 0 then begin
    LastNode := Parent.ChildNodes[InsertAt - 1];
    if (LastNode.NodeType = ntText) and (Trim(LastNode.Text) = '') then
      Dec(InsertAt)
    else
      Parent.ChildNodes.Add(Document.CreateNode(sLineBreak + StringOfChar(' ', Indent - 4), ntText));
  end else
    Parent.ChildNodes.Add(Document.CreateNode(sLineBreak + StringOfChar(' ', Indent - 4), ntText));
  Parent.ChildNodes.Insert(InsertAt,
    Document.CreateNode(sLineBreak + StringOfChar(' ', Indent), ntText));
  Result := Parent.AddChild(Name, InsertAt + 1);
end;

function PropertyText(const Node: IXMLNode): string;
var
  Parts: IDOMNodeList;
  Part: IDOMNode;
begin
  Result := '';
  Parts := Node.DOMNode.childNodes;
  for var Index := 0 to Parts.length - 1 do begin
    Part := Parts.item[Index];
    if Part.nodeType in [TEXT_NODE, CDATA_SECTION_NODE] then
      Result := Result + Part.nodeValue;
  end;
end;

procedure SetProperty(const Group: IXMLNode; const Name, Value, Condition: string; var Changed: Boolean);
var
  Node: IXMLNode;
  Parts: IDOMNodeList;
  Part: IDOMNode;
begin
  Node := FindProperty(Group, Name, Condition);
  if Node = nil then begin
    Node := AppendElement(Group, Name, 8);
    if Condition <> '' then
      Node.Attributes['Condition'] := Condition;
  end else if PropertyText(Node) = Value then
    Exit;

  Parts := Node.DOMNode.childNodes;
  for var Index := Parts.length - 1 downto 0 do begin
    Part := Parts.item[Index];
    if Part.nodeType in [TEXT_NODE, CDATA_SECTION_NODE] then
      Node.DOMNode.removeChild(Part);
  end;
  if Value <> '' then
    Node.DOMNode.appendChild(Node.OwnerDocument.DOMDocument.createTextNode(Value));
  Changed := True;
end;

function NeededGroup(const Root: IXMLNode; const Condition: string; var Group: IXMLNode): IXMLNode;
begin
  if Group = nil then begin
    Group := AppendElement(Root, 'PropertyGroup', 4);
    if Condition <> '' then
      Group.Attributes['Condition'] := Condition;
  end;
  Result := Group;
end;

function EnvironmentCondition(const Name: string): string;
begin
  Result := '''$(' + Name + ')''==''''';
end;

function HasUnconditionalProperty(const Root: IXMLNode; const Name: string): Boolean;
var
  Group: IXMLNode;
begin
  Result := False;
  for var I := 0 to Root.ChildNodes.Count - 1 do begin
    Group := Root.ChildNodes[I];
    if IsElement(Root, Group, 'PropertyGroup') and (VarToStr(Group.Attributes['Condition']) = '') then
      for var J := 0 to Group.ChildNodes.Count - 1 do
        if IsElement(Group, Group.ChildNodes[J], Name) then
          Exit(True);
  end;
end;

procedure SyncSettings(const D: TDelphi; Env: TStrings; var &Export: TExport);
var
  Root, Group, FallbackGroup: IXMLNode;
  Overrides: TStringList;
  RegistryName, Name, Value, Condition: string;
  EnvIndex: Integer;
begin
  Root := &Export.Document.DocumentElement;
  Group := FindGroup(Root, '');
  FallbackGroup := nil;
  Overrides := TStringList.Create;
  try
    ReadRegistryEnvironment(D, Overrides);
    for var Index := 0 to Overrides.Count - 1 do begin
      RegistryName := Overrides.Names[Index];
      Name := PropertyName(RegistryName);
      if Name = '' then
        Continue;
      Value := Overrides.ValueFromIndex[Index];
      EnvIndex := Env.IndexOfName(RegistryName);
      if (Value <> '') and (EnvIndex >= 0) then
        Value := Env.ValueFromIndex[EnvIndex];
      Condition := EnvironmentCondition(Name);
      SetProperty(NeededGroup(Root, '', Group), Name, Value, Condition, &Export.Changed);
    end;
    for Name in IDEVariables do begin
      Condition := EnvironmentCondition(Name);
      if HasUnconditionalProperty(Root, Name) then
        Continue;
      Value := Env.Values[Name];
      if Value = '' then begin
        if Name = 'BDSAppDataBaseDir' then
          Value := IfThen(D.Profile <> '', D.Profile, 'BDS')
        else if Name = 'ProductVersion' then
          Value := D.IDE
        else if (Name = 'BDS') and (D.Root <> '') then
          Value := ExcludeTrailingPathDelimiter(D.Root)
        else if (Name = 'BDSINCLUDE') and (D.Root <> '') then
          Value := TPath.Combine(D.Root, 'include')
        else if (Name = 'BDSBIN') and (D.App <> '') then
          Value := ExtractFileDir(D.App)
        else if Name = 'BDSPLATFORMSDKSDIR' then
          Value := TPath.Combine(TPath.GetDocumentsPath, 'Embarcadero\Studio\SDKs')
        else
          Value := DefaultIDEBuildDirectory(D, Name);
      end;
      if Value <> '' then
        SetProperty(NeededGroup(Root, '', FallbackGroup), Name, Value, Condition, &Export.Changed);
    end;
  finally
    Overrides.Free;
  end;
end;

procedure SyncOptions(const D: TDelphi; var &Export: TExport);
var
  Root, Group: IXMLNode;
  Platforms: TStringList;
  &Platform, Key, SDKKey, Condition, Value: string;
begin
  if D.Key = '' then
    Exit;
  Root := &Export.Document.DocumentElement;
  Platforms := TStringList.Create;
  try
    RegKeys(D.Key + '\Library', Platforms);
    SDKKey := D.Key + '\PlatformSDKs';
    for var RegistryPlatform in Platforms do begin
      if (RegistryPlatform = '') or (PropertyName(RegistryPlatform) <> RegistryPlatform) then
        Continue;
      if SameText(RegistryPlatform, 'Android32') then
        &Platform := 'Android'
      else
        &Platform := RegistryPlatform;
      Key := D.Key + '\Library\' + RegistryPlatform;
      Condition := '''$(Platform)''==''' + &Platform + '''';
      Group := FindGroup(Root, Condition);
      if Group = nil then
        Group := FindGroup(Root, '''' + &Platform + '''==''$(Platform)''');
      for var Index := Low(LibraryValues) to High(LibraryValues) do
        if ReadRegistryString(Key, LibraryValues[Index], Value) then
          SetProperty(NeededGroup(Root, Condition, Group), LibraryProperties[Index], Value, '', &Export.Changed);
      if ReadRegistryString(SDKKey, 'Default_' + &Platform, Value) then
        SetProperty(NeededGroup(Root, Condition, Group), 'DefaultPlatformSDK', Value, '', &Export.Changed);
    end;
  finally
    Platforms.Free;
  end;
end;

function ExportExists(const FileName: string): Boolean;
var
  Attributes, Error: DWORD;
begin
  Attributes := GetFileAttributes(PChar(FileName));
  if Attributes = INVALID_FILE_ATTRIBUTES then begin
    Error := GetLastError;
    if not (Error in [ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND]) then
      RaiseLastOSError(Error);
    Exit(False);
  end;
  if (Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
    Fail('Expected a Delphi environment file: ' + FileName, False);
  Result := True;
end;

function HasUTF8BOM(Data: TMemoryStream): Boolean;
var
  Bytes: PByte;
begin
  Bytes := Data.Memory;
  Result := (Data.Size >= 3) and (Bytes[0] = $EF) and (Bytes[1] = $BB) and (Bytes[2] = $BF);
end;

procedure LoadExport(const FileName: string; Options: Boolean; out &Export: TExport);
var
  Data: TMemoryStream;
  Personality, Extension, XML: string;
  Root: IXMLNode;
begin
  &Export := Default(TExport);
  &Export.FileName := TPath.GetFullPath(FileName);
  &Export.Document := TXMLDocument.Create(nil);
  &Export.Document.ParseOptions := [poPreserveWhiteSpace];

  if ExportExists(&Export.FileName) then begin
    Data := TMemoryStream.Create;
    try
      Data.LoadFromFile(&Export.FileName);
      &Export.UTF8BOM := HasUTF8BOM(Data);
      &Export.OriginalHash := THashSHA2.GetHashString(Data);
      Data.Position := 0;
      try
        &Export.Document.LoadFromStream(Data);
      except
        on E: EXMLDocError do
          Fail('Invalid XML in Delphi environment file: ' + &Export.FileName, False);
        on E: EDOMParseError do
          Fail('Invalid XML in Delphi environment file: ' + &Export.FileName, False);
      end;
    finally
      Data.Free;
    end;
  end else begin
    if Options then begin
      Personality := 'Environment.Personality.12';
      Extension := '<Environment.Personality/>';
    end;
    XML := '<Project xmlns="' + MSBuildNamespace + '">' + sLineBreak +
      '    <ProjectExtensions>' + sLineBreak +
      '        <Borland.Personality>' + Personality + '</Borland.Personality>' + sLineBreak +
      '        <Borland.ProjectType/>' + sLineBreak +
      '        <BorlandProject>' + Extension + '</BorlandProject>' + sLineBreak +
      '        <ProjectFileVersion>12</ProjectFileVersion>' + sLineBreak +
      '    </ProjectExtensions>' + sLineBreak +
      '</Project>';
    &Export.Document.LoadFromXML(XML);
    &Export.Changed := True;
    &Export.UTF8BOM := True;
  end;

  Root := Export.Document.DocumentElement;
  if (Root = nil) or (Root.LocalName <> 'Project') or
    ((Root.NamespaceURI <> MSBuildNamespace) and (Root.NamespaceURI <> '')) then
    Fail('Expected an MSBuild Project in Delphi environment file: ' + Export.FileName, False);
end;

procedure StageExport(var &Export: TExport);
const
  UTF8BOM: array[0..2] of Byte = ($EF, $BB, $BF);
var
  Directory: string;
  TempName: array[0..MAX_PATH] of Char;
  Data: TFileStream;
  XML: TMemoryStream;
begin
  if not &Export.Changed then
    Exit;
  Directory := ExtractFileDir(&Export.FileName);
  if not ForceDirectories(Directory) then
    Fail('Cannot create Delphi environment directory: ' + Directory, False);
  if GetTempFileName(PChar(Directory), 'dch', 0, TempName) = 0 then
    RaiseLastOSError;
  &Export.TempFile := TempName;
  Data := TFileStream.Create(&Export.TempFile, fmOpenWrite or fmShareExclusive);
  XML := nil;
  try
    XML := TMemoryStream.Create;
    &Export.Document.SaveToStream(XML);
    if &Export.UTF8BOM and not HasUTF8BOM(XML) then
      Data.WriteBuffer(UTF8BOM, SizeOf(UTF8BOM));
    XML.Position := 0;
    Data.CopyFrom(XML, XML.Size);
    if not FlushFileBuffers(Data.Handle) then
      RaiseLastOSError;
  finally
    XML.Free;
    Data.Free;
  end;
end;

procedure VerifyOriginal(const &Export: TExport);
var
  Hash: string;
begin
  if not &Export.Changed then
    Exit;
  Hash := '';
  if ExportExists(&Export.FileName) then
    Hash := THashSHA2.GetHashStringFromFile(&Export.FileName);
  if Hash <> &Export.OriginalHash then
    Fail('Delphi environment file changed during synchronization: ' + &Export.FileName, False);
end;

procedure SaveExport(var &Export: TExport);
var
  Backup: string;
  Saved: Boolean;
begin
  if not &Export.Changed then
    Exit;
  VerifyOriginal(&Export);
  if &Export.OriginalHash <> '' then begin
    Backup := &Export.FileName + BackupSuffix;
    Saved := ReplaceFile(PChar(&Export.FileName), PChar(&Export.TempFile), PChar(Backup), 0, nil, nil);
  end else
    Saved := MoveFileEx(PChar(&Export.TempFile), PChar(&Export.FileName), MOVEFILE_WRITE_THROUGH);
  if not Saved then
    Fail('Cannot save Delphi environment file ' + &Export.FileName + ': ' + SysErrorMessage(GetLastError), False);
  &Export.TempFile := '';
end;

procedure SyncIDEEnvironment(const D: TDelphi; Env: TStrings; const SettingsFile, OptionsFile: string; out SettingsChanged, OptionsChanged: Boolean);
var
  Settings, Options: TExport;
  ComStatus: HRESULT;
begin
  SettingsChanged := False;
  OptionsChanged := False;
  Settings := Default(TExport);
  Options := Default(TExport);
  // Delphi 2007 through 2010 use the older Delphi environment schema and paths.
  if D.Compiler < 220 then
    Exit;
  ComStatus := CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
  if ComStatus <> RPC_E_CHANGED_MODE then
    OleCheck(ComStatus);
  try
    if SettingsFile <> '' then
      LoadExport(SettingsFile, False, Settings);
    if OptionsFile <> '' then
      LoadExport(OptionsFile, True, Options);
    if (SettingsFile <> '') and (OptionsFile <> '') then
      if SameFileName(Settings.FileName, Options.FileName)
        or SameFileName(Settings.FileName + BackupSuffix, Options.FileName)
        or SameFileName(Settings.FileName, Options.FileName + BackupSuffix)
      then
        Fail('The Delphi environment files and their backups must use distinct paths.', False);
    if SettingsFile <> '' then
      SyncSettings(D, Env, Settings);
    if OptionsFile <> '' then
      SyncOptions(D, Options);
    StageExport(Settings);
    StageExport(Options);
    VerifyOriginal(Settings);
    VerifyOriginal(Options);
    SaveExport(Settings);
    SaveExport(Options);
    SettingsChanged := Settings.Changed;
    OptionsChanged := Options.Changed;
  finally
    if Settings.TempFile <> '' then
      System.SysUtils.DeleteFile(Settings.TempFile);
    if Options.TempFile <> '' then
      System.SysUtils.DeleteFile(Options.TempFile);
    Settings.Document := nil;
    Options.Document := nil;
    if Succeeded(ComStatus) then
      CoUninitialize;
  end;
end;

end.

