unit DelphiCompileHelper.Packages;

interface

uses
  System.Classes;

type
  TPackageTarget = record
    Name, IDE, Key, App, Root: string;
    Compiler: Integer;
    X64: Boolean;
  end;

  TPackageTargets = TArray<TPackageTarget>;

  TPackageRegistryKind = (prAuto, prUser, prIDE);

  TPackageRegistration = record
    Registered, Enabled: Boolean;
    RegisteredPath, Description: string;
  end;

  TPackageInfo = record
    FileName, Description, PackageName: string;
    Compiler: Integer;
    X64, DesignTime: Boolean;
  end;

function  ReadPackageInfo(const FileName: string): TPackageInfo;
function  ReadPackageRegistration(const Target: TPackageTarget; const FileName: string; IgnorePath: Boolean=False): TPackageRegistration;
procedure ExpandPackageSpecs(Specs, Files: TStrings);
procedure RegisterPackages(Files: TStrings; const Targets: TPackageTargets; DryRun: Boolean; CompilerOverride: Integer=0; Quiet: Boolean=False; RegistryKind: TPackageRegistryKind=prAuto; Force: Boolean=False);
procedure UnregisterPackages(Specs: TStrings; const Targets: TPackageTargets; DryRun: Boolean; Quiet: Boolean=False);
procedure SetPackagesEnabled(Specs: TStrings; const Targets: TPackageTargets; Enabled, DryRun: Boolean);
function  QueryPackages(Specs: TStrings; const Targets: TPackageTargets; CompilerOverride: Integer=0; RequireEnabled: Boolean=True): Boolean;

implementation

uses
  Winapi.Windows, System.SysUtils, System.StrUtils, System.IOUtils,
  System.AnsiStrings, System.Generics.Collections, System.Win.Registry,
  DelphiCompileHelper.ExitCodes;

type
  TImageRange = record
    Offset, Size: NativeInt;
  end;

  TPackageImage = class
  private
    FFileName: string;
    FBytes: TBytes;
    FSections: NativeInt;
    FSectionCount: Integer;
    FDataDirectories: NativeInt;
    FDirectoryCount: Cardinal;
    FResourceTree: TImageRange;
    FX64: Boolean;
    procedure Invalid(const Detail: string); noreturn;
    procedure CheckRange(Offset, Count: NativeInt);
    function U16(Offset: NativeInt): Word;
    function U32(Offset: NativeInt): Cardinal;
    function AddressRange(Address: Cardinal): TImageRange;
    function Directory(Index: Cardinal): TImageRange;
    function ResourceEntry(DirectoryOffset: NativeInt; ID: Integer; const Name: string; IsDirectory: Boolean): NativeInt;
    function Resource(const Name: string): TImageRange;
    function ZeroString(Offset, Limit: NativeInt; out Next: NativeInt): string;
    function ImportedCompiler: Integer;
    function ProducerCompiler: Integer;
  public
    constructor Create(const FileName: string);
    function ReadInfo: TPackageInfo;
  end;

const
  Pe32Magic = $010B;
  Pe64Magic = $020B;
  PeDll = $2000;
  MachineX86 = $014C;
  MachineX64 = $8664;
  SectionSize = 40;
  ImportEntrySize = 20;
  ResourceDirectoryBit = Cardinal($80000000);
  ResourceOffsetMask = Cardinal($7FFFFFFF);
  PackageModuleMask = Cardinal($C0000000);
  PackageModule = $40000000;
  DesignOnly = $02;
  RunOnly = $04;
  KnownPackages = 'Known Packages';
  KnownIDEPackages = 'Known IDE Packages';
  DisabledPackages = 'Disabled Packages';
  DisabledIDEPackages = 'Disabled IDE Packages';

procedure TPackageImage.Invalid(const Detail: string);
begin
  raise EArgumentException.CreateFmt('%s: %s', [FFileName, Detail]);
end;

procedure TPackageImage.CheckRange(Offset, Count: NativeInt);
begin
  if (Offset < 0) or (Count < 0) or (Offset > Length(FBytes) - Count) then
    Invalid('Invalid or truncated PE data.');
end;

function TPackageImage.U16(Offset: NativeInt): Word;
begin
  CheckRange(Offset, SizeOf(Result));
  Move(FBytes[Offset], Result, SizeOf(Result));
end;

function TPackageImage.U32(Offset: NativeInt): Cardinal;
begin
  CheckRange(Offset, SizeOf(Result));
  Move(FBytes[Offset], Result, SizeOf(Result));
end;

constructor TPackageImage.Create(const FileName: string);
var
  Pe, OptionalHeader, OptionalSize, DirectoryOffset: NativeInt;
  Machine, Magic: Word;
begin
  inherited Create;
  FFileName := ExpandFileName(FileName);
  if not SameText(ExtractFileExt(FFileName), '.bpl') then
    Invalid('A .bpl file is required.');
  RequireInputFile(FFileName);
  try
    FBytes := TFile.ReadAllBytes(FFileName);
  except
    on E: EInOutError do begin
      RequireInputFile(FFileName);
      raise;
    end;
  end;
  if U16(0) <> $5A4D then
    Invalid('Missing MZ signature.');
  CheckRange(0, 64);
  if U32(60) > Cardinal(Length(FBytes) - 24) then
    Invalid('Invalid PE header offset.');
  Pe := U32(60);
  if U32(Pe) <> $00004550 then
    Invalid('Missing PE signature.');
  if U16(Pe + 22) and PeDll = 0 then
    Invalid('PE file is not a DLL.');
  Machine := U16(Pe + 4);
  FSectionCount := U16(Pe + 6);
  OptionalSize := U16(Pe + 20);
  OptionalHeader := Pe + 24;
  CheckRange(OptionalHeader, OptionalSize);
  if OptionalSize < SizeOf(Magic) then
    Invalid('Missing PE optional header.');
  Magic := U16(OptionalHeader);
  if (Machine = MachineX86) and (Magic = Pe32Magic) then
    DirectoryOffset := 96
  else if (Machine = MachineX64) and (Magic = Pe64Magic) then
    DirectoryOffset := 112
  else
    Invalid('Unsupported PE architecture. Expected Win32 or Win64.');
  FX64 := Machine = MachineX64;
  if OptionalSize < DirectoryOffset then
    Invalid('Truncated PE optional header.');
  FDataDirectories := OptionalHeader + DirectoryOffset;
  FDirectoryCount := U32(FDataDirectories - 4);
  if FDirectoryCount > Cardinal((OptionalSize - DirectoryOffset) div 8) then
    Invalid('Truncated PE data directories.');
  FSections := OptionalHeader + OptionalSize;
  CheckRange(FSections, FSectionCount * SectionSize);
  FResourceTree := Directory(2);
