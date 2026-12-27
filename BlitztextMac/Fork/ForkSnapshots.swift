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
        let job = AudioFileQueue.Job(url: url, writesFiles: true)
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
        AudioFileQueue.shared.preview(current: nil, notSeparated: (job, FileEvaluation.plainReason(blocker: nil, isRecordingMeeting: true) ?? ""))
        capture(AnyView(MenuBarView(appState: appState)), "fork-file-plain")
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
