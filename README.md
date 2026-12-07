# DelphiCompileHelper

Kleine Windows-Konsolenanwendung. Die Implementierung und der feste Delphi-Katalog stehen direkt in `DelphiCompileHelper.dpr`; keine VCL und keine Laufzeit-Packages.

## Aufrufe

```text
DelphiCompileHelper -List
DelphiCompileHelper -DetailList
DelphiCompileHelper -FullList
DelphiCompileHelper -Configs Projekt.dproj
DelphiCompileHelper -Platforms Projekt.dproj
DelphiCompileHelper -Platfoms Projekt.dproj
DelphiCompileHelper -ActiveConfig Projekt.dproj
DelphiCompileHelper -Compile Newest -P Win32 -C Release Projekt.dproj /t:Build /verbosity:minimal
DelphiCompileHelper -Compile Project -C Release Projekt.dproj
DelphiCompileHelper -Compile:13.x:x64 -Platform=Win64 -Config:Debug Projekt.dproj /t:Rebuild
```

`-Platfoms` wird wie gewuenscht als Alias fuer `-Platforms` akzeptiert. Befehle und Optionsnamen sind nicht von Gross-/Kleinschreibung abhaengig. Werte nach `-Compile`, `-Platform`/`-P` und `-Config`/`-C` koennen mit Leerzeichen, `=` oder `:` getrennt werden, auch mit Leerzeichen um das Trennzeichen.

Als Projektdatei werden auch `.dpr` und `.dpk` akzeptiert. Der Helper verwendet dann die gleichnamige `.dproj` im selben Verzeichnis, beispielsweise `Projekt.dpr` -> `Projekt.dproj` oder `Package.dpk` -> `Package.dproj`. Fehlt diese Datei, erscheint eine Fehlermeldung mit ExitCode 2. Das gilt fuer `-Compile`, `-Configs`, `-Platforms`/`-Platfoms` und `-ActiveConfig`.

Helper-Optionen stehen vor der Projektdatei. **Alle Argumente nach der uebergebenen Projektdatei werden unveraendert als einzelne Argumente an MSBuild weitergereicht**, einschliesslich `-p:...`, eingebetteter Anfuehrungszeichen und leerer Argumente. MSBuild erhaelt immer die aufgeloeste `.dproj`. Es wird direkt gestartet. Seine Standardausgabe und Fehlerausgabe laufen direkt durch; sein 32-Bit-ExitCode wird unveraendert zum ExitCode des Helpers.

Fehlende `-P`/`-C` verwenden die in der DPROJ gespeicherte Plattform/Konfiguration. Explizite Werte werden gegen die Projektangaben geprueft. MSBuild benoetigt mindestens Delphi 2007; die aelteren IDEs bleiben im Katalog enthalten.

`Project` waehlt anhand von `<ProjectVersion>` die naechstpassende installierte Delphi-Version. Zuerst werden die naechsten bekannten Projektformate bestimmt; mehrere gleich passende Compiler bleiben Kandidaten. Danach gewinnt die vorhandene Installation mit dem kleinsten Abstand ihrer CompilerVersion zu diesen Kandidaten. Bei gleichem Abstand wird die neuere Delphi-Version verwendet. Innerhalb derselben Version bleibt die normale Prioritaet von Standardprofil und Architektur erhalten.

Beispiele: `20.5` passt zu Delphi 13; bei installierten Versionen 12 und 14 gewinnt deshalb die 14. `20.3` passt sowohl zu Delphi 12 als auch 13: sind beide installiert, gewinnt 13; sind nur 12 und 14 installiert, gewinnt die genau passende 12. Unbekannte Projektformate verwenden die naechste bekannte Formatzuordnung. Die Erkennung zukuenftiger Installationen funktioniert weiterhin unabhaengig davon.

