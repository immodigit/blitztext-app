import XCTest

/// Die Tests des Forks, übernommen aus dessen altem SPM-Testlauf, dazu die Verbindung zu
/// den Meetings des Originals.
final class ForkTests: XCTestCase {
    private func check(_ condition: Bool, _ name: String, line: UInt = #line) {
        XCTAssertTrue(condition, name, line: line)
    }

    private func equal<T: Equatable>(_ a: T, _ b: T, _ name: String, line: UInt = #line) {
        XCTAssertEqual(a, b, name, line: line)
    }

    func testFileNaming() throws {

        let dir = URL(fileURLWithPath: "/tmp/memos")

        equal(
            TranscriptFileNaming.uniqueURL(forBase: "Aufnahme 232", in: dir, fileExists: { _ in false }).lastPathComponent,
            "Aufnahme 232.txt",
            "nutzt schlichten Namen wenn frei"
        )

        do {
            let taken: Set<String> = ["/tmp/memos/Aufnahme 232.txt"]
            equal(
                TranscriptFileNaming.uniqueURL(forBase: "Aufnahme 232", in: dir, fileExists: { taken.contains($0.path) }).lastPathComponent,
                "Aufnahme 232-1.txt",
                "hängt Suffix bei einfacher Kollision an"
            )
        }

        do {
            let taken: Set<String> = ["/tmp/memos/memo.txt", "/tmp/memos/memo-1.txt", "/tmp/memos/memo-2.txt"]
            equal(
                TranscriptFileNaming.uniqueURL(forBase: "memo", in: dir, fileExists: { taken.contains($0.path) }).lastPathComponent,
                "memo-3.txt",
                "zählt durch mehrere Kollisionen hoch"
            )
        }

        do {
            let taken: Set<String> = ["/tmp/memos/a.txt"]
            let url = TranscriptFileNaming.uniqueURL(forBase: "a", in: dir, fileExists: { taken.contains($0.path) })
            check(!taken.contains(url.path), "überschreibt nie eine existierende Datei")
        }

        equal(
            TranscriptFileNaming.uniqueURL(forBase: "IMG_1119", ext: "srt", in: dir, fileExists: { _ in false }).lastPathComponent,
            "IMG_1119.srt",
            "respektiert die Datei-Endung (.srt)"
        )
    }

    func testSubtitles() throws {

        equal(SubtitleFormatter.srtTimecode(0), "00:00:00,000", "Timecode 0")
        equal(SubtitleFormatter.srtTimecode(4.5), "00:00:04,500", "Timecode 4,5 s")
        equal(SubtitleFormatter.srtTimecode(65.25), "00:01:05,250", "Timecode 65,25 s")
        equal(SubtitleFormatter.srtTimecode(3661.007), "01:01:01,007", "Timecode > 1 h")
        equal(SubtitleFormatter.srtTimecode(-3), "00:00:00,000", "negativ → 0 (kein Absturz)")

        equal(SubtitleFormatter.srt(from: []), "", "leere Cue-Liste → leerer String")

        equal(
            SubtitleFormatter.srt(from: [SubtitleCue(start: 0, end: 2, text: "Hallo")]),
            "1\n00:00:00,000 --> 00:00:02,000\nHallo\n",
            "eine Cue korrekt formatiert"
        )

        equal(
            SubtitleFormatter.srt(from: [
                SubtitleCue(start: 0, end: 2, text: "Hallo"),
                SubtitleCue(start: 2, end: 4.5, text: "Welt"),
            ]),
            "1\n00:00:00,000 --> 00:00:02,000\nHallo\n\n2\n00:00:02,000 --> 00:00:04,500\nWelt\n",
            "zwei Cues nummeriert + Leerzeile dazwischen"
        )
    }

