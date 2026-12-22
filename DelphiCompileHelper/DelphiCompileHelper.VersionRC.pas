unit DelphiCompileHelper.VersionRC;

interface

uses
  System.SysUtils;

function ReadRCVersions(const FileName: string; out FileVersion, ProductVersion: string): Boolean;
function EditRCVersions(const FileName, FileVersion, ProductVersion: string): TBytes;

implementation

uses
  System.Classes, System.Generics.Collections, System.IOUtils, System.StrUtils;

type
  TRCToken = record
    Text: string;
    Start, Len: Integer;
  end;

  TRCEdit = record
    Start, Len: Integer;
    Text: string;
  end;

function LoadRCText(const Data: TBytes; out Encoding: TEncoding; out Prefix: Integer): string;

  function CanDecode: Boolean;
  var
    Encoded: TBytes;
  begin
    try
      Encoded := Encoding.GetBytes(Encoding.GetString(Data, Prefix, Length(Data) - Prefix));
      Result := (Length(Encoded) = Length(Data) - Prefix)
        and ((Length(Encoded) = 0) or CompareMem(PByte(Data) + Prefix, Pointer(Encoded), Length(Encoded)));
    except
      on EEncodingError do
        Result := False;
    end;
  end;

begin
  Encoding := nil;
  Prefix := TEncoding.GetBufferEncoding(Data, Encoding, TEncoding.UTF8);
  if (Prefix = 0) and not CanDecode then
    Encoding := TEncoding.Default;
  if not CanDecode then
    raise EArgumentException.Create('The RC file cannot be decoded without changing its bytes.');
  Result := Encoding.GetString(Data, Prefix, Length(Data) - Prefix);
end;

function TokenizeRC(const Source: string): TArray<TRCToken>;
var
  Tokens: TList<TRCToken>;
  Token: TRCToken;
  I, EndPos: Integer;

  function IsWordChar(C: Char): Boolean;
  begin
    Result := CharInSet(C, ['A'..'Z', 'a'..'z', '0'..'9', '_']);
  end;

