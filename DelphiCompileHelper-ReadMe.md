# DelphiCompileHelper – Kurzanleitung für KI-Assistenten

`DelphiCompileHelper.exe` ist ein portables Windows-Kommandozeilenwerkzeug zum Kompilieren von Delphi-Projekten. Es erkennt installierte Delphi-Versionen und startet MSBuild mit der passenden Delphi-Umgebung.

Die EXE kann allein in andere Projekte kopiert werden, zum Beispiel ins Projektverzeichnis oder nach `tools`. Diese ReadMe kann optional danebenliegen. Auf dem ausführenden Rechner müssen eine passende Delphi-Installation (für MSBuild ab Delphi 2007) und die benötigten Projektabhängigkeiten vorhanden sein.

## Nutzung

PowerShell-Beispiele aus dem Verzeichnis der EXE; Projektpfad, Plattform und Konfiguration an das Zielprojekt anpassen:

```powershell
.\DelphiCompileHelper.exe -Help
.\DelphiCompileHelper.exe -List
.\DelphiCompileHelper.exe -Configs "MeinProjekt.dproj"
.\DelphiCompileHelper.exe -Platforms "MeinProjekt.dproj"
.\DelphiCompileHelper.exe -ActiveConfig "MeinProjekt.dproj"

.\DelphiCompileHelper.exe -Compile Project -P Win32 -C Release "MeinProjekt.dproj" /t:Build /verbosity:minimal
$LASTEXITCODE
```

- `Project` wählt anhand der gespeicherten `ProjectVersion` die nächstpassende installierte Delphi-Version. `Newest` wählt die neueste installierte Version. Für eine feste Auswahl einen Namen aus `-List` verwenden, etwa `13.x`.
- `-P`/`-Platform` bestimmt die Zielplattform, `-C`/`-Config` die Build-Konfiguration. Ohne diese Angaben gelten die gespeicherten DPROJ-Vorgaben. Verfügbare Werte vorher mit `-Platforms` und `-Configs` abfragen.
- Helper-Optionen stehen **vor** der Projektdatei. Alle Argumente **danach** gehen an MSBuild; `/t:Build` fordert einen vollständigen Build an. Pfade mit Leerzeichen in Anführungszeichen setzen.
- Statt `.dproj` sind auch `.dpr` und `.dpk` möglich, sofern daneben die gleichnamige `.dproj` liegt.
- MSBuild-Ausgabe und Exitcode werden durchgereicht: `0` bedeutet Erfolg. Eigene Aufruf-/Parameterfehler liefern `2`, Start-/Laufzeitfehler `1`; nach dem Start von MSBuild gilt dessen Exitcode. In PowerShell direkt nach dem Aufruf `$LASTEXITCODE` prüfen.

Der Helper liest den gespeicherten Projektstand; ungespeicherte IDE-Puffer werden nicht berücksichtigt. Er ändert selbst weder DPROJ noch Registry. Der gestartete Build erzeugt bzw. aktualisiert die üblichen Build-Dateien. Vorher offene Delphi-IDE und ungespeicherte Änderungen prüfen; vorhandene Benutzeränderungen nicht ungefragt speichern oder verwerfen.

## Quelle und Updates

Originalprojekt, ausführliche Dokumentation und Quellcode: [geheimniswelten/DelphiCompileHelper](https://github.com/geheimniswelten/DelphiCompileHelper).

Das Repository ist derzeit noch nicht öffentlich; der Zugriff erfordert eine entsprechende Berechtigung. Es ist auch die Bezugsquelle für Updates: Falls eine aktuelle EXE bereitgestellt wird, diese verwenden; andernfalls den aktuellen Quellstand beziehen und gemäß der dortigen `README.md` bauen. Anschließend die kopierte `DelphiCompileHelper.exe` und bei Bedarf diese ReadMe im Zielprojekt ersetzen. Bei fehlendem Zugriff den Projektverantwortlichen um eine aktuelle Kopie bitten.
