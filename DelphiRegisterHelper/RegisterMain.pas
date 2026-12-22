unit RegisterMain;

interface

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.Types,
  System.Generics.Collections, System.UITypes, Vcl.Forms, Vcl.Controls, Vcl.StdCtrls,
  Vcl.ExtCtrls, Vcl.Dialogs, Vcl.Graphics, Vcl.ControlList,
  DelphiCompileHelper.Installations, DelphiCompileHelper.Packages, RegisterModel;

type
  TRegisterForm = class(TForm)
  private
    FFiles: TStringList;
    FVersions: string;
    FRows: TList<TPackageRow>;
    FList: TControlList;
    FRegister, FUnregister: TControlListButton;
    FFooter: TPanel;
    FSummary: TLabel;
    procedure LoadClick(Sender: TObject);
    procedure RefreshClick(Sender: TObject);
    procedure ItemHint(const AIndex: Integer; var AHint: string);
    procedure RegisterClick(Sender: TObject);
    procedure UnregisterClick(Sender: TObject);
    procedure RegisterAllClick(Sender: TObject);
    procedure UnregisterAllClick(Sender: TObject);
    procedure DrawRow(AIndex: Integer; ACanvas: TCanvas; ARect: TRect; AState: TOwnerDrawState);
    procedure EnableControl(const AIndex: Integer; AControl: TControl; var AEnabled: Boolean);
    procedure Rebuild;
    procedure AddFile(const FileName: string);
    procedure ExecuteRow(Index: Integer; RegisterIt: Boolean);
    procedure ExecuteAll(RegisterIt: Boolean);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

var
  RegisterForm: TRegisterForm;

implementation

{$R *.dfm}

constructor TRegisterForm.Create(AOwner: TComponent);
var
  Header: TPanel;
  Title, Intro: TLabel;
  B: TButton;
  I: Integer;
  Args: TStringList;
begin
  inherited Create(AOwner);
  ScaleForPPI(96);
  Caption := 'Delphi Package-Registrierung';
  Position := poScreenCenter;
  ClientWidth := 1000;
  ClientHeight := 620;
  Constraints.MinWidth := 760;
  Constraints.MinHeight := 400;
  Font.Name := 'Segoe UI';
  Font.Size := 9;
  FFiles := TStringList.Create;
  FFiles.CaseSensitive := False;
  FRows := TList<TPackageRow>.Create;
  Header := TPanel.Create(Self);
  Header.Parent := Self;
  Header.Align := alTop;
  Header.Height := 80;
  Header.BevelOuter := bvNone;
  Title := TLabel.Create(Self);
  Title.Parent := Header;
  Title.SetBounds(18, 12, 700, 26);
  Title.Transparent := True;
  Title.Caption := 'Delphi Packages verwalten';
  Title.Font.Size := 15;
  Title.Font.Style := [fsBold];
  Intro := TLabel.Create(Self);
  Intro.Parent := Header;
  Intro.SetBounds(20, 46, 850, 22);
  Intro.Transparent := True;
  Intro.Caption := 'BPL-Dateien wählen und für die passende Delphi-IDE registrieren.';
  FFooter := TPanel.Create(Self);
  FFooter.Parent := Self;
  FFooter.Align := alBottom;
  FFooter.Height := 94;
  FFooter.BevelOuter := bvNone;
  B := TButton.Create(Self);
  B.Parent := FFooter;
  B.SetBounds(16, 12, 150, 32);
  B.Caption := 'BPL-Dateien laden…';
  B.OnClick := LoadClick;
  B := TButton.Create(Self);
  B.Parent := FFooter;
  B.SetBounds(180, 12, 150, 32);
  B.Caption := 'Alle registrieren';
  B.OnClick := RegisterAllClick;
  B := TButton.Create(Self);
  B.Parent := FFooter;
  B.SetBounds(340, 12, 165, 32);
  B.Caption := 'Alle deregistrieren';
  B.OnClick := UnregisterAllClick;
  B := TButton.Create(Self);
  B.Parent := FFooter;
  B.SetBounds(515, 12, 150, 32);
  B.Caption := 'Status aktualisieren';
  B.OnClick := RefreshClick;
  FSummary := TLabel.Create(Self);
  FSummary.Parent := FFooter;
  FSummary.SetBounds(18, 57, 900, 20);
  FSummary.Transparent := True;
  FList := TControlList.Create(Self);
  FList.Parent := Self;
  FList.Align := alClient;
  FList.ItemHeight := 76;
  FList.OnAfterDrawItem := DrawRow;
  FList.OnEnableControl := EnableControl;
  FList.ShowItemHint := True;
  FList.OnGetItemHint := ItemHint;
  { Item controls must belong to the virtual item panel, not the list itself. }
  FUnregister := TControlListButton.Create(Self);
  FUnregister.SetBounds(832, 8, 130, 28);
  FUnregister.Align := alRight;
  FUnregister.AlignWithMargins := True;
  FUnregister.Margins.SetBounds(12, 8, 22, 40);
  FList.AddControlToItem(FUnregister);
  FUnregister.Caption := 'Deregistrieren';
  FUnregister.OnClick := UnregisterClick;
  FRegister := TControlListButton.Create(Self);
  FRegister.SetBounds(632, 8, 186, 28);
  FRegister.Align := alRight;
  FRegister.AlignWithMargins := True;
  FRegister.Margins.SetBounds(12, 8, 0, 40);
  FList.AddControlToItem(FRegister);
  { A stable caption avoids invalidating controls while the list paints rows. }
  FRegister.Caption := 'Registrieren / Aktualisieren';
  FRegister.OnClick := RegisterClick;
  LoadDelphis;
  Args := TStringList.Create;
  try
    for I := 1 to ParamCount do
      Args.Add(ParamStr(I));
    ParseRegisterArguments(Args, FFiles, FVersions);
  finally
    Args.Free;
  end;
  Rebuild;
  ScaleForCurrentDPI;
