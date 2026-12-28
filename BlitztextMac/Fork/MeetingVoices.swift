import Foundation
import Observation

/// Verbindet die Meetings des Originals mit den Stimmprofilen des Forks: Nach der Trennung
/// der Stimmen bekommt jede einen Fingerabdruck, bekannte Personen bekommen ihren Namen,
/// neue lassen sich mit Hörprobe benennen.
///
/// Das Original löscht die Aufnahme nach der Auswertung. Damit eine Stimme danach noch
/// benannt werden kann, bleiben ihr Fingerabdruck und bis zu drei kurze Hörproben liegen,
/// bis sie benannt oder übersprungen ist, das Meeting gelöscht wird oder 30 Tage um sind
/// (so lange behält das Original auch eine Aufnahme ohne Auswertung).
@Observable
@MainActor
final class MeetingVoices {
    static let shared = MeetingVoices()

    struct Sample: Codable, Equatable, Identifiable {
        let file: String
        let start: Double
        let quote: String
        var id: String { file }
    }

    struct Voice: Codable, Equatable, Identifiable {
        let speaker: Int
        let vector: [Float]?
        let samples: [Sample]
        /// Automatisch erkannt: das Profil und die Ähnlichkeit. Nil bei offenen Stimmen.
        var profileID: UUID?
        var similarity: Float?
        var id: Int { speaker }
    }

    /// Wer weniger spricht, ist meist ein Fehlcluster (Räuspern, Hintergrund).
    static let minimumTalkTime: Double = 8
    static let minimumVoiceprintSpeech: Double = 4
    private static let keepFor: TimeInterval = 30 * 24 * 3600

    private var voices: [UUID: [Voice]] = [:]
    private(set) var downloadProgress: Double?
    private(set) var downloadError: String?
    private(set) var isModelInstalled = VoiceEmbedder.isModelInstalled
    @ObservationIgnored let store: VoiceProfileStore

    init(store: VoiceProfileStore = .shared) {
        self.store = store
        removeExpired()
        // Alle auf einmal: Listen zeigen, wo noch Namen fehlen, ohne jedes Mal die Platte zu lesen.
        for folder in Self.pendingFolders() {
            if let id = UUID(uuidString: folder.lastPathComponent) { voices[id] = Self.load(id) }
        }
    }

    var isActive: Bool { ForkSettings.shared.recognizesVoices && isModelInstalled }

    // MARK: - Auswertung (aus `MeetingController.process`)

    /// Führt doppelt getrennte Stimmen zusammen und merkt sich je Person Fingerabdruck und
    /// Hörproben. Fehler hier dürfen kein Meeting kosten: dann bleiben die Stimmen, wie sie sind.
    func unified(_ turns: [SpeakerTurn], words: [TimedWord], audioURL: URL, meetingID: UUID) async -> [SpeakerTurn] {
        discard(meetingID)
        guard isActive, !turns.isEmpty else { return turns }
        do {
            let talkTime = SpeakerTimeline.talkTime(turns)
            let exclusive = SpeakerTimeline.exclusiveSpans(turns, minimumDuration: 1)
            var prints: [Int: [Float]] = [:]
            for (speaker, seconds) in talkTime where seconds >= Self.minimumTalkTime {
                prints[speaker] = try await VoiceEmbedder.shared.voiceprint(
                    audioURL: audioURL, spans: exclusive[speaker] ?? [], minimumSpeech: Self.minimumVoiceprintSpeech
                )
            }
            let canonical = SpeakerClusterMerger.canonicalSpeakers(
                voiceprints: prints, talkTime: talkTime, threshold: VoiceMatchThresholds.standard.recognized
            )
            let result = SpeakerUnifier.unified(turns, canonical: canonical).turns
            try await remember(result, words: words, audioURL: audioURL, meetingID: meetingID)
            await VoiceEmbedder.shared.unload()
            return result
        } catch {
            await VoiceEmbedder.shared.unload()
            discard(meetingID)
            NSLog("Blitztext: Stimmprofile übersprungen: \(error.localizedDescription)")
            return turns
        }
    }

