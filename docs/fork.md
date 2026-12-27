# Der Fork von immodigit

Dieser Fork folgt dem Original [cmagnussen/blitztext-app](https://github.com/cmagnussen/blitztext-app)
und ergänzt ein paar Funktionen. Alles andere, auch Fehlerbehebungen, kommt von dort.

## Was der Fork zusätzlich kann

- **Stimmprofile:** erkennt bekannte Personen in Meetings und Aufnahmen an der Stimme, neue lassen sich mit Hörprobe benennen. Alles auf dem Mac.
- **Redeanteil** je Person als Ring auf der Ergebnisseite, gezählt nach Wörtern.
- **Webhook** (z. B. n8n), siehe [webhook.md](webhook.md).
- **Dateien immer nach Personen getrennt:** Ob „Teilen“, „Öffnen mit“, Finder-Dienst oder „Audiodatei“, jede Audio- und Videodatei läuft durch die Auswertung der Meetings, mit Stimmprofilen und Zusammenfassung. Ab zwei Personen liegt sie unter „Meetings“, und ein nachträglich vergebener Name kommt auch in die `.txt`, solange Blitztext läuft und du sie nicht geändert hast. Eine einzelne Stimme bleibt reiner Text mit Zwischenablage und Verlauf. Nur Text gibt es auch ohne Parakeet, während einer Meeting-Aufnahme oder wenn die Trennung scheitert; die Seite nennt dann den Grund.
- **Fortschritt in Prozent** neben dem Blitz in der Menüleiste und als Balken im Menü, für Dateien und Meetings. Transkription und Trennung melden ihren echten Stand, Umwandeln und Zusammenfassen sind geschätzt.
- **Videos** und mehrere Dateien aus dem Finder, mit `.txt` und (Parakeet) `.srt` neben dem Original. Dazu der Finder-Dienst „Mit Blitztext transkribieren“.
- **Kurzer Ton** bei Start und Ende einer Aufnahme.
- **Hilfe beim Freigeben:** Fehlt die Freigabe zum Einfügen, schwebt nach „Öffnen“ ein kleines Fenster neben den Systemeinstellungen. Daraus ziehst du genau diese App in die Liste „Bedienungshilfen“. Ab macOS 27.3 kopiert es stattdessen den Pfad für „+“.
- **Updates über Homebrew.** Die In-App-Updates des Originals sind aus, sonst würden sie den Fork durch das Original ersetzen.

## Woran man den Fork erkennt

Am Blitz-T auf Petrol: App-Icon, Menüleiste und Kopf der Hauptseite. Unten auf der Hauptseite
steht „Fork v…“, in den Einstellungen unter „Über Blitztext“ auch, welche Version des Originals
enthalten ist (aus `WhatsNew.version`). Die Form steht einmal in `Fork/BlitzT.swift`; nach einer
Änderung zeichnet `scripts/fork-icon.sh` das App-Icon neu.

## Datenschutz: was der Fork anders macht

Es gilt [datenschutz.md](datenschutz.md) des Originals, mit diesen Abweichungen:

- **Stimmprofile behalten Ton.** Das Original löscht die Aufnahme nach der Auswertung. Ist das Modell für die Stimmerkennung geladen, bewahrt der Fork je Person bis zu drei Ausschnitte von höchstens 8 Sekunden und einen Stimm-Fingerabdruck auf, bis die Stimme benannt oder übersprungen ist, längstens 30 Tage. Zu jedem Stimmprofil bleiben ein Fingerabdruck und eine Hörprobe, bis du es löschst.
- **Unverschlüsselt auf dem Mac**, in `~/Library/Application Support/Blitztext/voices`. Hochgeladen wird davon nichts.
- **Biometrische Daten:** Stimmprofile anderer Personen nur mit deren Einverständnis anlegen. Abschalten und löschen: Einstellungen, Stimmprofile.
- **Webhook:** nur wenn du ihn einrichtest. Dann geht der Text im Klartext an deine Adresse, siehe [webhook.md](webhook.md).
- **Dateien mit mehreren Personen** bleiben als Meeting gespeichert (verschlüsselt, wie im Original), bis du sie löschst. Hörproben noch nicht benannter Stimmen liegen bis zu 30 Tage auf diesem Mac, auch bei einer einzelnen Stimme.
- **`.txt` und `.srt`** neben Dateien aus dem Finder liegen dort unverschlüsselt.

## Wo der Fork-Code liegt

Alles Eigene in `BlitztextMac/Fork/`, `BlitztextMac/Tests/Fork*.swift` und
`BlitztextMac/fork.yml` (ergänzt `project.yml`: Version, leerer Update-Feed, Quellen).
Einstellungen in `ForkSettings`, nicht in `AppSettings`. In Dateien des Originals stehen
nur kurze Aufrufe:

| Datei | Aufruf |
|---|---|
| `App/AppState.swift` | `ForkSettings.shared` vor `loadAppSettings`, `ForkMigration.run()`, `ForkDelivery.sendDictation`, `PermissionHelperPanel` statt der Abfrage von macOS, keine Meeting-Mitteilung für Dateien aus `AudioFileQueue` |
| `App/BlitztextMacApp.swift` | `AudioFileQueue` für alle Dateien, Finder-Dienst, Videos, `FileProgress` an der Menüleiste, `ForkSnapshots`, `ForkFileCheck` |
| `Features/AudioFile/AudioFileController.swift` | `MediaConverter`, `ForkDelivery.fileTranscribed`, `transcribeAndWait`, `showSingleVoice`, `FileProgress` |
| `Features/AudioFile/AudioFileView.swift` | `FileProgressBar`, Benennen einer einzelnen Stimme, `NotSeparatedNote` statt „Mehrere Personen?“ |
| `Features/Meeting/MeetingController.swift` | `MeetingVoices` nach der Trennung der Stimmen und vor der Zusammenfassung, beim Löschen; `MediaConverter`; `FileProgress` je Schritt, `AudioFileQueue` für Wörter und Zusammenfassung, `ForkDelivery.namesChanged` |
| `Features/Meeting/MeetingView.swift` | `ForkMeetingExtras` über dem Transkript, `FileProgressBar` |
| `Features/MenuBar/MenuBarView.swift` | `ForkBrandRow` statt `BrandRow`, „Fork“ vor der Version, `FileProgressBar` |
| `App/MenuBarStatusController.swift` | `ForkMenuBarIcon` zeichnet das Symbol, `progressText` daneben |
| `Services/ParakeetTranscriber.swift` | `FileProgress.follow` |
| `../BlitztextShared/Meeting/SpeakerDiarizer.swift` | Parameter `progress` |
| `Features/Settings/SettingsContentView.swift` | `ForkVersionInfo`, drei Abschnitte, Adresse des Repositorys, Löschen der Webhook-Daten |
| `Services/AudioRecorder.swift` | `RecordingSoundService` |
| `Resources/Info.plist` | Videos, Finder-Dienst, Name des App-Icons |
| `build.sh` | `--spec fork.yml` |

## Neue Änderungen aus dem Original holen

```bash
./scripts/original-mergen.sh
```

Das Skript merged in einem eigenen Worktree, führt die Tests aus und pusht nichts. Danach
kommt der Branch als PR in den Fork, **als Entwurf**, damit ihn keine Automatik übernimmt.

**Nie mit Rebase oder Squash übernehmen.** Sonst geht der Merge-Commit verloren, git kennt den
gemeinsamen Stand nicht mehr und jeder nächste Merge kollidiert von vorn. Der Knopf auf GitHub
kann in diesem Repository nur Rebase. Deshalb im Worktree des Branches, nach grüner CI:

```bash
git fetch immodigit && git merge-base --is-ancestor immodigit/main HEAD && git push immodigit HEAD:main
```

GitHub markiert den PR danach selbst als übernommen. Passiert nichts, ist main weitergelaufen:
erst `immodigit/main` in den Branch mergen.

Bei Konflikten gilt:

1. Das Original gewinnt. Danach den Fork-Aufruf aus der Tabelle an der passenden Stelle wieder einsetzen.
2. `project.yml` bleibt die Fassung des Originals, Eigenes gehört in `fork.yml`.
3. `SPARKLE_FEED_URL` und `SPARKLE_PUBLIC_ED_KEY` bleiben in `fork.yml` leer.
4. Baut das Original eine Fork-Funktion selbst, dessen Fassung nehmen und die eigene entfernen.
5. Ändert sich die Version von `ArgmaxOSS`, mit einem Gespräch bekannter Personen prüfen, ob die Stimmprofile noch passen (`-BlitztextMeetingCheck`, `-BlitztextVoicesDir` mit einer Kopie).