end;

destructor TRegisterForm.Destroy;
begin
  FRows.Free;
  FFiles.Free;
  inherited;
end;

procedure TRegisterForm.AddFile(const FileName: string);
var
  S: string;
begin
  S := ExpandFileName(FileName);
  if FFiles.IndexOf(S) < 0 then
    FFiles.Add(S);
end;

procedure TRegisterForm.LoadClick(Sender: TObject);
var
  D: TFileOpenDialog;
  S: string;
begin
  D := TFileOpenDialog.Create(Self);
  try
    D.Title := 'BPL-Dateien auswählen';
    with D.FileTypes.Add do begin
      DisplayName := 'Delphi Packages (*.bpl)';
      FileMask := '*.bpl';
    end;
    D.DefaultExtension := 'bpl';
    D.Options := D.Options + [fdoAllowMultiSelect, fdoFileMustExist, fdoPathMustExist, fdoForceFileSystem];
    if D.Execute(Handle) then begin
      for S in D.Files do
        AddFile(S);
      Rebuild;
    end;
  finally
    D.Free;
  end;
end;

procedure TRegisterForm.RefreshClick(Sender: TObject);
begin
  Delphis := nil;
  LoadDelphis;
  Rebuild;
end;

procedure TRegisterForm.ItemHint(const AIndex: Integer; var AHint: string);
begin
  if (AIndex >= 0) and (AIndex < FRows.Count) then
    AHint := FRows[AIndex].Target.Name + sLineBreak + FRows[AIndex].FileName + sLineBreak
      + FRows[AIndex].Status + sLineBreak + FRows[AIndex].ErrorText;
end;

procedure TRegisterForm.Rebuild;
var
  R: TPackageRow;
  InstalledCount: Integer;
