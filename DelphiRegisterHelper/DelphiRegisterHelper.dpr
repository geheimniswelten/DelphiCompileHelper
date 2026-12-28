program DelphiRegisterHelper;

{$R *.res}

uses
  Winapi.Windows, Winapi.ActiveX, System.SysUtils, Vcl.Forms,
  DelphiCompileHelper.ExitCodes in '..\DelphiCompileHelper\DelphiCompileHelper.ExitCodes.pas',
  DelphiCompileHelper.Installations in '..\DelphiCompileHelper\DelphiCompileHelper.Installations.pas',
  DelphiCompileHelper.Packages in '..\DelphiCompileHelper\DelphiCompileHelper.Packages.pas',
  DelphiCompileHelper.Version in '..\DelphiCompileHelper\DelphiCompileHelper.Version.pas',
  DelphiCompileHelper.VersionBinary in '..\DelphiCompileHelper\DelphiCompileHelper.VersionBinary.pas',
  RegisterModel in 'RegisterModel.pas',
  RegisterMain in 'RegisterMain.pas';

function HasStandardStream(Kind: DWORD): Boolean;
begin
  Result := GetFileType(GetStdHandle(Kind)) <> FILE_TYPE_UNKNOWN;
end;

procedure WriteStandardLine(var Destination: TextFile; Kind: DWORD; const Line: string);
begin
  AssignFile(Destination, '');
  case GetFileType(GetStdHandle(Kind)) of
    FILE_TYPE_DISK, FILE_TYPE_PIPE:
      SetTextCodePage(Destination, CP_UTF8);
    FILE_TYPE_CHAR:
      if GetConsoleOutputCP <> 0 then
        SetTextCodePage(Destination, GetConsoleOutputCP);
  end;
  try
    Rewrite(Destination);
    try
      WriteLn(Destination, Line);
    finally
      CloseFile(Destination);
    end;
  except
    on E: EInOutError do
      ExitCode := HelperError;
  end;
end;

procedure WriteHelperVersion;
begin
  if not HasStandardStream(STD_OUTPUT_HANDLE) then
    AttachConsole(ATTACH_PARENT_PROCESS);
  if HasStandardStream(STD_OUTPUT_HANDLE) then
    WriteStandardLine(Output, STD_OUTPUT_HANDLE, HelperVersion);
end;

procedure ReportStartupError(E: Exception);
var
  Attached: Boolean;
begin
  ExitCode := HelperExitCode(E);

  Attached := False;
  if not HasStandardStream(STD_ERROR_HANDLE) and not HasStandardStream(STD_OUTPUT_HANDLE) then
    Attached := AttachConsole(ATTACH_PARENT_PROCESS);
  if HasStandardStream(STD_ERROR_HANDLE) then
    WriteStandardLine(ErrOutput, STD_ERROR_HANDLE, 'DelphiRegisterHelper: ' + E.Message)
  else if HasStandardStream(STD_OUTPUT_HANDLE) then
    WriteStandardLine(Output, STD_OUTPUT_HANDLE, 'DelphiRegisterHelper: ' + E.Message)
  else if not Attached and (GetConsoleCP = 0) then
    MessageBox(0, PChar(E.Message), 'DelphiRegisterHelper', MB_OK or MB_ICONERROR);
end;

var
  COMResult: HRESULT;

begin
  if (ParamCount = 1) and SameText(ParamStr(1), '-Version') then begin
    WriteHelperVersion;
    Exit;
  end;
  try
    COMResult := CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
    try
      Application.Initialize;
      Application.MainFormOnTaskbar := True;
      Application.CreateForm(TRegisterForm, RegisterForm);
      RegisterForm.Caption := RegisterForm.Caption + ' ' + HelperVersion;
      Application.Run;
    finally
      if Succeeded(COMResult) then
        CoUninitialize;
    end;
  except
    on E: Exception do
      ReportStartupError(E);
  end;
end.

