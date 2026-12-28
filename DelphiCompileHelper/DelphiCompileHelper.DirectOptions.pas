unit DelphiCompileHelper.DirectOptions;

interface

uses
  System.Classes, DelphiCompileHelper.Installations;

function SourceBinaryName(const D: TDelphi; const SourceFile, DefaultExt: string; NativeArgs: TStrings = nil): string;
procedure PrepareDirectOptions(const D: TDelphi; const SourceFile, Platform, Config, Mode: string; Env, NativeArgs, Properties, Options: TStrings; out BplOutput, BinaryOutput: string);

implementation

uses
  System.IOUtils, System.StrUtils, System.SysUtils, System.RegularExpressions,
  DelphiCompileHelper.Environment;

type
  TOutputKind = (okExe, okBpl, okDcp, okDcu);
  TOutputDirectories = array[TOutputKind] of string;

const
  OutputSwitches: array[TOutputKind] of string = ('-E', '-LE', '-LN', '-NU');
  OutputProperties: array[TOutputKind] of string = ('DCC_ExeOutput', 'DCC_BplOutput', 'DCC_DcpOutput', 'DCC_DcuOutput');

  VclNamespaces = 'Winapi;System.Win;Data.Win;Datasnap.Win;Web.Win;Soap.Win;Xml.Win;Bde;'
    + 'System;Xml;Data;Datasnap;Web;Soap;Vcl;Vcl.Imaging;Vcl.Touch;Vcl.Samples;Vcl.Shell';

