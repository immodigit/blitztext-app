import XCTest

/// Mehrere Dateien auf einmal: Jede bleibt ein eigener Auftrag, bis ihre Stimmen zugeordnet
/// sind, auch über einen Neustart. Eigener Ordner, nie Application Support oder der Schlüsselbund.
@MainActor
final class ForkFileJobsTests: XCTestCase {
    private var folder: URL!
    private var keyIsGone = false

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("blitztext-test-jobs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private var files: SealedStoreFiles {
        SealedStoreFiles(
            mainURL: folder.appendingPathComponent(".files"), pendingURL: folder.appendingPathComponent(".files-pending"),
            seal: { $0 }, sealPending: { $0 }, open: { self.keyIsGone ? nil : $0 },
            keyIsUnavailable: { self.keyIsGone }, migrateLegacy: { _ in }
        )
    }

    /// Wie ein Neustart: neu von der Platte gelesen.
    private func launch(open: [UUID: Int] = [:], now: Date = Date()) -> FileJobStore {
        FileJobStore(files: files, openVoices: { open[$0] ?? 0 }, now: now)
    }

    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name)") }

    private func voiceMessage(_ text: String) -> MeetingRecord {
        var record = MeetingRecord(id: UUID(), createdAt: Date(), title: "Nachricht", duration: 30, status: .done)
        record.turns = [MeetingTurn(speaker: 1, start: 0, text: text)]
        return record
    }

    @discardableResult
    private func finish(_ job: FileJob, in store: FileJobStore, voice: MeetingRecord) -> FileJob {
        store.update(job.id) { $0.state = .done; $0.singleVoice = voice }
        return store.job(job.id)!
    }

    // MARK: Jede Datei bleibt erreichbar

    func testEveryFileOfABatchWaitsForItsNamesNotOnlyTheLast() {
        let voices = [voiceMessage("eins"), voiceMessage("zwei"), voiceMessage("drei")]
        let store = launch(open: Dictionary(uniqueKeysWithValues: voices.map { ($0.id, 1) }))
        let jobs = store.add([url("a.m4a"), url("b.m4a"), url("c.m4a")], writesFiles: true)
        for (job, voice) in zip(jobs, voices) { finish(job, in: store, voice: voice) }
        XCTAssertEqual(store.toReview.map(\.name), ["a.m4a", "b.m4a", "c.m4a"])
    }

    func testStepsGoThroughTheFilesInOrder() {
        let ids = [UUID(), UUID(), UUID()]
        XCTAssertEqual(FileReview.position(of: ids[0], in: ids), "Datei 1 von 3")
        XCTAssertEqual(FileReview.next(after: ids[0], in: ids), ids[1])
        XCTAssertEqual(FileReview.previous(before: ids[2], in: ids), ids[1])
        XCTAssertNil(FileReview.next(after: ids[2], in: ids))
        XCTAssertNil(FileReview.previous(before: ids[0], in: ids))
        XCTAssertNil(FileReview.next(after: UUID(), in: ids))
    }

    func testAFileIsDoneOnceSeenAndNamed() {
        let voice = voiceMessage("eins")
        var open = [voice.id: 1]
        let store = FileJobStore(files: files, openVoices: { open[$0] ?? 0 })
        let job = finish(store.add([url("a.m4a")], writesFiles: true)[0], in: store, voice: voice)
        store.update(job.id) { $0.isSeen = true }
        XCTAssertEqual(store.toReview.count, 1, "gesehen, aber noch ohne Namen")
        open = [:]
        XCTAssertTrue(store.toReview.isEmpty)
    }

    func testAnUnseenResultWaitsEvenWhenEveryVoiceIsKnown() {
        let store = launch()
        finish(store.add([url("a.m4a")], writesFiles: true)[0], in: store, voice: voiceMessage("eins"))
        XCTAssertEqual(store.toReview.count, 1)
    }

    func testAFailedFileIsPartOfTheReview() {
        let store = launch()
        let job = store.add([url("kaputt.m4a")], writesFiles: true)[0]
        store.update(job.id) { $0.state = .failed; $0.note = "Nicht lesbar" }
        XCTAssertEqual(store.toReview.map(\.name), ["kaputt.m4a"])
    }

    func testDismissedFilesStopAsking() {
        let voice = voiceMessage("eins")
        let store = launch(open: [voice.id: 2])
        let job = finish(store.add([url("a.m4a")], writesFiles: true)[0], in: store, voice: voice)
        store.dismiss([job.id])
        XCTAssertTrue(store.toReview.isEmpty)
    }

    // MARK: Neustart

    func testResultsAndOpenVoicesSurviveARestart() {
        let voice = voiceMessage("Ich bin um drei da.")
        let before = launch(open: [voice.id: 1])
        let job = finish(before.add([url("a.m4a")], writesFiles: true)[0], in: before, voice: voice)
        before.update(job.id) { $0.isSeen = true }

        let after = launch(open: [voice.id: 1])
        XCTAssertEqual(after.toReview.map(\.id), [job.id])
        XCTAssertEqual(after.toReview.first?.singleVoice?.turns.first?.text, "Ich bin um drei da.")
    }

    func testFilesCutOffByAShutdownCanBeEvaluatedLater() {
        let before = launch()
        let jobs = before.add([url("a.m4a"), url("b.m4a"), url("c.m4a")], writesFiles: true)
        finish(jobs[0], in: before, voice: voiceMessage("eins"))
        let pending = UUID()
        before.update(jobs[1].id) { $0.state = .running; $0.meetingID = pending }

        let after = launch()
        XCTAssertEqual(after.unfinished.map(\.name), ["b.m4a", "c.m4a"])
        XCTAssertEqual(after.unfinished.first?.meetingID, pending, "die Aufnahme liegt schon umgewandelt bereit")
        XCTAssertTrue(after.unfinished.allSatisfy(\.writesFiles))
        XCTAssertEqual(after.toReview.map(\.name), ["a.m4a"])
    }

    func testAFinishedVoiceMessageLeavesNothingBehindAfterARestart() {
        // Der Text steht im Verlauf (falls eingeschaltet), hier bleibt keine zweite Kopie.
        let before = launch()
        let job = finish(before.add([url("a.m4a")], writesFiles: true)[0], in: before, voice: voiceMessage("eins"))
        before.update(job.id) { $0.isSeen = true }
        XCTAssertNotNil(before.job(job.id), "bis zum Beenden noch erreichbar")
        XCTAssertNil(launch().job(job.id))
    }

    func testAConversationKeepsItsTextFileForLaterNames() {
        let meeting = UUID()
        let before = launch()
        let job = before.add([url("a.m4a")], writesFiles: true)[0]
        before.update(job.id) {
            $0.state = .done; $0.meetingID = meeting; $0.isSeen = true
            $0.wrote("Person 1: Hallo.", to: self.url("a.txt"))
        }
        let kept = launch().conversation(meeting)
        XCTAssertEqual(kept?.textFile?.lastPathComponent, "a.txt")
        XCTAssertEqual(kept?.mayRewrite(onDisk: "Person 1: Hallo."), true)
        XCTAssertEqual(kept?.mayRewrite(onDisk: "Person 1: Hallo. Notiz"), false)
        XCTAssertEqual(kept?.mayRewrite(onDisk: nil), false)
    }

    func testNothingIsKeptLongerThanTheVoiceSamples() {
        let voice = voiceMessage("eins")
        let before = launch(open: [voice.id: 1])
        finish(before.add([url("a.m4a")], writesFiles: true)[0], in: before, voice: voice)
        XCTAssertEqual(launch(open: [voice.id: 1], now: Date().addingTimeInterval(29 * 86_400)).toReview.count, 1)
        XCTAssertTrue(launch(open: [voice.id: 1], now: Date().addingTimeInterval(31 * 86_400)).jobs.isEmpty)
    }

    func testWithoutTheKeyNothingIsOverwritten() {
        let voice = voiceMessage("eins")
        let first = launch(open: [voice.id: 1])
        finish(first.add([url("a.m4a")], writesFiles: true)[0], in: first, voice: voice)

        keyIsGone = true
        launch().add([url("b.m4a")], writesFiles: true)
        keyIsGone = false
        XCTAssertEqual(Set(launch(open: [voice.id: 1]).jobs.map(\.name)), ["a.m4a", "b.m4a"])
    }

    func testCleanupWritesNothingBack() throws {
        let store = launch()
        store.add([url("a.m4a")], writesFiles: true)
        store.closeForCleanup()
        try FileManager.default.removeItem(at: folder)
        store.add([url("b.m4a")], writesFiles: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    // MARK: Texte

    func testTheNoticeSaysHowMuchIsLeft() {
        XCTAssertEqual(FileReview.title(files: 3, openVoices: 4), "3 Dateien: 4 Stimmen ohne Namen")
        XCTAssertEqual(FileReview.title(files: 1, openVoices: 1), "1 Datei: 1 Stimme ohne Namen")
        XCTAssertEqual(FileReview.title(files: 2, openVoices: 0), "2 Dateien fertig")
        XCTAssertEqual(FileReview.voices(0), "Keine Stimme offen")
        XCTAssertEqual(FileReview.voices(2), "2 Stimmen ohne Namen")
        XCTAssertEqual(FileReview.names(["a", "b", "c", "d"]), "a, b und 2 weitere")
        XCTAssertEqual(FileReview.names(["a", "b", "c"]), "a, b, c")
    }
}
