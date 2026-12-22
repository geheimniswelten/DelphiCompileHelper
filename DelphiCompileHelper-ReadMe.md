# DelphiCompileHelper und DelphiRegisterHelper – Kurzanleitung für KI-Assistenten

`DelphiCompileHelper.exe` ist ein portables Windows-Kommandozeilenwerkzeug zum Kompilieren von Delphi-Projekten. Es erkennt installierte Delphi-Versionen und startet MSBuild mit der passenden Delphi-Umgebung. `DelphiRegisterHelper.exe` ist die ergänzende Windows-Oberfläche zur manuellen Verwaltung von DesignTime-Packages.

Beide EXE-Dateien funktionieren eigenständig und können einzeln in andere Projekte kopiert werden, zum Beispiel ins Projektverzeichnis oder nach `tools`. Diese gemeinsame ReadMe kann optional danebenliegen. Auf dem ausführenden Rechner müssen eine passende Delphi-Installation (für MSBuild ab Delphi 2007) und die benötigten Projektabhängigkeiten vorhanden sein.

## Aufbau des Quellrepositories

Die Release-EXEs beider Projekte liegen nach dem Build (Release/Win32) neben dieser Anleitung im Hauptverzeichnis.

- `DelphiCompileHelper/DelphiCompileHelper.dproj`: Konsolenprojekt.
- `DelphiRegisterHelper/DelphiRegisterHelper.dproj`: VCL-Projekt.
- Die gemeinsamen Units für IDE-Erkennung und Package-Verwaltung liegen in `DelphiCompileHelper/` und werden von beiden Projekten verwendet.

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

## DelphiCompileHelper verwenden

Für reguläre externe Builds `DelphiCompileHelper.exe` mit der vorhandenen `.dproj` verwenden. In IDE und Skript gibt dieselbe Projektdatei die Suchpfade, Ausgabeverzeichnisse und Defines vor. Dafür dieselbe Delphi-Version und dasselbe IDE-Profil verwenden. Mit `-P` und `-C` bei Bedarf die Plattform und Konfiguration des IDE-Builds wählen. Bedingte DPROJ-Vorgaben wie `Platform` und `Config` greifen, wenn die jeweilige Eigenschaft noch leer ist.

Der Helper lädt die zur Delphi-Installation passende `rsvars.bat` beziehungsweise `rsvars64.bat` und startet MSBuild mit der `.dproj` oder `.groupproj`. Direkte MSBuild- oder DCC-Aufrufe sind für gezielte Diagnosen gedacht.

PowerShell-Beispiele aus dem Verzeichnis der EXE; Projektpfad, Plattform und Konfiguration an das Zielprojekt anpassen:

```powershell
.\DelphiCompileHelper.exe -Help
.\DelphiCompileHelper.exe -List
.\DelphiCompileHelper.exe -Configs "MeinProjekt.dproj"
.\DelphiCompileHelper.exe -Platforms "MeinProjekt.dproj"
.\DelphiCompileHelper.exe -ActiveConfig "MeinProjekt.dproj"

.\DelphiCompileHelper.exe -Build Project -P Win32 -C Release -Minimal "MeinProjekt.dproj"
.\DelphiCompileHelper.exe -Build 13 -P Win32 -C Release "MeineProjektgruppe.groupproj"
$LASTEXITCODE
```