procedure CheckOptionLine(const Value: string);
begin
  if ContainsStr(Value, #13) or ContainsStr(Value, #10) or ContainsStr(Value, #0) then
    Fail('A compiler option must fit on one line.');
end;

function AbsoluteOutputDirectory(const Value, SourceDir: string; Env: TStrings): string;
begin
  Result := Unquote(Trim(ExpandIDEValue(Value, Env)));
  CheckOptionLine(Result);
  if ContainsText(Result, '$(') then
    Fail('Unresolved IDE variable in output directory: ' + Result);
  if not TPath.IsPathRooted(Result) then
    Result := TPath.Combine(SourceDir, Result);
  Result := ExpandFileName(Result);
end;

function TakeOutputSwitch(const Arg: string; Compiler: Integer; out Kind: TOutputKind;
  out Value: string): Boolean;
begin
  for var OutputKind := Low(TOutputKind) to High(TOutputKind) do
    if StartsText(OutputSwitches[OutputKind], Arg) then begin
      Kind := OutputKind;
      Value := Copy(Arg, Length(OutputSwitches[OutputKind]) + 1, MaxInt);
      Exit(True);
    end;

  // Older compilers also accept the legacy -N<directory> form for DCU output.
  if (Compiler < 220) and StartsText('-N', Arg)
      and not MatchText(Copy(Arg, 1, 3), ['-NB', '-NH', '-NO', '-NS', '-NX']) then begin
    Kind := okDcu;
    Value := Copy(Arg, 3, MaxInt);
    Exit(True);
  end;
  Result := False;
end;

procedure AppendList(Values: TStrings; const Text: string);
var
  Parts: TStringList;
begin
  if Text = '' then
    Exit;
  CheckOptionLine(Text);
  Parts := TStringList.Create;
  try
    Parts.StrictDelimiter := True;
    Parts.Delimiter := ';';
    Parts.DelimitedText := Text;
    for var Item in Parts do begin
      var Value := Trim(Item);
      if (Value <> '') and (Values.IndexOf(Value) < 0) then
        Values.Add(Value);
    end;
  finally
    Parts.Free;
  end;
end;

function QuotedPaths(Paths: TStrings): string;
begin
  Result := '';
  for var Path in Paths do begin
    if Result <> '' then
      Result := Result + ';';
    Result := Result + QuoteArg(Path);
  end;
end;

procedure AppendLibraryOptions(const D: TDelphi; const Platform: string; Debug: Boolean; Env, Options: TStrings);
var
  LibraryOptions, BasePaths, SearchPaths, ResourcePaths, Namespaces: TStringList;
  LibraryPath, SearchPath, IncludePath, ObjectPath, ResourcePath: string;
begin
  LibraryOptions := TStringList.Create;
  BasePaths := TStringList.Create;
  SearchPaths := TStringList.Create;
  ResourcePaths := TStringList.Create;
  Namespaces := TStringList.Create;
  try
    ReadIDELibraryOptions(D, Platform, LibraryOptions);
    if Debug then begin
      AppendList(SearchPaths, ExpandIDEValue(LibraryOptions.Values['DelphiTranslatedDebugLibraryPath'], Env));
      AppendList(SearchPaths, ExpandIDEValue(LibraryOptions.Values['DelphiDebugDCUPath'], Env));
    end;
    AppendList(SearchPaths, ExpandIDEValue(LibraryOptions.Values['DelphiTranslatedLibraryPath'], Env));

    if LibraryOptions.IndexOfName('DelphiLibraryPath') >= 0 then
      LibraryPath := ExpandIDEValue(LibraryOptions.Values['DelphiLibraryPath'], Env)
    else begin
      LibraryPath := TPath.Combine(D.Root, 'lib\' + Platform + '\release');
      if SameText(Platform, 'Win32') and not DirectoryExists(LibraryPath) then
        LibraryPath := TPath.Combine(D.Root, 'lib');
    end;
    AppendList(BasePaths, LibraryPath);

    IncludePath := ExpandIDEValue(Env.Values['BDSINCLUDE'], Env);
    if IncludePath = '' then
      IncludePath := TPath.Combine(D.Root, 'include');
    AppendList(BasePaths, IncludePath);
    AppendList(BasePaths, ExpandIDEValue(LibraryOptions.Values['DelphiDCPOutput'], Env));

    AppendList(ResourcePaths, ExpandIDEValue(LibraryOptions.Values['DelphiTranslatedResourcePath'], Env));
    for var Path in BasePaths do begin
      if SearchPaths.IndexOf(Path) < 0 then
        SearchPaths.Add(Path);
      if ResourcePaths.IndexOf(Path) < 0 then
        ResourcePaths.Add(Path);
    end;
    SearchPath := QuotedPaths(SearchPaths);
    if SearchPath <> '' then begin
      Options.Add('-U' + SearchPath);
      Options.Add('-I' + SearchPath);
    end;
    ObjectPath := QuotedPaths(BasePaths);
    if ObjectPath <> '' then
      Options.Add('-O' + ObjectPath);
    ResourcePath := QuotedPaths(ResourcePaths);
    if ResourcePath <> '' then
      Options.Add('-R' + ResourcePath);

    if D.Compiler >= 230 then begin
      AppendList(Namespaces, VclNamespaces);
      AppendList(Namespaces, ExpandIDEValue(LibraryOptions.Values['DelphiNamespaceSearchPath'], Env));
      Options.Add('-NS' + string.Join(';', Namespaces.ToStringArray));
    end;
  finally
    Namespaces.Free;
    ResourcePaths.Free;
    SearchPaths.Free;
    BasePaths.Free;
    LibraryOptions.Free;
  end;
end;

function SourceBinaryName(const D: TDelphi; const SourceFile, DefaultExt: string; NativeArgs: TStrings): string;
const
  PascalToken = '''(?:''''|[^''])*''|//[^\r\n]*|\{[^}]*\}|\(\*[\s\S]*?\*\)|\w+';
var
  Source, Kind, Ext, Prefix, Suffix, Version, Directive, Value: string;
  Depth: Integer;
  ExplicitExt: Boolean;

  function WithDot(const Text: string): string;
  begin
    Result := Text;
    if (Text <> '') and not StartsStr('.', Text) then
      Result := '.' + Text;
  end;

begin
  Result := '';
  Ext := DefaultExt;
  ExplicitExt := Ext <> '';
  if NativeArgs <> nil then
    for var Arg in NativeArgs do
      if StartsText('-TX', Arg) or StartsText('/TX', Arg) then begin
        Ext := Unquote(Copy(Arg, 4, MaxInt));
        ExplicitExt := True;
      end else if StartsText('--lib-suffix:', Arg) then
        Suffix := Unquote(Copy(Arg, 14, MaxInt))
      else if StartsText('--lib-version:', Arg) then
        Version := Unquote(Copy(Arg, 15, MaxInt))
      else if StartsStr('@', Arg) then
        Exit;

  // A guessed name could move an unrelated file. Ignore strings and comments,
  // and leave the name unresolved if it depends on an include or a condition.
  try
    Source := TFile.ReadAllText(SourceFile);
  except
    Exit; // Output detection is optional. Let DCC diagnose unreadable source.
  end;
  Depth := 0;
  for var Token in TRegEx.Matches(Source, PascalToken) do begin
    if StartsStr('{$', Token.Value) then
      Directive := Copy(Token.Value, 3, Token.Length - 3)
    else if StartsStr('(*$', Token.Value) then
      Directive := Copy(Token.Value, 4, Token.Length - 5)
    else begin
      if (Kind = '') and not StartsStr('//', Token.Value) and not StartsStr('{', Token.Value)
          and not StartsStr('(*', Token.Value) then begin
        if (Depth > 0) or not MatchText(Token.Value, ['program', 'library', 'package']) then
          Exit;
        Kind := Token.Value;
      end;
      Continue;
    end;

    var Match := TRegEx.Match(Directive, '\A\s*(\w+)\s*([\s\S]*)\z');
    if not Match.Success then
      Continue;
    Directive := Match.Groups[1].Value;
    Value := Trim(Match.Groups[2].Value);
    if MatchText(Directive, ['IF', 'IFDEF', 'IFNDEF', 'IFOPT']) then
      Inc(Depth)
    else if MatchText(Directive, ['ENDIF', 'IFEND']) then
      Dec(Depth)
    else if SameText(Directive, 'INCLUDE') or (SameText(Directive, 'I') and not MatchStr(Value, ['+', '-'])) then
      Exit
    else if MatchText(Directive, ['E', 'EXTENSION', 'LIBPREFIX', 'LIBSUFFIX', 'LIBVERSION']) then begin
      if Depth <> 0 then
        Exit;
      if SameText(Directive, 'LIBSUFFIX') and SameText(Value, 'AUTO') then begin
        // The package suffix predates today's CompilerVersion numbering.
        case D.Compiler of
          200: Suffix := '120';
          210..360: Suffix := IntToStr(D.Compiler - 70);
          else
            if D.Compiler < 370 then Exit;
            Suffix := IntToStr(D.Compiler);
        end;
      end else begin
        if StartsStr('''', Value) then
          Value := AnsiDequotedStr(Value, '''');
        if MatchText(Directive, ['E', 'EXTENSION']) then begin
          Ext := Value;
          ExplicitExt := True;
        end else if SameText(Directive, 'LIBPREFIX') then Prefix := Value
        else if SameText(Directive, 'LIBSUFFIX') then Suffix := Value
        else Version := Value;
      end;
    end;
  end;

  if (Kind = '') or (Depth <> 0) or (SameText(Kind, 'package') <> SameText(ExtractFileExt(SourceFile), '.dpk')) then
    Exit;
  if not ExplicitExt then
    if SameText(Kind, 'program') then
      Ext := '.exe'
    else if SameText(Kind, 'library') then
      Ext := '.dll'
    else
      Ext := '.bpl';
  Result := ChangeFileExt(ExtractFileName(SourceFile), '');
  if not SameText(Kind, 'program') then
    Result := Prefix + Result + Suffix + WithDot(Version);
  Result := Result + WithDot(Ext);
  if not TPath.HasValidFileNameChars(Result, False) or EndsStr('.', Result) or EndsStr(' ', Result) then
    Result := '';
end;

procedure PrepareDirectOptions(const D: TDelphi; const SourceFile, Platform, Config, Mode: string;
  Env, NativeArgs, Properties, Options: TStrings; out BplOutput, BinaryOutput: string);
var
  Directories: TOutputDirectories;
  Kind: TOutputKind;
  SourceDir, ConfigName, Arg, Value, Switch: string;
  Debug, PackageProject: Boolean;
  Index: Integer;
begin
  SourceDir := ExtractFileDir(SourceFile);
  PackageProject := SameText(ExtractFileExt(SourceFile), '.dpk');
  ConfigName := Config;
  if ConfigName = '' then
    ConfigName := 'Release';
  if not TPath.HasValidFileNameChars(ConfigName, False) or (ConfigName = '.') or (ConfigName = '..') then
    Fail('Invalid direct compiler build configuration: ' + ConfigName);

  Directories[okExe] := 'Build\' + Platform;
  Directories[okDcu] := Directories[okExe] + '_' + ConfigName;

  for var OutputKind := Low(TOutputKind) to High(TOutputKind) do
    if Properties.Values[OutputProperties[OutputKind]] <> '' then
      Directories[OutputKind] := Properties.Values[OutputProperties[OutputKind]];

  if SameText(Mode, 'build') then Options.Add('-B') else Options.Add('-M');
  Debug := SameText(ConfigName, 'Debug');
  if Debug then begin
    Options.Add('-DDEBUG');
    Options.Add('-$D+');
    Options.Add('-$L+');
    Options.Add('-$Y+');
    Options.Add('-$O-');
    Options.Add('-$W+');
    Options.Add('-$R+');
    Options.Add('-$Q+');
    Options.Add('-V');
    Options.Add('-VN');
  end else begin
    Options.Add('-DRELEASE');
    Options.Add('-$D-');
    Options.Add('-$L-');
    Options.Add('-$Y-');
    Options.Add('-$O+');
  end;

  if D.Compiler >= 230 then
    Options.Add('-AWinTypes=Winapi.Windows;WinProcs=Winapi.Windows');

  Index := 0;
  while Index < NativeArgs.Count do begin
    Arg := NativeArgs[Index];
    CheckOptionLine(Arg);
    if TakeOutputSwitch(Arg, D.Compiler, Kind, Value) then begin
      if Value = '' then begin
        Inc(Index);
        if (Index >= NativeArgs.Count) or StartsStr('-', NativeArgs[Index]) then
          Fail('Missing output directory for ' + Arg + '.');
        Value := NativeArgs[Index];
        CheckOptionLine(Value);
      end;
      Directories[Kind] := Value;
    end else
      Options.Add(QuoteArg(Arg));
    Inc(Index);
  end;

  if Directories[okBpl] = '' then
    Directories[okBpl] := Directories[okExe];
  if Directories[okDcp] = '' then
    Directories[okDcp] := Directories[okBpl];

  for var OutputKind := Low(TOutputKind) to High(TOutputKind) do
    Directories[OutputKind] := AbsoluteOutputDirectory(Directories[OutputKind], SourceDir, Env);

  AppendLibraryOptions(D, Platform, Debug, Env, Options);

  for var OutputKind := Low(TOutputKind) to High(TOutputKind) do begin
    if (PackageProject and (OutputKind = okExe)) or (not PackageProject and (OutputKind in [okBpl, okDcp])) then
      Continue;
    Switch := OutputSwitches[OutputKind];
    if (OutputKind = okDcu) and (D.Compiler < 220) then
      Switch := '-N';
    Options.Add(Switch + QuoteArg(Directories[OutputKind]));
    if not ForceDirectories(Directories[OutputKind]) then
      Fail('Cannot create compiler output directory: ' + Directories[OutputKind], False);
  end;
  BplOutput := Directories[okBpl];
  BinaryOutput := SourceBinaryName(D, SourceFile, '', NativeArgs);
  if BinaryOutput <> '' then
    BinaryOutput := TPath.Combine(IfThen(PackageProject, BplOutput, Directories[okExe]), BinaryOutput);
end;

end.

