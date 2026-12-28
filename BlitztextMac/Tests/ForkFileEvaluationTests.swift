import XCTest

/// Dateien gehen immer davon aus, dass mehrere Personen sprechen, und zeigen, wie weit sie sind.
final class ForkFileEvaluationTests: XCTestCase {
    private func turn(_ speaker: Int, _ text: String, at start: Double = 0) -> MeetingTurn {
        MeetingTurn(speaker: speaker, start: start, text: text)
    }

    private func record(_ turns: [MeetingTurn], names: [Int: String] = [:]) -> MeetingRecord {
        var record = MeetingRecord(id: UUID(), createdAt: Date(), title: "Gespräch", duration: 60, status: .done)
        record.turns = turns
        record.speakerNames = names
        return record
    }

    // MARK: Weg

    func testEveryFileIsSeparatedByPersonByDefault() {
        XCTAssertEqual(FileEvaluation.route(blocker: nil, isRecordingMeeting: false), .separate)
    }

    func testPlainTextOnlyWhenSeparatingIsImpossible() {
        // Ohne Parakeet gibt es keine Wortzeiten, während einer Aufnahme ist die Auswertung belegt.
        XCTAssertEqual(FileEvaluation.route(blocker: "Parakeet fehlt", isRecordingMeeting: false), .plain)
        XCTAssertEqual(FileEvaluation.route(blocker: nil, isRecordingMeeting: true), .plain)
    }

    func testPlainTextSaysWhy() {
        XCTAssertNil(FileEvaluation.plainReason(blocker: nil, isRecordingMeeting: false))
        XCTAssertEqual(FileEvaluation.plainReason(blocker: "Parakeet fehlt", isRecordingMeeting: true), "Parakeet fehlt")
        XCTAssertNotNil(FileEvaluation.plainReason(blocker: nil, isRecordingMeeting: true))
    }

    func testAShortClipWithoutEnoughSpeechNeedsNoExplanation() {
        // Für ein „Ja, passt.“ gibt es nichts zu trennen, der Hinweis aufs Internet wäre falsch.
        XCTAssertNil(FileEvaluation.reason(afterFailure: "Die Stimmen ... (No speech detected in audio)"))
        XCTAssertEqual(FileEvaluation.reason(afterFailure: "Kein Internet"), "Kein Internet")
    }

    // MARK: Ergebnis

    func testSeveralPeopleKeepTheirNamesInTheText() {
        let conversation = record([turn(1, "Hallo."), turn(2, "Guten Tag.")], names: [2: "Anna"])
        XCTAssertTrue(FileEvaluation.isConversation(conversation))
        XCTAssertEqual(FileEvaluation.text(of: conversation), "\(conversation.name(for: 1)): Hallo.\n\nAnna: Guten Tag.")
    }

    func testOneVoiceIsPlainTextWithoutAName() {
        // Eine Sprachnachricht soll sich einfügen lassen, ohne „Person 1:“ davor.
        let message = record([turn(1, "Ich komme später."), turn(1, "Bis dann.")], names: [1: "Anna"])
        XCTAssertFalse(FileEvaluation.isConversation(message))
        XCTAssertEqual(FileEvaluation.text(of: message), "Ich komme später.\n\nBis dann.")
    }

    // MARK: Textdatei nach dem Benennen

    func testTextFileFollowsANewNameUnlessTheUserEditedIt() {
        XCTAssertTrue(FileEvaluation.mayRewrite(onDisk: "Person 1: Hallo.", written: "Person 1: Hallo."))
        XCTAssertFalse(FileEvaluation.mayRewrite(onDisk: "Person 1: Hallo. Notiz", written: "Person 1: Hallo."))
        XCTAssertFalse(FileEvaluation.mayRewrite(onDisk: nil, written: "Person 1: Hallo."))
    }

    // MARK: .txt und .srt

    func testBothFilesUntilTheUserChooses() {
        XCTAssertEqual(TextFileFormats().extensions(hasTimes: true), ["txt", "srt"])
    }

    func testEachFileCanBeSwitchedOffOnItsOwn() {
        XCTAssertEqual(TextFileFormats(text: true, subtitles: false).extensions(hasTimes: true), ["txt"])
        XCTAssertEqual(TextFileFormats(text: false, subtitles: true).extensions(hasTimes: true), ["srt"])
        XCTAssertEqual(TextFileFormats(text: false, subtitles: false).extensions(hasTimes: true), [])
    }

    func testNoSubtitlesWithoutTimes() {
        XCTAssertEqual(TextFileFormats().extensions(hasTimes: false), ["txt"])
    }

    // MARK: Fortschritt

    private let hour: TimeInterval = 3600

    func testProgressStartsAtZeroAndNeverReachesHundredBeforeTheEnd() {
        let plan = EvaluationProgress.Plan(duration: hour, summarizes: true)
        XCTAssertEqual(plan.fraction(.preparing, inner: 0), 0, accuracy: 0.001)
        XCTAssertLessThan(plan.fraction(.summarizing, inner: 1), 1)
        XCTAssertGreaterThan(plan.fraction(.summarizing, inner: 1), 0.95)
    }

    func testStagesFollowEachOtherWithoutJumpingBack() {
        for summarizes in [true, false] {
            let plan = EvaluationProgress.Plan(duration: hour, summarizes: summarizes)
            var last = -1.0
            for stage in EvaluationProgress.Stage.allCases {
                for inner in [0, 0.5, 1] {
                    let value = plan.fraction(stage, inner: inner)
                    XCTAssertGreaterThanOrEqual(value, last, "\(stage) \(inner)")
                    last = value
                }
            }
        }
    }

    func testWithoutASummaryTheVoicesFillTheRest() {
        let plan = EvaluationProgress.Plan(duration: hour, summarizes: false)
        XCTAssertGreaterThan(plan.fraction(.separating, inner: 1), 0.95)
    }

    func testEstimateMovesButNeverCompletesAStage() {
        XCTAssertEqual(EvaluationProgress.estimate(elapsed: 0, expected: 60), 0, accuracy: 0.001)
        XCTAssertGreaterThan(EvaluationProgress.estimate(elapsed: 30, expected: 60), 0.3)
        XCTAssertLessThan(EvaluationProgress.estimate(elapsed: 6000, expected: 60), 1)
    }

    func testBrokenValuesDoNotBreakTheBar() {
        let plan = EvaluationProgress.Plan(duration: 0, summarizes: true)
        for inner in [Double.nan, -1, 7, .infinity] {
            let value = plan.fraction(.transcribing, inner: inner)
            XCTAssertTrue((0...1).contains(value), "\(inner)")
        }
    }

    func testMenuBarShowsWholePercent() {
        XCTAssertEqual(EvaluationProgress.percentText(0.427), "42\u{00A0}%")
        XCTAssertEqual(EvaluationProgress.percentText(0), "0\u{00A0}%")
        XCTAssertNil(EvaluationProgress.percentText(nil))
    }
}
