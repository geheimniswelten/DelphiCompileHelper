# DelphiCompileHelper und DelphiRegisterHelper

Kleine Windows-Konsolenanwendung. Die CLI verwendet keine VCL und keine Laufzeit-Packages. Die Registry-/XML-Synchronisierung liegt in `DelphiCompileHelper/DelphiCompileHelper.Environment.pas`. IDE-Erkennung und BPL-Verwaltung liegen in den gemeinsamen Units `DelphiCompileHelper/DelphiCompileHelper.Installations.pas` und `DelphiCompileHelper/DelphiCompileHelper.Packages.pas`. Das zusätzliche VCL-Projekt `DelphiRegisterHelper` verwendet dieselben Units.

## Verzeichnisstruktur

- `DelphiCompileHelper/`: CLI-Projekt, gemeinsame Units, Manifest und Ressourcen.
- `DelphiRegisterHelper/`: VCL-Projekt mit Formular, Manifest und Build-Ausgaben.
- `tests/`: gemeinsame Integrationstests.
- `DelphiCompileHelper-ReadMe.md`: portable Kurzanleitung fuer beide Programme. Die Release-EXEs liegen neben ihr im Hauptverzeichnis.

Die folgenden CLI-Beispiele gelten im Verzeichnis der EXE beziehungsweise bei einem Eintrag im Suchpfad. Build-Befehle mit Unterverzeichnissen werden aus dem Repository-Hauptverzeichnis aufgerufen.

## Reguläre Builds

Die gespeicherte `.dproj` ist die gemeinsame Grundlage für den Build in der Delphi-IDE und in Skripten. Suchpfade, Ausgabeverzeichnisse und Defines gehören in die Projektoptionen. `-P` und `-C` wählen Plattform und Konfiguration. Bei gleicher Delphi-Version, gleichem IDE-Profil sowie gleicher Plattform und Konfiguration gelten beim manuellen IDE-Build und im Build-Skript dieselben gespeicherten Projektwerte. Bedingte Vorgaben wie `<Config Condition="'$(Config)'==''">Debug</Config>` greifen, wenn die Eigenschaft noch leer ist.

Skripte und KI-Assistenten rufen für reguläre Builds `DelphiCompileHelper.exe` mit der Projektdatei auf. Der Helper lädt `rsvars.bat` beziehungsweise `rsvars64.bat` aus der gewählten Delphi-Installation und startet MSBuild in dieser Umgebung. Direkte Aufrufe von MSBuild oder `dcc*.exe` sind für gezielte Diagnosen gedacht.

## Programmversion

```powershell
.\DelphiCompileHelper.exe -Version
.\DelphiRegisterHelper.exe -Version
```

Beide Programme verwenden dieselbe Version im Format `yyyy.mm.dd.build`. Beide schreiben bei einem alleinstehenden `-Version` eine Zeile auf STDOUT. Der Register-Helper nutzt einen bereits verfügbaren Ausgabestream, etwa eine Pipe oder Datei. Andernfalls versucht er, sich mit der Konsole des aufrufenden Prozesses zu verbinden. Bei einem Startfehler gibt der Register-Helper die Meldung über STDERR aus, sofern ein Ausgabestream oder eine Konsole verfügbar ist. Ungültige Aufrufparameter liefern Exitcode `1`. Mit einem Wert wie `-Version 13` wählt der Schalter die Delphi-IDE-Version.

## Datei- und Produktversionen

```powershell
.\DelphiCompileHelper.exe -GetVersion "App.exe" -File
.\DelphiCompileHelper.exe -GetVersion "App.dproj" -Product
.\DelphiCompileHelper.exe -GetVersion "App.dproj" -File -Product
.\DelphiCompileHelper.exe -SetVersion 2026.12.19.1 "App.rc" -Both
.\DelphiCompileHelper.exe -SetVersion 2026.12.19.1 2.4.0.0 "App.rc"
.\DelphiCompileHelper.exe -SetVersion -Date "App.dproj"
.\DelphiCompileHelper.exe -SetVersion y.m.d.c "App.rc"
.\DelphiCompileHelper.exe -IncVersion "App.dproj"
.\DelphiCompileHelper.exe -IncVersion 0.1.0.1 0.0.0.1 "App.res"
```

`-GetVersion` liest die Windows-Versionsinformation aus EXE, DLL, BPL, RC, RES und DRES. Bei einer DPROJ verwendet der Helper die aktive Windows-Versionsinfo für die gespeicherte Plattform und Konfiguration. Ist sie deaktiviert, wird die Versionsressource des Projekts gesucht. Auch DPR und DPK können als Einstieg in die Projektsuche dienen. `ProductVersion` ist die Windows-Produktversion. `ProjectVersion` in der DPROJ bezeichnet das Delphi-Projektformat.

`-SetVersion` setzt die Versionsnummer in der aktiven Projektoption oder in der angegebenen Versionsressource. `-IncVersion` addiert die vier Komponenten der Maske einzeln. Ohne Maske gilt `0.1.0.0`. Bei `0.1.0.1` steigen Minor und Build um eins. Jede Komponente muss im Bereich von 0 bis 65535 bleiben. Fertige EXE-, DLL- und BPL-Dateien dienen bei diesen Befehlen nur als Lesequelle.

Mit `-File`, `-Product` oder `-Both` lässt sich die Auswahl festlegen. `-File -Product` entspricht `-Both`. Auch `-FileVersion` und `-ProductVersion` sind gültig. Beim Lesen ist FileVersion der Standard. Bei Auswahl beider Felder werden die Werte als `FileVersion=...` und `ProductVersion=...` ausgegeben.

`-SetVersion` akzeptiert auch Datumsvorlagen wie `yyyy.mm.dd.build` und `y.m.d.b`. `-Date` steht für `yyyy.mm.dd.build`. Die Vorlagen verwenden die lokale Uhrzeit beim Aufruf. Es gelten `yyyy` und `y` für das volle Jahr, `yy` für das zweistellige Jahr sowie `m`, `d`, `h`, `n`, `s` und `z` für Monat, Tag, Stunde, Minute, Sekunde und Millisekunde. `mm`, `dd`, `hh`, `nn`, `ss` und `zzz` sind gleichwertige Schreibweisen. Jede Komponente kann eine feste Zahl oder `*` sein. `*` übernimmt den bisherigen Wert an dieser Stelle. Zum Beispiel setzt `-SetVersion 1.2.3.* "App.dproj"` die ersten drei Komponenten und behält den Build-Wert.

