import AppKit
import Foundation
import Observation

/// Alle Audio- und Videodateien laufen hier durch, eine nach der anderen: aus dem Finder,
/// aus „Teilen“ und aus „Audiodatei“. Jede wird nach Personen getrennt (`FileEvaluation`),
/// über die Auswertung der Meetings. Dateien aus dem Finder bekommen eine .txt und eine .srt.
///
/// Danach gehst du die Dateien einzeln durch (`FileReviewBar`). Jede ist ein gespeicherter
/// Auftrag (`FileJobStore`), offene Stimmen lassen sich so auch nach einem Neustart benennen.
@Observable
@MainActor
final class AudioFileQueue {
    static let shared = AudioFileQueue()

    let jobs: FileJobStore

    private(set) var waiting: [FileJob] = []
    private(set) var current: FileJob?
    /// Die laufende Auswertung gehört einer Datei, keinem aufgenommenen Meeting.
    private(set) var isSeparating = false
    /// Die Dateien, die gerade durchgegangen werden, und die davon gezeigte.
    private(set) var review: [UUID] = []
    private(set) var shownID: UUID?

    @ObservationIgnored private var words: [TimedWord] = []
    @ObservationIgnored private var outputs: [URL] = []
    @ObservationIgnored private var runner: Task<Void, Never>?

    init() {
        #if DEBUG
        let files = AppState.isToolRun ? ForkFileCheck.jobFiles : .fileJobs
        #else
        let files = SealedStoreFiles.fileJobs
        #endif
        jobs = FileJobStore(files: files) { MeetingVoices.shared.openCount(for: $0) }
    }

    var isRunning: Bool { current != nil || !waiting.isEmpty }
    var currentName: String? { isSeparating ? current?.name : nil }
    var shown: FileJob? { shownID.flatMap(jobs.job) }

    /// Von einem Neustart unterbrochen, nicht mehr in der Warteschlange.
    var interrupted: [FileJob] {
        let active = Set(waiting.map(\.id) + [current?.id].compactMap { $0 })
        return jobs.unfinished.filter { !active.contains($0.id) }
    }

    func add(_ urls: [URL], writesFiles: Bool, appState: AppState) {
        start(jobs.add(urls, writesFiles: writesFiles), appState)
    }

    /// Holt nach, was ein Neustart unterbrochen hat.
    func resume(_ appState: AppState) { start(interrupted, appState) }

    private func start(_ new: [FileJob], _ appState: AppState) {
        guard !new.isEmpty else { return }
        waiting += new
        guard runner == nil else { return }
        endReview()
        showPage(for: route(appState), appState)
        runner = Task {
            await run(appState)
            runner = nil
        }
    }

    func waitUntilDone() async { await runner?.value }

