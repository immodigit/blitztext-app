import AppKit
import Foundation
import Observation

/// Alle Audio- und Videodateien laufen hier durch, eine nach der anderen: aus dem Finder,
/// aus „Teilen“ und aus „Audiodatei“. Jede wird nach Personen getrennt (`FileEvaluation`),
/// über die Auswertung der Meetings. Dateien aus dem Finder bekommen eine .txt und eine .srt.
@Observable
@MainActor
final class AudioFileQueue {
    static let shared = AudioFileQueue()

    struct Job: Equatable {
        let url: URL
        let writesFiles: Bool
    }

    private(set) var waiting: [Job] = []
    private(set) var current: Job?
    /// Die laufende Auswertung gehört einer Datei, keinem aufgenommenen Meeting.
    private(set) var isSeparating = false
    /// Die letzte Datei wurde nur Text, und warum. Die Audiodatei-Seite bietet es dann noch einmal an.
    private(set) var notSeparated: (job: Job, reason: String)?

    @ObservationIgnored private var words: [TimedWord] = []
    @ObservationIgnored private var outputs: [URL] = []
    @ObservationIgnored private var failures: [String] = []
    @ObservationIgnored private var runner: Task<Void, Never>?

    var isRunning: Bool { current != nil || !waiting.isEmpty }
    var currentName: String? { isSeparating ? current?.url.lastPathComponent : nil }

    func add(_ urls: [URL], writesFiles: Bool, appState: AppState) {
        waiting += urls.map { Job(url: $0, writesFiles: writesFiles) }
        guard runner == nil else { return }
        showPage(for: route(appState), appState)
        runner = Task {
            await run(appState)
            runner = nil
        }
    }

    func waitUntilDone() async { await runner?.value }

    private func run(_ appState: AppState) async {
        var total = 0
        while !waiting.isEmpty {
            // Ein laufendes Meeting oder ein nachgeholtes Diktat wird erst fertig.
            while appState.meeting.isProcessing || appState.audioFile.isWorking { await pause() }
            let job = waiting.removeFirst()
            current = job
            total += 1
            notSeparated = nil
            if route(appState) == .plain {
                await plain(job, appState, reason: FileEvaluation.plainReason(
                    blocker: MeetingController.blocker, isRecordingMeeting: appState.meeting.isRecording
                ))
            } else {
                await separate(job, appState)
            }
            current = nil
        }
        // Fehler im Stapel nicht hinter der letzten Datei verstecken.
        if total > 1, !failures.isEmpty {
            appState.audioFile.showFailure(
                "\(total - failures.count) erfolgreich, \(failures.count) fehlgeschlagen:\n" + failures.joined(separator: "\n"),
                title: "Stapel"
            )
            appState.page = .audioFile
        }
        if !outputs.isEmpty, !AppState.isToolRun { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
        outputs = []
        failures = []
    }

    private func route(_ appState: AppState) -> FileEvaluation.Route {
        FileEvaluation.route(blocker: MeetingController.blocker, isRecordingMeeting: appState.meeting.isRecording)
    }

    private func showPage(for route: FileEvaluation.Route, _ appState: AppState) {
        appState.meetingEntry = .start
        appState.page = route == .separate ? .meeting : .audioFile
    }

    private func pause() async { try? await Task.sleep(for: .milliseconds(200)) }

    private func plain(_ job: Job, _ appState: AppState, reason: String?) async {
        showPageIfOnFile(.plain, appState)
        await appState.audioFile.transcribeAndWait(job.url, appState: appState)
        if case .failed(let message) = appState.audioFile.phase {
            failures.append("\(job.url.lastPathComponent): \(message)")
        } else {
            notSeparated = reason.map { (job, $0) }
        }
    }

    /// Wechselt nur zwischen den beiden Dateiseiten; wer inzwischen woanders ist, bleibt dort.
    private func showPageIfOnFile(_ route: FileEvaluation.Route, _ appState: AppState) {
        guard !appState.isPopoverShown || appState.page == .meeting || appState.page == .audioFile else { return }
        showPage(for: route, appState)
    }

    // MARK: - Nach Personen getrennt

    private func separate(_ job: Job, _ appState: AppState) async {
        let meeting = appState.meeting
        showPageIfOnFile(.separate, appState)
        words = []
        isSeparating = true
        meeting.evaluate(fileAt: job.url)
        while meeting.isProcessing { await pause() }
        isSeparating = false

        switch meeting.phase {
        case .showing(let id):
            guard let record = meeting.store.meeting(id: id) else { return }
            await finished(record, job, appState)
        case .failed(let message, let id):
            // Ohne Trennung gibt es wenigstens den Text, etwa ohne Internet beim ersten Mal.
            // Ist die Datei selbst das Problem, sagt das der zweite Versuch.
            if let id { meeting.delete(id) }
            meeting.close()
            await plain(job, appState, reason: FileEvaluation.reason(afterFailure: message))
        default:
            failures.append("\(job.url.lastPathComponent): abgebrochen")
        }
        words = []
    }

    private func finished(_ record: MeetingRecord, _ job: Job, _ appState: AppState) async {
        let text = FileEvaluation.text(of: record)
        if FileEvaluation.isConversation(record) {
            if !appState.isPopoverShown { MeetingNotifier.finished(record) }
            showPageIfOnFile(.separate, appState)
        } else {
            // Die Stimme bleibt zum Benennen liegen, ein Meeting ist das nicht.
            appState.meeting.store.delete(id: record.id)
            appState.meeting.close()
            appState.audioFile.showSingleVoice(record, text: text, fileName: job.url.lastPathComponent, appState: appState)
            showPageIfOnFile(.plain, appState)
        }
        await ForkDelivery.fileFinished(
            source: job.url, text: text, cues: SubtitleCueBuilder.cues(from: words),
            language: appState.transcriptionSettings.language, meetingID: record.id
        )
    }

    #if DEBUG
    /// Für `ForkSnapshots`.
    func preview(current: Job?, waiting: [Job] = [], notSeparated: (job: Job, reason: String)? = nil) {
        self.current = current
        self.waiting = waiting
        self.notSeparated = notSeparated
        isSeparating = current != nil
    }
    #endif

    // MARK: - Aufrufe aus dem Original

    /// `MeetingController.process`: die Wörter mit Zeiten, für die Untertitel.
    func heard(_ words: [TimedWord]) {
        if isSeparating { self.words = words }
    }

    /// Eine Sprachnachricht braucht keine Zusammenfassung.
    func skipsSummary(_ record: MeetingRecord) -> Bool {
        isSeparating && !FileEvaluation.isConversation(record)
    }

    func writesFiles(for url: URL) -> Bool { current?.url == url && current?.writesFiles == true }

    func written(_ url: URL?) {
        if let url { outputs.append(url) }
    }
}
