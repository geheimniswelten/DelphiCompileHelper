# DelphiCompileHelper und DelphiRegisterHelper

Mit **DelphiCompileHelper** baust du Delphi-Projekte aus der Konsole, prüfst Formulare, bearbeitest Versionsinformationen und verwaltest Design-Time-Packages. **DelphiRegisterHelper** bietet für die Package-Verwaltung eine Windows-Oberfläche.

**[Befehle, Parameter und Beispiele (Englisch)](DelphiCompileHelper-ReadMe.md)** · [Downloads und Updates](https://github.com/geheimniswelten/DelphiCompileHelper/releases) · [Exitcodes](DelphiCompileHelper-ReadMe.md#exit-codes)

## Einstieg

Beide Programme laufen eigenständig. Kopiere die benötigte EXE ins Projektverzeichnis, nach `tools` oder in ein Verzeichnis im Suchpfad. Die gemeinsame [Befehlsreferenz](DelphiCompileHelper-ReadMe.md) kannst du danebenlegen. Für einen Build brauchst du die passende Delphi-Installation und die Projektabhängigkeiten. MSBuild setzt Delphi 2007 oder neuer voraus.

Im folgenden PowerShell-Beispiel liegt die EXE neben der Projektdatei. Prüfe vor dem Build, welche Delphi-Versionen installiert sind und welche Plattform und Konfiguration das Projekt gespeichert hat.

```powershell
.\DelphiCompileHelper.exe -List
.\DelphiCompileHelper.exe -ActiveConfig "App.dproj"
.\DelphiCompileHelper.exe -Build "App.dproj"
$LASTEXITCODE
```

Der Helper arbeitet mit den Dateien auf der Festplatte. Prüfe vor dem Build oder einer Änderung an einer Projekt- oder Formulardatei die offenen IDE-Puffer. Speichere die Änderungen, die in den Build einfließen sollen.

Für ein Update ersetze die EXE und ihre Befehlsreferenz im Zielprojekt durch die aktuellen [Release-Dateien](https://github.com/geheimniswelten/DelphiCompileHelper/releases). Bei eingeschränktem Zugriff kann der Projektverantwortliche die Dateien bereitstellen.

## Projekte mit denselben Einstellungen wie in der IDE bauen

Lege Suchpfade, Ausgabeverzeichnisse und Defines in der `.dproj` ab. Verwende in Skript und IDE dieselbe Delphi-Version, dasselbe Profil sowie dieselbe Plattform und Konfiguration. Der Helper lädt die Delphi-Umgebung und startet MSBuild mit der gespeicherten Projektdatei. Der Build kann auch die [MSBuild-Exporte](#msbuild-umgebung-aktuell-halten) aktualisieren.

Für ein Einzelprojekt prüft der Helper explizit gewählte Plattformen und Konfigurationen gegen die Projektangaben. Fehlt eine Angabe, greifen die gespeicherten Vorgaben. Bedingte Eigenschaften wie `<Config Condition="'$(Config)'==''">Debug</Config>` gelten, solange die Eigenschaft leer ist. Bei einer `.groupproj` wertet MSBuild die Gruppen- und Projektvorgaben aus. Explizite Werte gelten dann als globale MSBuild-Eigenschaften für die Gruppe.

Für einen Testbuild kannst du das Ausgabeverzeichnis überschreiben. Der Helper reicht alle Argumente hinter der Projektdatei einzeln an MSBuild weiter, einschließlich eingebetteter Anführungszeichen und leerer Argumente. Standardausgabe und Fehlerausgabe des Prozesses gehen direkt an den Aufrufer.

```bat
DelphiCompileHelper -Build 13 -P Win32 -C Release "App.dproj" "/p:DCC_ExeOutput=.\Test Build"
```

### Delphi-Version anhand der Projektdatei wählen

`-Build Project App.dproj` liest die gespeicherte `ProjectVersion`. Zuerst ermittelt der Helper die nächstliegenden bekannten Projektformate. Dann wählt er die installierte Compiler-Version mit dem geringsten Abstand zu diesen Kandidaten. Bei Gleichstand gewinnt die neuere Delphi-Version. Innerhalb derselben Version gilt die übliche Priorität für Profil und IDE-Architektur.

| Projektformat | Installierte Delphi-Versionen | Auswahl |
| --- | --- | --- |
| `20.5` | 12 und 14 | 14, da beide denselben Abstand zu 13 haben |
| `20.3` | 12 und 13 | 13, da beide das Format unterstützen |
| `20.3` | 12 und 14 | 12, da diese Version das Format direkt unterstützt |

Eine fehlende oder leere `ProjectVersion` gilt als Delphi-2007-Format. Der Helper liest die Komponenten als Ganzzahlen, sodass `20.10` größer als `20.9` ist. Ein ungültiger Wert führt zu einem Aufruffehler. Für Gruppen und direkte DCC-Builds wählst du eine installierte Version oder `Newest`.

### Build-Ausgabe

Die [Build-Optionen](DelphiCompileHelper-ReadMe.md#build-options) steuern auch die Compiler-Ausgabe. Für die Diagnose eines Builds zeigt die Tabelle die effektiven Vorgaben.

| Schalter | MSBuild-Compileroptionen | Direkter DCC-Aufruf | Ausgabe des Helpers |
| --- | --- | --- | --- |
| `-Quiet` | `DCC_Hints=false`, `DCC_Warnings=false` | `-Q -H- -W-` | Routineausgaben ausgeblendet |
| `-Minimal` | `DCC_Hints=false` | `-H-` | Kurze Build-Zeile |
| `-Detailed`, `-Diagnostic` | Projektvorgaben | Compiler-Vorgaben | Helper-Version und Prozesskommandozeile |

Explizite Argumente hinter der Projektdatei können diese Vorgaben überschreiben. Auch bei reduzierter Ausgabe siehst du Compilerfehler, die Registrierungsvorschau und den angeforderten CFG-Pfad.

### Direktbuild aus `.dpr` oder `.dpk`

Bei einer gleichnamigen `.dproj` im Quellverzeichnis verwendet der Helper die Projekteinstellungen. Fehlt sie, können `dcc32.exe` und `dcc64.exe` direkt für Win32 und Win64 kompilieren. Weitere Plattformen benötigen die Projektdatei. Die Standardwerte sind Win32 und Release. Im Debug-Build aktiviert der Helper Stackframes, Bereichs- und Überlaufprüfungen sowie Debug-Symbole mit Unit-Namen. Er deaktiviert die Optimierung und durchsucht zuerst die Debug-Bibliothekspfade.

```bat
DelphiCompileHelper -Build 13 "Werkzeug.dpr"
DelphiCompileHelper -Build 13 -P Win64 -C Debug "Bibliothek.dpr" "-E.\Ausgabe"
DelphiCompileHelper -Compile 13 "DesignPackage.dpk" "-LE.\Packages" "-LN.\Dcp"
```

Der Helper lädt die `rsvars`-Umgebung, die Variablen und die Bibliothekspfade des gewählten IDE-Profils. Die Compileroptionen stehen in einer temporären CFG-Datei. Mit `-KeepCFG` vor der Projektdatei bleibt diese CFG auch bei einem Compilerfehler erhalten. Der Helper gibt den vollständigen Pfad aus. Eine bereits vorhandene Projekt-CFG bleibt erhalten. Der Quellordner ist das Arbeitsverzeichnis des Compilers.

DCUs werden nach Plattform und Konfiguration getrennt, etwa in `Build\Win32_Release` oder `Build\Win64_Debug`. EXE, DLL und BPL liegen standardmäßig in `Build\Win32` oder `Build\Win64`. Beim direkten `.dpk`-Build übernimmt die BPL den mit `-E` oder `/p:DCC_ExeOutput` angegebenen Pfad, wenn `-LE` beziehungsweise `/p:DCC_BplOutput` fehlt. Ohne `-LN` beziehungsweise `/p:DCC_DcpOutput` landet die DCP neben der BPL. Ausgabepfade lassen sich mit `-E` (EXE/DLL), `-LE` (BPL), `-LN` (DCP) und `-NU` (DCU) oder mit den entsprechenden `/p:DCC_ExeOutput`, `/p:DCC_BplOutput`, `/p:DCC_DcpOutput` und `/p:DCC_DcuOutput` setzen.

Ein direkter `.dpk`-Build unterstützt `-Register` vor dem Quellnamen. Die Registrierung erfolgt nach erfolgreichem Build anhand der erzeugten Design-Time-BPL im BPL-Ausgabeverzeichnis. Installationen mit gesperrtem Kommandozeilencompiler verwenden den IDE-Weg mit `.dproj`.

### Build über die IDE

Bei erkannter Delphi Community Edition verwendet der Helper für `-Build`, `-Compile` und `-Make` automatisch `bds.exe`. Er liest `Edition` für die gewählte Installation und erkennt `Community` sowie ab Delphi 10.3 die interne CE-Kennung `Starter`. Bei älteren Starter-Installationen wählt der Helper den IDE-Weg, wenn `dcc32.exe` fehlt oder beim kurzen Hilfeaufruf meldet, dass Kommandozeilen-Builds gesperrt sind. `-IDE` vor der Projektdatei wählt den IDE-Weg ausdrücklich. Der Helper startet die gewählte IDE mit `-b` für `-Build` oder `-m` für `-Compile` und `-Make`. Das funktioniert mit Einzelprojekt und Projektgruppe. Das automatisch erzeugte IDE-Log erscheint in der Konsolenausgabe.

Die IDE verwendet die gespeicherten Projekt- und Gruppeneinstellungen. Für die Wahl von Plattform und Konfiguration beim Aufruf, für `-Clean` und für zusätzliche MSBuild-Argumente brauchst du den MSBuild-Modus. Registriere ein Design-Time-Package nach dem IDE-Build separat über den Pfad zur erzeugten BPL.

## Gesperrte EXE-, DLL- und BPL-Dateien

Vor `-Build`, `-Make` und `-Compile` versucht der Helper, alte Sicherungen der jeweiligen Ausgabedatei zu löschen. Meldet Windows beim Öffnen zum Schreiben eine Freigabeverletzung, benennt der Helper die gesperrte Datei um. Er nimmt den ersten freien Namen in der Folge `App.exe.deleted`, `App.exe.deleted2`, `App.exe.deleted3` usw. Dasselbe gilt für DLLs und BPLs. Bei „Zugriff verweigert“ überspringt er das Umbenennen. `-Clean` überspringt diese Schritte.

Ist beispielsweise `App.exe.deleted` noch gesperrt, weicht der Helper auf `App.exe.deleted2` aus. Fehlt nach dem Build die neue `App.exe`, stellt er genau diese zweite Datei unter dem ursprünglichen Namen wieder her. Das gilt auch bei einem Compilerfehler oder wenn der Build-Prozess nicht startet. Die ältere `App.exe.deleted` bleibt dabei erhalten. Scheitert die Rückbenennung, meldet der Helper beide Pfade und den Windows-Fehler auf STDERR. Der Exitcode des Builds bleibt erhalten.

Liegt bereits eine neue Ausgabe vor, behält der Helper sie auch bei einem Fehler in einem späteren Build-Schritt. Er versucht dann, die alte `.deleted`-Datei zu löschen. Ist sie noch geladen, kann sie bis zum nächsten Build nach Programmende liegen bleiben.

Für Einzelprojekte und Projektgruppen wertet MSBuild die Ausgabepfade vor dem Kompilieren aus. Beim IDE-Build (`-IDE`) nutzt der Helper die gespeicherten Projekteinstellungen, beim direkten DCC-Aufruf den Quellnamen und die Ausgabepfade. Erst während des Builds festgelegte Pfade können dabei unberücksichtigt bleiben.

## IDE-Installationen und Profile

`-List` liefert konkrete IDE-Namen für Skripte. Mit `Newest` wählst du bei jedem Aufruf die höchste installierte Version im gewünschten Profil.

Der Helper sucht unter Borland, CodeGear und Embarcadero in HKCU und in beiden Registry-Sichten von HKLM. Die Dateipfade unter `App` und `App x64` bestimmen, welche IDEs verfügbar sind. Der Name `13.x-Test:x64` setzt sich aus der Version, dem Profil `Test` und der Architektur der IDE zusammen. Die Zielplattform des Projekts wählst du separat. Der Helper erkennt alternative Profilnamen anhand ihrer Versionsschlüssel. Für `11.x`, `12.x` und `13.x` akzeptiert er auch `11`, `12` und `13`.

Numerische IDE-Versionen oberhalb der höchsten bekannten Compiler-Version ergänzt der Helper dynamisch. Er leitet den Namen aus dem Versionsschema ab, etwa `38.0` → `14.x`. Bei unbekannten Nachkommaversionen ergänzt er `-IDE<Version>`. Beide Programme verwenden diesen Katalog für die Package-Verwaltung. Die Erkennung setzt die bekannten Registry-, PE- und Package-Formate voraus.

### IDE vor einem Batch-Build prüfen

Mit [`-IsInstalled`](DelphiCompileHelper-ReadMe.md#ide-availability) kannst du direkt den Exitcode abfragen. Die Prüfung läuft ohne Konsolenausgabe. Sie liefert `0` für eine passende Installation mit vorhandener IDE-EXE, `4` für einen fehlenden Treffer und `1` bei ungültigen Argumenten.

```bat
DelphiCompileHelper -IsInstalled Newest:x64
if not errorlevel 1 DelphiCompileHelper -Build Newest:x64 "App.dproj"
```

Hier sucht der Helper die neueste verfügbare x64-IDE im Standardprofil `BDS`. Mit `-IsInstalled 13-Test` prüfst du gezielt, ob Delphi 13 mit dem Profil `Test` verfügbar ist.

### Katalog in Skripten auswerten

Die [Listenbefehle](DelphiCompileHelper-ReadMe.md#ide-lists) liefern entweder die verfügbaren IDE-Varianten oder den vollständigen Katalog. Die Tabellenausgabe verwendet UTF-8 und Tabulatoren.

```text
CompilerVersion IDEVersion DelphiVersion MarketingName RegistryPath Available
```

`Available` ist `true`, wenn die IDE auswählbar ist. `-FullList` ergänzt `BDSExe`, `FrameworkDir` und `MSBuildExe`. Ein leeres Pfadfeld bedeutet, dass der Helper den Pfad oder die Datei nicht gefunden hat. `RegistryPath` ist relativ zu HKCU oder HKLM. Delphi 1 verwendet eine INI-Datei und hat ein leeres Registry-Feld. `CompilerVersion` enthält die ganzzahlige Compilerkennung, etwa `370` für 37.0 oder `185` für Delphi 2007 Win32.

### Alle BDS-Varianten per Batch bauen

Dieses CMD-Skript baut alle verfügbaren Varianten des Standardprofils. Es gibt am Ende für jede Variante `Version=ExitCode` aus und liefert den ersten Fehlercode zurück. Bei vollständigem Erfolg liefert es `0`, bei leerer IDE-Liste `4`. Wähle getrennte Zielverzeichnisse, wenn du mehrere Build-Ergebnisse aufbewahren möchtest.

```bat
@echo off
setlocal EnableDelayedExpansion
set "first=0"
set "results="
for /f "delims=" %%V in ('DelphiCompileHelper -List -Profile') do (
    DelphiCompileHelper -Build "%%V" "Projekt.dproj"
    set "rc=!errorlevel!"
    if "!first!"=="0" set "first=!rc!"
    set results=!results! "%%V=!rc!"
)
if not defined results exit /b 4
for %%R in (!results!) do echo %%~R
exit /b !first!
```

### IDE mit einem Projekt öffnen

```bat
DelphiCompileHelper.exe -StartIDE 13-Test "App.dproj"
```

Der Helper reicht die Argumente nach der IDE-Auswahl in ihrer ursprünglichen Reihenfolge an die IDE weiter. Relative Projektpfade beziehen sich auf das Arbeitsverzeichnis des Aufrufs. Der Helper kehrt unmittelbar nach dem Start zurück.

## MSBuild-Umgebung aktuell halten

Der Helper lädt die `bin\rsvars.bat` der gewählten Installation in einem Kindprozess. Bei der x64-IDE verwendet er die `bin64\rsvars64.bat`, sofern vorhanden. Profilvariablen gelten im Kindprozess. Alternative Profile erhalten die MSBuild-Eigenschaft `BDSAppDataBaseDir`, die x64-IDE erhält `DCC_PreferredToolArchitecture=x64`.

Ab Delphi XE gleicht der Helper vor dem MSBuild-Aufruf die beiden XML-Exporte des gewählten Profils mit den Registry-Einstellungen ab. Damit erreichen extern geänderte Bibliothekspfade den Build bereits vor dem nächsten IDE-Start. Mit `-SyncEnvFiles` lässt sich der Abgleich separat ausführen.

```text
%APPDATA%\Embarcadero\<Profil>\<IDE-Version>\environment.proj
%APPDATA%\Embarcadero\<Profil>\<IDE-Version>\EnvOptions.proj
```

Delphi 13 verwendet im Standardprofil `BDS\37.0`. Win32- und x64-IDE verwenden dieselben Dateinamen. Der Abgleich übernimmt auch Bibliothekspfade, die nach einem Aufruf von `GetItCmd` noch im alten Stand vorliegen können. Siehe [RSP-42430](https://embt.atlassian.net/servicedesk/customer/portal/37/RSP-42430).

Die Werte aus `<IDE-Registryprofil>\Environment Variables` ergänzen oder überschreiben die Installationsvorgaben. Referenzen wie `$(VAR)` und `%VAR%` werden mit dieser Umgebung aufgelöst. Eine PATH-Selbstreferenz bezieht sich auf den vorherigen PATH. Die Exportdatei enthält die privaten Umgebungsvariablen aus der Registry.

`EnvOptions.proj` erhält die vorhandenen Delphi-Bibliothekseinstellungen aus `Library\<Plattform>`. Dazu gehören Such-, Browsing- und Namespace-Pfade, Debug-DCUs, BPL-/DCP-/HPP-Ausgaben und übersetzte Bibliothekspfade. `Android32` wird auf die MSBuild-Plattform `Android` abgebildet. Die Plattformmakros in Bibliothekspfaden bleiben erhalten. Vorhandene Default-SDK-Zuordnungen werden ebenfalls übernommen. Andere Optionen, etwa Signierung, Provisionierung, Erweiterungen und eigene XML-Inhalte, bleiben bestehen.

Auf **Build-Servern** verwendet der Helper für jeden fehlenden HKCU-Wert den passenden Eintrag aus HKLM. Er übernimmt Stringwerte aus beiden Registry-Sichten. Ein ausdrücklich leerer Wert leert die Einstellung. Fehlt ein Wert in beiden Quellen, bleibt der bisherige XML-Wert erhalten. Bei fehlenden Dateien erzeugt der Helper minimale Exporte mit den bekannten IDE-Vorgaben. Delphi 2007 bis 2010 verwenden ihre vorhandenen Exporte im ursprünglichen Format.

Der Helper schreibt nur bei inhaltlichen Änderungen. Vor dem Ersetzen wird der vorherige Stand als `<Dateiname>.DelphiCompileHelper.bak` gesichert. Der Helper prüft beide XML-Dateien vor dem ersten Schreibzugriff. Fehlerhaftes XML oder eine zwischenzeitliche Dateiänderung bricht den Aufruf ab. Reine Listen- und Package-Statusabfragen aktualisieren die Exportdateien nicht.

Mit folgendem Aufruf kannst du den XML-Abgleich für einen Build abschalten. Der Kindprozess erhält weiterhin die Profilvariablen.

```powershell
.\DelphiCompileHelper.exe -Compile 13 -SyncEnvFiles=false Projekt.dproj
```

Wie alle Helper-Optionen stehen `-NoSyncEnvFiles` beziehungsweise `-SyncEnvFiles=false` **vor** der Projektdatei. Weitergereichte MSBuild-Properties für `BDSAppDataBaseDir`, `EnvironmentSettings` und `EnvOptions` werden bei der Auswahl berücksichtigt. Relative Importpfade beziehen sich wie in den Delphi-Targets auf deren `bin`-Verzeichnis. Explizit leere Importpfade oder `ImportEnvOptions=false` lassen die jeweilige Datei unberührt. Ein `BDS`- oder `ProductVersion`-Override für eine andere Installation/Version verlangt die passende `-Compile`-Auswahl oder die ausdrücklich abgeschaltete Synchronisierung, damit kein anderer IDE-Cache überschrieben wird.

## DFM- und FMX-Dateien prüfen und formatieren

`-CheckDFM` prüft die Struktur eines Formulars im Lesezugriff. `-FormatDFM` schreibt es als Delphi-formatierten Text in dieselbe Datei. Die Reihenfolge der Komponenten und Eigenschaften bleibt erhalten. Beide Befehle akzeptieren `.dfm` und `.fmx` als Text oder im klassischen Binärformat (`TPF0`) und arbeiten unabhängig von Delphi-IDE und MSBuild.

Bei einer `.pas` haben DFM- und FMX-Verweise aus `{$R ...}` oder `{$RESOURCE ...}` Vorrang. Relative Pfade beginnen im Verzeichnis der Unit und `*` steht für ihren Dateinamen ohne `.pas`. Fehlt eine passende Direktive, sucht der Helper neben der Unit zuerst die gleichnamige `.dfm` und dann die gleichnamige `.fmx`. Verweist die Unit auf mehrere unterschiedliche Formulare, gib die gewünschte Datei direkt an.

Bei Textdateien erkennt der Helper die Eingabekodierung automatisch. Eine BOM hat Vorrang. Ohne BOM verwendet er gültiges UTF-8, sonst Windows-ANSI. Für mehrdeutige Altdateien lässt sich die Eingabekodierung mit `-Encoding ANSI` oder `-Encoding UTF8` vorgeben. Die Ausgabe erzeugt Delphis DFM-Writer mit seinen Einrückungen und Zeilenumbrüchen. Er schreibt eine UTF-8-BOM, wenn Bezeichner außerhalb von ASCII vorkommen.

## Packages im richtigen Profil registrieren

Die [Package-Optionen](DelphiCompileHelper-ReadMe.md#package-options) beschreiben die IDE-Auswahl, Registrierung und Statusabfragen. Für ein bereits gebautes Package kannst du die geplanten Änderungen für ein Profil vorab prüfen.

```powershell
.\DelphiCompileHelper.exe -Register 13-Test -DryRun ".\Build\Win32\Design370.bpl"
```

### Welche BPL gehört zu welcher IDE?

Der Helper liest Compilerkennung, Package-Abhängigkeiten und PE-Imports direkt aus der Datei. Damit kann er auch eine BPL ohne Versionssuffix zuordnen. Eine mit Delphi 13 erstellte Win64-BPL passt zu einer x64-IDE von Delphi 13. Wenn mehrere Releases dieselbe Compilerkennung haben, gib das Release explizit an. Fehlt die Kennung, kann eine einzelne ausgewählte Version als Vorgabe dienen. Bei widersprüchlichen Kennungen bricht der Helper ab. Reine Runtime-Packages werden als Abhängigkeiten benötigt und bei der Registrierung übersprungen.

Bei einem separaten Package-Befehl mit Projektdatei wertet MSBuild die geerbten und importierten Einstellungen für die Ausgabesuche aus. Dafür benötigt der Helper .NET Framework 4 MSBuild. Er prüft die vorhandenen BPLs direkt in `DCC_BplOutput`, ersatzweise in `DCC_ExeOutput`. Für ein Package-Projekt identifiziert er die eigene BPL über die interne Package-Kennung oder das genaue MSBuild-Ziel. Das funktioniert auch mit `{$LIBSUFFIX AUTO}`. Für ein Anwendungsprojekt berücksichtigt er alle passenden Design-Time-BPLs dieses Ordners.

Ohne Plattformfilter prüft der eigenständige Projektaufruf beide aktivierten Windows-Plattformen in der gespeicherten Konfiguration. Bei der Registrierung direkt nach dem Build fließen auch die weitergereichten MSBuild-Properties in die Ausgabesuche ein.

### Was sich in der Registry ändert

Mit einem Dateinamen wie `Design370.bpl` durchsuchst du die Registry. Mit einem Pfad wie `.\Design370.bpl` prüfst du zusätzlich die Datei, den registrierten Pfad, den Compiler und die Architektur. Für eine verschobene oder gelöschte BPL genügt beim Deregistrieren der Dateiname. Die Statusabfrage zeigt die Registry-Einträge des aktuellen Benutzers. Bereits geladene Packages können bis zum nächsten IDE-Start aktiv bleiben.

Die Registrierung speichert den Pfad unter HKCU. Die BPL und ihre Abhängigkeiten müssen am angegebenen Speicherort verfügbar bleiben. Änderungen gelten beim nächsten Start der IDE. Beim Deregistrieren entfernt der Helper die passenden Einträge für registrierte und deaktivierte Packages. Die BPL selbst bleibt am Speicherort.

## DelphiRegisterHelper

Für die manuelle Verwaltung kannst du BPLs über **BPL-Dateien laden…** auswählen oder beim Start übergeben. Beim Öffnen liest das Programm zuerst den Status. Erst die Schaltflächen ändern die Registrierung.

```powershell
.\DelphiRegisterHelper.exe "C:\Packages\Win32\Design370.bpl" "C:\Packages\Win64\Design370.bpl"
.\DelphiRegisterHelper.exe "11,12,13,14" "C:\Packages\*.bpl"
.\DelphiRegisterHelper.exe -Versions=13:x64 "C:\Packages\*.bpl"
```

DelphiRegisterHelper gruppiert die Einträge nach Delphi-Version und zeigt standardmäßig alle Profile an. Jede Zeile zeigt die Architektur und das Profil der IDE, die BPL, das Verzeichnis und den Status. Bei langen Pfaden zeigt der Zeilenhinweis den vollständigen Text. **Package fehlt** kennzeichnet eine installierte IDE-Variante ohne passende BPL. **Installation fehlt** kennzeichnet eine BPL ohne passende IDE. Eine ausdrücklich angeforderte fehlende Version erscheint einmal, auch wenn du mehrere Dateien lädst. Die Win32-Anwendung verwaltet auch Win64-BPLs für x64-IDEs.

**Registrieren/Aktualisieren** aktiviert das Package im gewählten Profil und kann eine gleichnamige Registrierung an einem alten Pfad ersetzen. **Deregistrieren** entfernt die Registrierung anhand des Dateinamens. **Alle registrieren** verarbeitet die kompatiblen Zeilen. **Alle deregistrieren** entfernt die vorhandenen Einträge der geladenen Dateinamen. **Status aktualisieren** liest IDE-Installationen und Registrierungen erneut.

## Versionsinformationen in Skripten und Projekten

Mit `-Version` allein schreiben beide Programme die `FileVersion` ihrer EXE als eine Zeile auf STDOUT. Der Wert stammt aus der Windows-Versionsressource. Fehlt der Wert oder lässt er sich nicht lesen, lautet die Ausgabe `unbekannt`. DelphiRegisterHelper verwendet denselben Wert im Fenstertitel.

DelphiRegisterHelper nutzt einen bereits verfügbaren Ausgabestream, etwa eine Pipe oder Datei. Andernfalls versucht er, sich mit der Konsole des Aufrufers zu verbinden. Für Startfehler verwendet er zuerst STDERR, ersatzweise STDOUT. Ist beides unerreichbar, zeigt er die Meldung in einem Dialog. In PowerShell liefert `$LASTEXITCODE` den [Exitcode](DelphiCompileHelper-ReadMe.md#exit-codes).

Die [Versionsvorlagen](DelphiCompileHelper-ReadMe.md#version-values) gelten für die Datei- und Produktversion. In einer `.dproj` gilt die aktive Windows-Versionsinformation für die gespeicherte Plattform und Konfiguration. Ist sie deaktiviert, sucht der Helper die zugehörige Versionsressource. Er liest lokale Projekteigenschaften und gleicht beim Setzen der `FileVersion` die vier Zahlenfelder der Modulversion ab. `ProjectVersion` bezeichnet das Delphi-Projektformat. Die Produktversion steht in `ProductVersion`.

Bei mehreren passenden Ressourcen gib den gewünschten Pfad ausdrücklich an. RC-Dateien benötigen Versionsangaben als Literale. DRES-Dateien müssen im Windows-RES-Format vorliegen.

## Quellcode und Projektstruktur

- [DelphiCompileHelper](DelphiCompileHelper/DelphiCompileHelper.dproj) ist das Konsolenprojekt ohne VCL und Laufzeit-Packages. Die Unit `DelphiCompileHelper.Environment.pas` synchronisiert Registry und MSBuild-Exporte.
- [DelphiRegisterHelper](DelphiRegisterHelper/DelphiRegisterHelper.dproj) ist das VCL-Projekt. Beide Projekte verwenden `DelphiCompileHelper.Installations.pas` und `DelphiCompileHelper.Packages.pas` für IDE-Erkennung und Package-Verwaltung.
- [DelphiHelpers.groupproj](DelphiHelpers.groupproj) enthält beide Projekte. Die Win32-Release-EXEs liegen nach dem Build neben der [Befehlsreferenz](DelphiCompileHelper-ReadMe.md) im Hauptverzeichnis.
- `tests/` enthält die Integrationstests.

## Bauen

`Build.cmd` baut beide Projekte als Release/Win32 ins Hauptverzeichnis. Ist dort bereits eine `DelphiCompileHelper.exe` vorhanden, baut eine temporäre Kopie den Compile-Helper neu. Vor dem jeweiligen Build aktualisiert `-SetVersion -Date` die Windows-Versionsinfo der beiden `.dproj`-Dateien nach den Regeln der Versionsbefehle. Beim ersten Build ohne Helper-EXE sucht das Skript `rsvars.bat` im Suchpfad und baut den Compile-Helper mit MSBuild. Anschließend baut die neue Helper-EXE den Register-Helper. Dieser erste Durchlauf verwendet die bereits in den Projekten gespeicherten Versionsnummern.

Für einen manuellen Build öffne die Projektgruppe in Delphi 13 und wähle Release/Win32. Alternativ kannst du beide Projekte im RAD-Studio-Kommandozeilenfenster bauen.

```bat
msbuild DelphiCompileHelper\DelphiCompileHelper.dproj /t:Build /p:Config=Release /p:Platform=Win32
msbuild DelphiRegisterHelper\DelphiRegisterHelper.dproj /t:Build /p:Config=Release /p:Platform=Win32
```

Release/Win32 erzeugt `DelphiCompileHelper.exe` im Hauptverzeichnis. MSBuild bindet `DelphiCompileHelper.manifest` als Ressource ein. Für einen direkten DCC-Build im Verzeichnis `DelphiCompileHelper/` erzeugt `brcc32 DelphiCompileHelper.rc` dieselbe Ressource. Das Manifest enthält asInvoker, longPathAware und OSCompatibility für Vista, 7, 8, 8.1 sowie Windows 10/11.

Die Projektoption `Manifest_File` bindet das eigene `DelphiRegisterHelper.manifest` ein. Die DPR bindet die Projektressource mit `{$R *.res}`. Das Manifest aktiviert Common Controls 6, Windows-Kompatibilität, System-DPI-Erkennung und lange Pfade bei Ausführung als normaler Benutzer. Der Dateidialog verwendet `TFileOpenDialog` mit Mehrfachauswahl und expliziter COM-Initialisierung.

## Prüfungen

Die Integrationstests benötigen Delphi 13, Python und .NET Framework 4. Prüfe vor dem Start die offenen IDE-Puffer, da die Tests Delphi-Projekte in einem Arbeitsverzeichnis erzeugen. Den Installationspfad kannst du mit `--bds` anpassen.

```bat
python tests/run_tests.py --work-dir "%TEMP%\DelphiHelperTests"
```

Die Tests bauen Win32- und Win64-Packages und prüfen Pfadauflösung, Dateimuster, Metadaten, Versionskonflikte und Registrierungen. Ein Test simuliert Delphi-Installationen mit den IDE-Versionen 38.0, 39.0 und 48.1. Die synthetischen BPLs werden als Dateien analysiert. Schreibtests leiten HKCU über `RegOverridePredefKey` in einen temporären Testzweig um.

Weitere Tests prüfen den XML-Abgleich mit fehlenden und leeren Registry-Werten, Sicherungen, XML-Fehlern und alternativen Profilen. Ein MSBuild-Test findet eine Unit erst nach dem Import des Bibliothekspfads aus der Registry. Die Tests verwenden temporäre Exporte. Für DelphiRegisterHelper prüfen sie das eingebettete Manifest auf Common Controls 6, `asInvoker`, Windows-Kompatibilität, DPI und lange Pfade.

## GitHub-Release

Setze beim manuellen Build die gewünschte `FileVersion` in den Versionsinformationen der jeweiligen `.dproj`. Starte anschließend `RELEASE.cmd`. Das Skript schlägt die `FileVersion` aus der gebauten `DelphiCompileHelper.exe` vor und fragt vor dem Tag-Push nach einer Bestätigung. Git und GitHub CLI müssen installiert sein. Das Skript taggt den aktuellen Commit und hängt `DelphiCompileHelper.exe`, `DelphiRegisterHelper.exe` und `DelphiCompileHelper-ReadMe.md` einzeln an das GitHub-Release.

## Referenzen

[64-Bit-IDE und Package-Registry](https://docwiki.embarcadero.com/RADStudio/Florence/en/64-bit_IDE), [Package- und Compiler-Versionen](https://docwiki.embarcadero.com/RADStudio/Florence/en/Compiler_Versions).

[Compiler-Versionen](https://docwiki.embarcadero.com/RADStudio/Florence/en/Compiler_Versions_Table), [Florence-Versionierung](https://docwiki.embarcadero.com/RADStudio/Florence/en/What's_New), [IDE-Profile](https://docwiki.embarcadero.com/RADStudio/Florence/en/IDE_Command_Line_Switches_and_Options), [Windows-Manifeste](https://learn.microsoft.com/en-us/windows/win32/sbscs/application-manifests).