    func testTimeline() throws {

        do {
            let spans = [
                SpeakerTurn(speaker: 0, start: 0, end: 10),
                SpeakerTurn(speaker: 1, start: 8, end: 14),
                SpeakerTurn(speaker: 0, start: 20, end: 21),
            ]
            let exclusive = SpeakerTimeline.exclusiveSpans(spans, minimumDuration: 1.5)
            equal(exclusive[0], [TimeSpan(start: 0, end: 8)], "Überlappung wird abgeschnitten, zu kurze Stücke fallen weg")
            equal(exclusive[1], [TimeSpan(start: 10, end: 14)], "auch der zweite Sprecher verliert den Überlappungsteil")
            equal(SpeakerTimeline.talkTime(spans), [0: 11, 1: 6], "Redezeit zählt alle eigenen Abschnitte")
        }

        do {
            let spans = [SpeakerTurn(speaker: 0, start: 0, end: 5), SpeakerTurn(speaker: 0, start: 3, end: 8)]
            equal(SpeakerTimeline.talkTime(spans), [0: 8], "überlappende Abschnitte derselben Person zählen nicht doppelt")
            equal(SpeakerTimeline.exclusiveSpans(spans, minimumDuration: 1)[0], [TimeSpan(start: 0, end: 8)],
                  "eigene Überlappung ist keine Fremdüberlappung")
        }
    }

    func testSamples() throws {

        do {
            let spans = [
                TimeSpan(start: 0, end: 3), TimeSpan(start: 10, end: 30), TimeSpan(start: 40, end: 41),
                TimeSpan(start: 300, end: 306), TimeSpan(start: 600, end: 604),
            ]
            let picks = VoiceSamplePicker.pick(from: spans, count: 3, minDuration: 2.5, maxDuration: 8)
            equal(picks.count, 3, "liefert die gewünschte Anzahl Hörproben")
            check(picks.allSatisfy { $0.duration <= 8 && $0.duration >= 2.5 }, "Hörproben sind zwischen Mindest- und Höchstlänge")
            check(picks.contains { $0.start >= 600 } && picks.contains { $0.start < 60 },
                  "Hörproben stammen aus Anfang und Ende der Aufnahme, nicht nur vom längsten Block")
            check(picks == picks.sorted { $0.start < $1.start }, "Hörproben sind chronologisch sortiert")
            equal(picks.first { $0.start >= 10 && $0.start < 30 }?.duration, 8, "lange Abschnitte werden auf die Höchstlänge gekürzt")
        }

        equal(VoiceSamplePicker.pick(from: [TimeSpan(start: 0, end: 1)], count: 3, minDuration: 2.5, maxDuration: 8), [],
              "zu kurze Abschnitte liefern keine Hörprobe")
    }

    func testMatching() throws {

        do {
            let a: [Float] = [3, 4]
            equal(VoiceVectorMath.normalized(a), [0.6, 0.8], "Vektor wird auf Länge 1 gebracht")
            check(abs(VoiceVectorMath.cosine([1, 0], [0, 1])) < 0.0001, "senkrechte Stimmen sind unähnlich")
            check(abs(VoiceVectorMath.cosine([2, 0], [5, 0]) - 1) < 0.0001, "Länge spielt für die Ähnlichkeit keine Rolle")
            let merged = VoiceVectorMath.mergedCentroid(existing: [1, 0], weight: 3, adding: [0, 1])
            check(merged[0] > merged[1] && abs(VoiceVectorMath.cosine(merged, [3, 1]) - 1) < 0.0001,
                  "neue Probe verschiebt das Profil gewichtet statt es zu ersetzen")
        }

        do {
            let chris = UUID(), daniel = UUID()
            let profiles = [VoiceProfileCandidate(id: chris, vector: [1, 0, 0]), VoiceProfileCandidate(id: daniel, vector: [0, 1, 0])]
            let speakers: [Int: [Float]] = [
                0: [0.95, 0.05, 0],      // eindeutig Chris
                1: [0.1, 0.6, 0.79],     // halbwegs Daniel
                2: [0, 0.1, 1],          // niemand
            ]
            let result = VoiceMatcher.match(speakers: speakers, profiles: profiles, thresholds: .standard)
            if case .recognized(let id, _) = result[0] { equal(id, chris, "eindeutige Stimme wird erkannt") } else { check(false, "Sprecher 0 sollte erkannt sein") }
            if case .uncertain(let id, _) = result[1] { equal(id, daniel, "mittlere Ähnlichkeit wird als Vermutung gemeldet") } else { check(false, "Sprecher 1 sollte unsicher sein") }
            equal(result[2], .unknown, "fremde Stimme ist neu")
        }

        do {
            let chris = UUID()
            let profiles = [VoiceProfileCandidate(id: chris, vector: [1, 0])]
            let speakers: [Int: [Float]] = [0: [0.99, 0.1], 1: [0.9, 0.3]]
            let result = VoiceMatcher.match(speakers: speakers, profiles: profiles, thresholds: .standard)
            if case .recognized(let id, _) = result[0] { equal(id, chris, "bester Treffer bekommt das Profil") } else { check(false, "Sprecher 0 sollte erkannt sein") }
            equal(result[1], .unknown, "ein Profil wird nie zwei Sprechern derselben Aufnahme zugeordnet")
        }

        equal(VoiceMatcher.match(speakers: [0: [1, 0]], profiles: [], thresholds: .standard), [0: .unknown],
              "ohne Profile ist jede Stimme neu")
    }

