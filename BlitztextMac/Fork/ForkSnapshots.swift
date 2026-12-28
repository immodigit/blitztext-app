#if DEBUG
import SwiftUI

/// Die Fork-Bausteine mit erfundenen Beispieldaten für `-BlitztextSnapshotDir`.
@MainActor
enum ForkSnapshots {
    static func views() -> [(name: String, view: AnyView)] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("blitztext-fork-snapshots", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        let store = VoiceProfileStore(directory: folder)
        let anna = store.create(name: "Anna Beispiel", vector: [1, 0, 0], sampleClip: nil)
        store.create(name: "Bernd Muster", vector: [0, 1, 0], sampleClip: nil)
        let voices = MeetingVoices(store: store)

        var record = MeetingRecord(id: UUID(), createdAt: Date(), title: "Beispiel", duration: 300, status: .done)
        record.turns = [
            MeetingTurn(speaker: 1, start: 0, text: "Wir gehen heute die drei offenen Punkte durch und entscheiden am Ende."),
            MeetingTurn(speaker: 2, start: 20, text: "Der erste Punkt ist erledigt."),
            MeetingTurn(speaker: 3, start: 40, text: "Beim zweiten fehlt noch eine Zahl, die liefere ich morgen."),
        ]
        record.speakerNames = [1: anna.name]
        voices.preview([
            .init(speaker: 1, vector: [1, 0, 0], samples: [], profileID: anna.id, similarity: 0.86),
            .init(speaker: 2, vector: [0.1, 0.6, 0.79], samples: [.init(file: "a.wav", start: 20, quote: "Der erste Punkt ist erledigt.")]),
            .init(speaker: 3, vector: [0, 0, 1], samples: [.init(file: "b.wav", start: 40, quote: "Beim zweiten fehlt noch eine Zahl.")]),
        ], for: record.id)

        let meeting = MeetingController(store: MeetingStore(persistent: false)) {
            MeetingController.Settings(language: "de", postProcessor: TranscriptPostProcessor(
                customTerms: [], replacements: [], correctCustomTerms: false, removeFillerWords: false,
                language: "de", isDictionaryWord: { _ in true }
            ), summarizes: false)
        }
        return [
            ("fork-meeting", AnyView(ForkMeetingExtras(meeting: meeting, record: record, service: voices))),
            ("fork-voices", AnyView(VoiceProfilesSettingsSection(service: voices))),
            ("fork-webhook", AnyView(WebhookSettingsSection())),
            ("fork-textfiles", AnyView(TextFilesSettingsSection())),
            ("fork-permission", AnyView(permissionHelper(hasProtectionOverride: false))),
            ("fork-permission-27-3", AnyView(permissionHelper(hasProtectionOverride: true))),
            ("fork-permission-done", AnyView(permissionHelper(hasProtectionOverride: false, isDone: true))),
        ]
    }

