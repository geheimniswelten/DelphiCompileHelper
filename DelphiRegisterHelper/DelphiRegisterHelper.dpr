program DelphiRegisterHelper;

{$R *.res}

uses
  Winapi.Windows, Winapi.ActiveX, System.SysUtils,
  Vcl.Forms,
  RegisterMain in 'RegisterMain.pas',
  DelphiCompileHelper.Installations in '..\DelphiCompileHelper\DelphiCompileHelper.Installations.pas',
  DelphiCompileHelper.Packages in '..\DelphiCompileHelper\DelphiCompileHelper.Packages.pas',
  DelphiCompileHelper.Version in '..\DelphiCompileHelper\DelphiCompileHelper.Version.pas';

var
  COMResult: HRESULT;

begin
  if (ParamCount = 1) and SameText(ParamStr(1), '-Version') then begin
    MessageBox(0, PChar(HelperVersion), 'DelphiRegisterHelper', MB_OK or MB_ICONINFORMATION);
    Exit;
  end;
  COMResult := CoInitializeEx(nil, COINIT_APARTMENTTHREADED);
  try
    Application.Initialize;
    Application.MainFormOnTaskbar := True;
    Application.CreateForm(TRegisterForm, RegisterForm);
    Application.Run;
  finally
    if Succeeded(COMResult) then CoUninitialize;
  end;
end.
