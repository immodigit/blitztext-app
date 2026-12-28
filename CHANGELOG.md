# Changelog

## [2.2.0](https://github.com/immodigit/blitztext-app/compare/v2.1.0...v2.2.0) (2026-12-28)


### Features

* **dateien:** Stimmen je Datei zuordnen, auch nach einem Neustart, .txt und .srt wählbar ([5e465e6](https://github.com/immodigit/blitztext-app/commit/5e465e67b76df84905ae9d9dde9564cfd7519d11))

## [2.1.0](https://github.com/immodigit/blitztext-app/compare/v2.0.0...v2.1.0) (2026-12-28)


### Features

* **dateien:** immer nach Personen trennen, Fortschritt in Prozent ([4a0154d](https://github.com/immodigit/blitztext-app/commit/4a0154d3fd9c611ab3e07fdb39eb5b30c4bc97df))
* **freigaben:** App direkt in die Liste der Systemeinstellungen ziehen ([49179c7](https://github.com/immodigit/blitztext-app/commit/49179c718ef754c2054ed524f3175521af061a93))

## [2.0.0](https://github.com/immodigit/blitztext-app/compare/v1.9.1...v2.0.0) (2026-12-27)


### ⚠ BREAKING CHANGES

* Kürzel nur aus Zusatztasten (Ctrl + Option) müssen neu vergeben werden. Transkribiert wird nur noch auf dem Mac, nicht mehr bei OpenAI.

### Features

* Fork-Funktionen auf Basis des Originals 1.21.1 ([e01f050](https://github.com/immodigit/blitztext-app/commit/e01f050572b25446b2c63e23b5b24761c9e50f4c))
* **mac:** Blitztext 1.19 (53) ([#91](https://github.com/immodigit/blitztext-app/issues/91)) ([40f6d56](https://github.com/immodigit/blitztext-app/commit/40f6d56da7c6f8ed334062087e52452ee868f203))
* **mac:** Blitztext 1.20, Cohere Nano, meetings from audio files, Markdown export, Whisper after pauses ([#95](https://github.com/immodigit/blitztext-app/issues/95)) ([71a368b](https://github.com/immodigit/blitztext-app/commit/71a368b4086b68c4dbf40c66524df6d45f891a58))
* **mac:** Blitztext 1.21, English UI, speaker marks, multi-line replacements, removable speech models ([#103](https://github.com/immodigit/blitztext-app/issues/103)) ([5de5362](https://github.com/immodigit/blitztext-app/commit/5de53629acce4c779874737a9a6bf614a55ab4cb))
* **ui:** Blitz-T als Zeichen des Forks und Anzeige der Fork-Version ([4a52045](https://github.com/immodigit/blitztext-app/commit/4a5204563d790816fb55c46dbfb8b51d23f89a2b))


### Bug Fixes

* **mac:** Blitztext 1.20.1, the menu window stays under its icon ([#96](https://github.com/immodigit/blitztext-app/issues/96)) ([da9296d](https://github.com/immodigit/blitztext-app/commit/da9296d124a9903029998f04db90deb01fc95d14))
* **mac:** Blitztext 1.21.1, recording indicator after wake, switch for the Blitztext Lokal shortcut ([#104](https://github.com/immodigit/blitztext-app/issues/104)) ([899f249](https://github.com/immodigit/blitztext-app/commit/899f24925a7d48b60bbe80ccbe1754f94ff1103e))
* **mac:** keep the genitive -s when correcting names ([#105](https://github.com/immodigit/blitztext-app/issues/105)) ([47d7d7d](https://github.com/immodigit/blitztext-app/commit/47d7d7ddf7f6e1a33cfc72bfceea106355510ef4))

## [1.9.1](https://github.com/immodigit/blitztext-app/compare/v1.9.0...v1.9.1) (2026-11-11)


### Bug Fixes

* **sprecher:** im Stapel nach den Stimmen jeder Aufnahme fragen ([563119d](https://github.com/immodigit/blitztext-app/commit/563119df3d5b673820764b9e7f6056e4000f92eb))

## [1.9.0](https://github.com/immodigit/blitztext-app/compare/v1.8.0...v1.9.0) (2026-11-08)


### Features

* **transkription:** Kreisdiagramm mit dem Redeanteil je Person ([e518b75](https://github.com/immodigit/blitztext-app/commit/e518b75e00f1a1b7db71b6b2dee36099eb05f561))
* **transkription:** Sprechererkennung mit Stimmprofilen — wer hat was gesagt ([93b94a0](https://github.com/immodigit/blitztext-app/commit/93b94a08535ffcc12df85706c687556d3fdbb4e2))
* **ui:** aufgeräumte Hauptseite mit Karten, Diktat-Karte und Verlaufsseite ([c27ebec](https://github.com/immodigit/blitztext-app/commit/c27ebecbfe85765135da07bdadf5ba17947ab339))
* **webhook:** Transkripte wahlweise an einen Webhook (z. B. n8n) senden ([f66d589](https://github.com/immodigit/blitztext-app/commit/f66d5893dbd49c9d48018d4533c58099e8893a2b))


### Bug Fixes

* **transkription:** eine Stimme wurde als zwei Sprecher erkannt ([f2e1d73](https://github.com/immodigit/blitztext-app/commit/f2e1d73c4efbcea22606ecbfa55fcea17f9b2b9f))

## [1.8.0](https://github.com/immodigit/blitztext-app/compare/v1.7.1...v1.8.0) (2026-10-18)


### Features

* **ui:** Menüleiste zeigt laufende Sprachnachricht-Transkription ([a01d6ad](https://github.com/immodigit/blitztext-app/commit/a01d6adf7839eb08a367f49eb88659c8d61889b5))
* **verlauf:** Sprachnachrichten in „Zuletzt“ öffnen wieder ihr Ergebnisfenster ([384302b](https://github.com/immodigit/blitztext-app/commit/384302bb07dfd94e8770caebd3db14d0e54331b6))

## [1.7.1](https://github.com/immodigit/blitztext-app/compare/v1.7.0...v1.7.1) (2026-08-26)


### Bug Fixes

* **ci:** Release-Dispatch scheiterte an fehlendem actions:write ([71af42f](https://github.com/immodigit/blitztext-app/commit/71af42f225f83f3cdcb0102a1bdff56f74cf0430))

## [1.7.0](https://github.com/immodigit/blitztext-app/compare/v1.6.0...v1.7.0) (2026-08-25)


### Features

* **ui:** Versionszeile führt zu den Releases ([6110634](https://github.com/immodigit/blitztext-app/commit/611063405455e8641fcc04aec6c06f0fc22a8d68))

## [1.6.0](https://github.com/immodigit/blitztext-app/compare/v1.5.1...v1.6.0) (2026-08-25)


### Features

* **hotkeys:** Tastenkürzel frei belegbar — Preset für externe Tastaturen ([0a41f19](https://github.com/immodigit/blitztext-app/commit/0a41f19baa4edd61fd1d214a371564612c43d701))
