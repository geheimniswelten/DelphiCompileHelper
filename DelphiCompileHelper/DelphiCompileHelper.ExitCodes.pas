unit DelphiCompileHelper.ExitCodes;

interface

uses
  System.SysUtils;

const
  HelperSuccess = 0;
  HelperError = 1;
  HelperNoMatch = 2;
  HelperInputNotFound = 3;
  HelperIDENotFound = 4;
  HelperLastReservedExitCode = 5;

type
  EHelperExit = class(EArgumentException)
  private
    FExitCode: Integer;
  public
    constructor Create(const Message: string; Code: Integer);
    property ExitCode: Integer read FExitCode;
  end;

function HelperExitCode(E: Exception): Integer;
procedure FailWithExit(const Message: string; Code: Integer); noreturn;
function InputFileExists(const FileName: string): Boolean;
procedure RequireInputFile(const FileName: string);

implementation

uses
  Winapi.Windows;

constructor EHelperExit.Create(const Message: string; Code: Integer);
begin
  inherited Create(Message);
  FExitCode := Code;
end;

function HelperExitCode(E: Exception): Integer;
begin
  if E is EHelperExit then
    Result := EHelperExit(E).ExitCode
  else
    Result := HelperError;
end;

procedure FailWithExit(const Message: string; Code: Integer);
begin
  raise EHelperExit.Create(Message, Code);
end;

function InputFileExists(const FileName: string): Boolean;
var
  Attributes, Error: DWORD;
begin
  Attributes := GetFileAttributes(PChar(FileName));
  if Attributes = INVALID_FILE_ATTRIBUTES then begin
    Error := GetLastError;
    if (Error = ERROR_FILE_NOT_FOUND) or (Error = ERROR_PATH_NOT_FOUND) or (Error = ERROR_INVALID_DRIVE) then
      Exit(False);
    RaiseLastOSError(Error, FileName);
  end;
  if (Attributes and FILE_ATTRIBUTE_DIRECTORY) <> 0 then
    raise EArgumentException.Create('Expected a file, found a directory: ' + FileName);
  Result := True;
end;

procedure RequireInputFile(const FileName: string);
begin
  if not InputFileExists(FileName) then
    FailWithExit('File not found: ' + FileName, HelperInputNotFound);
end;

end.