    func testAssignment() throws {

        do {
            let chris = UUID()
            equal(SpeakerAssignment(match: .recognized(profileID: chris, similarity: 0.9)),
                  .recognized(profileID: chris, similarity: 0.9), "sicherer Treffer wird übernommen")
            equal(SpeakerAssignment(match: .uncertain(profileID: chris, similarity: 0.6)),
                  .suggested(profileID: chris, similarity: 0.6), "unsicherer Treffer wird zur Vermutung")
            equal(SpeakerAssignment(match: .unknown), .unknown, "fremde Stimme bleibt unbekannt")

            check(SpeakerAssignment.unknown.needsDecision, "neue Stimme wartet auf eine Entscheidung")
            check(SpeakerAssignment.suggested(profileID: chris, similarity: 0.6).needsDecision, "Vermutung wartet auf Bestätigung")
            check(!SpeakerAssignment.recognized(profileID: chris, similarity: 0.9).needsDecision, "erkannte Stimme braucht nichts")
            check(!SpeakerAssignment.skipped.needsDecision, "übersprungene Stimme fragt nicht erneut")

            let lookup: (UUID) -> String? = { $0 == chris ? "Chris" : nil }
            equal(SpeakerAssignment.recognized(profileID: chris, similarity: 0.9).displayName(placeholder: "Sprecher A", profileName: lookup),
                  "Chris", "erkannte Stimme trägt den Profilnamen")
            equal(SpeakerAssignment.confirmed(profileID: chris).displayName(placeholder: "Sprecher A", profileName: lookup),
                  "Chris", "bestätigte Stimme trägt den Profilnamen")
            equal(SpeakerAssignment.suggested(profileID: chris, similarity: 0.6).displayName(placeholder: "Sprecher B", profileName: lookup),
                  "Sprecher B", "eine bloße Vermutung landet nicht im Transkript")
            equal(SpeakerAssignment.named("Gast").displayName(placeholder: "Sprecher C", profileName: lookup),
                  "Gast", "nur hier benannte Stimme trägt den Namen")
            equal(SpeakerAssignment.confirmed(profileID: UUID()).displayName(placeholder: "Sprecher A", profileName: lookup),
                  "Sprecher A", "gelöschtes Profil fällt auf den Platzhalter zurück")
        }
    }

