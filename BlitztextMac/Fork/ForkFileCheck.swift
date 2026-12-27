#if DEBUG
import Foundation

/// `-BlitztextFileCheck /a.m4a:/b.mp4` schickt Dateien durch denselben Weg wie der Finder und
/// druckt Schritte, Prozente und Ergebnis. Mit `-BlitztextVoicesDir` bleiben die echten
/// Stimmprofile unberührt; Verlauf, Zwischenablage und Einstellungen fasst der Lauf nicht an.
@MainActor
enum ForkFileCheck {
    static var files: [URL]? {
        UserDefaults.standard.string(forKey: "BlitztextFileCheck")?.split(separator: ":").map { URL(fileURLWithPath: String($0)) }
    }

    static func run(_ files: [URL], appState: AppState) async {
        appState.isPopoverShown = true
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
