unit DelphiCompileHelper.DFM;

interface

function ResolveDFMFile(const FileName: string): string;
function ProcessDFM(const FileName, EncodingName: string; FormatFile: Boolean): Boolean;

implementation

uses
  System.Classes, System.SysUtils, System.IOUtils, System.StrUtils, Winapi.Windows,
  DelphiCompileHelper.ExitCodes, DelphiCompileHelper.Installations, DelphiCompileHelper.SourceResources;

function ResolveDFMFile(const FileName: string): string;
var
  SourceFile, UnitName, Name, Candidate: string;
begin
  SourceFile := ExpandFileName(FileName);
  if not SameText(ExtractFileExt(SourceFile), '.pas') then
    Exit(SourceFile);
  RequireInputFile(SourceFile);

  UnitName := ChangeFileExt(ExtractFileName(SourceFile), '');
  Result := '';
  for var Resource in ReadSourceResourceDirectives(SourceFile, False) do begin
    Name := Resource.Name;
    if CharInSet(Name[1], ['''', '"']) then
      Name := AnsiDequotedStr(Name, Name[1]);
    if not MatchText(ExtractFileExt(Name), ['.dfm', '.fmx']) then
      Continue;
    Name := StringReplace(Name, '*', UnitName, [rfReplaceAll]);
    if not TPath.IsPathRooted(Name) then
      Name := TPath.Combine(ExtractFilePath(SourceFile), Name);
    Candidate := ExpandFileName(Name);
    if (Result <> '') and not SameText(Result, Candidate) then
      Fail(SourceFile + ' references multiple form files: ' + Result + ' and ' + Candidate
        + '. Specify the .dfm or .fmx file directly.', False);
    Result := Candidate;
  end;

  if Result <> '' then begin
    if not InputFileExists(Result) then
      FailWithExit(SourceFile + ': Form file not found: ' + Result, HelperInputNotFound);
    Exit;
  end;

  Candidate := ChangeFileExt(SourceFile, '.dfm');
  if InputFileExists(Candidate) then
    Exit(Candidate);
  Result := ChangeFileExt(SourceFile, '.fmx');
  if not InputFileExists(Result) then
    FailWithExit(SourceFile + ': No form file found: ' + Candidate + ' or ' + Result, HelperInputNotFound);
end;

procedure RequireEndOfDFM(Stream: TStream);
begin
  if Stream.Position <> Stream.Size then
    Fail('Unexpected data after the end of the form.', False);
end;

function DecodeDFMText(const Data: TBytes; const EncodingName: string): string;
var
  Encoding: TEncoding;
  Offset, DataSize: Integer;
  Encoded: TBytes;
begin
  Encoding := nil;
  Offset := TEncoding.GetBufferEncoding(Data, Encoding, TEncoding.UTF8);
  if (Offset = 0) and (SameText(EncodingName, 'ANSI')
      or ((EncodingName = '') and not TEncoding.UTF8.IsBufferValid(Data))) then
    Encoding := TEncoding.ANSI;
  DataSize := Length(Data) - Offset;
  Result := Encoding.GetString(Data, Offset, DataSize);
  if (Result = '') or ContainsStr(Result, #0) then
    Fail('Expected form text without embedded NUL characters.', False);
  Encoded := Encoding.GetBytes(Result);
  if (Length(Encoded) <> DataSize) or not CompareMem(Pointer(Encoded), @Data[Offset], DataSize) then
    Fail('Input cannot be decoded without loss using ' + Encoding.EncodingName + '.', False);
end;

function EscapeUnicodeLiterals(const Text: string): string;
var
  Escaped: TStringBuilder;
  InString: Boolean;
  I: Integer;
  C: Char;
begin
  // TParser widens the raw bytes of a quoted string when it is adjacent to a wide # escape.
  Escaped := TStringBuilder.Create(Length(Text));
  try
    InString := False;
    I := 1;
    while I <= Length(Text) do begin
      C := Text[I];
      if C = '''' then begin
        Escaped.Append(C);
        if InString and (I < Length(Text)) and (Text[I + 1] = '''') then begin
          Escaped.Append(C);
          Inc(I);
        end else
          InString := not InString;
      end else if InString and (Ord(C) > 127) then
        Escaped.Append('''#').Append(Ord(C)).Append('''')
      else
        Escaped.Append(C);
      Inc(I);
    end;
    Result := Escaped.ToString;
  finally
    Escaped.Free;
  end;
end;

procedure TextToDFMBinary(const Data: TBytes; const EncodingName: string; Output: TStream);
var
  Input: TStringStream;
begin
  Input := TStringStream.Create(#$FEFF + EscapeUnicodeLiterals(DecodeDFMText(Data, EncodingName)), TEncoding.UTF8);
  try
    ObjectTextToBinary(Input, Output);
    RequireEndOfDFM(Input);
  finally
    Input.Free;
  end;
end;

procedure PrepareBinaryDFM(const Data: TBytes; Output: TStream);
var
  Input: TBytesStream;
  Reader: TReader;
  Writer: TWriter;
  Copied: NativeInt;

  procedure CopyThrough(Offset: NativeInt);
  begin
    if Offset > Copied then
      Writer.Write(Data[Copied], Offset - Copied);
    Copied := Offset;
  end;

  procedure ReadSizedValue(Kind: TValueType);
  var
    ValueStart, StringStart, ValueEnd, I: NativeInt;
    ShortCount: Byte;
    Count: Integer;
    ByteCount: Int64;
    Value: string;
    Encoded: TBytes;
  begin
    ValueStart := Reader.Position;
    Reader.ReadValue;
    if Kind = vaString then begin
      Reader.Read(ShortCount, SizeOf(ShortCount));
      Count := ShortCount;
    end else
      Reader.Read(Count, SizeOf(Count));
    ByteCount := Count;
    if Kind = vaWString then
      ByteCount := ByteCount * SizeOf(WideChar);
    StringStart := Reader.Position;
    if (ByteCount < 0) or (ByteCount > Input.Size - StringStart) then
      Fail('Invalid length in the binary form.', False);
    ValueEnd := StringStart + NativeInt(ByteCount);
    Reader.Position := ValueEnd;

    if not (Kind in [vaString, vaLString]) then
      Exit;
    for I := StringStart to ValueEnd - 1 do
      if Data[I] > 127 then begin
        // ObjectBinaryToText narrows legacy ANSI strings back to bytes. Use its Unicode path instead.
        Value := TEncoding.ANSI.GetString(Data, StringStart, Count);
        Encoded := TEncoding.ANSI.GetBytes(Value);
        if (Length(Encoded) <> Count) or not CompareMem(Pointer(Encoded), @Data[StringStart], Count) then
          Fail('A legacy binary form string cannot be decoded using the Windows ANSI code page.', False);
        CopyThrough(ValueStart);
        Writer.WriteString(Value);
        Copied := ValueEnd;
        Break;
      end;
  end;

  procedure ReadPropertyValue; forward;

  procedure ReadProperties;
  begin
    while not Reader.EndOfList do begin
      Reader.ReadStr;
      ReadPropertyValue;
    end;
    Reader.ReadListEnd;
  end;

  procedure ReadPropertyValue;
  var
    Kind: TValueType;
  begin
    Kind := Reader.NextValue;
    case Kind of
      vaList: begin
        Reader.ReadListBegin;
        while not Reader.EndOfList do
          ReadPropertyValue;
        Reader.ReadListEnd;
      end;
      vaCollection: begin
        Reader.ReadValue;
        while not Reader.EndOfList do begin
          if Reader.NextValue in [vaInt8, vaInt16, vaInt32] then
            Reader.ReadInteger;
          Reader.ReadListBegin;
          ReadProperties;
        end;
        Reader.ReadListEnd;
      end;
      vaString, vaLString, vaWString, vaUTF8String, vaBinary:
        ReadSizedValue(Kind);
      else
        Reader.SkipValue;
    end;
  end;

  procedure ReadObject;
  var
    Flags: TFilerFlags;
    ChildPosition: Integer;
  begin
    ChildPosition := 0;
    Reader.ReadPrefix(Flags, ChildPosition);
    if Reader.ReadStr = '' then
      Fail('Component class is missing in the binary form.', False);
    Reader.ReadStr;
    ReadProperties;
    while not Reader.EndOfList do
      ReadObject;
    Reader.ReadListEnd;
  end;

begin
  Input := TBytesStream.Create(Data);
  try
    Reader := TReader.Create(Input, 4096);
    try
      Writer := TWriter.Create(Output, 4096);
      try
        Copied := 0;
        Reader.ReadSignature;
        ReadObject;
        if Reader.Position <> Input.Size then
          Fail('Unexpected data after the end of the form.', False);
        CopyThrough(Reader.Position);
      finally
        Writer.Free;
      end;
    finally
      Reader.Free;
    end;
  finally
    Input.Free;
  end;
end;

function FormatDFMFile(const FileName: string; const Original: TBytes; Text: TMemoryStream): Boolean;
var
  Current: TBytes;
  TempFile, BackupFile: string;
  Error: DWORD;
begin
  Result := (Length(Original) <> Text.Size) or not CompareMem(Pointer(Original), Text.Memory, Length(Original));
  if not Result then
    Exit;

  TempFile := TPath.Combine(ExtractFilePath(FileName), '.dch-' + TGUID.NewGuid.ToString + '.tmp');
  BackupFile := TempFile + '.bak';
  try
    Text.SaveToFile(TempFile);
    Current := TFile.ReadAllBytes(FileName);
    if (Length(Current) <> Length(Original)) or not CompareMem(Pointer(Current), Pointer(Original), Length(Original)) then
      Fail('Form file changed during formatting.', False);
    if not ReplaceFile(PChar(FileName), PChar(TempFile), PChar(BackupFile), 0, nil, nil) then begin
      Error := GetLastError;
      if TFile.Exists(BackupFile) then
        if not MoveFileEx(PChar(BackupFile), PChar(FileName), MOVEFILE_WRITE_THROUGH) then
          Fail('Cannot restore the form file after replacement failed. The original is at ' + BackupFile + '.', False);
      RaiseLastOSError(Error);
    end;
    System.SysUtils.DeleteFile(BackupFile);
  finally
    System.SysUtils.DeleteFile(TempFile);
  end;
end;

function ProcessDFM(const FileName, EncodingName: string; FormatFile: Boolean): Boolean;
const
  Signature: array[0..3] of AnsiChar = ('T', 'P', 'F', '0');
var
  Data: TBytes;
  Binary, Text: TMemoryStream;
  IsBinary: Boolean;
begin
  Result := False;
  RequireInputFile(FileName);
  try
    Data := TFile.ReadAllBytes(FileName);
    IsBinary := (Length(Data) >= SizeOf(Signature)) and CompareMem(Pointer(Data), @Signature, SizeOf(Signature));

    Binary := TMemoryStream.Create;
    try
      if IsBinary then
        PrepareBinaryDFM(Data, Binary)
      else
        TextToDFMBinary(Data, EncodingName, Binary);
      if not (IsBinary or FormatFile) then
        Exit;

      Text := TMemoryStream.Create;
      try
        Binary.Position := 0;
        ObjectBinaryToText(Binary, Text);
        RequireEndOfDFM(Binary);
        if FormatFile then
          Result := FormatDFMFile(FileName, Data, Text);
      finally
        Text.Free;
      end;
    finally
      Binary.Free;
    end;
  except
    on E: Exception do
      Fail(FileName + ': ' + E.Message, False);
  end;
end;

end.