    private func remember(_ turns: [SpeakerTurn], words: [TimedWord], audioURL: URL, meetingID: UUID) async throws {
        let talkTime = SpeakerTimeline.talkTime(turns)
        let exclusive = SpeakerTimeline.exclusiveSpans(turns, minimumDuration: 1)
        let folder = Self.folder(for: meetingID)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Wie die Aufnahme selbst: unverschlüsselt, gehört nicht ins Backup.
        MeetingStore.excludeFromBackup(folder)

        var found: [Voice] = []
        for speaker in talkTime.keys.sorted() where talkTime[speaker] ?? 0 >= Self.minimumTalkTime {
            let spans = exclusive[speaker] ?? []
            let vector = try await VoiceEmbedder.shared.voiceprint(
                audioURL: audioURL, spans: spans, minimumSpeech: Self.minimumVoiceprintSpeech
            )
            let candidates = VoiceSamplePicker.pick(from: spans, count: 6, minDuration: 2.5, maxDuration: 8)
                .map { (span: $0, quote: TranscriptQuote.text(in: $0, from: words, maxLength: 140)) }
            let chosen = (candidates.filter { !$0.quote.isEmpty } + candidates.filter { $0.quote.isEmpty })
                .prefix(3)
                .sorted { $0.span.start < $1.span.start }
            var samples: [Sample] = []
            for (index, candidate) in chosen.enumerated() {
                let name = "\(speaker)-\(index).wav"
                try VoiceClip.write(from: audioURL, span: candidate.span, to: folder.appendingPathComponent(name))
                samples.append(Sample(file: name, start: candidate.span.start, quote: candidate.quote))
            }
            found.append(Voice(speaker: speaker, vector: vector, samples: samples))
        }

        let vectors = found.reduce(into: [Int: [Float]]()) { $0[$1.speaker] = $1.vector }
        let matches = VoiceMatcher.match(speakers: vectors, profiles: store.matchingCandidates, thresholds: .standard)
        for index in found.indices {
            if case let .recognized(profileID, similarity)? = matches[found[index].speaker] {
                found[index].profileID = profileID
                found[index].similarity = similarity
            }
        }
        set(found, for: meetingID)
    }

    /// Schreibt die Namen erkannter Stimmen ins Meeting, vor der Zusammenfassung. Namen, die
    /// der Nutzer vergeben oder während der Aufnahme markiert hat, gehen vor.
    func applyNames(to record: inout MeetingRecord) {
        let speaking = Set(record.turns.map(\.speaker))
        for voice in voices(for: record.id) where speaking.contains(voice.speaker) {
            guard let id = voice.profileID, let name = store.profile(id)?.name else { continue }
            let existing = record.speakerNames[voice.speaker]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if existing.isEmpty { record.speakerNames[voice.speaker] = name }
        }
    }

    // MARK: - Nachträglich benennen

    func voices(for meetingID: UUID) -> [Voice] {
        voices[meetingID] ?? []
    }

    /// Wie viele Stimmen noch keinen Namen haben. Nur, was `MeetingVoicesSection` auch zeigt.
    func openCount(for meetingID: UUID) -> Int {
        guard ForkSettings.shared.recognizesVoices, isModelInstalled else { return 0 }
        return voices(for: meetingID).filter { $0.profileID.flatMap(store.profile) == nil }.count
    }

    /// Für die Liste „Meetings“: „ · 2 Stimmen ohne Namen“.
    func openHint(for meetingID: UUID) -> String {
        let open = openCount(for: meetingID)
        return open == 0 ? "" : " \u{00B7} " + FileReview.voices(open)
    }

    /// Klingt ähnlich, aber nicht sicher genug für einen Namen im Protokoll. Auch ein
    /// inzwischen in einem anderen Meeting gelerntes Profil zählt.
    func suggestion(for voice: Voice, in meetingID: UUID) -> (profile: VoiceProfile, similarity: Float)? {
        guard let vector = voice.vector else { return nil }
        let taken = Set(voices(for: meetingID).compactMap(\.profileID))
        let match = VoiceMatcher.match(
            speakers: [voice.speaker: vector],
            profiles: store.matchingCandidates.filter { !taken.contains($0.id) },
            thresholds: .standard
        )[voice.speaker]
        switch match {
        case let .recognized(id, similarity)?, let .uncertain(id, similarity)?:
            return store.profile(id).map { ($0, similarity) }
        case .unknown?, nil:
            return nil
        }
    }

