program DelphiRegisterHelper;

{$R *.res}

uses
  Winapi.Windows, Winapi.ActiveX,
  Vcl.Forms,
  RegisterMain in 'RegisterMain.pas',
  DelphiCompileHelper.Installations in '..\DelphiCompileHelper\DelphiCompileHelper.Installations.pas',
  DelphiCompileHelper.Packages in '..\DelphiCompileHelper\DelphiCompileHelper.Packages.pas';

var
  COMResult: HRESULT;

begin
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