Als vierte Komponente erhöht `build` beziehungsweise `b` den bisherigen vierten Wert um eins. `count` beziehungsweise `c` erhöht ihn bei gleichen ersten drei Komponenten und beginnt bei `0`, sobald sich diese ändern.

Bei `-SetVersion` und `-IncVersion` setzen zwei Werte vor dem Pfad die Reihenfolge fest. Der erste Wert gilt für FileVersion, der zweite für ProductVersion. Bei einem Wert oder der Standardmaske gilt die gewählte Feldauswahl. Ohne Feldauswahl werden beide Felder geändert, wenn ihre bisherigen Werte numerisch gleich sind. Bei verschiedenen Werten ändert sich FileVersion. Bei mehreren passenden Ressourcen den gewünschten Pfad ausdrücklich angeben. RC-Versionen müssen als Literale vorliegen. DRES wird im Windows-RES-Format unterstützt. Beim Setzen der `FileVersion` einer DPROJ gleicht der Helper auch die vier numerischen Felder der Modulversion ab. DPROJ-Versionen werden aus lokalen Projekteigenschaften ermittelt. Importierte MSBuild-Dateien werden dabei nicht ausgewertet.

## Aufrufe

```text
DelphiCompileHelper -List
DelphiCompileHelper -DetailList
DelphiCompileHelper -FullList
DelphiCompileHelper -Configs Projekt.dproj
DelphiCompileHelper -Platforms Projekt.dproj
DelphiCompileHelper -ActiveConfig Projekt.dproj
DelphiCompileHelper -SyncEnvFiles
DelphiCompileHelper -StartIDE
DelphiCompileHelper -CheckDFM Hauptfenster.dfm
DelphiCompileHelper -FormatDFM Hauptfenster.fmx
DelphiCompileHelper -Build Newest -P Win32 -C Release -Minimal Projekt.dproj
DelphiCompileHelper -Build 13 -P Win32 -C Release -Minimal "MeineProjektgruppe.groupproj"
DelphiCompileHelper -Compile Project -C Release Projekt.dproj
DelphiCompileHelper -Compile:13.x:x64 -Platform=Win64 -Config:Debug Projekt.dproj /t:Rebuild
```

Befehle und Optionsnamen sind nicht von Gross-/Kleinschreibung abhaengig. Werte nach `-Compile`, `-Platform`/`-P` und `-Config`/`-C` koennen mit Leerzeichen, `=` oder `:` getrennt werden, auch mit Leerzeichen um das Trennzeichen.

Als Projektdatei werden auch `.dpr` und `.dpk` akzeptiert. Der Helper verwendet dann die gleichnamige `.dproj` im selben Verzeichnis, beispielsweise `Projekt.dpr` -> `Projekt.dproj` oder `Package.dpk` -> `Package.dproj`. Fehlt diese Datei, verwenden `-Build`, `-Compile` und `-Make` für Win32 oder Win64 den direkten Compiler. Projektabfragen und `-Clean` benötigen die `.dproj`.