    /// Lernt die Stimme unter diesem Namen: ein vorhandenes Profil wird genauer, sonst
    /// entsteht ein neues. Gibt den Namen zurück, der ins Meeting gehört.
    func learn(_ voice: Voice, as rawName: String, in meetingID: UUID) -> String {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return name }
        let clip = voice.samples.first.map { sampleURL($0, in: meetingID) }
        var shown = name
        if let vector = voice.vector {
            if let profile = store.profile(named: name) {
                store.learn(profile.id, vector: vector, sampleClip: clip)
                shown = profile.name
            } else {
                store.create(name: name, vector: vector, sampleClip: clip)
            }
        }
        remove(voice, from: meetingID)
        return shown
    }

    func skip(_ voice: Voice, in meetingID: UUID) {
        remove(voice, from: meetingID)
    }

    /// „Stimmt nicht“: Die Stimme ist wieder offen.
    func reject(_ voice: Voice, in meetingID: UUID) {
        set(voices(for: meetingID).map { item in
            guard item.speaker == voice.speaker else { return item }
            return Voice(speaker: item.speaker, vector: item.vector, samples: item.samples)
        }, for: meetingID)
    }

    func sampleURL(_ sample: Sample, in meetingID: UUID) -> URL {
        Self.folder(for: meetingID).appendingPathComponent(sample.file)
    }

    func discard(_ meetingID: UUID) {
        voices[meetingID] = []
        try? FileManager.default.removeItem(at: Self.folder(for: meetingID))
    }

    // MARK: - Modell

    func downloadModel() {
        guard downloadProgress == nil else { return }
        downloadProgress = 0
        downloadError = nil
        Task {
            do {
                try await VoiceEmbedder.shared.download { fraction in
                    Task { @MainActor in
                        if self.downloadProgress != nil { self.downloadProgress = fraction }
                    }
                }
            } catch {
                downloadError = error.localizedDescription
            }
            isModelInstalled = VoiceEmbedder.isModelInstalled
            downloadProgress = nil
        }
    }

    #if DEBUG
    /// Beispieldaten für `ForkSnapshots`, ohne Dateien.
    func preview(_ list: [Voice], for meetingID: UUID) {
        voices[meetingID] = list
        isModelInstalled = true
    }
    #endif

    // MARK: - Ablage

    private static func folder(for meetingID: UUID) -> URL {
        VoicePaths.pendingDirectoryURL.appendingPathComponent(meetingID.uuidString, isDirectory: true)
    }

    private static func load(_ meetingID: UUID) -> [Voice] {
        guard let data = try? Data(contentsOf: folder(for: meetingID).appendingPathComponent("voices.json")) else { return [] }
        return (try? JSONDecoder().decode([Voice].self, from: data)) ?? []
    }

    private func remove(_ voice: Voice, from meetingID: UUID) {
        for sample in voice.samples { try? FileManager.default.removeItem(at: sampleURL(sample, in: meetingID)) }
        set(voices(for: meetingID).filter { $0.speaker != voice.speaker }, for: meetingID)
    }

    private func set(_ list: [Voice], for meetingID: UUID) {
        guard !list.isEmpty else { return discard(meetingID) }
        voices[meetingID] = list
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: Self.folder(for: meetingID).appendingPathComponent("voices.json"), options: .atomic)
        }
    }

    private static func pendingFolders() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: VoicePaths.pendingDirectoryURL, includingPropertiesForKeys: [.creationDateKey]
        )) ?? []
    }

    private func removeExpired() {
        for folder in Self.pendingFolders() {
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            if Date().timeIntervalSince(created) > Self.keepFor { try? FileManager.default.removeItem(at: folder) }
        }
    }
}