- `Project` wählt anhand der gespeicherten `ProjectVersion` die nächstpassende installierte Delphi-Version. `Newest` ist die Vorgabe, wenn keine Version angegeben ist. Ohne Profilangabe wird im Standardprofil `BDS` gesucht. `-Build -Profile Test` verwendet die neueste Installation im Profil `Test`. `-Build 13 -Profile Test` und `-Build 13-Test` wählen Delphi 13 im Profil `Test`. Für eine feste Auswahl einen Namen aus `-List` verwenden, etwa `13.x`.
- `-P`/`-Platform` bestimmt die Zielplattform, `-C`/`-Config` die Build-Konfiguration. Ohne diese Angaben gelten die gespeicherten DPROJ-Vorgaben. Verfügbare Werte vorher mit `-Platforms` und `-Configs` abfragen.
- Helper-Optionen stehen **vor** der Projektdatei. Bei einem MSBuild-Build gehen alle Argumente **danach** unverändert an MSBuild. Damit lassen sich Werte für einen Testbuild gezielt per `/p:` überschreiben, etwa für einen separaten Ausgabeordner. Für einen vollständigen Build `-Build` verwenden. Pfade mit Leerzeichen in Anführungszeichen setzen.
- Bei `.dpr` oder `.dpk` hat die gleichnamige `.dproj` Vorrang. Fehlt sie, verwendet der Helper für Win32 oder Win64 direkt DCC.
- Auch für `.groupproj` gilt ohne Versionsangabe `Newest`. Ohne `-P` und `-C` wertet MSBuild die gespeicherten Gruppen- und Projekteinstellungen aus. Die automatische Package-Registrierung nach dem Build erfordert eine einzelne Package-`.dproj`.
- Der Helper zeigt die Build-Ausgabe an. Rückgabewerte stehen unter [Exitcodes](#exitcodes).

Mit `-Quiet` oder `-Minimal` vor der Projektdatei wird die Build-Ausgabe kürzer. `-Quiet` blendet Compilerhinweise und -warnungen aus, `-Minimal` blendet Compilerhinweise aus. `-Detailed` und `-Diagnostic` geben zusätzlich die Helper-Version aus. Beim MSBuild-Build setzen die Schalter auch die passende `/verbosity:`-Stufe.

Der Helper liest den gespeicherten Projektstand; ungespeicherte IDE-Puffer werden nicht berücksichtigt. Ohne Package-Befehl ändert er selbst weder DPROJ noch Registry. `-Register`, `-Unregister`, `-Enable` und `-Disable` ändern Package-Einträge unter HKCU. `-DryRun` zeigt die Vorschau. Der gestartete Build erzeugt bzw. aktualisiert die üblichen Build-Dateien. Vorher offene Delphi-IDE und ungespeicherte Änderungen prüfen; vorhandene Benutzeränderungen nicht ungefragt speichern oder verwerfen.

### Direktbuild für Windows

```powershell
.\DelphiCompileHelper.exe -Build 13 "Werkzeug.dpr"
.\DelphiCompileHelper.exe -Build 13 -P Win64 -C Debug "DesignPackage.dpk" "-LE.\Packages"
```

Ohne `-P` und `-C` gelten Win32 und Release. DCUs werden nach Plattform und Konfiguration getrennt, z. B. in `Build\Win32_Release` oder `Build\Win64_Debug`. EXE, DLL und BPL liegen in `Build\Win32` oder `Build\Win64`. Beim direkten `.dpk`-Build übernimmt die BPL den mit `-E` oder `/p:DCC_ExeOutput` angegebenen Pfad, wenn `-LE` beziehungsweise `/p:DCC_BplOutput` fehlt. Ohne `-LN` beziehungsweise `/p:DCC_DcpOutput` landet die DCP neben der BPL. Nach dem Quellnamen können die nativen Ausgabeoptionen `-E`, `-LE`, `-LN` und `-NU` folgen. Der Helper lädt die IDE-Umgebung und übergibt die Optionen in einer temporären CFG-Datei. Mit `-KeepCFG` vor der Projektdatei bleibt diese CFG auch bei einem Compilerfehler erhalten. Der Helper gibt den vollständigen Pfad aus. Ob mit MSBuild oder direkt gebaut wird, entscheidet der Helper anhand der gleichnamigen `.dproj`.

### Build über die IDE

Bei erkannter Community Edition startet `.\DelphiCompileHelper.exe -Build 13 "MeinProjekt.dproj"` die ausgewählte IDE für einen AutoBuild. Bei älteren Starter-Versionen mit fehlendem oder gesperrtem Kommandozeilencompiler wählt der Helper ebenfalls die IDE. Mit `-IDE` vor der Projektdatei lässt sich der IDE-Weg ausdrücklich wählen. `-Compile` und `-Make` verwenden AutoMake. Auch Projektgruppen sind möglich. Die IDE verwendet ihre gespeicherten Einstellungen und beendet sich nach dem Build. Der Helper gibt das Build-Log aus. `-P`, `-C`, `-Clean` und zusätzliche MSBuild-Argumente sind für den MSBuild-Modus vorgesehen. Zur separaten Registrierung die erzeugte BPL an `-Register` übergeben.

## Delphi-IDE starten

```bat
DelphiCompileHelper.exe -StartIDE
DelphiCompileHelper.exe -StartIDE -Profile Test
DelphiCompileHelper.exe -StartIDE 13
DelphiCompileHelper.exe -StartIDE -Version 13 "C:\Meine Projekte\App.dproj"
DelphiCompileHelper.exe -StartIDE 13-Test -np "App.dproj"
```

Die IDE-Angabe in `-StartIDE [IDE]` ist optional. Ohne Versionsangabe gilt `Newest`, ohne Profilangabe `BDS`. `-StartIDE -Profile Test` startet die neueste installierte Delphi-IDE mit dem Profil `Test`. Eine separate Profilangabe steht vor der Versionsangabe, etwa `-StartIDE -Profile Test 13`. `-List` zeigt die verfügbaren Versions-, Profil- und Architekturnamen. Nach der IDE-Auswahl werden die übrigen Argumente in ihrer Reihenfolge an die IDE weitergereicht. Relative Projektpfade beziehen sich auf das Arbeitsverzeichnis des Aufrufs. Der Helper kehrt nach dem Start sofort zurück.

## MSBuild-Umgebung synchronisieren

Ab Delphi XE prueft und aktualisiert der Helper vor einem Build standardmaessig `environment.proj` und `EnvOptions.proj` unter `%APPDATA%\Embarcadero\<Profil>\<IDE-Version>`. Private Umgebungsvariablen und Delphi-Bibliothekspfade werden aus den vorhandenen Registry-Daten des gewaehlten IDE-Profils uebernommen. Damit gelten externe Registry-Aenderungen auch dann fuer MSBuild, wenn die IDE danach noch nicht gestartet wurde. `rsvars.bat` liefert weiterhin die Installationsvorgaben; die IDE und `GetItCmd` werden nicht gestartet.

Auf Build-Servern gilt: fehlender Registry-Wert = bisherigen XML-Rueckfallwert behalten; vorhandener leerer Wert = bewusst leeren. Fehlende Exporte werden mit den bekannten Einstellungen neu angelegt. Aeltere Exportformate vor Delphi XE bleiben unveraendert. Unveraenderte Dateien werden nicht neu geschrieben; geaenderte Dateien erhalten eine Sicherung mit Endung `.DelphiCompileHelper.bak`.

Für den separaten Abgleich ohne Projektdatei und MSBuild-Aufruf ist die IDE-Angabe in `-SyncEnvFiles [IDE]` optional. Ohne Versionsangabe gilt `Newest`, ohne Profilangabe `BDS`. Mit `-Profile Test` wählt der Befehl die neueste installierte Delphi-IDE mit diesem Profil.

```powershell
.\DelphiCompileHelper.exe -SyncEnvFiles
.\DelphiCompileHelper.exe -SyncEnvFiles -Profile Test
.\DelphiCompileHelper.exe -SyncEnvFiles 13
```

Für ein bestimmtes IDE-Profil oder eine bestimmte IDE-Architektur den Namen aus `-List` verwenden, zum Beispiel `13.x-BDS37.0Test:x64`.

Zum Abschalten beim Build vor der Projektdatei `-NoSyncEnvFiles` oder `-SyncEnvFiles=false` angeben:

```powershell
.\DelphiCompileHelper.exe -Compile 13 -NoSyncEnvFiles -C Release "MeinProjekt.dproj" /t:Build
```

Statusabfragen aktualisieren diese Dateien nicht. Die Tests verwenden isolierte Registry-Zweige und temporaere Exportdateien. Details zur Zuordnung und zu MSBuild-Overrides stehen in der ausfuehrlichen `README.md`.

## DFM- und FMX-Dateien prüfen und formatieren

`-CheckDFM` liest eine `.dfm` oder `.fmx` und prüft ihre Struktur. `-FormatDFM` schreibt Text- und klassische Binärformulare (`TPF0`) als Delphi-formatierten Text in dieselbe Datei. Die Reihenfolge bleibt erhalten. Beide Befehle arbeiten unabhängig von Delphi-IDE und MSBuild.

Bei einer `.pas` folgen beide Befehle DFM- und FMX-Verweisen aus `{$R ...}` oder `{$RESOURCE ...}`. `*` steht für den Unit-Dateinamen ohne `.pas`. Fehlt eine passende Direktive, sucht der Helper neben der Unit zuerst die gleichnamige `.dfm` und dann die gleichnamige `.fmx`. Bei mehreren unterschiedlichen Formularen gib die gewünschte Datei direkt an.

```powershell
.\DelphiCompileHelper.exe -CheckDFM ".\Hauptfenster.pas"
.\DelphiCompileHelper.exe -FormatDFM ".\Hauptfenster.fmx"
```

Die Eingabekodierung wird automatisch erkannt. Ohne BOM prüft der Helper auf gültiges UTF-8 und verwendet sonst Windows-ANSI. Delphis DFM-Writer bestimmt Kodierung und Layout der Ausgabe. `-Encoding ANSI` oder `-Encoding UTF8` kann bei mehrdeutigen Eingabedateien ohne BOM helfen.

## Packages

```powershell
.\DelphiCompileHelper.exe -Compile 13 -Profile Test -P Win32 -Register "DesignPackage.dproj" /t:Build
.\DelphiCompileHelper.exe -Register -DryRun "C:\Packages\*.bpl"
.\DelphiCompileHelper.exe -Register 13 -IDEPackage -DryRun "C:\Packages\Design370.bpl"
.\DelphiCompileHelper.exe -Compile 13 -P Win32 -Register -Force -DryRun "DesignPackage.dproj"
.\DelphiCompileHelper.exe -IsRegistered "Design370.bpl"
.\DelphiCompileHelper.exe -IsRegistered "C:\Packages\Design370.bpl"
.\DelphiCompileHelper.exe -IsRegistered -C Release "DesignPackage.dproj"
.\DelphiCompileHelper.exe -Unregister All -DryRun "Design?*.bpl"
.\DelphiCompileHelper.exe -Disable 13-Test -DryRun "Design?*.bpl"
.\DelphiCompileHelper.exe -Enable 13-Test "Design370.bpl"
.\DelphiCompileHelper.exe -IsEnabled 13-Test "Design370.bpl"
```

`-Version` oder `-Versions` wählt die Delphi-IDE-Version. `-Profile` oder `-Profiles` ergänzt Versionen ohne Profilzusatz. Ohne Profilangabe gilt `BDS`. `13-Test` entspricht `13 -Profile Test`. `-Profiles All` berücksichtigt alle Profile für Versionen ohne Profilzusatz.

`-Unregister`, `-Disable`, `-Enable`, `-IsRegistered` und `-IsEnabled` verwenden standardmäßig `Newest`. `All` wählt alle IDE-Versionen in den gewählten Profilen. Bei einem eigenständigen `-Register` ohne Versionsangabe bestimmen Compilerkennung und PE-Architektur jeder BPL die passende IDE. Passt die Compilerkennung zu mehreren ausgewählten Delphi-Releases, gib das gewünschte Release genauer an.

Versions- und Profillisten sind kommasepariert. Bei Projekteingaben wählt `-C` die Konfiguration für den Ausgabepfad. `-P Win32` oder `-P Win64` wählt die Plattform und grenzt auch bei direkten BPL-Eingaben die IDE-Architektur ein. `13:x64` wählt die x64-IDE direkt. Bei Build + `-Register` übernimmt die Registrierung nach erfolgreichem Build Version und Profil aus der Build-Auswahl. Darin wählt der Helper die installierte IDE mit der Architektur der erzeugten BPL. Alle Helper-Optionen stehen vor der Projektdatei.

`-Register -IDEPackage` registriert unter `Known IDE Packages` beziehungsweise `Known IDE Packages x64`. Ohne den Schalter registriert die CLI unter `Known Packages` beziehungsweise `Known Packages x64`. `-Force` ersetzt einen gleichnamigen Eintrag an einem anderen Pfad innerhalb derselben Kategorie, desselben IDE-Profils und derselben Architektur. `-DryRun` zeigt die Entfernung des alten Registry-Eintrags und die neue Registrierung. Ein gleichnamiger Eintrag in der anderen Kategorie führt auch mit `-Force` zu einem Fehler. Bei Build + Register stehen beide Schalter vor der Projektdatei.

Bei Statusabfragen durchsucht ein Dateiname oder eine Maske die Registry. Mit einem relativen oder absoluten Pfad prüft der Helper zusätzlich die vorhandene BPL. Projektaufrufe prüfen kompatible DesignTime-BPLs im MSBuild-ausgewerteten Package-Ausgabeverzeichnis. `-Unregister` räumt die passenden Registry-Einträge auf. `-Disable` setzt für ein registriertes Package eine Deaktivierungsmarkierung, `-Enable` entfernt sie. Alle drei akzeptieren BPL-Namen und Masken ohne Pfad und funktionieren auch bei einer fehlenden BPL-Datei. `-Register` entfernt passende Deaktivierungsmarkierungen. `-IsRegistered` findet auch deaktivierte Registrierungen. `-IsEnabled` prüft zusätzlich die Aktivierung. Die TSV-Spalte `Type` vor `Package` zeigt `IDE` oder `User` und bleibt ohne Registry-Treffer leer. Die Abfragen und Befehle zum Deregistrieren, Aktivieren und Deaktivieren berücksichtigen beide Kategorien. Änderungen gelten beim nächsten IDE-Start.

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

## DelphiRegisterHelper verwenden

`DelphiRegisterHelper.exe` bietet die manuelle Registrierung, Aktualisierung und Deregistrierung von DesignTime-BPLs. Sie benötigt die CLI-EXE nicht und führt beim Start noch keine Registrierungsänderung aus.

BPL-Dateien entweder als getrennte Parameter übergeben oder im Programm mit **BPL-Dateien laden…** über den Windows-Dateidialog mehrfach auswählen:

```powershell
.\DelphiRegisterHelper.exe "C:\Packages\Win32\Design370.bpl" "C:\Packages\Win64\Design370.bpl"
.\DelphiRegisterHelper.exe "11,12,13,14" "C:\Packages\*.bpl"
.\DelphiRegisterHelper.exe -Versions=13:x64 "C:\Packages\*.bpl"
```

Die `TControlList` ordnet jede BPL nur ihrer passenden Delphi-Version und IDE-Architektur zu; deren Registry-Profile sind jeweils eigene Einträge. Für eine installierte IDE-/Profil-Variante ohne passende BPL erscheint **Package fehlt**. Für eine BPL ohne passende IDE erscheint **Installation fehlt**. Die IDE-Auswahl kann als erster Parameter direkt oder mit `-Version` bzw. `-Versions` angegeben werden. Ohne Auswahl gilt `All`. `13:x64` wählt die 64-Bit-IDE. Eine ausdrücklich angeforderte, nicht installierte Version erscheint genau einmal, unabhängig von der Anzahl übergebener BPLs. Auch noch unbekannte zukünftige Versionen können so angefordert werden. Die kompakten Einträge sind nach Delphi-Version gruppiert, mit einer Trennlinie beim Versionswechsel. Links stehen Dateiname, Delphi-Version/IDE-Bitness/Profil und das Verzeichnis mit abschließendem `\`; rechts stehen **Registrieren/Aktualisieren** und **Deregistrieren**, darunter der Status. Lange Angaben sind vollständig im Zeilenhinweis lesbar. Nicht kompatible und reine Runtime-Packages können nicht registriert werden. Die Win32-Anwendung kann auch Win64-BPLs prüfen und in x64-IDEs verwalten.

**Registrieren/Aktualisieren** aktiviert das Package im gewählten Profil und kann eine gleichnamige Registrierung an einem alten Pfad ersetzen. **Deregistrieren** entfernt die Registrierung anhand des Dateinamens; die BPL-Datei wird nicht gelöscht. Ein vorhandener Eintrag lässt sich auch entfernen, wenn die Datei inzwischen fehlt. **Alle registrieren** verarbeitet die kompatiblen Zeilen, **Alle deregistrieren** die vorhandenen Einträge der geladenen Dateinamen. **Status aktualisieren** liest IDE-Installationen und Registrierungen erneut.

Änderungen werden in die Package-Registry des aktuellen Benutzers geschrieben und wirken beim nächsten IDE-Start. Die Dateien werden nicht kopiert: Die registrierten BPLs und ihre Abhängigkeiten müssen am angegebenen Speicherort verfügbar bleiben. Das Projekt bindet ein Windows-Manifest mit Common Controls 6, DPI-Unterstützung, langen Pfaden und `asInvoker` ein.

## Quelle und Updates

Originalprojekt, ausführliche Dokumentation und Quellcode: [geheimniswelten/DelphiCompileHelper](https://github.com/geheimniswelten/DelphiCompileHelper).

Das Repository ist derzeit noch nicht öffentlich; der Zugriff erfordert eine entsprechende Berechtigung. Es ist auch die Bezugsquelle für Updates: Falls eine aktuelle EXE bereitgestellt wird, diese verwenden; andernfalls den aktuellen Quellstand beziehen und gemäß der dortigen `README.md` bauen. Anschließend die jeweils kopierte `DelphiCompileHelper.exe` beziehungsweise `DelphiRegisterHelper.exe` und bei Bedarf diese gemeinsame ReadMe im Zielprojekt ersetzen. Bei fehlendem Zugriff den Projektverantwortlichen um eine aktuelle Kopie bitten.
