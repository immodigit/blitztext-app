# Blitztext installieren (Fork von immodigit)

## Mit Homebrew (empfohlen)

```bash
brew install --cask immodigit/blitztext/blitztext
```

Homebrew fehlt noch? Anleitung auf [brew.sh](https://brew.sh/de/). Updates holst du mit:

```bash
brew update && brew upgrade --cask blitztext
```

## Ohne Homebrew

1. Die neueste `Blitztext-x.y.z.dmg` von den [Releases](https://github.com/immodigit/blitztext-app/releases) laden.
2. Öffnen und **Blitztext** in **Programme** ziehen.
3. Blitztext starten. Es erscheint oben rechts in der Menüleiste, nicht im Dock.

## Einmalig einrichten

1. **Mikrofon** erlauben, wenn macOS fragt.
2. **Bedienungshilfen** erlauben, damit der Text direkt eingefügt wird.
3. In den Einstellungen unter **Modelle** ein Sprachmodell laden. Auf Apple Silicon: Parakeet Ultra, etwa 630 MB.
4. `fn + Shift` halten, sprechen, loslassen.

Die Spracherkennung läuft immer auf dem Mac. Blitztext+, $%&! und :) nutzen Apple
Intelligence oder einen Modell-Anbieter mit eigenem API-Key, auch Ollama auf dem Mac.

## Von 1.x umsteigen

Einstellungen, Wörterbuch, OpenAI-Schlüssel, Webhook und Stimmprofile bleiben erhalten. Neu ist:

- **Kürzel nur aus Zusatztasten** (`Ctrl + Option`, Vorlage „Externe Tastatur“) gibt es nicht mehr. Eigene Kürzel brauchen jetzt eine weitere Taste, zum Beispiel `Ctrl + Option + B`. Einmal neu vergeben unter **Diktat**.
- **Transkribiert wird nur noch auf dem Mac**, nicht mehr bei OpenAI. Dafür muss ein Sprachmodell geladen sein.
- **Wer hat was gesagt?** steht jetzt bei den Meetings. Für eine Aufnahme mit mehreren Personen: **Audiodatei**, dann **Als Meeting auswerten**.
- **Der Verlauf beginnt neu** und ist jetzt verschlüsselt. Der alte liegt unverschlüsselt in `~/Library/Application Support/Blitztext/history.json` und kann gelöscht werden.
- **Zusammenfassungen und To-dos** gibt es bei Meetings. Textfeld zum Tippen und Gesprächsnotiz aus 1.x sind entfallen.