    private func run(_ appState: AppState) async {
        var batch: [UUID] = []
        while !waiting.isEmpty {
            // Ein laufendes Meeting oder ein nachgeholtes Diktat wird erst fertig.
            while appState.meeting.isProcessing || appState.audioFile.isWorking { await pause() }
            let job = waiting.removeFirst()
            current = job
            batch.append(job.id)
            jobs.update(job.id) { $0.state = .running }
            if route(appState) == .plain {
                await plain(job, appState, reason: FileEvaluation.plainReason(
                    blocker: MeetingController.blocker, isRecordingMeeting: appState.meeting.isRecording
                ))
            } else {
                await separate(job, appState)
            }
            current = nil
        }
        startReview(batch, appState)
        // Der Finder käme nach vorn und schlösse das Menü, während noch Namen fehlen.
        let isAsking = appState.isPopoverShown && (batch.count > 1 || shown.map { jobs.openVoices(of: $0) > 0 } == true)
        if !outputs.isEmpty, !AppState.isToolRun, !isAsking { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
        outputs = []
    }

    private func route(_ appState: AppState) -> FileEvaluation.Route {
        FileEvaluation.route(blocker: MeetingController.blocker, isRecordingMeeting: appState.meeting.isRecording)
    }

    private func showPage(for route: FileEvaluation.Route, _ appState: AppState) {
        appState.meetingEntry = .start
        appState.page = route == .separate ? .meeting : .audioFile
    }

    private func pause() async { try? await Task.sleep(for: .milliseconds(200)) }

    private func plain(_ job: FileJob, _ appState: AppState, reason: String?) async {
        showPageIfOnFile(.plain, appState)
        await appState.audioFile.transcribeAndWait(job.url, appState: appState)
        if case .failed(let message) = appState.audioFile.phase {
            jobs.update(job.id) { $0.state = .failed; $0.note = message }
        } else {
            let text = appState.audioFile.transcript
            jobs.update(job.id) { $0.state = .done; $0.plainText = text; $0.note = reason }
        }
    }

    private func isOnFilePage(_ appState: AppState) -> Bool {
        !appState.isPopoverShown || appState.page == .meeting || appState.page == .audioFile
    }

    /// Wechselt nur zwischen den beiden Dateiseiten; wer inzwischen woanders ist, bleibt dort.
    private func showPageIfOnFile(_ route: FileEvaluation.Route, _ appState: AppState) {
        if isOnFilePage(appState) { showPage(for: route, appState) }
    }

    // MARK: - Nach Personen getrennt

    private func separate(_ job: FileJob, _ appState: AppState) async {
        let meeting = appState.meeting
        showPageIfOnFile(.separate, appState)
        words = []
        isSeparating = true
        if let id = job.meetingID, meeting.store.meeting(id: id)?.status == .pending {
            // Vor dem Neustart schon umgewandelt, die Aufnahme liegt noch da.
            meeting.process(id)
        } else {
            let known = Set(meeting.store.meetings.map(\.id))
            meeting.evaluate(fileAt: job.url)
            while meeting.isProcessing {
                // Sobald die Aufnahme umgewandelt ist: So findet sie auch der nächste Start.
                if let id = meeting.store.meetings.first(where: { !known.contains($0.id) && $0.status == .pending })?.id {
                    jobs.update(job.id) { $0.meetingID = id }
                    break
                }
                await pause()
            }
        }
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
            jobs.update(job.id) { $0.meetingID = nil }
            await plain(job, appState, reason: FileEvaluation.reason(afterFailure: message))
        default:
            jobs.update(job.id) { $0.state = .failed; $0.note = "Abgebrochen" }
        }
        words = []
    }

    private func finished(_ record: MeetingRecord, _ job: FileJob, _ appState: AppState) async {
        let text = FileEvaluation.text(of: record)
        let isConversation = FileEvaluation.isConversation(record)
        jobs.update(job.id) {
            $0.state = .done
            $0.meetingID = isConversation ? record.id : nil
            $0.singleVoice = isConversation ? nil : record
        }
        if isConversation {
            showPageIfOnFile(.separate, appState)
        } else {
            // Die Stimme bleibt zum Benennen liegen, ein Meeting ist das nicht.
            appState.meeting.store.delete(id: record.id)
            appState.meeting.close()
            appState.audioFile.showSingleVoice(record, text: text, fileName: job.name, appState: appState)
            showPageIfOnFile(.plain, appState)
        }
        await ForkDelivery.fileFinished(
            source: job.url, text: text, cues: SubtitleCueBuilder.cues(from: words),
            language: appState.transcriptionSettings.language
        )
    }

    // MARK: - Dateien durchgehen

    /// Nach einem Stapel: vorn anfangen, nicht bei der letzten Datei stehen bleiben.
    private func startReview(_ batch: [UUID], _ appState: AppState) {
        review = batch
        shownID = batch.last
        if batch.count > 1, isOnFilePage(appState), let first = batch.first { show(first, appState) }
        guard !appState.isPopoverShown else { return }
        let done = batch.compactMap(jobs.job)
        if done.count == 1, let id = done[0].meetingID, let record = appState.meeting.store.meeting(id: id) {
            MeetingNotifier.finished(record)
        } else if done.count > 1 {
            FileReviewNotifier.finished(files: done.count, openVoices: done.map(jobs.openVoices).reduce(0, +))
        }
    }