Bei MSBuild stehen die Helper-Optionen vor der Projektdatei. **Alle Argumente nach der uebergebenen Projektdatei werden unveraendert als einzelne Argumente an MSBuild weitergereicht**, einschliesslich `-p:...`, eingebetteter Anfuehrungszeichen und leerer Argumente. So können Skripte für einen Testbuild gezielt einzelne Werte wie das Ausgabeverzeichnis überschreiben. MSBuild erhaelt die aufgeloeste `.dproj` oder die angegebene `.groupproj`. Es wird direkt gestartet. Seine Standardausgabe und Fehlerausgabe laufen direkt durch. Die Rückgabewerte stehen unter [Exitcodes](#exitcodes).

Bei Einzelprojekten verwenden fehlende `-P`/`-C` die in der DPROJ gespeicherte Plattform/Konfiguration. Explizite Werte werden gegen die Projektangaben geprueft. MSBuild benoetigt mindestens Delphi 2007; die aelteren IDEs bleiben im Katalog enthalten.

Bei `.groupproj` führt MSBuild `-Build`, `-Make`, `-Compile` oder `-Clean` für die Gruppe aus. Ohne Versionsangabe gilt `Newest`. Ohne `-P` und `-C` gelten die von MSBuild ausgewerteten Einstellungen der Gruppe und ihrer Projekte. Mit `-P` bzw. `-C` übergibt der Helper die Werte als globale MSBuild-Eigenschaften. Die Projektabfragen und `-Register` nach dem Build verwenden einzelne Projekte.

`Project` waehlt anhand von `<ProjectVersion>` die naechstpassende installierte Delphi-Version. Zuerst werden die naechsten bekannten Projektformate bestimmt; mehrere gleich passende Compiler bleiben Kandidaten. Danach gewinnt die vorhandene Installation mit dem kleinsten Abstand ihrer CompilerVersion zu diesen Kandidaten. Bei gleichem Abstand wird die neuere Delphi-Version verwendet. Innerhalb derselben Version bleibt die normale Prioritaet von Standardprofil und Architektur erhalten.

Beispiele: `20.5` passt zu Delphi 13; bei installierten Versionen 12 und 14 gewinnt deshalb die 14. `20.3` passt sowohl zu Delphi 12 als auch 13: sind beide installiert, gewinnt 13; sind nur 12 und 14 installiert, gewinnt die genau passende 12. Unbekannte Projektformate verwenden die naechste bekannte Formatzuordnung. Die Erkennung zukuenftiger Installationen funktioniert weiterhin unabhaengig davon.

Fehlende/leere `ProjectVersion` wird als Delphi-2007-Format behandelt. Ungueltige Werte liefern einen Aufruffehler. Die Bestandteile werden als Ganzzahlen gelesen: `20.10` liegt nach `20.9`. Die Projektdaten werden dabei ausschliesslich gelesen. `Project` funktioniert auch mit den Befehlen `-Build` und `-Clean`.

### Build-Ausgabe

Die Schalter stehen vor der Projektdatei und setzen die gleichnamige MSBuild-Ausgabestufe. Ohne Schalter gilt die normale Ausgabe.

| Schalter | MSBuild-Compileroptionen | Direkter DCC-Aufruf | Ausgabe des Helpers |
| --- | --- | --- | --- |
| `-Quiet` | `DCC_Hints=false`, `DCC_Warnings=false` | `-Q -H- -W-` | Routineausgaben ausgeblendet |
| `-Minimal` | `DCC_Hints=false` | `-H-` | Kurze Build-Zeile |
| `-Detailed`, `-Diagnostic` | Projektvorgaben | Compiler-Vorgaben | Helper-Version und Prozesskommandozeile |

Explizite MSBuild- oder DCC-Argumente nach der Projektdatei können die Vorgaben für das jeweilige Build-Werkzeug überschreiben. Compilerfehler, die `-DryRun`-Vorschau und der mit `-KeepCFG` angeforderte Pfad bleiben sichtbar. Beim IDE-Build steuern die Schalter die Helper-Ausgabe. Die IDE verwendet ihre gespeicherten Compiler- und Logeinstellungen.

## Direktbuild aus `.dpr` oder `.dpk`

Fehlt die gleichnamige `.dproj`, kann der Helper Windows-Quellprojekte mit `dcc32.exe` oder `dcc64.exe` bauen. Standard sind Win32 und Release. Mit `-C Debug` schaltet der Helper die Optimierung ab und aktiviert Stackframes, Bereichs- und Überlaufprüfungen sowie Debug-Symbole mit Unit-Namen. Debug-Bibliothekspfade stehen bei der Unit- und Include-Suche an erster Stelle. Ohne Versionsangabe gilt `Newest`. Android, iOS und weitere Zielplattformen benötigen eine `.dproj`.

```bat
DelphiCompileHelper -Build 13 "Werkzeug.dpr"
DelphiCompileHelper -Build 13 -P Win64 -C Debug "Bibliothek.dpr" "-E.\Ausgabe"
DelphiCompileHelper -Compile 13 "DesignPackage.dpk" "-LE.\Packages" "-LN.\Dcp"
```

Der Helper lädt die `rsvars`-Umgebung, die Variablen und die Bibliothekspfade des gewählten IDE-Profils. Die Compileroptionen stehen in einer temporären CFG-Datei. Mit `-KeepCFG` vor der Projektdatei bleibt diese CFG auch bei einem Compilerfehler erhalten. Der Helper gibt den vollständigen Pfad aus. Eine bereits vorhandene Projekt-CFG bleibt erhalten. Der Quellordner ist das Arbeitsverzeichnis des Compilers.

DCUs werden nach Plattform und Konfiguration getrennt, etwa in `Build\Win32_Release` oder `Build\Win64_Debug`. EXE, DLL und BPL liegen standardmäßig in `Build\Win32` oder `Build\Win64`. Beim direkten `.dpk`-Build übernimmt die BPL den mit `-E` oder `/p:DCC_ExeOutput` angegebenen Pfad, wenn `-LE` beziehungsweise `/p:DCC_BplOutput` fehlt. Ohne `-LN` beziehungsweise `/p:DCC_DcpOutput` landet die DCP neben der BPL. Nach dem Quellnamen können DCC-Optionen folgen. Ausgabepfade lassen sich mit `-E` (EXE/DLL), `-LE` (BPL), `-LN` (DCP) und `-NU` (DCU) oder mit den entsprechenden `/p:DCC_ExeOutput`, `/p:DCC_BplOutput`, `/p:DCC_DcpOutput` und `/p:DCC_DcuOutput` setzen.

Ein direkter `.dpk`-Build unterstützt `-Register` vor dem Quellnamen. Die Registrierung erfolgt nach erfolgreichem Build anhand der erzeugten Design-Time-BPL im BPL-Ausgabeverzeichnis. Installationen mit gesperrtem Kommandozeilencompiler verwenden den IDE-Weg mit `.dproj`.

## Build über die IDE

Bei erkannter Delphi Community Edition verwendet der Helper für `-Build`, `-Compile` und `-Make` automatisch `bds.exe`. Er liest `Edition` für die gewählte Installation und erkennt `Community` sowie ab Delphi 10.3 die interne CE-Kennung `Starter`. Bei älteren Starter-Installationen wählt der Helper den IDE-Weg, wenn `dcc32.exe` fehlt oder beim kurzen Hilfeaufruf meldet, dass Kommandozeilen-Builds gesperrt sind. `-IDE` vor der Projektdatei wählt den IDE-Weg ausdrücklich. Der Helper startet die gewählte IDE mit `-b` für `-Build` oder `-m` für `-Compile` und `-Make`. Das funktioniert mit Einzelprojekt und Projektgruppe. Das automatisch erzeugte IDE-Log erscheint in der Konsolenausgabe.

```bat
DelphiCompileHelper -Build 13 "Projekt.dproj"
DelphiCompileHelper -Build 13 -IDE "MeineProjektgruppe.groupproj"
```

Die IDE verwendet ihre gespeicherten Projekt- und Gruppeneinstellungen. `-P`, `-C`, `-Clean` und zusätzliche MSBuild-Argumente stehen im MSBuild-Modus zur Verfügung. Ein Design-Time-Package nach dem IDE-Build direkt über seinen BPL-Pfad registrieren, etwa mit `DelphiCompileHelper -Register -Versions 13 "Pfad\Package.bpl"`.

## Listen

`-List` liefert nur die Namen vorhandener IDEs, einen pro Zeile, plus den Alias `Newest`. Beispiele:

```text
13.x
13.x:x64
13.x-BDS37.0Test
13.x-BDS37.0Test:x64
Newest
```

`-DetailList` liefert den kompletten Katalog von Delphi 1 bis 13.x, ergaenzt um erkannte zukuenftige Versionen und vorhandene Profile/x64-IDE-Eintraege. Ausgabe als UTF-8 mit Tabulatoren und Kopfzeile:

```text
CompilerVersion IDEVersion DelphiVersion MarketingName RegistryPath Available
```

`Available` ist `true`, wenn die IDE-EXE gefunden wurde und der Eintrag auch in `-List` erscheint. Katalogeinträge ohne verfügbare IDE haben `false`.

`-FullList` übernimmt dieselben Spalten und ergänzt nach `Available` die Felder `BDSExe`, `FrameworkDir` und `MSBuildExe`. Leere Pfadfelder bedeuten: dieser Pfad wurde nicht ermittelt bzw. die EXE ist nicht vorhanden. Der RegistryPath ist relativ zu HKCU/HKLM. `CompilerVersion` ist die Ganzzahlschreibweise, etwa `370` fuer 37.0 oder `185` fuer Delphi 2007 Win32. Delphi 1 verwendet eine INI und hat daher einen leeren RegistryPath.

`-Configs` listet die benannten BuildConfiguration-Eintraege ohne Base/Basis. `-Platforms` listet die im DPROJ aktivierten Plattformen; Deployment-Metadaten werden dabei nicht als Plattformliste verwendet. `-ActiveConfig` liefert genau `Plattform Konfiguration`, etwa `Win32 Release`. Gemeint sind die gespeicherten DPROJ-Vorgaben, nicht der ungespeicherte Zustand einer laufenden IDE.

## Delphi-IDE starten

```bat
DelphiCompileHelper.exe -StartIDE
DelphiCompileHelper.exe -StartIDE -Profile Test
DelphiCompileHelper.exe -StartIDE 13
DelphiCompileHelper.exe -StartIDE -Version 13 "C:\Meine Projekte\App.dproj"
DelphiCompileHelper.exe -StartIDE 13-Test -np "App.dproj"
```

Die IDE-Angabe in `-StartIDE [IDE]` ist optional. Ohne Versionsangabe gilt `Newest`, ohne Profilangabe `BDS`. `-StartIDE -Profile Test` startet die neueste installierte Delphi-IDE mit dem Profil `Test`. Eine separate Profilangabe steht vor der Versionsangabe, etwa `-StartIDE -Profile Test 13`. `-List` zeigt die verfügbaren Versions-, Profil- und Architekturnamen. Nach der IDE-Auswahl werden die übrigen Argumente in ihrer Reihenfolge an die IDE weitergereicht. Relative Projektpfade beziehen sich auf das Arbeitsverzeichnis des Aufrufs. Der Helper kehrt nach dem Start sofort zurück.

## Installation und Profile

Die Installationserkennung liest die Registry: HKCU sowie die 32-/64-Bit-Sichten von HKLM unter Borland, CodeGear und Embarcadero. Ein vorhandener `App`- bzw. `App x64`-Dateipfad bestaetigt die jeweilige IDE. Beliebige alternative Profilstaemme mit passenden Versionsschluesseln werden erkannt; damit funktionieren auch Namen nach Mustern wie `BDS37.0...` und `BDE37.0...`. Der genaue Stammname wird mit `-` angehaengt, `:x64` steht am Ende. Fuer 11.x/12.x/13.x werden auch die Kurzformen 11/12/13 akzeptiert.

Unbekannte numerische Embarcadero-IDE-Versionen oberhalb der hoechsten CompilerVersion im festen `Known`-Katalog werden aufgenommen. Die Grenze wird ausschliesslich aus `Known` bestimmt; bereits gefundene Versionen erhoehen sie nicht. So werden alle neueren Versionen unabhaengig von der Registry-Reihenfolge gefunden. Ist der Delphi-13-Eintrag auskommentiert, bleibt die Grenze bei 360 und IDE 37.0 wird als unbekanntes 13.x erkannt. CompilerVersion folgt fuer diese neuen Versionen der IDE-Version; Delphi-Namen werden nach dem seit Florence erkennbaren Schema abgeleitet (37.0 -> 13.x, 38.0 -> 14.x, 39.0 -> 15.x). Das ist eine Annahme fuer zukuenftige Versionen; der MarketingName bleibt leer. Fuer unbekannte Nachkommaversionen kommt zur Eindeutigkeit `-IDE<Version>` hinzu.

Die Package-Registrierung und `DelphiRegisterHelper` verwenden denselben dynamischen Katalog. Neu erkannte Versionen funktionieren deshalb auch mit `-Register`, `-IsRegistered` und `-Unregister`, mit alternativen Profilen und mit x64-IDE-Eintraegen. Fuer neuere RTL-/DesignIDE-Packagekennungen besteht keine Grenze beim letzten bekannten Katalogeintrag; auch eine numerische Nachkommaversion wird verarbeitet. Ein Versionssuffix im Dateinamen der zu registrierenden BPL ist nicht erforderlich. Grundlage bleiben die bekannten Registry-, PE- und Package-Formate; zukuenftige Herstelleraenderungen an diesen Formaten lassen sich nicht vorhersagen.

`Newest` ist die Build-Vorgabe und wählt die höchste installierte Version im gewählten Profil. Ohne Profilangabe gilt `BDS`. `-Build -Profile Test` wählt die neueste Installation im Profil `Test`. `-Build 13-Test` und `-Build 13 -Profile Test` wählen Delphi 13 mit diesem Profil. `-Profiles` kann mehrere Profile zur Auswahl stellen. Der Helper baut mit einer IDE.

Vor einem Build wird die `bin\rsvars.bat` der gewaehlten Installation in einem eigenen Prozess geladen. Fuer die x64-IDE wird, falls vorhanden, `bin64\rsvars64.bat` verwendet. Profil-Umgebungsvariablen gelten nur im Kindprozess. Alternative Profile erhalten die MSBuild-Property `BDSAppDataBaseDir`; x64 erhaelt `DCC_PreferredToolArchitecture=x64`. Beim Kompilieren werden die unten beschriebenen IDE-XML-Exporte standardmaessig geprueft und bei Bedarf aktualisiert. Registry und DPROJ werden dabei nicht geaendert. Package-Befehle schreiben ausschliesslich die gewaehlten Package-Eintraege unter HKCU.

## MSBuild-Umgebung aktuell halten

`-SyncEnvFiles [IDE]` aktualisiert ab Delphi XE die IDE-Exporte unabhängig von einer Projektdatei und MSBuild. Ohne Versionsangabe gilt `Newest`, ohne Profilangabe `BDS`. `-SyncEnvFiles -Profile Test` wählt die neueste installierte Delphi-IDE mit dem Profil `Test`.

```powershell
.\DelphiCompileHelper.exe -SyncEnvFiles
.\DelphiCompileHelper.exe -SyncEnvFiles -Profile Test
.\DelphiCompileHelper.exe -SyncEnvFiles 13
.\DelphiCompileHelper.exe -SyncEnvFiles 13.x-BDS37.0Test:x64
```

Die Auswahl von Delphi-Version, IDE-Profil und IDE-Architektur folgt derselben Syntax wie bei `-Compile`. `-List` zeigt die verfügbaren Namen.

Vor `-Make`/`-Compile`/`-Build`/`-Clean` gleicht der Helper ab Delphi XE standardmaessig die beiden IDE-Exportdateien mit den vorhandenen Registry-Einstellungen der ausgewaehlten Version und des Profils ab:

```text
%APPDATA%\Embarcadero\<Profil>\<IDE-Version>\environment.proj
%APPDATA%\Embarcadero\<Profil>\<IDE-Version>\EnvOptions.proj
```

Beispiel: Delphi 13 mit Standardprofil verwendet `BDS\37.0`. Win32- und x64-IDE verwenden dieselben Dateinamen. Es wird keine IDE und kein `GetItCmd` gestartet. Hintergrund ist [RSP-42430](https://embt.atlassian.net/servicedesk/customer/portal/37/RSP-42430): `GetItCmd` aktualisiert nur einen Teil dieser Exporte; geaenderte Bibliothekspfade koennen in `EnvOptions.proj` veraltet bleiben.

`rsvars.bat` beziehungsweise `rsvars64.bat` wird weiterhin in einem Kindprozess ausgefuehrt und liefert installationsspezifische Vorgaben fuer Compiler, Framework und Suchpfade. Die Werte aus `<IDE-Registryprofil>\Environment Variables` werden daruebergelegt. Referenzen wie `$(VAR)` und `%VAR%` werden mit dieser Umgebung aufgeloest; eine PATH-Selbstreferenz bezieht sich auf den vorherigen PATH. Die Exportdatei uebernimmt die vorhandenen privaten Registry-Variablen, nicht ungefiltert die gesamte Umgebung des aufrufenden Prozesses.

`EnvOptions.proj` erhaelt die vorhandenen Delphi-Bibliothekseinstellungen aus `Library\<Plattform>`: Such-/Browsing-/Namespace-Pfade, Debug-DCUs, BPL-/DCP-/HPP-Ausgaben und uebersetzte Bibliothekspfade. `Android32` wird auf die MSBuild-Plattform `Android` abgebildet; die Plattformmakros in Bibliothekspfaden bleiben erhalten. Vorhandene Default-SDK-Zuordnungen werden ebenfalls uebernommen. Andere Optionen, etwa Signierung, Provisionierung, Erweiterungen und eigene XML-Inhalte, bleiben bestehen.

**Build-Server ohne Benutzer-Registry:** Nur vorhandene Stringwerte werden uebernommen, zuerst aus HKCU, ersatzweise aus den vorhandenen HKLM-Sichten. Ein ausdruecklich leerer Registry-Wert leert die Einstellung; ein fehlender Wert laesst den vorhandenen XML-Wert bestehen. Fehlen die Dateien ebenfalls, werden gueltige minimale Exporte mit bekannten IDE-Vorgaben erzeugt; unbekannte benutzerdefinierte Pfade werden nicht erfunden. Die Installationserkennung kann bereits auf die HKLM-Installationsdaten zurueckgreifen. Die aelteren Delphi-2007-bis-2010-Exportformate werden nicht umgeschrieben; deren Builds verwenden weiterhin die bestehenden Dateien.

Es wird nur bei inhaltlichen Aenderungen geschrieben. Vor dem Ersetzen wird der vorherige Stand als `<Dateiname>.DelphiCompileHelper.bak` gesichert. Beide XML-Dateien werden vor der ersten Schreibaktion eingelesen und geprueft; fehlerhaftes XML oder eine zwischenzeitliche Dateiaenderung bricht den Aufruf ab. Reine Listen- und Package-Statusabfragen aktualisieren die Exportdateien nicht.

Bei einem Build laesst sich die Synchronisierung pro Aufruf ausschalten; die Registry-Variablen fuer den Build-Kindprozess werden weiterhin gelesen:

```powershell
.\DelphiCompileHelper.exe -Compile 13 -NoSyncEnvFiles -C Release Projekt.dproj /t:Build
.\DelphiCompileHelper.exe -Compile 13 -SyncEnvFiles=false Projekt.dproj
```

Wie alle Helper-Optionen stehen `-NoSyncEnvFiles` beziehungsweise `-SyncEnvFiles=false` **vor** der Projektdatei. Weitergereichte MSBuild-Properties fuer `BDSAppDataBaseDir`, `EnvironmentSettings` und `EnvOptions` werden bei der Auswahl beruecksichtigt. Relative Importpfade beziehen sich wie in den Delphi-Targets auf deren `bin`-Verzeichnis. Explizit leere Importpfade oder `ImportEnvOptions=false` lassen die jeweilige Datei unberuehrt. Ein `BDS`- oder `ProductVersion`-Override fuer eine andere Installation/Version verlangt die passende `-Compile`-Auswahl oder die ausdruecklich abgeschaltete Synchronisierung, damit kein anderer IDE-Cache ueberschrieben wird.

## DFM- und FMX-Dateien prüfen und formatieren

`-CheckDFM` prüft die Struktur eines Formulars im Lesezugriff. `-FormatDFM` schreibt es als Delphi-formatierten Text. Die Reihenfolge der Komponenten und Eigenschaften bleibt erhalten. Beide Befehle akzeptieren `.dfm` und `.fmx` als Text oder im klassischen Binärformat (`TPF0`) und arbeiten unabhängig von Delphi-IDE und MSBuild.

Bei einer `.pas` haben DFM- und FMX-Verweise aus `{$R ...}` oder `{$RESOURCE ...}` Vorrang. Relative Pfade beginnen im Verzeichnis der Unit und `*` steht für ihren Dateinamen ohne `.pas`. Fehlt eine passende Direktive, sucht der Helper neben der Unit zuerst die gleichnamige `.dfm` und dann die gleichnamige `.fmx`. Verweist die Unit auf mehrere unterschiedliche Formulare, gib die gewünschte Datei direkt an.

```powershell
.\DelphiCompileHelper.exe -CheckDFM ".\Hauptfenster.pas"
.\DelphiCompileHelper.exe -FormatDFM ".\Hauptfenster.fmx"
```

Bei Textdateien erkennt der Helper die Eingabekodierung automatisch. Eine BOM hat Vorrang. Ohne BOM verwendet er gültiges UTF-8, sonst Windows-ANSI. Für mehrdeutige Altdateien lässt sich die Eingabekodierung mit `-Encoding ANSI` oder `-Encoding UTF8` vorgeben. Die Ausgabe erzeugt Delphis DFM-Writer mit seinen Einrückungen und Zeilenumbrüchen. Er schreibt eine UTF-8-BOM, wenn Bezeichner außerhalb von ASCII vorkommen.

## Packages registrieren und verwalten

```powershell
# Nach erfolgreichem Build registrieren; Helper-Optionen immer VOR dem Projekt.
.\DelphiCompileHelper.exe -Compile 13 -P Win32 -C Release -Register Package.dproj /t:Build
.\DelphiCompileHelper.exe -Compile 13 -Profile MeinProfil -P Win64 -Register Package.dproj

# Unabhaengig vom Build: mehrere BPLs, Wildcards oder Projekt-Ausgabeverzeichnisse.
.\DelphiCompileHelper.exe -Register -DryRun "C:\Packages\*.bpl"
.\DelphiCompileHelper.exe -Register -Versions 13 -Profiles BDS,MeinProfil "C:\Win32\Design370.bpl" "C:\Win64\Design370.bpl"
.\DelphiCompileHelper.exe -Register -Versions 13 -P Win64 -C Release Package.dpr
.\DelphiCompileHelper.exe -Register 13 -IDEPackage -DryRun "C:\Packages\Design370.bpl"
.\DelphiCompileHelper.exe -Register 13 -Force -DryRun "C:\NewPackages\Design370.bpl"

# Ohne Pfad nur im Registry-Katalog suchen; mit Pfad auch die Datei pruefen.
.\DelphiCompileHelper.exe -IsRegistered "Design370.bpl"
.\DelphiCompileHelper.exe -IsRegistered All "Design?*.bpl"
.\DelphiCompileHelper.exe -IsRegistered "C:\Packages\Design370.bpl"
.\DelphiCompileHelper.exe -IsRegistered -C Release Package.dproj

# Deregistrieren ignoriert den Pfad: auch verschobene/geloeschte BPLs entfernen.
.\DelphiCompileHelper.exe -Unregister -Versions 13 -Profiles BDS -DryRun "Z:\alter-Pfad\Design370.bpl"
.\DelphiCompileHelper.exe -Unregister 13:x64 "Design?*.bpl"

# Aktivierung bekannter Packages im gewählten IDE-Profil.
.\DelphiCompileHelper.exe -Disable 13-Test -DryRun "Design?*.bpl"
.\DelphiCompileHelper.exe -Enable 13-Test "Design370.bpl"
.\DelphiCompileHelper.exe -IsEnabled 13-Test "Design370.bpl"
```

- `-Version` oder `-Versions` wählt die Delphi-IDE-Version. Eigenständige Package-Befehle akzeptieren auch Listen wie `12,13` oder `All`.
- `-Profile` oder `-Profiles` ergänzt Versionen ohne Profilzusatz. Ohne Angabe gilt `BDS`, mit `-Profiles All` werden alle Profile berücksichtigt. `13-Test` wählt das Profil direkt und entspricht `13 -Profile Test`.
- Bei Projekteingaben wählt `-C` die Konfiguration, deren Ausgabepfad ausgewertet wird. `-P Win32` oder `-P Win64` wählt die Plattform und begrenzt auch bei direkten BPL-Eingaben die IDE-Architektur. Der Versionszusatz in `13:x64` wählt die x64-IDE direkt.

`-Unregister`, `-Disable`, `-Enable`, `-IsRegistered` und `-IsEnabled` verwenden standardmäßig `Newest` im Profil `BDS`. Mit `All` können diese Befehle alle ausgewählten IDE-Versionen prüfen oder bearbeiten.

Bei einem eigenständigen `-Register` bestimmen ohne Versionsangabe Compilerkennung und PE-Architektur jeder BPL die passende IDE. Ohne Profilangabe gilt `BDS`. Eine mit Delphi 13 erstellte BPL wird nur in Delphi 13 registriert, eine Win64-BPL nur in einer x64-IDE. Passt die Compilerkennung zu mehreren ausgewählten Delphi-Releases, gib das gewünschte Release genauer an. Es erfolgt keine Cross-Version-Registrierung und kein automatisches Kompilieren fuer weitere Delphi-Versionen. Die Version wird offline aus Compilerkennung, Package-Abhaengigkeiten und PE-Imports gelesen, auch wenn der Dateiname keinen Versionssuffix hat. Die BPL wird dabei nicht ausgefuehrt. Nur wenn diese Informationen fehlen, kann eine explizit gewaehlte einzelne Delphi-Version als Vorgabe dienen; widerspruechliche erkannte Versionen werden abgewiesen. Reine Runtime-Packages werden beim Registrieren uebersprungen; sie muessen als Abhaengigkeiten weiterhin erreichbar sein.

Bei `-Make`, `-Compile` oder `-Build` mit `-Register` übernimmt die Registrierung nach erfolgreichem Build die ausgewählte Delphi-Version und das Build-Profil. Der Helper wählt darin die installierte IDE passend zur Architektur der erzeugten BPL. Versions- und Profiloptionen gehören zur Build-Auswahl, wie bei `-Build 13 -Profile Test -Register Package.dproj`.

Bei einem Projekt werden `.dpr`/`.dpk` auf die gleichnamige `.dproj` aufgeloest. MSBuild wertet die tatsaechlichen geerbten und importierten Ausgabeeinstellungen fuer Konfiguration und Plattform aus, ohne das Projekt zu bauen. Dazu wird .NET Framework 4 MSBuild benoetigt. Anschliessend werden die vorhandenen, kompatiblen DesignTime-BPLs in `DCC_BplOutput` untersucht, ersatzweise in `DCC_ExeOutput`; Unterordner werden nicht rekursiv durchsucht. Bei Package-Projekten wird das eigene Package anhand der BPL-internen Identitaet beziehungsweise des exakten MSBuild-Ausgabeziels ausgewaehlt. Bei eigenstaendigen Aufrufen mit einem EXE-/DPR-Projekt werden alle passenden DesignTime-BPLs dieses Ausgabeverzeichnisses beruecksichtigt. Die automatische Registrierung nach einem Build verlangt ein Package-Projekt. Standalone-Projektbefehle pruefen ohne `-P` beide aktivierten Windows-Plattformen. Ohne `-C` gilt die gespeicherte Konfiguration. Nach dem Build gelten auch dessen weitergereichte `/p:`-Properties fuer die Ausgabesuche. Quelldirektiven wie `{$LIBSUFFIX AUTO}` stoeren die Suche nicht, da die vorhandenen BPL-Dateien ausgewertet werden.

BPL-Muster erlauben `*` und `?` im Dateinamen. Mehrere Eingaben werden als getrennte Argumente uebergeben; Pfade mit Leerzeichen muessen zitiert werden. `-IsRegistered Design370.bpl` und reine Dateinamenmuster durchsuchen die Registry, ohne eine Datei vorauszusetzen. Ein Pfad wie `.\Design370.bpl` verlangt eine vorhandene gueltige BPL und prueft den exakten registrierten Pfad sowie Compiler und Architektur. Die tabulatorgetrennte Ausgabe hat die Spalten `IDE`, `Status`, `Type` und `Package`. `Type` enthält `IDE` für IDE-Packages und `User` für User-Packages. Ohne Registry-Treffer bleibt die Spalte leer. Eine Abfrage bestaetigt die Registry-Konfiguration, nicht das tatsaechliche Laden des Packages in einer laufenden IDE.

`-Disable` markiert bereits registrierte Packages als deaktiviert. `-Enable` entfernt die passende Markierung. Beide Befehle berücksichtigen wie `-Unregister` sowohl IDE- als auch User-Packages und akzeptieren BPL-Namen und Masken ohne Pfad. `-IsRegistered` findet auch deaktivierte Registrierungen. `-IsEnabled` prüft zusätzlich, ob die Registrierung aktiviert ist.

`-Register` legt neue Einträge unter `Known Packages` beziehungsweise `Known Packages x64` an. Mit `-IDEPackage` verwendet der Helper `Known IDE Packages` beziehungsweise `Known IDE Packages x64` unter HKCU. Bei Build + Register stehen `-IDEPackage` und `-Force` vor der Projektdatei. `-Force` ersetzt einen gleichnamigen Eintrag an einem anderen Pfad innerhalb derselben Kategorie, desselben IDE-Profils und derselben Architektur. `-DryRun` zeigt die Entfernung des alten Registry-Eintrags und die neue Registrierung. Ein gleichnamiger Eintrag in der anderen Kategorie führt auch mit `-Force` zu einem Fehler. Eine erneute Registrierung derselben BPL in derselben Kategorie ist möglich. Registrieren entfernt passende Deaktivierungsmarkierungen. Deregistrieren entfernt die passenden Known- und Disabled-Einträge. Die BPL-Dateien bleiben am ursprünglichen Ort. Änderungen gelten beim nächsten IDE-Start. `-DryRun` zeigt die geplanten Änderungen für `-Register`, `-Unregister`, `-Enable` und `-Disable`. In kombinierten Aufrufen findet der Build weiterhin statt.

## Exitcodes

| Code | Bedeutung |
| --- | --- |
| `0` | Erfolg. Bei Statusabfragen hat jede Eingabe mindestens einen Treffer im angefragten Zustand. |
| `1` | Fehler, etwa ungültige Argumente, fehlende Versionsinformationen, eine ungültige BPL, ein Registrierungskonflikt oder ein Lese- oder Schreibfehler. Auch eine fehlende oder unlesbare `rsvars.bat` der ausgewählten Installation fällt hierunter. |
| `2` | Für mindestens einen Namen oder eine Maske fehlt ein passender Registry-Eintrag, oder für die ausgewählte IDE fehlt eine kompatible BPL in der Eingabe oder im ermittelten Projektausgabepfad. |
| `3` | Eine angegebene Eingabedatei oder die benötigte gleichnamige `.dproj` fehlt, oder eine Dateimaske hat keine Dateitreffer. Unterstützte DCC- und Ressourcen-Fallbacks greifen weiterhin. |
| `4` | Die angefragte Delphi-Version, IDE-Architektur oder das Profil wurde nicht gefunden. Das gilt auch, wenn der Befehl eine installierte IDE voraussetzt und keine verfügbar ist. |
| `5` | Für künftige Verwendung durch den Helper reserviert. |

`-Help` und ein alleinstehendes `-Version` liefern bei normaler Ausgabe `0` ohne Delphi-Installation. Auch eine leere `-List` liefert `0`.

Bei Paketbefehlen liefern Namen und Masken für die Registry-Suche `2`, wenn kein passender Eintrag gefunden wird. Eine fehlende BPL-Datei beim Registrieren oder einem pfadbasierten Statusaufruf ergibt `3`. `-IsRegistered` zählt deaktivierte Einträge, `-IsEnabled` nur aktivierte.

Liefert der direkt gestartete MSBuild-, DCC- oder BDS-Prozess `2` bis `5`, gibt der Helper `1` zurück und nennt den ursprünglichen Code in der Fehlermeldung. Alle anderen Codes werden unverändert weitergegeben. Meldungsnummern wie `F1026` oder `MSB1009` stehen im Build-Log. Nach einem erfolgreichen Build kann `-Register` immer noch einen eigenen Fehlercode liefern, etwa `2` bei fehlender kompatibler Ausgabe-BPL. In PowerShell steht der Code in `$LASTEXITCODE`.

Der Register-Helper verwendet für Startfehler dieselben Codes. Den Zustand einzelner Packages zeigt die Oberfläche.

## DelphiRegisterHelper

Das eigenstaendige VCL-Projekt liegt unter `DelphiRegisterHelper\DelphiRegisterHelper.dproj`. Die EXE benoetigt weder die CLI-EXE noch Laufzeit-Packages.

```powershell
.\DelphiRegisterHelper.exe "C:\Win32\Design370.bpl" "C:\Win64\Design370.bpl"
```

Alternativ ueber **BPL-Dateien laden…** mehrere Dateien auswaehlen. Die `TControlList` zeigt jede BPL nur bei der passenden Delphi-Version und IDE-Architektur, mit eigenen Eintraegen fuer deren Registry-Profile. Fehlt einer installierten Variante die BPL, erscheint **Package fehlt**; fehlt zu einer BPL die IDE, erscheint **Installation fehlt**. Als ersten Parameter kann man die IDE-Auswahl direkt oder mit `-Version` bzw. `-Versions` angeben, zum Beispiel `13:x64` oder `-Versions=11,13,14`. Ohne Auswahl gilt `All`. Eine explizit angeforderte fehlende IDE erscheint einmal statt je BPL. Dateinamenmuster `*`/`?` werden akzeptiert. Die Eintraege zeigen Dateiname, Verzeichnis, Status und beide Aktionsknoepfe. Inkompatible und reine Runtime-Packages koennen nicht registriert werden. Ein Update kann eine gleichnamige alte Pfadregistrierung ersetzen. Auch bei einer fehlenden oder inzwischen ungueltigen BPL bleibt Deregistrieren vorhandener Eintraege moeglich.

Unterhalb der Liste stehen **Alle registrieren**, **Alle deregistrieren** und **Status aktualisieren**. Die Sammelregistrierung betrifft die kompatiblen Eintraege, die Sammelderegistrierung die vorhandenen Eintraege der geladenen Dateinamen. Der vollständige Pfad ist auch als Zeilenhinweis verfuegbar. Zum Bauen im RAD-Studio-Kommandozeilenfenster:

```bat
msbuild DelphiRegisterHelper\DelphiRegisterHelper.dproj /t:Build /p:Config=Release /p:Platform=Win32
```

Release/Win32 erzeugt `DelphiRegisterHelper.exe` im Hauptverzeichnis. Die Win32-Anwendung kann auch Win64-BPLs pruefen und fuer x64-IDEs verwalten. Die Projektoption `Manifest_File` bindet das eigene `DelphiRegisterHelper.manifest` ein; die DPR bindet die Projektressource mit `{$R *.res}`. Das Manifest aktiviert Common Controls 6, Windows-Kompatibilitaet, System-DPI-Erkennung und lange Pfade bei Ausfuehrung als normaler Benutzer. Der Laden-Dialog verwendet `TFileOpenDialog` mit Mehrfachauswahl und expliziter COM-Initialisierung.

## Pruefungen

`python tests/run_tests.py --work-dir <Scratch-Verzeichnis>` baut frische Win32-/Win64-Testpackages und prueft CLI-Aufrufe, Ausgabeaufloesung, Wildcards, Metadaten, Versions-/Architekturkonflikte und Registrierungsaktionen. Ein weiterer Test fuehrt den echten CLI-Code mit umgeleiteter HKCU-Registry und simulierten Installationen 38.0, 39.0 und 48.1 aus. Er prueft Registrierung, Status, Deregistrierung, Architekturtrennung, alternative Profile und BPL-Metadaten ohne Dateinamenssuffix; die synthetischen BPLs werden dabei niemals geladen oder ausgefuehrt. Die Umgebungspruefungen decken fehlende Registry-Eintraege auf Build-Servern, explizit leere Werte, unveraenderte Folgeaufrufe, Backups, XML-Fehler, Profil-/Pfadauswahl und den Abschaltparameter ab. Ein echter MSBuild-Test findet eine Unit erst mit dem aus der Registry aktualisierten Bibliothekspfad. Alle Test-Exporte liegen in temporaeren Verzeichnissen; bestehende IDE-Exporte werden dabei nicht veraendert. Zudem wird die UI-EXE gebaut und ihr tatsaechlich eingebettetes Windows-Manifest auf Common Controls 6, asInvoker, Windows-Kompatibilitaet, DPI und lange Pfade geprueft. Die Schreibtests leiten HKCU innerhalb des Testprozesses mit `RegOverridePredefKey` in einen eigenen temporaeren Testzweig um. Bestehende IDE-Registrierungen werden nicht geaendert. Der Test benoetigt Delphi 13, Python und .NET Framework 4; der Installationspfad kann mit `--bds` angepasst werden. Vor dem Ausfuehren sind gemaess den Arbeitsvereinbarungen die IDE-Puffer zu pruefen, da der Test neue Delphi-Fixtures erzeugt.

## Bauen

`Build.cmd` baut beide Projekte als Release/Win32 ins Hauptverzeichnis. Ist dort bereits eine `DelphiCompileHelper.exe` vorhanden, baut eine temporäre Kopie den Compile-Helper neu. Vor jedem der beiden Builds aktualisiert `-SetVersion -Date` die Windows-Versionsinfo nach den Regeln der Versionsbefehle. Beim ersten Build ohne Helper-EXE sucht das Skript `rsvars.bat` im Suchpfad und baut den Compile-Helper mit MSBuild. Die vorhandenen Versionsnummern dienen in diesem Durchlauf als Ausgangsstand. Anschließend baut die neue Helper-EXE den Register-Helper.

`DelphiCompileHelper/DelphiCompileHelper.dproj` in Delphi 13 oeffnen und Release/Win32 bauen. Alternativ im RAD-Studio-Kommandozeilenfenster:

```bat
msbuild DelphiCompileHelper\DelphiCompileHelper.dproj /t:Build /p:Config=Release /p:Platform=Win32
```

Release/Win32 erzeugt `DelphiCompileHelper.exe` im Hauptverzeichnis. MSBuild bindet `DelphiCompileHelper.manifest` als Ressource ein. Fuer einen direkten DCC-Build im Verzeichnis `DelphiCompileHelper/` erzeugt `brcc32 DelphiCompileHelper.rc` dieselbe Ressource. Das Manifest enthaelt asInvoker, longPathAware und OSCompatibility fuer Vista, 7, 8, 8.1 sowie Windows 10/11.

Weitere Referenzen: [64-Bit-IDE und Package-Registry](https://docwiki.embarcadero.com/RADStudio/Florence/en/64-bit_IDE), [Package- und Compiler-Versionen](https://docwiki.embarcadero.com/RADStudio/Florence/en/Compiler_Versions).

Referenzen: [Compiler-Versionen](https://docwiki.embarcadero.com/RADStudio/Florence/en/Compiler_Versions_Table), [Florence-Versionierung](https://docwiki.embarcadero.com/RADStudio/Florence/en/What's_New), [IDE-Profile](https://docwiki.embarcadero.com/RADStudio/Florence/en/IDE_Command_Line_Switches_and_Options), [Windows-Manifeste](https://learn.microsoft.com/en-us/windows/win32/sbscs/application-manifests).

## GitHub-Release

Die Projektgruppe `DelphiHelpers.groupproj` enthaelt beide Projekte. Beide als Release/Win32 bauen. Die gemeinsame Version in `DelphiCompileHelper/DelphiCompileHelper.Version.pas` vor dem Build setzen. Anschliessend `RELEASE.cmd` starten, die mit `DelphiCompileHelper.exe -Version` ausgegebene Nummer eingeben und den Tag-Push bestaetigen. Git und GitHub CLI muessen installiert sein. Das Skript taggt den aktuellen Commit und haengt `DelphiCompileHelper.exe`, `DelphiRegisterHelper.exe` und `DelphiCompileHelper-ReadMe.md` einzeln an das GitHub-Release.
