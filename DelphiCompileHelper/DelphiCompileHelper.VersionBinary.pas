unit DelphiCompileHelper.VersionBinary;

interface

uses
  System.SysUtils;

function ReadBinaryVersions(const FileName: string; out FileVersion, ProductVersion: string): Boolean;
function EditBinaryVersions(const FileName, FileVersion, ProductVersion: string): TBytes;

implementation

uses
  Winapi.Windows, System.Classes, System.Generics.Collections, System.IOUtils, System.StrUtils;

type
  TVersionBlock = class
    Key: string;
    Kind: Word;
    Value: TBytes;
    Children: TObjectList<TVersionBlock>;
    constructor Create;
    destructor Destroy; override;
  end;

  TResourceEntry = record
    Start, DataStart, DataLength, Next: NativeInt;
    IsVersion: Boolean;
  end;

  TResourceReadContext = record
    Data: TList<TBytes>;
    Error: string;
  end;
  PResourceReadContext = ^TResourceReadContext;

constructor TVersionBlock.Create;
begin
  inherited;
  Children := TObjectList<TVersionBlock>.Create;
end;

destructor TVersionBlock.Destroy;
begin
  Children.Free;
  inherited;
end;

procedure RequireValid(Condition: Boolean);
begin
  if not Condition then
    raise EArgumentException.Create('Invalid Windows version resource or resource file.');
end;

function Aligned(Offset: NativeInt): NativeInt;
begin
  Result := (Offset + 3) and not NativeInt(3);
end;

function ReadWideString(const Data: TBytes; var Offset: NativeInt; Limit: NativeInt): string;
var
  Start: NativeInt;
begin
  Start := Offset;
  while (Offset <= Limit - SizeOf(Char)) and (PWord(@Data[Offset])^ <> 0) do
    Inc(Offset, SizeOf(Char));
  RequireValid(Offset <= Limit - SizeOf(Char));
  SetString(Result, PChar(@Data[Start]), (Offset - Start) div SizeOf(Char));
  Inc(Offset, SizeOf(Char));
end;

function ParseVersionBlock(const Data: TBytes; Start, Limit: NativeInt;
  Depth: Integer): TVersionBlock;
var
  Offset, BlockEnd, ValueSize: NativeInt;
  Child: TVersionBlock;
begin
  RequireValid((Depth <= 16) and (Start <= Limit - 6));
  BlockEnd := Start + PWord(@Data[Start])^;
  RequireValid((BlockEnd >= Start + 8) and (BlockEnd <= Limit));

  Result := TVersionBlock.Create;
  try
    Offset := Start + 6;
    Result.Key := ReadWideString(Data, Offset, BlockEnd);
    Result.Kind := PWord(@Data[Start + 4])^;
    RequireValid(Result.Kind <= 1);
    ValueSize := PWord(@Data[Start + 2])^;
    if (Depth > 0) and (Result.Kind = 1) then
      ValueSize := ValueSize * SizeOf(Char);
    if ValueSize <> 0 then begin
      Offset := Aligned(Offset);
      RequireValid(ValueSize <= BlockEnd - Offset);
      Result.Value := Copy(Data, Offset, ValueSize);
      Inc(Offset, ValueSize);
    end;

    Offset := Aligned(Offset);
    while Offset < BlockEnd do begin
      Child := ParseVersionBlock(Data, Offset, BlockEnd, Depth + 1);
      Result.Children.Add(Child);
      Offset := Aligned(Offset + PWord(@Data[Offset])^);
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure PadStream(Stream: TStream);
var
  Padding: Cardinal;
  Count: Integer;
begin
  Padding := 0;
  Count := Aligned(Stream.Position) - Stream.Position;
  if Count <> 0 then
    Stream.WriteBuffer(Padding, Count);
end;

procedure WriteVersionBlock(Stream: TStream; Block: TVersionBlock; IsRoot: Boolean);
var
  Start, BlockEnd: Int64;
  Header: array[0..2] of Word;
  ValueLength: NativeInt;
  Zero: Char;