    /// Von der Hauptseite: alles, was noch auf Namen wartet.
    func reviewOpen(_ appState: AppState) {
        review = openReview(appState).map(\.id)
        if let first = review.first { show(first, appState) }
    }

    /// Ohne Gespräche, die unter „Meetings“ gelöscht wurden.
    func openReview(_ appState: AppState) -> [FileJob] {
        jobs.toReview.filter { exists($0, appState) }
    }

    func steps(_ appState: AppState) -> [UUID] {
        review.compactMap(jobs.job).filter { exists($0, appState) }.map(\.id)
    }

    /// Die Stimmen stehen dann oben unter der Leiste (`FileReviewBar`), nicht noch einmal darunter.
    func isReviewing(_ meetingID: UUID) -> Bool { review.count > 1 && !isRunning && shown?.meetingID == meetingID }

    private func exists(_ job: FileJob, _ appState: AppState) -> Bool {
        job.meetingID.map { appState.meeting.store.meeting(id: $0) != nil } ?? true
    }

    func show(_ id: UUID, _ appState: AppState) {
        guard let job = jobs.job(id) else { return }
        shownID = id
        if let meetingID = job.meetingID {
            appState.meeting.show(meetingID)
            showPage(for: .separate, appState)
        } else {
            if job.state == .failed {
                appState.audioFile.showFailure(job.note ?? "Nicht ausgewertet", title: job.name)
            } else {
                let text = job.singleVoice.map(FileEvaluation.text) ?? job.plainText ?? ""
                appState.audioFile.reopen(text, fileName: job.name, singleVoice: job.singleVoice)
            }
            showPage(for: .plain, appState)
        }
    }

    func endReview() {
        review = []
        shownID = nil
    }

    /// Das Menü schließt bei jedem Klick daneben. Solange Dateien offen sind, geht es dort weiter.
    func keepsPage(_ page: PopoverPage) -> Bool {
        guard page == .meeting || page == .audioFile else { return false }
        return isRunning || (review.count > 1 && review.compactMap(jobs.job).contains(where: jobs.needsReview))
    }

    func seen(_ id: UUID) { jobs.update(id) { $0.isSeen = true } }

    func dismiss(_ list: [FileJob]) {
        jobs.dismiss(list.map(\.id))
        // Eine einzelne Stimme hat keinen anderen Weg zurück, ihre Hörprobe auch nicht.
        for job in list where job.meetingID == nil { job.voicesID.map(MeetingVoices.shared.discard) }
    }

    /// Unterbrochene Dateien doch nicht auswerten. Die Quelldateien bleiben, wie sie sind.
    func discardInterrupted(_ appState: AppState) {
        let list = interrupted
        for job in list {
            if let id = job.meetingID, appState.meeting.store.meeting(id: id)?.status == .pending { appState.meeting.delete(id) }
        }
        jobs.remove(list.map(\.id))
    }

    #if DEBUG
    /// Für `ForkSnapshots`.
    func preview(current: FileJob?, waiting: [FileJob] = [], review: [FileJob] = [], stored: [FileJob] = []) {
        jobs.preview(stored + review)
        self.current = current
        self.waiting = waiting
        self.review = review.map(\.id)
        shownID = review.first?.id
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

    func written(_ url: URL?, text: String? = nil) {
        guard let url else { return }
        outputs.append(url)
        if let text, let current { jobs.update(current.id) { $0.wrote(text, to: url) } }
    }
}

extension SealedStoreFiles {
    static var fileJobs: SealedStoreFiles {
        let folder = AppSupportPaths.appSupportDirectoryURL
        return .keychain(main: folder.appendingPathComponent(".files"), pending: folder.appendingPathComponent(".files-pending"))
    }
}