begin
  FRows.Clear;
  for R in BuildRegistrationRows(FFiles, Delphis, FVersions) do
    FRows.Add(R);
  InstalledCount := 0;
  for var D in Delphis do
    if D.App <> '' then
      Inc(InstalledCount);
  FRegister.Visible := FRows.Count > 0;
  FUnregister.Visible := FRows.Count > 0;
  FList.ItemCount := FRows.Count;
  FList.Invalidate;
  if FFiles.Count = 0 then
    FSummary.Caption := 'BPL-Dateien laden oder beim Start als Argumente übergeben.'
  else
    FSummary.Caption := Format('%d Dateien · %d installierte IDE-/Profil-Kombinationen · %d Einträge. Änderungen wirken beim nächsten IDE-Start.', [FFiles.Count, InstalledCount, FRows.Count]);
end;

procedure TRegisterForm.DrawRow(AIndex: Integer; ACanvas: TCanvas; ARect: TRect; AState: TOwnerDrawState);
var
  R, Previous: TPackageRow;
  Box: TRect;

  function Pixels(Value: Integer): Integer;
  begin
    Result := MulDiv(Value, CurrentPPI, 96);
  end;

  procedure Line(const Text: string; const Bounds: TRect; Bold: Boolean; Flags: Cardinal);
  var
    OldBkMode: Integer;
    TextBox: TRect;
  begin
    ACanvas.Font.Assign(Font);
    if Bold then
      ACanvas.Font.Style := [fsBold];
    TextBox := Bounds;
    OldBkMode := SetBkMode(ACanvas.Handle, TRANSPARENT);
    try
      DrawText(ACanvas.Handle, PChar(Text), Length(Text), TextBox, DT_SINGLELINE or DT_NOPREFIX or Flags);
    finally
      SetBkMode(ACanvas.Handle, OldBkMode);
    end;
  end;
begin
  if (AIndex < 0) or (AIndex >= FRows.Count) then
    Exit;
  R := FRows[AIndex];
  if AIndex > 0 then begin
    Previous := FRows[AIndex - 1];
    if (Previous.Target.Compiler <> R.Target.Compiler) or (Previous.VersionKey <> R.VersionKey) then begin
      ACanvas.Pen.Color := clBtnShadow;
      ACanvas.Pen.Style := psSolid;
      ACanvas.Pen.Width := 1;
      ACanvas.MoveTo(ARect.Left + Pixels(8), ARect.Top);
      ACanvas.LineTo(ARect.Right - Pixels(8), ARect.Top);
    end;
  end;
  Box := Rect(ARect.Left + Pixels(14), ARect.Top + Pixels(7),
    ARect.Right - Pixels(360), ARect.Top + Pixels(27));
  if R.FileName <> '' then
    Line(ExtractFileName(R.FileName), Box, True, DT_END_ELLIPSIS)
  else
    Line(R.Title, Box, True, DT_END_ELLIPSIS);
  OffsetRect(Box, 0, Pixels(21));
  Line(R.Target.Name, Box, False, DT_END_ELLIPSIS);
  OffsetRect(Box, 0, Pixels(21));
  Line(ExtractFilePath(R.FileName), Box, False, DT_PATH_ELLIPSIS);
  Box := Rect(ARect.Left + FRegister.Left, ARect.Top + Pixels(45),
    ARect.Left + FUnregister.Left + FUnregister.Width, ARect.Top + Pixels(67));
  Line(R.Status, Box, False, DT_CENTER or DT_END_ELLIPSIS);
end;

procedure TRegisterForm.EnableControl(const AIndex: Integer; AControl: TControl; var AEnabled: Boolean);
begin
  if (AIndex < 0) or (AIndex >= FRows.Count) then begin
    AEnabled := False;
    Exit
  end;
  if AControl = FRegister then
    AEnabled := FRows[AIndex].CanRegister
  else if AControl = FUnregister then
    AEnabled := FRows[AIndex].CanUnregister;
end;

procedure TRegisterForm.ExecuteRow(Index: Integer; RegisterIt: Boolean);
var
  R: TPackageRow;
  Files: TStringList;
  Targets: TPackageTargets;