begin
  Start := Stream.Position;
  ValueLength := Length(Block.Value);
  if (not IsRoot) and (Block.Kind = 1) then
    ValueLength := ValueLength div SizeOf(Char);
  RequireValid(ValueLength <= High(Word));
  Header[0] := 0;
  Header[1] := ValueLength;
  Header[2] := Block.Kind;
  Stream.WriteBuffer(Header, SizeOf(Header));
  if Block.Key <> '' then
    Stream.WriteBuffer(PChar(Block.Key)^, Length(Block.Key) * SizeOf(Char));
  Zero := #0;
  Stream.WriteBuffer(Zero, SizeOf(Zero));
  if Length(Block.Value) <> 0 then begin
    PadStream(Stream);
    Stream.WriteBuffer(Block.Value[0], Length(Block.Value));
  end;
  for var Child in Block.Children do begin
    PadStream(Stream);
    WriteVersionBlock(Stream, Child, False);
  end;
  BlockEnd := Stream.Position;
  RequireValid(BlockEnd - Start <= High(Word));
  Header[0] := BlockEnd - Start;
  Stream.Position := Start;
  Stream.WriteBuffer(Header[0], SizeOf(Word));
  Stream.Position := BlockEnd;
end;

function FixedInfo(Block: TVersionBlock): PVSFixedFileInfo;
begin
  RequireValid(SameText(Block.Key, 'VS_VERSION_INFO'));
  if Length(Block.Value) = 0 then
    Exit(nil);
  RequireValid(Length(Block.Value) = SizeOf(TVSFixedFileInfo));
  Result := PVSFixedFileInfo(@Block.Value[0]);
  RequireValid(Result^.dwSignature = VS_FFI_SIGNATURE);
end;

function FormatFixedVersion(MS, LS: Cardinal): string;
begin
  Result := Format('%d.%d.%d.%d', [HiWord(MS), LoWord(MS), HiWord(LS), LoWord(LS)]);
end;

procedure MergeVersion(var Existing: string; const Value, Key: string);
begin
  if Value = '' then
    Exit;
  if (Existing <> '') and (Existing <> Value) then
    raise EArgumentException.Create('Conflicting ' + Key + ' values in Windows version resources.');
  Existing := Value;
end;

procedure ReadVersionData(const Data: TBytes; var FileVersion, ProductVersion: string);
var
  Block: TVersionBlock;
  Fixed: PVSFixedFileInfo;
  FileText, ProductText, Value: string;
  Terminator: Integer;