end;

function TPackageImage.AddressRange(Address: Cardinal): TImageRange;
var
  Section: NativeInt;
  VirtualAddress, RawOffset, RawSize, Delta: Cardinal;
begin
  for var I := 0 to FSectionCount - 1 do begin
    Section := FSections + I * SectionSize;
    VirtualAddress := U32(Section + 12);
    RawSize := U32(Section + 16);
    RawOffset := U32(Section + 20);
    if Address < VirtualAddress then
      Continue;
    Delta := Address - VirtualAddress;
    if Delta >= RawSize then
      Continue;
    if UInt64(RawOffset) + RawSize > UInt64(Length(FBytes)) then
      Invalid('PE section extends past the end of the file.');
    Result.Offset := RawOffset + Delta;
    Result.Size := RawSize - Delta;
    Exit;
  end;
  Invalid('PE address is outside the file-backed sections.');
end;

function TPackageImage.Directory(Index: Cardinal): TImageRange;
var
  Address, Size: Cardinal;
begin
  Result := Default(TImageRange);
  if Index >= FDirectoryCount then
    Exit;
  Address := U32(FDataDirectories + NativeInt(Index) * 8);
  Size := U32(FDataDirectories + NativeInt(Index) * 8 + 4);
  if (Address = 0) or (Size = 0) then
    Exit;
  Result := AddressRange(Address);
  if Size > Cardinal(Result.Size) then
    Invalid('PE data directory extends past its section.');
  Result.Size := Size;
end;

function TPackageImage.ResourceEntry(DirectoryOffset: NativeInt; ID: Integer; const Name: string; IsDirectory: Boolean): NativeInt;
var
  Header, Count, Entry, NameOffset, NameLength: NativeInt;
  EntryName, EntryOffset: Cardinal;
  Matches: Boolean;
  ResourceName: string;
begin
  Result := -1;
  if DirectoryOffset > FResourceTree.Size - 16 then
    Invalid('Invalid PE resource directory.');
  Header := FResourceTree.Offset + DirectoryOffset;
  Count := U16(Header + 12) + U16(Header + 14);
  if Count > (FResourceTree.Size - DirectoryOffset - 16) div 8 then
    Invalid('Truncated PE resource directory.');
  for var I := 0 to Count - 1 do begin
    Entry := Header + 16 + I * 8;
    EntryName := U32(Entry);
    if Name <> '' then begin
      if EntryName and ResourceDirectoryBit = 0 then
        Continue;
      NameOffset := EntryName and ResourceOffsetMask;
      if NameOffset > FResourceTree.Size - 2 then
        Invalid('Invalid PE resource name.');
      NameLength := U16(FResourceTree.Offset + NameOffset);
      if NameLength > (FResourceTree.Size - NameOffset - 2) div SizeOf(Char) then
        Invalid('Truncated PE resource name.');
      SetString(ResourceName, PChar(PByte(Pointer(FBytes)) + FResourceTree.Offset + NameOffset + 2), NameLength);
      Matches := SameText(Name, ResourceName);
    end else
      Matches := (ID < 0) or (EntryName = Cardinal(ID));
    if not Matches then
      Continue;
    EntryOffset := U32(Entry + 4);
    if (EntryOffset and ResourceDirectoryBit <> 0) <> IsDirectory then
      Invalid('Invalid PE resource directory entry.');
    Exit(EntryOffset and ResourceOffsetMask);
  end;
end;

function TPackageImage.Resource(const Name: string): TImageRange;
var
  Offset: NativeInt;
  Size: Cardinal;
begin
  Result := Default(TImageRange);
  if FResourceTree.Size = 0 then
    Exit;
  Offset := ResourceEntry(0, 10, '', True);  // RT_RCDATA
  if Offset < 0 then
    Exit;
  Offset := ResourceEntry(Offset, 0, Name, True);
  if Offset < 0 then
    Exit;
  Offset := ResourceEntry(Offset, -1, '', False);
  if (Offset < 0) or (Offset > FResourceTree.Size - 16) then
    Invalid('Invalid ' + Name + ' resource.');
  Inc(Offset, FResourceTree.Offset);
  Size := U32(Offset + 4);
  if Size = 0 then
    Exit;
  Result := AddressRange(U32(Offset));
  if Size > Cardinal(Result.Size) then
    Invalid('Truncated ' + Name + ' resource.');
  Result.Size := Size;
end;

function TPackageImage.ZeroString(Offset, Limit: NativeInt; out Next: NativeInt): string;
var
  Tail: NativeInt;
begin
  if Offset >= Limit then
    Invalid('Truncated PE string.');
  Tail := Offset;
  while (Tail < Limit) and (FBytes[Tail] <> 0) do
    Inc(Tail);
  if Tail = Limit then
    Invalid('Unterminated PE string.');
  Result := TEncoding.UTF8.GetString(FBytes, Offset, Tail - Offset);
  Next := Tail + 1;
end;

function CompilerForLibrary(const Name: string): Integer;
var
  Base, Prefix: string;
  Start, Suffix: Integer;