    func testMerging() throws {

        do {
            let canonical = SpeakerClusterMerger.canonicalSpeakers(
                voiceprints: [0: [1, 0], 1: [0.95, 0.31]],
                talkTime: [0: 39, 1: 10],
                threshold: 0.7
            )
            equal(canonical, [0: 0, 1: 0], "zwei Cluster derselben Stimme werden eine Person (die mit mehr Redezeit)")
        }

        do {
            let canonical = SpeakerClusterMerger.canonicalSpeakers(
                voiceprints: [0: [1, 0], 1: [0, 1]],
                talkTime: [0: 10, 1: 50],
                threshold: 0.7
            )
            equal(canonical, [0: 0, 1: 1], "verschiedene Stimmen bleiben getrennt")
        }

        do {
            // A~B und B~C ähnlich, A und C aber nicht: keine Kette über B.
            let a: [Float] = [1, 0, 0]
            let b: [Float] = VoiceVectorMath.normalized([1, 1, 0])
            let c: [Float] = [0, 1, 0]
            let canonical = SpeakerClusterMerger.canonicalSpeakers(
                voiceprints: [0: a, 1: b, 2: c],
                talkTime: [0: 30, 1: 20, 2: 10],
                threshold: 0.7
            )
            check(canonical[0] != canonical[2], "zwei verschiedene Stimmen verschmelzen nicht über ein Mittelglied")
        }

        equal(SpeakerClusterMerger.canonicalSpeakers(voiceprints: [0: [1, 0]], talkTime: [0: 30, 1: 9], threshold: 0.7),
              [0: 0, 1: 1], "Sprecher ohne Fingerabdruck bleiben unverändert")
    }

    func testTalkShare() throws {

        do {
            let shares = TalkShareCalculator.shares([(name: "Chris", seconds: 13), (name: "Daniel", seconds: 39)], maxColored: 4)
            equal(shares.map(\.name), ["Daniel", "Chris"], "Anteile sind nach Redezeit absteigend sortiert")
            equal(shares.map(\.percent), [75, 25], "Prozent je Person")
            equal(shares.map(\.colorSlot), [1, 0], "Farbe folgt der Person (Reihenfolge des ersten Wortbeitrags), nicht dem Rang")
        }

        do {
            let shares = TalkShareCalculator.shares([(name: "Chris", seconds: 30), (name: "Daniel", seconds: 50), (name: "Chris", seconds: 20)], maxColored: 4)
            equal(shares.map(\.name), ["Chris", "Daniel"], "zwei Cluster derselben Person zählen zusammen")
            equal(shares.first?.seconds, 50, "Redezeit wird addiert")
        }

        do {
            let shares = TalkShareCalculator.shares([(name: "A", seconds: 1), (name: "B", seconds: 1), (name: "C", seconds: 1)], maxColored: 4)
            equal(shares.map(\.percent).reduce(0, +), 100, "Prozente ergeben zusammen immer 100")
        }

        do {
            let entries = (1...6).map { (name: "P\($0)", seconds: Double(70 - $0 * 10)) }
            let shares = TalkShareCalculator.shares(entries, maxColored: 4)
            equal(shares.count, 5, "mehr Personen als Farben: der Rest wird zusammengefasst")
            equal(shares.last?.name, "Weitere (2)", "Sammelsegment nennt die Anzahl")
            equal(shares.last?.colorSlot, nil, "Sammelsegment ist neutral, keine Personenfarbe")
        }

        do {
            let entries = (1...5).map { (name: "P\($0)", seconds: Double(60 - $0 * 10)) }
            let shares = TalkShareCalculator.shares(entries, maxColored: 4)
            equal(shares.last?.name, "P5", "eine einzelne übrige Person behält ihren Namen")
            equal(shares.last?.colorSlot, nil, "ohne freie Farbe bleibt sie neutral")
        }

        equal(TalkShareCalculator.shares([(name: "A", seconds: 0)], maxColored: 4), [], "ohne Redezeit kein Diagramm")
    }

