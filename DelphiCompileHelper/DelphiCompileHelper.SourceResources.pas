unit DelphiCompileHelper.SourceResources;

interface

type
  TSourceResourceDirective = record
    Name: string;
    SourceName: string;
  end;

function ReadSourceResourceDirectives(const SourceFile: string; SkipConditional: Boolean): TArray<TSourceResourceDirective>;

implementation

uses
  System.Generics.Collections, System.IOUtils, System.RegularExpressions, System.StrUtils,
  System.SysUtils;

function ReadSourceResourceDirectives(const SourceFile: string; SkipConditional: Boolean): TArray<TSourceResourceDirective>;
const
  PascalToken = '''(?:''''|[^''])*''|//[^\r\n]*|\{[^}]*\}|\(\*[\s\S]*?\*\)';
  ResourceName = '(?:''(?:''''|[^''])*''|"[^"]*"|[^\s]+)';
  ResourceDirective = '\A\s*(?:R|RESOURCE)\s+(' + ResourceName + ')(?:\s+(' + ResourceName + '))?\s*\z';
var
  Resources: TList<TSourceResourceDirective>;
  Resource: TSourceResourceDirective;
  Directive: string;
  Match: TMatch;
  Depth: Integer;
begin
  Resources := TList<TSourceResourceDirective>.Create;
  try
    Depth := 0;
    for var Token in TRegEx.Matches(TFile.ReadAllText(SourceFile), PascalToken) do begin
      if StartsStr('{$', Token.Value) then
        Directive := Copy(Token.Value, 3, Token.Length - 3)
      else if StartsStr('(*$', Token.Value) then
        Directive := Copy(Token.Value, 4, Token.Length - 5)
      else
        Continue;

      if SkipConditional then begin
        if TRegEx.IsMatch(Directive, '\A\s*(?:IF|IFDEF|IFNDEF|IFOPT)\b', [roIgnoreCase]) then begin
          Inc(Depth);
          Continue;
        end;
        if TRegEx.IsMatch(Directive, '\A\s*(?:ENDIF|IFEND)\b', [roIgnoreCase]) then begin
          if Depth > 0 then
            Dec(Depth);
          Continue;
        end;
        if Depth > 0 then
          Continue;
      end;

      Match := TRegEx.Match(Directive, ResourceDirective, [roIgnoreCase]);
      if Match.Success then begin
        Resource.Name := Match.Groups[1].Value;
        Resource.SourceName := '';
        if Match.Groups.Count > 2 then
          Resource.SourceName := Match.Groups[2].Value;
        Resources.Add(Resource);
      end;
    end;
    Result := Resources.ToArray;
  finally
    Resources.Free;
  end;
end;

end.