begin
  Result := 0;
  Base := LowerCase(Name);
  if MatchStr(ExtractFileExt(Base), ['.bpl', '.dcp']) then
    Base := ChangeFileExt(Base, '');
  Start := Length(Base);
  while (Start > 0) and CharInSet(Base[Start], ['0'..'9']) do
    Dec(Start);
  Prefix := Copy(Base, 1, Start);
  if not MatchStr(Prefix, ['rtl', 'vcl', 'designide', 'vclx', 'fmx', 'xmlrtl', 'dbrtl']) then
    Exit;
  if not TryStrToInt(Copy(Base, Start + 1, MaxInt), Suffix) then
    Exit;
  // Package version and CompilerVersion use different numbering before Florence.
  if (Suffix = 161) and (Prefix = 'fmx') then
    Exit(230);
  case Suffix of
    30: Result := 100;
    40: Result := 120;
    50: Result := 130;
    60: Result := 140;
    70: Result := 150;
    80: Result := 160;
    90: Result := 170;
    100: Result := 180;
    110: Result := 185;
    120: Result := 200;
    140..290:
      if Suffix mod 10 = 0 then
        Result := Suffix + 70;
    else
      if Suffix >= 370 then
        Result := Suffix;
  end;
end;

function TPackageImage.ImportedCompiler: Integer;
var
  Imports, NameData: TImageRange;
  Entry, Next: NativeInt;
  NameAddress: Cardinal;
  Compiler: Integer;
begin
  Result := 0;
  Imports := Directory(1);
  Entry := Imports.Offset;
  while Entry <= Imports.Offset + Imports.Size - ImportEntrySize do begin
    NameAddress := U32(Entry + 12);
    if NameAddress = 0 then begin
      if (U32(Entry) or U32(Entry + 4) or U32(Entry + 8) or U32(Entry + 16)) <> 0 then
        Invalid('PE import does not have a module name.');
      Exit;
    end;
    NameData := AddressRange(NameAddress);
    Compiler := CompilerForLibrary(ZeroString(NameData.Offset, NameData.Offset + NameData.Size, Next));
    if Compiler <> 0 then begin
      if (Result <> 0) and (Result <> Compiler) then
        Invalid('Imported RAD Studio packages have conflicting versions.');
      Result := Compiler;
    end;
    Inc(Entry, ImportEntrySize);
  end;
end;

function TPackageImage.ProducerCompiler: Integer;
const
  VersionPattern = 'Delphi for Win';
  CompilerMarker = ' compiler version ';
var
  // The compiler writes an ASCII identification string into Windows packages.
  ImageText, &Platform, Marker: AnsiString;
  SearchFrom, MarkerStart, VersionStart, Stop, Dot, Major, Minor: Integer;
begin
  Result := 0;
  SetString(ImageText, PAnsiChar(Pointer(FBytes)), Length(FBytes));
  if FX64 then
    &Platform := VersionPattern + '64'
  else
    &Platform := VersionPattern + '32';
  Marker := &Platform + CompilerMarker;
  SearchFrom := 1;
  while SearchFrom <= Length(ImageText) do begin
    MarkerStart := System.AnsiStrings.PosEx(Marker, ImageText, SearchFrom);
    if MarkerStart = 0 then
      Exit;
    VersionStart := MarkerStart + Length(Marker);
    Stop := VersionStart;
    while (Stop <= Length(ImageText)) and (ImageText[Stop] in ['0'..'9', '.']) do
      Inc(Stop);
    SearchFrom := Stop + 1;
    Dot := System.AnsiStrings.PosEx('.', ImageText, VersionStart);
    if (Dot > VersionStart) and (Dot < Stop - 1)
      and TryStrToInt(string(Copy(ImageText, VersionStart, Dot - VersionStart)), Major)
      and TryStrToInt(string(Copy(ImageText, Dot + 1, Stop - Dot - 1)), Minor)
      and (Major >= 9) and (Major <= (MaxInt - 9) div 10) and (Minor in [0..9])
    then begin
      if (Result <> 0) and (Result <> Major * 10 + Minor) then
        Invalid('Conflicting Delphi compiler identification strings.');
      Result := Major * 10 + Minor;
    end;
  end;
end;

function TPackageImage.ReadInfo: TPackageInfo;
var
  Info, Description, ExportDirectory, ExportName: TImageRange;
  Flags, Count: Cardinal;
  Cursor, Limit, Next: NativeInt;
  FromRequires, FromImports, FromProducer, Compiler, Terminator: Integer;
  UnitFlags: Byte;
  UnitName: string;