    /// Eine Datei unterwegs: Meetingseite, Hauptseite und Menüleiste, dann eine einzelne Stimme
    /// und eine Datei ohne Trennung.
    static func filePages(appState: AppState, capture: (AnyView, String) -> Void) {
        let before = appState.page
        defer {
            FileProgress.shared.preview(nil)
            AudioFileQueue.shared.preview(current: nil)
            appState.meeting.preview(.idle)
            appState.audioFile.close()
            appState.page = before
        }
        let url = URL(fileURLWithPath: "/tmp/Gespräch mit Hausverwaltung.m4a")
        let job = FileJob(url: url, writesFiles: true)
        AudioFileQueue.shared.preview(current: job, waiting: [job, job])
        FileProgress.shared.preview(0.427)
        appState.meeting.preview(.processing("Stimmen werden erkannt ..."))
        appState.meetingEntry = .start
        for (page, name) in [(PopoverPage.meeting, "fork-file-progress"), (.main, "fork-file-progress-main")] {
            appState.page = page
            capture(AnyView(MenuBarView(appState: appState)), name)
        }
        if let image = menuBar(FileProgress.shared.percentText) {
            capture(AnyView(Image(nsImage: image).padding(12).background(Color.gray.opacity(0.35))), "fork-menubar")
        }

        FileProgress.shared.preview(nil)
        appState.meeting.preview(.idle)
        appState.page = .audioFile
        var record = MeetingRecord(id: UUID(), createdAt: Date(), title: "Sprachnachricht", duration: 42, status: .done)
        record.turns = [MeetingTurn(speaker: 1, start: 0, text: "Ich bin um drei da.")]
        AudioFileQueue.shared.preview(current: nil)
        appState.audioFile.showSingleVoice(record, text: "Ich bin um drei da.", fileName: url.lastPathComponent, appState: appState)
        capture(AnyView(MenuBarView(appState: appState)), "fork-file-single")
        var plain = job
        plain.state = .done
        plain.note = FileEvaluation.plainReason(blocker: nil, isRecordingMeeting: true)
        AudioFileQueue.shared.preview(current: nil, review: [plain])
        capture(AnyView(MenuBarView(appState: appState)), "fork-file-plain")

        // Drei Dateien nacheinander durchgehen, und was davon auf der Hauptseite offen bleibt.
        var conversation = MeetingRecord(id: UUID(), createdAt: Date(), title: "Gespräch mit Hausverwaltung", duration: 1260, status: .done)
        conversation.turns = [
            MeetingTurn(speaker: 1, start: 0, text: "Wir gehen heute die offenen Punkte durch."),
            MeetingTurn(speaker: 2, start: 20, text: "Der erste Punkt ist erledigt."),
        ]
        appState.meeting.store.upsert(conversation)
        defer { appState.meeting.store.delete(id: conversation.id) }
        MeetingVoices.shared.preview([
            .init(speaker: 2, vector: nil, samples: [.init(file: "a.wav", start: 20, quote: "Der erste Punkt ist erledigt.")]),
        ], for: conversation.id)
        MeetingVoices.shared.preview([
            .init(speaker: 1, vector: nil, samples: [.init(file: "b.wav", start: 0, quote: "Ich bin um drei da.")]),
        ], for: record.id)
        var first = job, second = FileJob(url: URL(fileURLWithPath: "/tmp/Sprachnachricht.opus"), writesFiles: true)
        var third = FileJob(url: URL(fileURLWithPath: "/tmp/Besichtigung.m4a"), writesFiles: true)
        first.state = .done; first.meetingID = conversation.id
        second.state = .done; second.singleVoice = record
        third.state = .failed; third.note = "Die Datei lässt sich nicht lesen."
        let queue = AudioFileQueue.shared
        queue.preview(current: nil, review: [first, second, third], stored: [FileJob(url: URL(fileURLWithPath: "/tmp/Notartermin.m4a"), writesFiles: true)])
        for (item, name) in [(first, "fork-review-1"), (second, "fork-review-2"), (third, "fork-review-3")] {
            queue.show(item.id, appState)
            capture(AnyView(MenuBarView(appState: appState)), name)
        }
        appState.meeting.preview(.idle)
        appState.page = .main
        capture(AnyView(MenuBarView(appState: appState)), "fork-review-main")
        appState.meetingEntry = .archive
        appState.page = .meeting
        capture(AnyView(MenuBarView(appState: appState)), "fork-review-meetings")
    }

    private static func menuBar(_ percent: String?) -> NSImage? {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        guard let button = item.button else { return nil }
        let controller = MenuBarStatusController()
        controller.attach(to: button)
        controller.progressText = percent
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let bitmap = button.bitmapImageRepForCachingDisplay(in: button.bounds) else { return nil }
        button.cacheDisplay(in: button.bounds, to: bitmap)
        let image = NSImage(size: button.bounds.size)
        image.addRepresentation(bitmap)
        return image
    }

    private static func permissionHelper(hasProtectionOverride: Bool, isDone: Bool = false) -> PermissionHelperView {
        let model = PermissionHelperPanel.Model()
        model.instructions = PermissionHelper.instructions(hasProtectionOverride: hasProtectionOverride)
        model.isDone = isDone
        return PermissionHelperView(model: model) {}
    }
}
#endif