begin
  if (Index < 0) or (Index >= FRows.Count) then
    Exit;
  R := FRows[Index];
  if RegisterIt and not R.CanRegister or not RegisterIt and not R.CanUnregister then
    Exit;
  SetLength(Targets, 1);
  Targets[0] := R.Target;
  Files := TStringList.Create;
  try
    Files.Add(R.FileName);
    if RegisterIt then begin
      if R.CanUnregister and not SameText(R.Registration.RegisteredPath, R.FileName) then
        UnregisterPackages(Files, Targets, False, True);
      RegisterPackages(Files, Targets, False, 0, True);
    end else
      UnregisterPackages(Files, Targets, False, True);
  finally
    Files.Free;
  end;
end;

procedure TRegisterForm.RegisterClick(Sender: TObject);
begin
  try
    ExecuteRow(FList.ItemIndex, True)
  except
    on E: Exception do
      MessageDlg(E.Message, mtError, [mbOK], 0);
  end;
  Rebuild;
end;

procedure TRegisterForm.UnregisterClick(Sender: TObject);
begin
  try
    ExecuteRow(FList.ItemIndex, False)
  except
    on E: Exception do
      MessageDlg(E.Message, mtError, [mbOK], 0);
  end;
  Rebuild;
end;

procedure TRegisterForm.ExecuteAll(RegisterIt: Boolean);
var
  I, Existing, Done: Integer;
  Errors, Keys, Paths: TStringList;
  R: TPackageRow;
  Key: string;
begin
  Errors := TStringList.Create;
  Keys := TStringList.Create;
  Paths := TStringList.Create;
  try
    Keys.CaseSensitive := False;
    { Check the complete batch before changing any registration. }
    if RegisterIt then
      for I := 0 to FRows.Count - 1 do begin
        R := FRows[I];
        if not R.CanRegister then
          Continue;
        Key := R.Target.Key + '|' + BoolToStr(R.Target.X64, True) + '|' + ExtractFileName(R.FileName);
        Existing := Keys.IndexOf(Key);
        if Existing >= 0 then begin
          if not SameText(Paths[Existing], R.FileName) then begin
            MessageDlg('Gleichnamige Packages mit unterschiedlichen Pfaden können nicht gleichzeitig für dieselbe IDE registriert werden:'
              + sLineBreak + Paths[Existing] + sLineBreak + R.FileName + sLineBreak + R.Target.Name, mtError, [mbOK], 0);
            Exit;
          end;
        end else begin
          Keys.Add(Key);
          Paths.Add(R.FileName);
        end;
      end;
    Keys.Clear;
    Done := 0;
    for I := 0 to FRows.Count - 1 do begin
      R := FRows[I];
      if not ((RegisterIt and R.CanRegister) or (not RegisterIt and R.CanUnregister)) then
        Continue;
      Key := R.Target.Key + '|' + BoolToStr(R.Target.X64, True) + '|' + ExtractFileName(R.FileName);
      if Keys.IndexOf(Key) >= 0 then
        Continue;
      Keys.Add(Key);
      try
        ExecuteRow(I, RegisterIt);
        Inc(Done);
      except
        on E: Exception do
          Errors.Add(R.Target.Name + ': ' + E.Message);
      end;
    end;
    Rebuild;
    if Errors.Count > 0 then
      MessageDlg(Format('%d Aktionen abgeschlossen. Fehler:', [Done]) + sLineBreak + Errors.Text, mtError, [mbOK], 0)
    else
      MessageDlg(Format('%d Aktionen abgeschlossen.', [Done]), mtInformation, [mbOK], 0);
  finally
    Paths.Free;
    Keys.Free;
    Errors.Free;
  end;
end;

procedure TRegisterForm.RegisterAllClick(Sender: TObject);
begin
  ExecuteAll(True);
end;

procedure TRegisterForm.UnregisterAllClick(Sender: TObject);
begin
  ExecuteAll(False);
end;

end.

