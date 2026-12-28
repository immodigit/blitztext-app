#if DEBUG
import Foundation

/// `-BlitztextFileCheck /a.m4a:/b.mp4` schickt Dateien durch denselben Weg wie der Finder und
/// druckt Schritte, Prozente und Ergebnis. Mit `-BlitztextVoicesDir` bleiben die echten
/// Stimmprofile unberührt; Verlauf, Zwischenablage und Einstellungen fasst der Lauf nicht an.
///
/// Mit `-BlitztextFileJobsDir` liegen die Aufträge (unverschlüsselt) in diesem Ordner. Ein
/// zweiter Lauf mit `-BlitztextFileCheck neustart` geht sie durch und benennt jede offene Stimme.
@MainActor
enum ForkFileCheck {
    static var files: [URL]? {
        UserDefaults.standard.string(forKey: "BlitztextFileCheck")?.split(separator: ":").map { URL(fileURLWithPath: String($0)) }
    }

    private static var folder: URL? {
        UserDefaults.standard.string(forKey: "BlitztextFileJobsDir").map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static var jobFiles: SealedStoreFiles? {
        folder.map {
            SealedStoreFiles(
                mainURL: $0.appendingPathComponent("files.json"), pendingURL: $0.appendingPathComponent("files-pending.json"),
                seal: { $0 }, sealPending: { $0 }, open: { $0 }, keyIsUnavailable: { false }, migrateLegacy: { _ in }
            )
        }
    }

    /// Die Meetings eines Prüflaufs liegen nur im Speicher, hier wandern sie in den nächsten.
    private static var meetingsFile: URL? { folder?.appendingPathComponent("meetings.json") }

    private static func afterRestart(_ appState: AppState) async {
        let stored = meetingsFile.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([MeetingRecord].self, from: $0) }
        stored?.reversed().forEach { appState.meeting.store.upsert($0) }
        let queue = AudioFileQueue.shared
        print("Unterbrochen: \(queue.interrupted.map(\.name))")
        if !queue.interrupted.isEmpty {
            // Das angefangene Meeting; in der App liest es `MeetingStore` von der Platte.
            for job in queue.interrupted {
                guard let id = job.meetingID else { continue }
                let record = MeetingRecord(id: id, createdAt: Date(), title: MeetingRecord.title(forFile: job.url), duration: 0, status: .pending)
                print("Aufnahme von \(job.name) liegt noch da: \(FileManager.default.fileExists(atPath: record.audioURL.path))")
                appState.meeting.store.upsert(record)
            }
            queue.resume(appState)
            await queue.waitUntilDone()
            print("Nachgeholt, unterbrochen: \(queue.interrupted.map(\.name)), Meetings: \(appState.meeting.store.meetings.map(\.title))")
            queue.endReview()
        }
        queue.reviewOpen(appState)
        var number = 0
        while let job = queue.shown {
            let steps = queue.steps(appState)
            print("\(FileReview.position(of: job.id, in: steps) ?? "?"): \(job.name), \(FileReview.voices(queue.jobs.openVoices(of: job))), \(describe(appState))")
            if let id = job.voicesID, let record = appState.meeting.store.meeting(id: id) ?? job.singleVoice {
                for voice in MeetingVoices.shared.voices(for: id) where voice.profileID == nil {
                    number += 1
                    let known = MeetingVoices.shared.suggestion(for: voice, in: id)?.profile.name
                    let playable = voice.samples.allSatisfy { FileManager.default.fileExists(atPath: MeetingVoices.shared.sampleURL($0, in: id).path) }
                    let name = MeetingVoices.shared.learn(voice, as: known ?? "Name \(number)", in: id)
                    appState.meeting.rename(speaker: voice.speaker, to: name, in: id)
                    print("  \(record.name(for: voice.speaker)) heißt jetzt \(name)\(known == nil ? "" : " (Vorschlag)"), Hörproben da: \(playable)")
                }
            }
            queue.seen(job.id)
            guard let next = FileReview.next(after: job.id, in: steps) else { break }
            queue.show(next, appState)
        }
        print("Danach offen: \(queue.openReview(appState).map(\.name))")
    }

    static func run(_ files: [URL], appState: AppState) async {
        appState.isPopoverShown = true
        if files.first?.lastPathComponent == "neustart" { return await afterRestart(appState) }
        appState.appSettings.summarizesMeetings = UserDefaults.standard.bool(forKey: "BlitztextMeetingSummary")
        let started = Date()
        func log(_ text: String) { print(String(format: "[%5.1f s] ", Date().timeIntervalSince(started)) + text) }

        var percents: [String] = []
        FileProgress.shared.onChange = { percents.append($0 ?? "aus") }
        AudioFileQueue.shared.add(files, writesFiles: true, appState: appState)
        var last = ""
        var lastFile: URL?
        while AudioFileQueue.shared.isRunning {
            if let url = AudioFileQueue.shared.current?.url, url != lastFile {
                lastFile = url
                log("== \(url.lastPathComponent)")
            }
            let step = describe(appState)
            if step != last {
                log(step)
                last = step
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        await AudioFileQueue.shared.waitUntilDone()
        log("Ende: \(describe(appState))")
        print("Menüleiste: \(percents.joined(separator: " "))")
        print("Meetings: \(appState.meeting.store.meetings.map { "\($0.title) (\($0.speakers.count) Personen, \($0.status))" })")
        if case .done = appState.audioFile.phase { print("Audiodatei-Seite:\n\(appState.audioFile.text)") }

        let queue = AudioFileQueue.shared
        print("Durchgehen: \(queue.steps(appState).compactMap(queue.jobs.job).map { "\($0.name): \(FileReview.voices(queue.jobs.openVoices(of: $0)))" })")
        print("Gezeigt: \(queue.shown?.name ?? "-")")
        if let meetingsFile {
            try? JSONEncoder().encode(appState.meeting.store.meetings).write(to: meetingsFile)
            return
        }

        // Eine Stimme benennen: Der Name muss auch in der .txt stehen.
        if let record = appState.meeting.store.meetings.first, let speaker = record.speakers.first {
            appState.meeting.rename(speaker: speaker, to: "Testname", in: record.id)
            print("Umbenannt: Person \(speaker) in \(record.title)")
        }
    }

    private static func describe(_ appState: AppState) -> String {
        let meeting: String = switch appState.meeting.phase {
        case .processing(let step): step
        case .showing: "Ergebnis"
        case .failed(let message, _): "Fehler: \(message)"
        default: "-"
        }
        let file: String = switch appState.audioFile.phase {
        case .working(let step): step
        case .done: "fertig"
        case .failed(let message): "Fehler: \(message)"
        default: "-"
        }
        return "Seite \(appState.page), Meeting: \(meeting), Audiodatei: \(file)"
    }
}
#endif
