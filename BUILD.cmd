@echo off
setlocal DisableDelayedExpansion
pushd "%~dp0" || exit /b 1

set "COMPILE_PROJECT=DelphiCompileHelper\DelphiCompileHelper.dproj"
set "REGISTER_PROJECT=DelphiRegisterHelper\DelphiRegisterHelper.dproj"
set "BUILD_HELPER="
set "WAIT=5"
if not exist ".\DelphiCompileHelper.exe" goto :msbuild

:copy_helper
set "BUILD_HELPER=%TEMP%\DelphiCompileHelper-Build-%RANDOM%-%RANDOM%.exe"
if exist "%BUILD_HELPER%" goto :copy_helper
copy /b /y ".\DelphiCompileHelper.exe" "%BUILD_HELPER%" >nul || goto :failed
"%BUILD_HELPER%" -SetVersion -Date "%COMPILE_PROJECT%" || goto :failed
"%BUILD_HELPER%" -Build Newest -P Win32 -C Release "%COMPILE_PROJECT%" /p:DCC_ExeOutput=.. || goto :failed
goto :register

:msbuild
where /q rsvars.bat
if errorlevel 1 (
    >&2 echo rsvars.bat wurde im Suchpfad nicht gefunden. Bitte die RAD-Studio-Kommandozeile verwenden.
    goto :failed
)
call rsvars.bat || goto :failed
MSBuild.exe "%COMPILE_PROJECT%" /nologo /t:Build /p:Platform=Win32 /p:Config=Release /p:DCC_ExeOutput=.. || goto :failed

:register
if not exist ".\DelphiCompileHelper.exe" (
    >&2 echo Der Build hat keine DelphiCompileHelper.exe im Hauptverzeichnis erzeugt.
    goto :failed
)
if defined BUILD_HELPER (
    ".\DelphiCompileHelper.exe" -SetVersion -Date "%REGISTER_PROJECT%" || goto :failed
)
".\DelphiCompileHelper.exe" -Build Newest -P Win32 -C Release "%REGISTER_PROJECT%" /p:DCC_ExeOutput=.. || goto :failed
if not exist ".\DelphiRegisterHelper.exe" (
    >&2 echo Der Build hat keine DelphiRegisterHelper.exe im Hauptverzeichnis erzeugt.
    goto :failed
)
set "BUILD_EXIT=0"
goto :done

:failed
set "BUILD_EXIT=%errorlevel%"
set "WAIT=30"
if "%BUILD_EXIT%"=="0" set "BUILD_EXIT=1"
>&2 echo Build fehlgeschlagen. Fehlercode %BUILD_EXIT%.

:done
if defined BUILD_HELPER if exist "%BUILD_HELPER%" del /q "%BUILD_HELPER%" >nul 2>&1
popd
timeout /t %WAIT% >nul
exit /b %BUILD_EXIT%