begin
  Tokens := TList<TRCToken>.Create;
  try
    I := 1;
    while I <= Length(Source) do begin
      if Source[I] <= ' ' then
        Inc(I)
      else if Source[I] = '#' then begin
        repeat
          while (I <= Length(Source)) and not CharInSet(Source[I], [#13, #10]) do
            Inc(I);
          EndPos := I;
          if (I <= Length(Source)) and (Source[I] = #13) then
            Inc(I);
          if (I <= Length(Source)) and (Source[I] = #10) then
            Inc(I);
        until (I > Length(Source)) or (Source[EndPos - 1] <> '\');
      end else if Copy(Source, I, 2) = '//' then begin
        while (I <= Length(Source)) and not CharInSet(Source[I], [#13, #10]) do
          Inc(I);
      end else if Copy(Source, I, 2) = '/*' then begin
        I := Pos('*/', Source, I + 2);
        if I = 0 then
          raise EArgumentException.Create('Unterminated RC comment.');
        Inc(I, 2);
      end else begin
        Token.Start := I;
        if Source[I] = '"' then begin
          Inc(I);
          while (I <= Length(Source)) and (Source[I] <> '"') do begin
            if Source[I] = '\' then
              Inc(I);
            Inc(I);
          end;
          if I > Length(Source) then
            raise EArgumentException.Create('Unterminated RC string.');
          Inc(I);
        end else if IsWordChar(Source[I]) then begin
          repeat  
            Inc(I);
          until (I > Length(Source)) or not IsWordChar(Source[I]);
        end else
          Inc(I);
        Token.Len := I - Token.Start;
        Token.Text := Copy(Source, Token.Start, Token.Len);
        Tokens.Add(Token);
      end;
    end;
    Result := Tokens.ToArray;
  finally
    Tokens.Free;
  end;
end;

function ProcessRC(const Source, NewFileVersion, NewProductVersion: string;
  out FileVersion, ProductVersion, Edited: string): Boolean;
var
  Tokens: TArray<TRCToken>;
  Edits: TList<TRCEdit>;
  I, Level: Integer;
  FileFound, ProductFound: Boolean;

  function IsToken(Index: Integer; const Value: string): Boolean;
  begin
    Result := (Index < Length(Tokens)) and SameText(Tokens[Index].Text, Value);
  end;

  function IsQuoted(Index: Integer): Boolean;
  begin
    Result := (Index < Length(Tokens)) and StartsStr('"', Tokens[Index].Text);
  end;

  procedure ReplaceToken(Index: Integer; const Replacement: string);
  var
    Edit: TRCEdit;
  begin
    Edit.Start := Tokens[Index].Start;
    Edit.Len := Tokens[Index].Len;
    Edit.Text := Replacement;
    Edits.Add(Edit);
  end;

  procedure ProcessFixedVersion(var Version: string; const Requested, FieldName: string);
  var
    Values: array[0..3] of Integer;
    Parts: TArray<string>;
    First, Count, J, Number: Integer;
    Replacement: string;
  begin
    if Version <> '' then
      raise EArgumentException.Create('Repeated RC ' + FieldName + ' field.');
    FillChar(Values, SizeOf(Values), 0);
    Inc(I);
    First := I;
    Count := 0;
    repeat
      if (Count >= Length(Values)) or (I >= Length(Tokens))
          or not TryStrToInt(Tokens[I].Text, Number) or (Number < 0) or (Number > High(Word)) then
        raise EArgumentException.Create('Expected literal RC ' + FieldName + ' version numbers.');
      Values[Count] := Number;
      Inc(Count);
      Inc(I);
      if not IsToken(I, ',') then 
        Break;
      Inc(I);
    until False;
    if (I >= Length(Tokens)) or not MatchText(Tokens[I].Text, ['FILEVERSION', 'PRODUCTVERSION',
        'FILEFLAGSMASK', 'FILEFLAGS', 'FILEOS', 'FILETYPE', 'FILESUBTYPE', 'LANGUAGE',
        'CHARACTERISTICS', 'VERSION', 'BEGIN', '{']) then
      raise EArgumentException.Create('Expected literal RC ' + FieldName + ' version numbers.');
    Version := Format('%d.%d.%d.%d', [Values[0], Values[1], Values[2], Values[3]]);
    if Requested = '' then 
      Exit;
    Parts := Requested.Split(['.']);
    for J := 0 to Count - 1 do begin
      Replacement := IntToStr(StrToInt(Parts[J]));
      if J = Count - 1 then
        for var Extra := Count to High(Parts) do
          Replacement := Replacement + ', ' + IntToStr(StrToInt(Parts[Extra]));
      ReplaceToken(First + J * 2, Replacement);
    end;
  end;

  procedure MergeVersion(var Combined: string; const Current, FieldName: string; var Found, Missing: Boolean);
  begin
    if Current = '' then begin
      Missing := True;
      Exit;
    end;
    if Found and (Current <> Combined) then
      raise EArgumentException.Create('Conflicting RC ' + FieldName + ' versions.');
    Combined := Current;
    Found := True;
  end;

  procedure ProcessStringVersion;
  var
    Requested, Literal, Suffix: string;
    ValueIndex: Integer;
  begin
    if IsToken(I + 1, '"FileVersion"') then
      Requested := NewFileVersion
    else if IsToken(I + 1, '"ProductVersion"') then
      Requested := NewProductVersion
    else
      Exit;
    if Requested = '' then 
      Exit;
    ValueIndex := I + 3;
    if IsToken(ValueIndex, 'L') then 
      Inc(ValueIndex);
    if not IsToken(I + 2, ',') or not IsQuoted(ValueIndex) or (ValueIndex + 1 >= Length(Tokens))
        or not MatchText(Tokens[ValueIndex + 1].Text, ['VALUE', 'BLOCK', 'END', '}']) then
      raise EArgumentException.Create('Expected a single literal RC ' + Tokens[I + 1].Text + ' string.');
    Literal := Tokens[ValueIndex].Text;
    Suffix := '';
    if EndsStr('\0"', Literal) then 
      Suffix := '\0';
    ReplaceToken(ValueIndex, '"' + Requested + Suffix + '"');
  end;

var
  OneFileVersion, OneProductVersion: string;
  FileMissing, ProductMissing: Boolean;
begin
  FileVersion := '';
  ProductVersion := '';
  Edited := Source;
  FileFound := False;
  ProductFound := False;
  FileMissing := False;
  ProductMissing := False;
  Tokens := TokenizeRC(Source);
  Edits := TList<TRCEdit>.Create;
  try
    I := 0;
    while I < Length(Tokens) do begin
      if not IsToken(I, 'VERSIONINFO') then begin
        Inc(I);
        Continue;
      end;
      Inc(I);
      OneFileVersion := '';
      OneProductVersion := '';
      while (I < Length(Tokens)) and not IsToken(I, 'BEGIN') and not IsToken(I, '{') do begin
        if IsToken(I, 'FILEVERSION') then
          ProcessFixedVersion(OneFileVersion, NewFileVersion, 'FILEVERSION')
        else if IsToken(I, 'PRODUCTVERSION') then
          ProcessFixedVersion(OneProductVersion, NewProductVersion, 'PRODUCTVERSION')
        else
          Inc(I);
      end;
      MergeVersion(FileVersion, OneFileVersion, 'FILEVERSION', FileFound, FileMissing);
      MergeVersion(ProductVersion, OneProductVersion, 'PRODUCTVERSION', ProductFound, ProductMissing);
      Level := 1;
      Inc(I);
      while (I < Length(Tokens)) and (Level <> 0) do begin
        if IsToken(I, 'BEGIN') or IsToken(I, '{') then
          Inc(Level)
        else if IsToken(I, 'END') or IsToken(I, '}') then
          Dec(Level)
        else if IsToken(I, 'VALUE') then
          ProcessStringVersion;
        Inc(I);
      end;
      if Level <> 0 then
        raise EArgumentException.Create('Unterminated RC VERSIONINFO resource.');
    end;
    if (FileFound and FileMissing) or (ProductFound and ProductMissing) then
      raise EArgumentException.Create('RC VERSIONINFO resources have inconsistent version fields.');
    if (NewFileVersion <> '') and not FileFound then
      raise EArgumentException.Create('RC FILEVERSION field not found.');
    if (NewProductVersion <> '') and not ProductFound then
      raise EArgumentException.Create('RC PRODUCTVERSION field not found.');
    for I := Edits.Count - 1 downto 0 do begin
      Delete(Edited, Edits[I].Start, Edits[I].Len);
      Insert(Edits[I].Text, Edited, Edits[I].Start);
    end;
    Result := FileFound or ProductFound;
  finally
    Edits.Free;
  end;
end;

function ReadRCVersions(const FileName: string; out FileVersion, ProductVersion: string): Boolean;
var
  Encoding: TEncoding;
  Prefix: Integer;
  Source, Edited: string;
begin
  Source := LoadRCText(TFile.ReadAllBytes(FileName), Encoding, Prefix);
  Result := ProcessRC(Source, '', '', FileVersion, ProductVersion, Edited);
end;

function EditRCVersions(const FileName, FileVersion, ProductVersion: string): TBytes;
var
  Data, Encoded: TBytes;
  Encoding: TEncoding;
  Prefix: Integer;
  Source, Edited, OldFileVersion, OldProductVersion: string;
begin
  Data := TFile.ReadAllBytes(FileName);
  Source := LoadRCText(Data, Encoding, Prefix);
  ProcessRC(Source, FileVersion, ProductVersion, OldFileVersion, OldProductVersion, Edited);
  Encoded := Encoding.GetBytes(Edited);
  Result := Copy(Data, 0, Prefix) + Encoded;
end;

end.

