@echo off
rem Projektbezogene Einstellungen fuer RELEASE.cmd
set "REPO=geheimniswelten/DelphiCompileHelper"
set "REMOTE=origin"
set "TITLE_TEMPLATE=DelphiCompileHelper {VERSION}"
set "NOTES_DEFAULT=Fehlerkorrekturen und Verbesserungen."
set "NOTES_TEMPLATE_FILE="
rem Jeden fertigen Dateipfad einzeln in Anfuehrungszeichen setzen.
set ASSET_FILES="DelphiCompileHelper.exe" "DelphiRegisterHelper.exe" "DelphiCompileHelper-ReadMe.md"
set "VERSION_FILE="
set "VERSION_FORMAT=none"
set "VERSION_TRIM_BUILD=0"
set "TAG_PREFIX=v"
