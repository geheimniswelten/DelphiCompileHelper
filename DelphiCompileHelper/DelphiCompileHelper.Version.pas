unit DelphiCompileHelper.Version;

interface

function HelperVersion: string;

implementation

uses
  DelphiCompileHelper.VersionBinary;

function HelperVersion: string;
var
  FileVersion, ProductVersion: string;
begin
  Result := 'unbekannt';
  try
    if ReadBinaryVersions(ParamStr(0), FileVersion, ProductVersion) and (FileVersion <> '') then
      Result := FileVersion;
  except
    // Keep version output available if the executable resource cannot be read.
  end;
end;

end.