Fehlende/leere `ProjectVersion` wird als Delphi-2007-Format behandelt. Ungueltige Werte liefern einen Aufruffehler. Die Bestandteile werden als Ganzzahlen gelesen: `20.10` liegt nach `20.9`. Die Projektdaten werden dabei ausschliesslich gelesen. `Project` funktioniert auch mit den Befehlen `-Build` und `-Clean`.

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
CompilerVersion IDEVersion DelphiVersion MarketingName RegistryPath
```

`-FullList` ergaenzt `BDSExe`, `FrameworkDir` und `MSBuildExe`. Leere Pfadfelder bedeuten: dieser Pfad wurde nicht ermittelt bzw. die EXE ist nicht vorhanden. Der RegistryPath ist relativ zu HKCU/HKLM. `CompilerVersion` ist die Ganzzahlschreibweise, etwa `370` fuer 37.0 oder `185` fuer Delphi 2007 Win32. Delphi 1 verwendet eine INI und hat daher einen leeren RegistryPath.

`-Configs` listet die benannten BuildConfiguration-Eintraege ohne Base/Basis. `-Platforms` listet die im DPROJ aktivierten Plattformen; Deployment-Metadaten werden dabei nicht als Plattformliste verwendet. `-ActiveConfig` liefert genau `Plattform Konfiguration`, etwa `Win32 Release`. Gemeint sind die gespeicherten DPROJ-Vorgaben, nicht der ungespeicherte Zustand einer laufenden IDE.

## Installation und Profile

Die Registry wird ausschliesslich gelesen: HKCU sowie die 32-/64-Bit-Sichten von HKLM unter Borland, CodeGear und Embarcadero. Ein vorhandener `App`- bzw. `App x64`-Dateipfad bestaetigt die jeweilige IDE. Beliebige alternative Profilstaemme mit passenden Versionsschluesseln werden erkannt; damit funktionieren auch Namen nach Mustern wie `BDS37.0...` und `BDE37.0...`. Der genaue Stammname wird mit `-` angehaengt, `:x64` steht am Ende. Fuer 11.x/12.x/13.x werden auch die Kurzformen 11/12/13 akzeptiert.

Unbekannte numerische Embarcadero-IDE-Versionen oberhalb der hoechsten CompilerVersion im festen `Known`-Katalog werden aufgenommen. Die Grenze wird ausschliesslich aus `Known` bestimmt; bereits gefundene Versionen erhoehen sie nicht. So werden alle neueren Versionen unabhaengig von der Registry-Reihenfolge gefunden. Ist der Delphi-13-Eintrag auskommentiert, bleibt die Grenze bei 360 und IDE 37.0 wird als unbekanntes 13.x erkannt. CompilerVersion folgt fuer diese neuen Versionen der IDE-Version; Delphi-Namen werden nach dem seit Florence erkennbaren Schema abgeleitet (37.0 -> 13.x, 38.0 -> 14.x, 39.0 -> 15.x). Das ist eine Annahme fuer zukuenftige Versionen; der MarketingName bleibt leer. Fuer unbekannte Nachkommaversionen kommt zur Eindeutigkeit `-IDE<Version>` hinzu.

`Newest` waehlt die hoechste vorhandene Compiler-/IDE-Version. Bei gleicher Version hat das Standardprofil mit 32-Bit-IDE Vorrang, danach dessen x64-IDE und anschliessend andere Profile.

Vor einem Build wird die `bin\rsvars.bat` der gewaehlten Installation in einem eigenen Prozess geladen. Fuer die x64-IDE wird, falls vorhanden, `bin64\rsvars64.bat` verwendet. Profil-Umgebungsvariablen gelten nur im Kindprozess. Alternative Profile erhalten die MSBuild-Property `BDSAppDataBaseDir`; x64 erhaelt `DCC_PreferredToolArchitecture=x64`. Der Helper veraendert weder Registry noch DPROJ.

## Bauen

`DelphiCompileHelper.dproj` in Delphi 13 oeffnen und Release/Win32 bauen. Alternativ im RAD-Studio-Kommandozeilenfenster:

```bat
msbuild DelphiCompileHelper.dproj /t:Build /p:Config=Release /p:Platform=Win32
```

Ausgabe: `bin\DelphiCompileHelper.exe`. MSBuild bindet `DelphiCompileHelper.manifest` als Ressource ein. Fuer einen direkten DCC-Build erzeugt `brcc32 DelphiCompileHelper.rc` dieselbe Ressource. Das Manifest enthaelt asInvoker, longPathAware und OSCompatibility fuer Vista, 7, 8, 8.1 sowie Windows 10/11.

Eigene Aufruffehler liefern ExitCode 2; Start-/Laufzeitfehler liefern 1. Sobald MSBuild laeuft, entscheidet ausschliesslich dessen ExitCode.

Referenzen: [Compiler-Versionen](https://docwiki.embarcadero.com/RADStudio/Florence/en/Compiler_Versions_Table), [Florence-Versionierung](https://docwiki.embarcadero.com/RADStudio/Florence/en/What's_New), [IDE-Profile](https://docwiki.embarcadero.com/RADStudio/Florence/en/IDE_Command_Line_Switches_and_Options), [Windows-Manifeste](https://learn.microsoft.com/en-us/windows/win32/sbscs/application-manifests).