    func testWebhookSources() throws {
        // Der Nutzer entscheidet pro Funktion, was an den Webhook (z. B. n8n) geht.
        // Standard: aus. Nach dem Einschalten zunächst nur Sprachnachrichten — Diktate
        // landen sonst bei jedem Satz in der Wissensdatenbank.

        equal(WebhookSource(workflow: .tapTalk), .dictation, "Diktat online zählt als Diktat")
        equal(WebhookSource(workflow: .localTapTalk), .dictation, "Diktat lokal zählt als Diktat")
        equal(WebhookSource(workflow: .textImprover), .rewrite, "Blitztext+ zählt als Umformung")
        equal(WebhookSource(workflow: .dampfAblassen), .rewrite, "$%&! zählt als Umformung")
        equal(WebhookSource(workflow: .emojiText), .rewrite, "Emoji zählt als Umformung")

        do {
            let settings = WebhookSettings.default
            check(!settings.isEnabled, "Webhook ist ab Werk aus")
            equal(settings.sources, [.voiceMessage], "ab Werk nur Sprachnachrichten vorgewählt")
            check(!settings.sendsAutomatically(.voiceMessage), "ausgeschaltet wird nichts gesendet")

            var on = settings
            on.isEnabled = true
            check(on.sendsAutomatically(.voiceMessage), "eingeschaltet gehen Sprachnachrichten raus")
            check(!on.sendsAutomatically(.dictation), "Diktate nur, wenn ausdrücklich gewählt")
            check(!on.sendsAutomatically(.rewrite), "Umformungen nur, wenn ausdrücklich gewählt")

            on.sources = [.dictation]
            check(!on.sendsAutomatically(.voiceMessage), "abgewählte Sprachnachrichten bleiben auf dem Mac")
            check(on.sendsAutomatically(.dictation), "gewählte Diktate gehen raus")
        }

        do {
            let custom = WebhookSettings(isEnabled: true, sources: [.voiceMessage, .rewrite])
            let data = try! JSONEncoder().encode(custom)
            equal(try! JSONDecoder().decode(WebhookSettings.self, from: data), custom, "Webhook-Einstellungen Roundtrip")

            // Neuere Version kennt eine Quelle, die diese noch nicht kennt → überspringen statt crashen.
            let future = Data(#"{"isEnabled":true,"sources":["voiceMessage","zeitreise"]}"#.utf8)
            let decoded = try! JSONDecoder().decode(WebhookSettings.self, from: future)
            equal(decoded.sources, [.voiceMessage], "unbekannte Quelle wird übersprungen")
            check(decoded.isEnabled, "Schalter bleibt erhalten")

            let empty = try! JSONDecoder().decode(WebhookSettings.self, from: Data("{}".utf8))
            equal(empty, .default, "leere Einstellungen fallen auf den Standard zurück")
        }
    }

    func testWebhookAddress() throws {
        // Transkripte sind vertraulich: unverschlüsselt (http) nur an den eigenen Mac.

        equal(WebhookEndpoint.validate("https://n8n.example.de/webhook/abc"),
              .success(URL(string: "https://n8n.example.de/webhook/abc")!), "https wird angenommen")
        equal(WebhookEndpoint.validate("  https://n8n.example.de/webhook/abc \n"),
              .success(URL(string: "https://n8n.example.de/webhook/abc")!), "Leerzeichen beim Einfügen werden entfernt")
        equal(WebhookEndpoint.validate("http://localhost:5678/webhook/abc"),
              .success(URL(string: "http://localhost:5678/webhook/abc")!), "http an localhost ist erlaubt")
        equal(WebhookEndpoint.validate("http://127.0.0.1:5678/webhook/abc"),
              .success(URL(string: "http://127.0.0.1:5678/webhook/abc")!), "http an 127.0.0.1 ist erlaubt")
        equal(WebhookEndpoint.validate("http://n8n.example.de/webhook/abc"), .failure(.insecure),
              "http über das Netz wird abgelehnt")
        equal(WebhookEndpoint.validate(""), .failure(.empty), "leere URL")
        equal(WebhookEndpoint.validate("n8n.example.de/webhook"), .failure(.malformed), "ohne Schema ungültig")
        equal(WebhookEndpoint.validate("ftp://n8n.example.de/x"), .failure(.malformed), "fremdes Schema ungültig")
        equal(WebhookEndpoint.validate("https://"), .failure(.malformed), "ohne Host ungültig")

        check(WebhookEndpoint.isN8nTestURL(URL(string: "https://n8n.example.de/webhook-test/abc")!),
              "n8n-Test-URL wird erkannt")
        check(!WebhookEndpoint.isN8nTestURL(URL(string: "https://n8n.example.de/webhook/abc")!),
              "Produktions-URL ist keine Test-URL")
    }

    func testWebhookResponse() throws {

        check(WebhookResponse.problem(forStatus: 200) == nil, "200 ist Erfolg")
        check(WebhookResponse.problem(forStatus: 204) == nil, "204 ist Erfolg")
        check(WebhookResponse.problem(forStatus: 404)?.contains("aktiv") == true,
              "404 erklärt, dass der Workflow vermutlich nicht aktiv ist")
        check(WebhookResponse.problem(forStatus: 403)?.contains("Token") == true, "403 verweist auf das Token")
        check(WebhookResponse.problem(forStatus: 401)?.contains("Token") == true, "401 verweist auf das Token")
        check(WebhookResponse.problem(forStatus: 500)?.contains("500") == true, "Serverfehler nennt den Status")
    }

    func testWebhookPayload() throws {

        do {
            let created = Date(timeIntervalSince1970: 1_792_000_000)
            let recorded = Date(timeIntervalSince1970: 1_791_990_000)
            let payload = WebhookPayload(
                id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
                source: .voiceMessage,
                workflow: nil,
                createdAt: created,
                text: "Hallo Welt",
                language: "de",
                transcription: .local,
                fileName: "Aufnahme 232.m4a",
                recordedAt: recorded,
                durationSeconds: 12.5,
                segments: [SubtitleCue(start: 0, end: 1.5, text: "Hallo"), SubtitleCue(start: 1.5, end: 3, text: "Welt")],
                appVersion: "1.8.0",
                isTest: false
            )
            let json = try! JSONSerialization.jsonObject(with: payload.encodedJSON()) as! [String: Any]
            equal(json["schema"] as? String, "blitztext.transcript.v1", "Schema-Version steht drin")
            equal(json["id"] as? String, "11111111-2222-3333-4444-555555555555", "ID für Dubletten-Erkennung")
            equal(json["source"] as? String, "voiceMessage", "Quelle maschinenlesbar")
            equal(json["sourceLabel"] as? String, "Sprachnachricht", "Quelle lesbar")
            equal(json["text"] as? String, "Hallo Welt", "Transkript")
            equal(json["language"] as? String, "de", "Sprache")
            equal(json["transcription"] as? String, "local", "Transkriptionsweg")
            equal(json["fileName"] as? String, "Aufnahme 232.m4a", "Dateiname")
            equal(json["createdAt"] as? String, "2026-10-14T17:46:40Z", "Zeitpunkt ISO 8601 in UTC")
            equal(json["recordedAt"] as? String, "2026-10-14T15:00:00Z", "Aufnahmezeit ISO 8601")
            equal(json["durationSeconds"] as? Double, 12.5, "Dauer")
            equal(json["isTest"] as? Bool, false, "kein Testlauf")
            equal((json["app"] as? [String: String])?["version"], "1.8.0", "App-Version")
            let segments = json["segments"] as? [[String: Any]]
            equal(segments?.count, 2, "Segmente mit Zeitstempeln")
            equal(segments?.first?["text"] as? String, "Hallo", "Segmenttext")
            equal(segments?.last?["start"] as? Double, 1.5, "Segmentbeginn")
            check(json["workflow"] == nil, "fehlende Felder werden weggelassen statt leer gesendet")
        }

        do {
            let payload = WebhookPayload(
                id: UUID(), source: .dictation, workflow: .localTapTalk, createdAt: Date(),
                text: "kurz", language: "de", transcription: .local, fileName: nil, recordedAt: nil,
                durationSeconds: nil, segments: [], appVersion: "1.8.0", isTest: false
            )
            let json = try! JSONSerialization.jsonObject(with: payload.encodedJSON()) as! [String: Any]
            equal(json["workflow"] as? String, "localTranscription", "auslösender Workflow bei Diktaten")
            equal(json["sourceLabel"] as? String, "Diktat", "Diktat lesbar")
            check(json["segments"] == nil, "leere Segmentliste wird weggelassen")
            check(json["fileName"] == nil, "ohne Datei kein Dateiname")
        }

        check(WebhookPayload.test(appVersion: "1.8.0").isTest, "Testnachricht ist als Test markiert")
    }

    func testRematch() throws {

        do {
            let daniel = UUID(), chris = UUID()
            let profiles = [VoiceProfileCandidate(id: daniel, vector: [1, 0, 0]), VoiceProfileCandidate(id: chris, vector: [0, 1, 0])]
            let vectors: [Int: [Float]] = [0: [0.98, 0.05, 0], 1: [0, 0.97, 0.1], 2: [0, 0, 1]]

            // Daniel wurde erst in einer früheren Aufnahme des Stapels benannt.
            let refreshed = SpeakerRematch.refreshed(
                assignments: [0: .unknown, 1: .confirmed(profileID: chris), 2: .unknown],
                vectors: vectors,
                profiles: profiles
            )
            if case .recognized(let id, _) = refreshed[0] { equal(id, daniel, "in Aufnahme 1 benannte Stimme wird in Aufnahme 2 erkannt") } else { check(false, "Sprecher 0 sollte nach dem Neuabgleich erkannt sein") }
            equal(refreshed[1], .confirmed(profileID: chris), "entschiedene Stimme bleibt unangetastet")
            equal(refreshed[2], .unknown, "fremde Stimme bleibt offen")

            let skipped = SpeakerRematch.refreshed(
                assignments: [0: .skipped, 1: .named("Gast")],
                vectors: vectors,
                profiles: profiles
            )
            equal(skipped[0], .skipped, "übersprungene Stimme wird nicht neu zugeordnet")
            equal(skipped[1], .named("Gast"), "nur hier benannte Stimme bleibt benannt")

            // Chris ist schon vergeben: die zweite, ähnliche Stimme bekommt das Profil nicht.
            let taken = SpeakerRematch.refreshed(
                assignments: [0: .recognized(profileID: chris, similarity: 0.9), 1: .unknown],
                vectors: [0: [0, 1, 0], 1: [0, 0.95, 0.2]],
                profiles: profiles
            )
            equal(taken[1], .unknown, "ein schon vergebenes Profil wird keiner zweiten Stimme derselben Aufnahme zugeordnet")

            equal(SpeakerRematch.refreshed(assignments: [0: .unknown], vectors: [:], profiles: profiles), [0: .unknown],
                  "ohne Fingerabdruck bleibt die Stimme offen")
        }
    }

    // MARK: - Verbindung zum Original

    func testQuoteTakesWordsWhoseMiddleLiesInTheSample() {
        let words = [
            TimedWord(text: "Vorher", start: 0, end: 2), TimedWord(text: "ich", start: 9.5, end: 11),
            TimedWord(text: "habe", start: 11, end: 13), TimedWord(text: "Danach", start: 17, end: 19),
        ]
        XCTAssertEqual(TranscriptQuote.text(in: TimeSpan(start: 10, end: 16), from: words, maxLength: 200), "ich habe")
        XCTAssertEqual(TranscriptQuote.text(in: TimeSpan(start: 10, end: 16), from: words, maxLength: 5), "ich …")
        XCTAssertEqual(TranscriptQuote.text(in: TimeSpan(start: 30, end: 40), from: words, maxLength: 200), "")
    }

    func testMergedVoicesAreRenumberedByFirstTurn() {
        let turns = [
            SpeakerTurn(speaker: 1, start: 0, end: 5), SpeakerTurn(speaker: 2, start: 5.2, end: 8),
            SpeakerTurn(speaker: 3, start: 9, end: 12),
        ]
        // 1 gehört zur Stimme 2: ein durchgehender Beitrag, danach die andere Person.
        let result = SpeakerUnifier.unified(turns, canonical: [1: 2, 2: 2, 3: 3])
        XCTAssertEqual(result.turns, [SpeakerTurn(speaker: 1, start: 0, end: 8), SpeakerTurn(speaker: 2, start: 9, end: 12)])
        XCTAssertEqual(result.numbers, [2: 1, 3: 2])
    }

    func testDistinctVoicesStayAsTheyAre() {
        let turns = [SpeakerTurn(speaker: 1, start: 0, end: 5), SpeakerTurn(speaker: 2, start: 5.2, end: 8)]
        XCTAssertEqual(SpeakerUnifier.unified(turns, canonical: [1: 1, 2: 2]).turns, turns)
    }

    func testSpeechWindowMapsBackToTheRecording() {
        let spans = [TimeSpan(start: 10, end: 20), TimeSpan(start: 100, end: 130)]
        XCTAssertEqual(SpeechWindow.ranges(in: spans, from: 5, to: 15), [TimeSpan(start: 15, end: 20), TimeSpan(start: 100, end: 105)])
        XCTAssertEqual(SpeechWindow.ranges(in: spans, from: 40, to: 50), [])
    }

    func testSubtitlesBreakAtSentencesPausesAndLength() {
        let words = [
            TimedWord(text: "Das", start: 0, end: 0.3), TimedWord(text: "ist", start: 0.3, end: 0.6),
            TimedWord(text: "gut.", start: 0.6, end: 1), TimedWord(text: "Weiter", start: 1.1, end: 1.5),
            TimedWord(text: "später", start: 4, end: 4.5),
        ]
        XCTAssertEqual(SubtitleCueBuilder.cues(from: words).map(\.text), ["Das ist gut.", "Weiter", "später"])
        let long = (0..<60).map { TimedWord(text: "Wortfolge", start: Double($0) * 0.1, end: Double($0) * 0.1 + 0.1) }
        XCTAssertTrue(SubtitleCueBuilder.cues(from: long).allSatisfy { $0.text.count <= SubtitleCueBuilder.maxCharacters })
        XCTAssertEqual(SubtitleCueBuilder.cues(from: []), [])
    }

    func testShortcutsWithoutFnNeedANotice() {
        func needs(_ bindings: String) -> Bool {
            LegacyShortcuts.needsNotice(settingsJSON: Data(#"{"app":{"hotkeyBindings":\#(bindings)}}"#.utf8))
        }
        XCTAssertTrue(needs(#"{"transcription":["control","option"],"textImprover":["control","shift"]}"#))
        XCTAssertTrue(needs(#"["transcription",["control","option"]]"#))
        XCTAssertFalse(needs(#"{"transcription":["function","shift"],"textImprover":["control","function"]}"#))
        XCTAssertFalse(needs("{}"))
        XCTAssertFalse(LegacyShortcuts.needsNotice(settingsJSON: Data(#"{"app":{}}"#.utf8)))
        XCTAssertFalse(LegacyShortcuts.needsNotice(settingsJSON: Data("kaputt".utf8)))
    }

    /// n8n-Workflows filtern auf die Namen aus Fork 1.x.
    func testWebhookKeepsTheWorkflowNamesOfTheFork() throws {
        func workflow(_ type: WorkflowType) throws -> String? {
            let payload = WebhookPayload(
                source: WebhookSource(workflow: type), workflow: type, text: "x", language: "de", transcription: .local,
                fileName: nil, recordedAt: nil, durationSeconds: nil, segments: [], appVersion: "2"
            )
            return (try JSONSerialization.jsonObject(with: payload.encodedJSON()) as? [String: Any])?["workflow"] as? String
        }
        XCTAssertEqual(try workflow(.tapTalk), "transcription")
        XCTAssertEqual(try workflow(.localTapTalk), "localTranscription")
        XCTAssertEqual(try workflow(.textImprover), "textImprover")
    }
}