begin
  Block := ParseVersionBlock(Data, 0, Length(Data), 0);
  try
    Fixed := FixedInfo(Block);
    FileText := '';
    ProductText := '';
    for var Section in Block.Children do
      if SameText(Section.Key, 'StringFileInfo') then
        for var Table in Section.Children do
          for var Item in Table.Children do
            if (Length(Item.Value) > 0) and MatchText(Item.Key, ['FileVersion', 'ProductVersion']) then begin
              RequireValid(Item.Kind = 1);
              Value := TEncoding.Unicode.GetString(Item.Value);
              Terminator := Pos(#0, Value);
              if Terminator > 0 then
                SetLength(Value, Terminator - 1);
              Value := Trim(Value);
              if SameText(Item.Key, 'FileVersion') then
                MergeVersion(FileText, Value, 'FileVersion')
              else
                MergeVersion(ProductText, Value, 'ProductVersion');
            end;
    if Fixed <> nil then begin
      if FileText = '' then
        FileText := FormatFixedVersion(Fixed^.dwFileVersionMS, Fixed^.dwFileVersionLS);
      if ProductText = '' then
        ProductText := FormatFixedVersion(Fixed^.dwProductVersionMS, Fixed^.dwProductVersionLS);
    end;
    MergeVersion(FileVersion, FileText, 'FileVersion');
    MergeVersion(ProductVersion, ProductText, 'ProductVersion');
  finally
    Block.Free;
  end;
end;

procedure SetFixedVersion(const Version: string; out MS, LS: DWORD);
var
  Parts: TArray<string>;
  Numbers: array[0..3] of Integer;
begin
  Parts := Version.Split(['.']);
  RequireValid(Length(Parts) = Length(Numbers));
  for var I := Low(Numbers) to High(Numbers) do
    RequireValid(TryStrToInt(Parts[I], Numbers[I]) and (Numbers[I] >= 0) and (Numbers[I] <= High(Word)));
  MS := (Cardinal(Numbers[0]) shl 16) or Cardinal(Numbers[1]);
  LS := (Cardinal(Numbers[2]) shl 16) or Cardinal(Numbers[3]);
end;

procedure SetVersionString(Table: TVersionBlock; const Key, Version: string);
var
  Item: TVersionBlock;
  Encoded: TBytes;
  Found: Boolean;
begin
  if Version = '' then
    Exit;
  Encoded := TEncoding.Unicode.GetBytes(Version + #0);
  Found := False;
  for var Existing in Table.Children do
    if SameText(Existing.Key, Key) then begin
      Existing.Kind := 1;
      Existing.Value := Encoded;
      Found := True;
    end;
  if Found then
    Exit;
  Item := TVersionBlock.Create;
  Table.Children.Add(Item);
  Item.Key := Key;
  Item.Kind := 1;
  Item.Value := Encoded;
end;

procedure WriteEditedVersionData(Stream: TStream; const Data: TBytes;
  const FileVersion, ProductVersion: string);
var
  Block: TVersionBlock;
  Fixed: PVSFixedFileInfo;
begin
  Block := ParseVersionBlock(Data, 0, Length(Data), 0);
  try
    Fixed := FixedInfo(Block);
    RequireValid(Fixed <> nil);
    if FileVersion <> '' then
      SetFixedVersion(FileVersion, Fixed^.dwFileVersionMS, Fixed^.dwFileVersionLS);
    if ProductVersion <> '' then
      SetFixedVersion(ProductVersion, Fixed^.dwProductVersionMS, Fixed^.dwProductVersionLS);

    for var Section in Block.Children do
      if SameText(Section.Key, 'StringFileInfo') then
        for var Table in Section.Children do begin
          SetVersionString(Table, 'FileVersion', FileVersion);
          SetVersionString(Table, 'ProductVersion', ProductVersion);
        end;
    WriteVersionBlock(Stream, Block, True);
  finally
    Block.Free;
  end;
end;

function ReadResourceField(const Data: TBytes; var Offset: NativeInt; Limit: NativeInt): Integer;
begin
  RequireValid(Offset <= Limit - SizeOf(Word));
  if PWord(@Data[Offset])^ = $FFFF then begin
    RequireValid(Offset <= Limit - 2 * SizeOf(Word));
    Result := PWord(@Data[Offset + SizeOf(Word)])^;
    Inc(Offset, 2 * SizeOf(Word));
  end else begin
    ReadWideString(Data, Offset, Limit);
    Result := -1;
  end;
end;

function ResourceEntryAt(const Data: TBytes; Start: NativeInt): TResourceEntry;
var
  DataSize, HeaderSize: Cardinal;
  Offset: NativeInt;
begin
  RequireValid(Start <= Length(Data) - 8);
  DataSize := PCardinal(@Data[Start])^;
  HeaderSize := PCardinal(@Data[Start + 4])^;
  RequireValid((HeaderSize >= 28) and (HeaderSize mod 4 = 0) and (UInt64(HeaderSize) <= UInt64(Length(Data) - Start)));
  Result.Start := Start;
  Result.DataStart := Start + NativeInt(HeaderSize);
  RequireValid(UInt64(DataSize) <= UInt64(Length(Data) - Result.DataStart));
  Result.DataLength := NativeInt(DataSize);
  Offset := Start + 8;
  Result.IsVersion := ReadResourceField(Data, Offset, Result.DataStart - 16) = 16;
  ReadResourceField(Data, Offset, Result.DataStart - 16);
  Result.Next := Result.DataStart + Result.DataLength;
  if Result.Next < Length(Data) then
    Result.Next := Aligned(Result.Next);
  RequireValid(Result.Next <= Length(Data));
end;

function ReadVersionResource(HModule: HMODULE; ResourceType, Name: PWideChar;
  Language: Word; ContextParam: NativeInt): BOOL; stdcall;
var
  Context: PResourceReadContext;
  Resource: HRSRC;
  Loaded: HGLOBAL;
  ResourceData: Pointer;
  Count: Cardinal;
  Bytes: TBytes;
begin
  Context := PResourceReadContext(ContextParam);
  try
    Resource := FindResourceEx(HModule, ResourceType, Name, Language);
    if Resource = 0 then
      RaiseLastOSError;
    Loaded := LoadResource(HModule, Resource);
    if Loaded = 0 then
      RaiseLastOSError;
    Count := SizeofResource(HModule, Resource);
    RequireValid((Count > 0) and (Count <= Cardinal(High(Word)) + 3));
    ResourceData := LockResource(Loaded);
    RequireValid(ResourceData <> nil);
    SetLength(Bytes, Count);
    Move(ResourceData^, Bytes[0], Count);
    Context^.Data.Add(Bytes);
    Result := True;
  except
    on E: Exception do begin
      Context^.Error := E.Message;
      Result := False;
    end;
  end;
end;

function VisitVersionResourceName(HModule: HMODULE; ResourceType, Name: PWideChar; ContextParam: NativeInt): BOOL; stdcall;
begin
  Result := EnumResourceLanguages(HModule, ResourceType, Name, @ReadVersionResource, ContextParam);
  if not Result and (PResourceReadContext(ContextParam)^.Error = '') then
    PResourceReadContext(ContextParam)^.Error := SysErrorMessage(GetLastError);
end;

procedure ReadPEVersions(const FileName: string; var FileVersion, ProductVersion: string);
var
  Module: HMODULE;
  Context: TResourceReadContext;
  ErrorCode: DWORD;
begin
  Module := LoadLibraryEx(PChar(ExpandFileName(FileName)), 0, LOAD_LIBRARY_AS_DATAFILE);
  if Module = 0 then
    RaiseLastOSError;
  try
    Context.Data := TList<TBytes>.Create;
    try
      Context.Error := '';
      if not EnumResourceNames(Module, RT_VERSION, @VisitVersionResourceName, NativeInt(@Context)) then begin
        ErrorCode := GetLastError;
        if Context.Error <> '' then
          raise EArgumentException.Create(Context.Error);
        if (ErrorCode <> ERROR_RESOURCE_TYPE_NOT_FOUND) and (ErrorCode <> ERROR_RESOURCE_DATA_NOT_FOUND) then
          RaiseLastOSError(ErrorCode);
      end;
      for var Data in Context.Data do
        ReadVersionData(Data, FileVersion, ProductVersion);
    finally
      Context.Data.Free;
    end;
  finally
    FreeLibrary(Module);
  end;
end;

function ReadBinaryVersions(const FileName: string; out FileVersion, ProductVersion: string): Boolean;
var
  Data: TBytes;
  Offset: NativeInt;
  Entry: TResourceEntry;
begin
  FileVersion := '';
  ProductVersion := '';
  if MatchText(ExtractFileExt(FileName), ['.res', '.dres']) then begin
    Data := TFile.ReadAllBytes(FileName);
    Offset := 0;
    while Offset < Length(Data) do begin
      Entry := ResourceEntryAt(Data, Offset);
      if Entry.IsVersion then
        ReadVersionData(Copy(Data, Entry.DataStart, Entry.DataLength), FileVersion, ProductVersion);
      Offset := Entry.Next;
    end;
  end else
    ReadPEVersions(FileName, FileVersion, ProductVersion);
  Result := (FileVersion <> '') or (ProductVersion <> '');
end;

function EditBinaryVersions(const FileName, FileVersion, ProductVersion: string): TBytes;
var
  Data: TBytes;
  Output: TBytesStream;
  Offset, OutputStart, DataStart, DataEnd: NativeInt;
  DataSize: Cardinal;
  Entry: TResourceEntry;
  Found: Boolean;
begin
  RequireValid(MatchText(ExtractFileExt(FileName), ['.res', '.dres']));
  Data := TFile.ReadAllBytes(FileName);
  Output := TBytesStream.Create;
  try
    Found := False;
    Offset := 0;
    while Offset < Length(Data) do begin
      Entry := ResourceEntryAt(Data, Offset);
      if Entry.IsVersion then begin
        Found := True;
        OutputStart := Output.Position;
        Output.WriteBuffer(Data[Entry.Start], Entry.DataStart - Entry.Start);
        DataStart := Output.Position;
        WriteEditedVersionData(Output, Copy(Data, Entry.DataStart, Entry.DataLength), FileVersion, ProductVersion);
        DataEnd := Output.Position;
        DataSize := DataEnd - DataStart;
        Output.Position := OutputStart;
        Output.WriteBuffer(DataSize, SizeOf(DataSize));
        Output.Position := DataEnd;
        PadStream(Output);
      end else
        Output.WriteBuffer(Data[Entry.Start], Entry.Next - Entry.Start);
      Offset := Entry.Next;
    end;
    if not Found then
      raise EArgumentException.Create('No Windows version resource in ' + FileName);
    Result := Copy(Output.Bytes, 0, Output.Size);
  finally
    Output.Free;
  end;
end;

end.