begin
  Info := Resource('PACKAGEINFO');
  if Info.Size < 8 then
    Invalid('Missing or truncated Delphi PACKAGEINFO resource.');
  Flags := U32(Info.Offset);
  if Flags and PackageModuleMask <> PackageModule then
    Invalid('Delphi module is not a package.');
  if Flags and (DesignOnly or RunOnly) = (DesignOnly or RunOnly) then
    Invalid('Package has conflicting usage flags.');
  Count := U32(Info.Offset + 4);
  Cursor := Info.Offset + 8;
  Limit := Info.Offset + Info.Size;
  if Count > Cardinal(Info.Size - 8) div 2 then
    Invalid('Truncated Delphi package dependency list.');
  FromRequires := 0;
  while Count > 0 do begin
    Compiler := CompilerForLibrary(ZeroString(Cursor + 1, Limit, Next));
    if Compiler <> 0 then begin
      if (FromRequires <> 0) and (FromRequires <> Compiler) then
        Invalid('Required RAD Studio packages have conflicting versions.');
      FromRequires := Compiler;
    end;
    Cursor := Next;
    Dec(Count);
  end;
  if Limit - Cursor < SizeOf(Cardinal) then
    Invalid('Missing Delphi package unit list.');
  Count := U32(Cursor);
  Inc(Cursor, SizeOf(Cardinal));
  if Count > Cardinal(Limit - Cursor) div 3 then
    Invalid('Truncated Delphi package unit list.');
  Result.PackageName := '';
  while Count > 0 do begin
    if Limit - Cursor < 3 then
      Invalid('Truncated Delphi package unit entry.');
    UnitFlags := FBytes[Cursor];
    UnitName := ZeroString(Cursor + 2, Limit, Next);
    // The package unit names the DPK independently of LIBPREFIX/LIBSUFFIX.
    if UnitFlags and $02 <> 0 then
      Result.PackageName := UnitName;
    Cursor := Next;
    Dec(Count);
  end;
  // Some packages only identify their original DCP/BPI after the unit table.
  if (Result.PackageName = '') and (Limit - Cursor >= 2) then
    Result.PackageName := ZeroString(Cursor + 1, Limit, Next);
  FromProducer := ProducerCompiler;
  FromImports := ImportedCompiler;
  Result.Compiler := FromImports;
  for Compiler in TArray<Integer>.Create(FromRequires, FromProducer) do begin
    if Compiler = 0 then
      Continue;
    if (Result.Compiler <> 0) and (Result.Compiler <> Compiler) then
      Invalid('Delphi compiler and package dependencies have conflicting versions.');
    Result.Compiler := Compiler;
  end;
  if Result.Compiler = 0 then begin
    // The RTL itself may have neither a Delphi dependency nor a compiler string.
    ExportDirectory := Directory(0);
    if (ExportDirectory.Size >= 40) and (U32(ExportDirectory.Offset + 12) <> 0) then begin
      ExportName := AddressRange(U32(ExportDirectory.Offset + 12));
      Result.Compiler := CompilerForLibrary(ZeroString(ExportName.Offset, ExportName.Offset + ExportName.Size, Next));
    end;
  end;
  Result.FileName := FFileName;
  Result.X64 := FX64;
  Result.DesignTime := Flags and RunOnly = 0;
  Description := Resource('DESCRIPTION');
  if (Description.Size mod SizeOf(Char)) <> 0 then
    Invalid('Invalid Delphi package description.');
  Result.Description := '';
  if Description.Size > 0 then begin
    SetString(Result.Description, PChar(@FBytes[Description.Offset]), Description.Size div SizeOf(Char));
    Terminator := Pos(#0, Result.Description);
    if Terminator > 0 then
      SetLength(Result.Description, Terminator - 1);
  end;
  if Result.Description = '' then
    Result.Description := ExtractFileName(FFileName);
end;

function ReadPackageInfo(const FileName: string): TPackageInfo;
var
  Image: TPackageImage;
begin
  Image := TPackageImage.Create(FileName);
  try
    Result := Image.ReadInfo;
  finally
    Image.Free;
  end;
end;

function HasWildcard(const Spec: string): Boolean;
begin
  Result := ContainsStr(Spec, '*') or ContainsStr(Spec, '?');
end;

procedure ExpandPackageSpecs(Specs, Files: TStrings);
var
  Path, Candidate: string;
  Matches: TStringList;
  Search: TSearchRec;
  Found: Boolean;
  Code: Integer;
begin
  Matches := TStringList.Create;
  try
    Matches.Sorted := True;
    Matches.Duplicates := dupIgnore;
    Matches.AddStrings(Files);
    for var Spec in Specs do begin
      Path := ExpandFileName(Spec);
      if not HasWildcard(Path) then begin
        Matches.Add(Path);
        Continue;
      end;
      if HasWildcard(ExtractFilePath(Path)) then
        raise EArgumentException.CreateFmt('Use wildcards in the BPL filename only: %s', [Spec]);
      Found := False;
      Code := FindFirst(Path, faAnyFile, Search);
      case Code of
        0:
          try
            repeat
              if (Search.Attr and faDirectory = 0) and SameText(ExtractFileExt(Search.Name), '.bpl') then begin
                Candidate := ExtractFilePath(Path) + Search.Name;
                Matches.Add(Candidate);
                Found := True;
              end;
              Code := FindNext(Search);
            until Code <> 0;
            if Code <> ERROR_NO_MORE_FILES then
              RaiseLastOSError(Code, Path);
          finally
            FindClose(Search);
          end;
        ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_INVALID_DRIVE, ERROR_NO_MORE_FILES:
          ;  // No files match this pattern.
        else
          RaiseLastOSError(Code, Path);
      end;
      if not Found then
        FailWithExit(Format('No .bpl files match %s.', [Spec]), HelperInputNotFound);
    end;
    Files.Assign(Matches);
  finally
    Matches.Free;
  end;
end;

procedure ResolveCompiler(var Info: TPackageInfo; &Override: Integer);
begin
  if &Override = 0 then
    Exit;
  if (Info.Compiler <> 0) and (Info.Compiler <> &Override) then
    FailWithExit(Format('%s was compiled with Delphi compiler %d, which does not match %d.', [Info.FileName, Info.Compiler, &Override]), HelperNoMatch);
  Info.Compiler := &Override;
end;

function PackageSubKey(const Target: TPackageTarget; const Name: string): string;
begin
  Result := Target.Key + '\' + Name;
  if Target.X64 then
    Result := Result + ' x64';
end;

function InstallerPath(const ValueName: string; const Target: TPackageTarget): string;
var
  Macro, Base, Expanded: string;
  EndMacro: Integer;
  Size: DWORD;
begin
  Result := ValueName;
  EndMacro := Pos(')', Result);
  if StartsStr('$(', Result) and (EndMacro > 2) then begin
    Macro := Copy(Result, 3, EndMacro - 3);
    if SameText(Macro, 'BDSBIN') and (Target.App <> '') then
      Base := ExtractFileDir(Target.App)
    else if SameText(Macro, 'BDS') then
      Base := ExcludeTrailingPathDelimiter(Target.Root);
    if Base <> '' then
      Result := Base + Copy(Result, EndMacro + 1, MaxInt);
  end;
  if ContainsStr(Result, '%') then begin
    Size := ExpandEnvironmentStrings(PChar(Result), nil, 0);
    if Size <> 0 then begin
      SetLength(Expanded, Size);
      if ExpandEnvironmentStrings(PChar(Result), PChar(Expanded), Size) = Size then begin
        SetLength(Expanded, Size - 1);
        Result := Expanded;
      end;
    end;
  end;
end;

function IsPathSpec(const Spec: string): Boolean;
begin
  Result := ContainsStr(Spec, '\') or ContainsStr(Spec, '/') or ContainsStr(Spec, ':');
end;

function SamePackagePath(const ValueName, FileName: string; const Target: TPackageTarget): Boolean;
var
  Path: string;
begin
  Path := InstallerPath(ValueName, Target);
  Result := (Path <> '') and not StartsStr('$(', Path)
    and (TPath.IsPathRooted(Path)) and SameText(ExpandFileName(Path), FileName);
end;

function RegistryValues(const Key: string; Names: TStrings): Boolean;
var
  Registry: TRegistry;
begin
  Names.Clear;
  Registry := TRegistry.Create(KEY_READ);
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    Result := Registry.OpenKeyReadOnly(Key);
    if Result then
      Registry.GetValueNames(Names)
    else if not (Registry.LastError in [ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND]) then
      raise EOSError.CreateFmt('Cannot read HKCU\%s: %s', [Key, Registry.LastErrorMsg]);
  finally
    Registry.Free;
  end;
end;

function PackageBaseName(const FileName: string): string;
begin
  Result := Copy(FileName, LastDelimiter('/\:', FileName) + 1, MaxInt);
end;

function PathForEntry(const Entry: string; const Target: TPackageTarget): string;
begin
  Result := InstallerPath(Entry, Target);
  if TPath.IsPathRooted(Result) then
    Result := ExpandFileName(Result);
end;

function EntriesMatch(const Entry, Other: string; const Target: TPackageTarget): Boolean;
begin
  Result := SameText(Entry, Other) or SameText(PathForEntry(Entry, Target), PathForEntry(Other, Target));
end;

type
  TPackageRegistryLayout = record
    FirstIDEKnown, FirstIDEDisabled: Integer;
  end;

function ReadKnownAndDisabled(const Target: TPackageTarget; Known, Disabled: TStrings): TPackageRegistryLayout;
var
  Names: TStringList;
begin
  Names := TStringList.Create;
  try
    RegistryValues(PackageSubKey(Target, KnownPackages), Known);
    Result.FirstIDEKnown := Known.Count;
    RegistryValues(PackageSubKey(Target, KnownIDEPackages), Names);
    Known.AddStrings(Names);
    RegistryValues(PackageSubKey(Target, DisabledPackages), Disabled);
    Result.FirstIDEDisabled := Disabled.Count;
    RegistryValues(PackageSubKey(Target, DisabledIDEPackages), Names);
    Disabled.AddStrings(Names);
  finally
    Names.Free;
  end;
end;

function EntryInList(const Entry: string; List: TStrings; const Target: TPackageTarget): Boolean;
begin
  for var Other in List do
    if EntriesMatch(Entry, Other, Target) then
      Exit(True);
  Result := False;
end;

function ReadEntryDescription(const Target: TPackageTarget; const Entry: string): string;
var
  Registry: TRegistry;
begin
  Result := '';
  Registry := TRegistry.Create(KEY_READ);
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    for var SubKey in TArray<string>.Create(KnownPackages, KnownIDEPackages,
      DisabledPackages, DisabledIDEPackages) do
      if Registry.OpenKeyReadOnly(PackageSubKey(Target, SubKey)) and Registry.ValueExists(Entry) and (Registry.GetDataType(Entry) in [rdString, rdExpandString]) then
        Exit(Registry.ReadString(Entry));
  finally
    Registry.Free;
  end;
end;

function FindRegistration(const Target: TPackageTarget; const FileName: string;
  Known, Disabled: TStrings; IgnorePath: Boolean; out Entry: string): TPackageRegistration;
var
  QueryPath, BaseName: string;

  function FindEntry(Names: TStrings): string;
  begin
    for var Name in Names do
      if SamePackagePath(Name, QueryPath, Target) then
        Exit(Name);
    if IgnorePath then
      for var Name in Names do
        if SameText(PackageBaseName(Name), BaseName) then
          Exit(Name);
    Result := '';
  end;

begin
  Result := Default(TPackageRegistration);
  QueryPath := ExpandFileName(FileName);
  BaseName := PackageBaseName(FileName);
  Entry := FindEntry(Known);
  Result.Registered := Entry <> '';
  Result.Enabled := Result.Registered and not EntryInList(Entry, Disabled, Target);
  if not Result.Registered then
    Entry := FindEntry(Disabled);
  if Entry <> '' then
    Result.RegisteredPath := PathForEntry(Entry, Target);
end;

function ReadPackageRegistration(const Target: TPackageTarget; const FileName: string; IgnorePath: Boolean): TPackageRegistration;
var
  Known, Disabled: TStringList;
  Entry: string;
begin
  Known := TStringList.Create;
  Disabled := TStringList.Create;
  try
    ReadKnownAndDisabled(Target, Known, Disabled);
    Result := FindRegistration(Target, FileName, Known, Disabled, IgnorePath, Entry);
    if Entry <> '' then
      Result.Description := ReadEntryDescription(Target, Entry);
  finally
    Disabled.Free;
    Known.Free;
  end;
end;

procedure OpenPackageKey(Registry: TRegistry; const Key: string; CanCreate: Boolean);
begin
  if not Registry.OpenKey(Key, CanCreate) then
    raise EOSError.CreateFmt('Cannot open HKCU\%s for writing: %s', [Key, Registry.LastErrorMsg]);
end;

procedure RemovePackageValue(Registry: TRegistry; const ValueName: string);
begin
  if not Registry.DeleteValue(ValueName) and (Registry.LastError <> ERROR_FILE_NOT_FOUND) then
    raise EOSError.CreateFmt('Cannot remove %s from HKCU\%s: %s', [ValueName, Registry.CurrentPath, Registry.LastErrorMsg]);
end;

procedure SelectRegistrationEntry(const Target: TPackageTarget; const Info: TPackageInfo;
  RegistryKind: TPackageRegistryKind; Force: Boolean; out Key, ValueName: string; Replaced: TStrings = nil);
var
  Entries: TStringList;
  Candidate: string;
  Found: Boolean;
begin
  Key := PackageSubKey(Target, IfThen(RegistryKind = prIDE, KnownIDEPackages, KnownPackages));
  ValueName := Info.FileName;
  Found := False;
  if Assigned(Replaced) then
    Replaced.Clear;
  Entries := TStringList.Create;
  try
    for var SubKey in TArray<string>.Create(KnownIDEPackages, KnownPackages) do begin
      Candidate := PackageSubKey(Target, SubKey);
      RegistryValues(Candidate, Entries);
      for var Entry in Entries do begin
        if not SameText(PackageBaseName(Entry), PackageBaseName(Info.FileName)) then
          Continue;
        if ((RegistryKind <> prAuto) or Found) and not SameText(Key, Candidate) then
          raise EArgumentException.CreateFmt('%s already has %s registered in HKCU\%s.', [Target.Name, PackageBaseName(Entry), Candidate]);
        if SamePackagePath(Entry, Info.FileName, Target) then
          ValueName := Entry
        else if not Force then
          raise EArgumentException.CreateFmt('%s already has a package named %s at %s. Use -Force to replace it.',
            [Target.Name, PackageBaseName(Info.FileName), PathForEntry(Entry, Target)])
        else if Assigned(Replaced) then
          Replaced.Add(Entry);
        Key := Candidate;
        Found := True;
      end;
    end;
  finally
    Entries.Free;
  end;
end;

procedure ApplyRegistration(const Target: TPackageTarget; const Info: TPackageInfo; RegistryKind: TPackageRegistryKind; Force: Boolean);
var
  KnownRegistry, DisabledRegistry, DisabledIDERegistry: TRegistry;
  Key, ValueName, DisabledKey: string;
  Disabled, DisabledIDE, Replaced: TStringList;

  procedure PrepareDisabled(Registry: TRegistry; const Key: string; Entries: TStrings);
  begin
    RegistryValues(Key, Entries);
    // Clear stale markers by name, including markers for a previous path.
    for var I := Entries.Count - 1 downto 0 do
      if not SameText(PackageBaseName(Entries[I]), PackageBaseName(ValueName)) then
        Entries.Delete(I);
    if (Entries.Count > 0) and not Registry.OpenKey(Key, False) then
      raise EOSError.CreateFmt('Cannot open HKCU\%s for writing: %s', [Key, Registry.LastErrorMsg]);
  end;

  procedure Enable(Registry: TRegistry; Entries: TStrings);
  begin
    for var Entry in Entries do
      if not Registry.DeleteValue(Entry) and (Registry.LastError <> ERROR_FILE_NOT_FOUND) then
        raise EOSError.CreateFmt('Cannot enable %s in HKCU\%s: %s', [Info.FileName, Registry.CurrentPath, Registry.LastErrorMsg]);
  end;

begin
  KnownRegistry := TRegistry.Create(KEY_SET_VALUE);
  DisabledRegistry := TRegistry.Create(KEY_SET_VALUE);
  DisabledIDERegistry := TRegistry.Create(KEY_SET_VALUE);
  Disabled := TStringList.Create;
  DisabledIDE := TStringList.Create;
  Replaced := TStringList.Create;
  try
    SelectRegistrationEntry(Target, Info, RegistryKind, Force, Key, ValueName, Replaced);
    KnownRegistry.RootKey := HKEY_CURRENT_USER;
    DisabledRegistry.RootKey := HKEY_CURRENT_USER;
    DisabledIDERegistry.RootKey := HKEY_CURRENT_USER;
    DisabledKey := PackageSubKey(Target, DisabledPackages);
    PrepareDisabled(DisabledRegistry, DisabledKey, Disabled);
    DisabledKey := PackageSubKey(Target, DisabledIDEPackages);
    PrepareDisabled(DisabledIDERegistry, DisabledKey, DisabledIDE);
    OpenPackageKey(KnownRegistry, Key, True);
    KnownRegistry.WriteString(ValueName, Info.Description);
    for var OldEntry in Replaced do
      RemovePackageValue(KnownRegistry, OldEntry);
    Enable(DisabledRegistry, Disabled);
    Enable(DisabledIDERegistry, DisabledIDE);
  finally
    Replaced.Free;
    DisabledIDE.Free;
    Disabled.Free;
    DisabledIDERegistry.Free;
    DisabledRegistry.Free;
    KnownRegistry.Free;
  end;
end;

function IsCompatible(const Target: TPackageTarget; const Info: TPackageInfo): Boolean;
begin
  Result := (Target.Key <> '') and (Target.Compiler = Info.Compiler) and (Target.X64 = Info.X64);
end;

function AcquirePackageRegistrationLock: THandle;
var
  ErrorCode: DWORD;
begin
  Result := CreateMutex(nil, False, 'Local\DelphiCompileHelper.PackageRegistration');
  if Result = 0 then
    RaiseLastOSError;
  if WaitForSingleObject(Result, INFINITE) = WAIT_FAILED then begin
    ErrorCode := GetLastError;
    CloseHandle(Result);
    RaiseLastOSError(ErrorCode);
  end;
end;

procedure RegisterPackages(Files: TStrings; const Targets: TPackageTargets; DryRun: Boolean;
  CompilerOverride: Integer; Quiet: Boolean; RegistryKind: TPackageRegistryKind; Force: Boolean);
type
  TRegistration = record
    Target: TPackageTarget;
    Info: TPackageInfo;
  end;
var
  Plan: TList<TRegistration>;
  Expanded, Replaced: TStringList;
  Lock: THandle;
  Item: TRegistration;
  Info: TPackageInfo;
  Found: Boolean;
  Key, ValueName, MatchedIDE: string;
begin
  if Length(Targets) = 0 then
    FailWithExit('No matching installed IDEs.', HelperIDENotFound);
  Expanded := TStringList.Create;
  Plan := TList<TRegistration>.Create;
  Replaced := TStringList.Create;
  Lock := 0;
  try
    if not DryRun then
      Lock := AcquirePackageRegistrationLock;
    ExpandPackageSpecs(Files, Expanded);
    for var FileName in Expanded do begin
      Info := ReadPackageInfo(FileName);
      if not Info.DesignTime then begin
        if not Quiet then
          WriteLn('Runtime only', #9, Info.FileName);
        Continue;
      end;
      ResolveCompiler(Info, CompilerOverride);
      if Info.Compiler = 0 then
        raise EArgumentException.CreateFmt('Cannot determine the Delphi compiler for %s. Select one Delphi version explicitly.',
          [Info.FileName]);
      Found := False;
      MatchedIDE := '';
      for var Target in Targets do
        if IsCompatible(Target, Info) then begin
          if Target.IDE <> '' then begin
            if (MatchedIDE <> '') and (MatchedIDE <> Target.IDE) then
              FailWithExit(Format('%s matches multiple Delphi IDE versions (%s and %s). Select one Delphi version with -Version.',
                [Info.FileName, MatchedIDE, Target.IDE]), HelperError);
            MatchedIDE := Target.IDE;
          end;
          SelectRegistrationEntry(Target, Info, RegistryKind, Force, Key, ValueName);
          for var Pending in Plan do
            if SameText(Pending.Target.Key, Target.Key) and (Pending.Target.X64 = Target.X64)
                and SameText(PackageBaseName(Pending.Info.FileName), PackageBaseName(Info.FileName))
                and not SameText(Pending.Info.FileName, Info.FileName) then
              raise EArgumentException.CreateFmt('%s cannot register both %s and %s.',
                [Target.Name, Pending.Info.FileName, Info.FileName]);
          Item.Target := Target;
          Item.Info := Info;
          Plan.Add(Item);
          Found := True;
        end;
      if not Found then
        FailWithExit(Format('No selected IDE matches the compiler and architecture of %s.', [Info.FileName]), HelperNoMatch);
    end;
    if Plan.Count = 0 then
      FailWithExit('No design-time packages to register.', HelperNoMatch);
    for Item in Plan do begin
      if not DryRun then
        ApplyRegistration(Item.Target, Item.Info, RegistryKind, Force);
      if not Quiet then begin
        SelectRegistrationEntry(Item.Target, Item.Info, RegistryKind, Force, Key, ValueName, Replaced);
        if DryRun then begin
          for var OldEntry in Replaced do
            WriteLn('Would remove old registration', #9, Item.Target.Name, #9, OldEntry, #9, 'HKCU\', Key);
          Write('Would register');
        end else
          Write('Registered');
        WriteLn(#9, Item.Target.Name, #9, ValueName, #9, 'HKCU\', Key);
      end;
    end;
  finally
    if Lock <> 0 then begin
      ReleaseMutex(Lock);
      CloseHandle(Lock);
    end;
    Replaced.Free;
    Plan.Free;
    Expanded.Free;
  end;
end;

function MatchFileName(const Spec, FileName: string): Boolean;
var
  PatternIndex, NameIndex, Star, Backtrack: Integer;
  Pattern, Name: string;
begin
  if not SameText(ExtractFileExt(FileName), '.bpl') then
    Exit(False);
  Pattern := LowerCase(Spec);
  if not HasWildcard(Pattern) and not EndsStr('.bpl', Pattern) then
    Pattern := Pattern + '.bpl';
  Name := LowerCase(FileName);
  PatternIndex := 1;
  NameIndex := 1;
  Star := 0;
  Backtrack := 0;
  while NameIndex <= Length(Name) do begin
    if (PatternIndex <= Length(Pattern)) and ((Pattern[PatternIndex] = '?') or (Pattern[PatternIndex] = Name[NameIndex])) then begin
      Inc(PatternIndex);
      Inc(NameIndex);
    end else if (PatternIndex <= Length(Pattern)) and (Pattern[PatternIndex] = '*') then begin
      Star := PatternIndex;
      Inc(PatternIndex);
      Backtrack := NameIndex;
    end else if Star <> 0 then begin
      Inc(Backtrack);
      NameIndex := Backtrack;
      PatternIndex := Star + 1;
    end else
      Exit(False);
  end;
  while (PatternIndex <= Length(Pattern)) and (Pattern[PatternIndex] = '*') do
    Inc(PatternIndex);
  Result := PatternIndex > Length(Pattern);
end;

type
  TPackageRegistryEntry = record
    Target: TPackageTarget;
    Key, SubKey, ValueName: string;
  end;

function FindPackageEntries(Specs: TStrings; const Targets: TPackageTargets;
  const SubKeys: array of string): TArray<TPackageRegistryEntry>;
var
  Plan: TList<TPackageRegistryEntry>;
  Entries: TStringList;
  Matched: TArray<Boolean>;
  Item: TPackageRegistryEntry;
  Selected: Boolean;
begin
  if Specs.Count = 0 then
    raise EArgumentException.Create('A package is required.');
  if Length(Targets) = 0 then
    FailWithExit('No matching installed IDEs.', HelperIDENotFound);
  SetLength(Matched, Specs.Count);
  Plan := TList<TPackageRegistryEntry>.Create;
  Entries := TStringList.Create;
  try
    for var Target in Targets do
      for var SubKey in SubKeys do begin
        Item.Target := Target;
        Item.SubKey := SubKey;
        Item.Key := PackageSubKey(Target, SubKey);
        RegistryValues(Item.Key, Entries);
        for var Entry in Entries do begin
          Selected := False;
          for var I := 0 to Specs.Count - 1 do
            if MatchFileName(PackageBaseName(Specs[I]), PackageBaseName(Entry)) then begin
              Matched[I] := True;
              Selected := True;
            end;
          if Selected then begin
            Item.ValueName := Entry;
            Plan.Add(Item);
          end;
        end;
      end;
    for var I := 0 to High(Matched) do
      if not Matched[I] then
        FailWithExit(Format('No selected IDE has a registry entry for %s.', [Specs[I]]), HelperNoMatch);
    Result := Plan.ToArray;
  finally
    Entries.Free;
    Plan.Free;
  end;
end;

procedure UnregisterPackages(Specs: TStrings; const Targets: TPackageTargets; DryRun: Boolean; Quiet: Boolean);
var
  Plan: TArray<TPackageRegistryEntry>;
  Registry: TRegistry;
begin
  Plan := FindPackageEntries(Specs, Targets, [KnownPackages, KnownIDEPackages,
    DisabledPackages, DisabledIDEPackages]);
  Registry := TRegistry.Create(KEY_SET_VALUE);
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    for var Item in Plan do begin
      if not DryRun then begin
        OpenPackageKey(Registry, Item.Key, False);
        RemovePackageValue(Registry, Item.ValueName);
        Registry.CloseKey;
      end;
      if not Quiet then
        WriteLn(IfThen(DryRun, 'Would unregister', 'Unregistered'), #9,
          Item.Target.Name, #9, Item.ValueName, #9, 'HKCU\', Item.Key);
    end;
  finally
    Registry.Free;
  end;
end;

procedure SetPackagesEnabled(Specs: TStrings; const Targets: TPackageTargets; Enabled, DryRun: Boolean);
var
  Plan: TArray<TPackageRegistryEntry>;
  Entries: TStringList;
  Registry: TRegistry;
  Action, Key: string;
begin
  Plan := FindPackageEntries(Specs, Targets, [KnownPackages, KnownIDEPackages]);
  if Enabled then
    Action := IfThen(DryRun, 'Would enable', 'Enabled')
  else
    Action := IfThen(DryRun, 'Would disable', 'Disabled');
  Entries := TStringList.Create;
  Registry := TRegistry.Create(KEY_SET_VALUE);
  try
    Registry.RootKey := HKEY_CURRENT_USER;
    for var Item in Plan do begin
      if not DryRun then
        if Enabled then begin
          // Older registrations may have a marker in either disabled key.
          for var SubKey in TArray<string>.Create(DisabledPackages, DisabledIDEPackages) do begin
            Key := PackageSubKey(Item.Target, SubKey);
            RegistryValues(Key, Entries);
            for var Entry in Entries do
              if EntriesMatch(Entry, Item.ValueName, Item.Target) then begin
                OpenPackageKey(Registry, Key, False);
                RemovePackageValue(Registry, Entry);
                Registry.CloseKey;
              end;
          end;
        end else begin
          Key := PackageSubKey(Item.Target, IfThen(Item.SubKey = KnownIDEPackages, DisabledIDEPackages, DisabledPackages));
          RegistryValues(Key, Entries);
          if not EntryInList(Item.ValueName, Entries, Item.Target) then begin
            OpenPackageKey(Registry, Key, True);
            Registry.WriteString(Item.ValueName, ReadEntryDescription(Item.Target, Item.ValueName));
            Registry.CloseKey;
          end;
        end;
      WriteLn(Action, #9, Item.Target.Name, #9, Item.ValueName);
    end;
  finally
    Registry.Free;
    Entries.Free;
  end;
end;

function QueryPackages(Specs: TStrings; const Targets: TPackageTargets; CompilerOverride: Integer; RequireEnabled: Boolean): Boolean;
var
  FileSpecs, Files, Names, Known, Disabled: TStringList;
  Info: TPackageInfo;
  Registration: TPackageRegistration;
  Entry, Status, ActiveStatus, EntryType: string;
  Layout: TPackageRegistryLayout;
  Found, FoundInTarget, Enabled: Boolean;
begin
  if Length(Targets) = 0 then
    FailWithExit('No matching installed IDEs.', HelperIDENotFound);
  FileSpecs := TStringList.Create;
  Files := TStringList.Create;
  Names := TStringList.Create;
  Known := TStringList.Create;
  Disabled := TStringList.Create;
  try
    for var Spec in Specs do
      if IsPathSpec(Spec) then
        FileSpecs.Add(Spec)
      else
        Names.Add(Spec);
    ExpandPackageSpecs(FileSpecs, Files);
    ActiveStatus := IfThen(RequireEnabled, 'Enabled', 'Registered');
    Result := True;
    WriteLn('IDE', #9, 'Status', #9, 'Type', #9, 'Package');
    for var Spec in Names do begin
      Found := False;
      for var Target in Targets do begin
        Layout := ReadKnownAndDisabled(Target, Known, Disabled);
        FoundInTarget := False;
        for var I := 0 to Known.Count - 1 do begin
          Entry := Known[I];
          if MatchFileName(Spec, PackageBaseName(Entry)) then begin
            FoundInTarget := True;
            Enabled := not EntryInList(Entry, Disabled, Target);
            Status := IfThen(Enabled, ActiveStatus, 'Disabled');
            Found := Found or Enabled or not RequireEnabled;
            EntryType := IfThen(I >= Layout.FirstIDEKnown, 'IDE', 'User');
            WriteLn(Target.Name, #9, Status, #9, EntryType, #9, Entry);
          end;
        end;
        for var I := 0 to Disabled.Count - 1 do begin
          Entry := Disabled[I];
          if MatchFileName(Spec, PackageBaseName(Entry)) and not EntryInList(Entry, Known, Target) then begin
            FoundInTarget := True;
            EntryType := IfThen(I >= Layout.FirstIDEDisabled, 'IDE', 'User');
            WriteLn(Target.Name, #9, 'Disabled', #9, EntryType, #9, Entry);
          end;
        end;
        if not FoundInTarget then
          WriteLn(Target.Name, #9, 'Missing', #9, #9, Spec);
      end;
      Result := Found and Result;
    end;
    for var FileName in Files do begin
      Info := ReadPackageInfo(FileName);
      if Info.Compiler = 0 then
        Info.Compiler := CompilerOverride;
      Found := False;
      for var Target in Targets do begin
        EntryType := '';
        if not Info.DesignTime then
          Status := 'Runtime only'
        else if Info.Compiler = 0 then
          Status := 'Unknown compiler'
        else if not IsCompatible(Target, Info) then
          Status := 'Incompatible'
        else begin
          Layout := ReadKnownAndDisabled(Target, Known, Disabled);
          Registration := FindRegistration(Target, Info.FileName, Known, Disabled, False, Entry);
          if Registration.Registered then begin
            Status := IfThen(Registration.Enabled, ActiveStatus, 'Disabled');
            Found := Found or Registration.Enabled or not RequireEnabled;
            EntryType := IfThen(Known.IndexOf(Entry) >= Layout.FirstIDEKnown, 'IDE', 'User');
          end else if Entry <> '' then begin
            Status := 'Disabled';
            EntryType := IfThen(Disabled.IndexOf(Entry) >= Layout.FirstIDEDisabled, 'IDE', 'User');
          end else
            Status := 'Missing';
        end;
        WriteLn(Target.Name, #9, Status, #9, EntryType, #9, Info.FileName);
      end;
      Result := Found and Result;
    end;
  finally
    Disabled.Free;
    Known.Free;
    Names.Free;
    Files.Free;
    FileSpecs.Free;
  end;
end;

end.

