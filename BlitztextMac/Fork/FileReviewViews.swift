import SwiftUI
import UserNotifications

/// Über dem Ergebnis, wenn mehrere Dateien durchzugehen sind: welche gerade dran ist, was
/// noch fehlt, und der Sprung zu jeder anderen.
struct FileReviewBar: View {
    let appState: AppState
    /// Das Meeting auf der Meetingseite; nil auf der Audiodatei-Seite.
    var meetingID: UUID?

    private var queue: AudioFileQueue { .shared }

    private var job: FileJob? {
        guard let job = queue.shown, job.meetingID == meetingID,
              meetingID != nil || job.name == appState.audioFile.fileName, !queue.isRunning else { return nil }
        return job
    }

    var body: some View {
        if let job {
            Group {
                if queue.steps(appState).count > 1 {
                    VStack(alignment: .leading, spacing: 16) {
                        bar(job)
                        // Beim Durchgehen zuerst die Namen, nicht erst unter Zusammenfassung und Redeanteil.
                        if let meetingID, let record = appState.meeting.store.meeting(id: meetingID) {
                            MeetingVoicesSection(meeting: appState.meeting, record: record, service: .shared)
                        }
                    }
                } else { Color.clear.frame(height: 0) }
            }
            .onChange(of: appState.isPopoverShown ? job.id : nil, initial: true) { _, id in
                if let id { queue.seen(id) }
            }
        }
    }

    private func bar(_ job: FileJob) -> some View {
        let open = queue.jobs.openVoices(of: job)
        let steps = queue.steps(appState)
        let next = FileReview.next(after: job.id, in: steps)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: FileReview.position(of: job.id, in: steps) ?? "")
                        .font(.ui(11, .semibold)).foregroundStyle(.secondary)
                    Menu {
                        ForEach(steps.compactMap(queue.jobs.job)) { item in
                            Button { queue.show(item.id, appState) } label: { Text(verbatim: "\(item.name): \(status(item))") }
                        }
                    } label: {
                        Text(verbatim: job.name).font(.ui(12.5, .semibold)).lineLimit(1).truncationMode(.middle)
                    }
                    .menuStyle(.borderlessButton)
                    .help("Zu einer anderen Datei springen")
                }
                Spacer(minLength: 4)
                if let previous = FileReview.previous(before: job.id, in: steps) {
                    Button { queue.show(previous, appState) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.glassAction)
                        .help("Vorige Datei").accessibilityLabel("Vorige Datei")
                }
                Button { step(to: next) } label: { Text(verbatim: next == nil ? "Fertig" : "Nächste Datei").fixedSize() }
                    .buttonStyle(.filledAction)
            }
            Label {
                Text(verbatim: status(job) + (open > 0 ? ". Du kannst sie auch später benennen." : ""))
            } icon: {
                if job.state == .failed {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(BlitztextTheme.danger)
                } else {
                    Image(systemName: open > 0 ? "person.fill.questionmark" : "checkmark.circle.fill")
                        .foregroundStyle(open > 0 ? BlitztextTheme.accent : BlitztextTheme.ready)
                }
            }
            .font(.ui(11.5)).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(BlitztextTheme.accent.opacity(0.10)))
    }

    private func status(_ job: FileJob) -> String {
        if job.state == .failed { return "Nicht ausgewertet" }
        guard job.voicesID != nil else { return "Nur Text" }
        return FileReview.voices(queue.jobs.openVoices(of: job))
    }

    private func step(to next: UUID?) {
        if let next { return queue.show(next, appState) }
        queue.endReview()
        appState.meeting.close()
        appState.audioFile.close()
        appState.page = .main
    }
}

/// Auf der Hauptseite: Dateien, denen noch Namen fehlen, und solche, die ein Neustart
/// unterbrochen hat.
struct FileReviewNotices: View {
    let appState: AppState
    private var queue: AudioFileQueue { .shared }

    var body: some View {
        if !queue.isRunning, !appState.meeting.isRecording, !appState.meeting.isProcessing {
            let interrupted = queue.interrupted
            if !interrupted.isEmpty {
                NoticeRow(
                    icon: "waveform.badge.exclamationmark",
                    title: "\(FileReview.fileCount(interrupted.count)) noch nicht ausgewertet",
                    detail: FileReview.names(interrupted.map(\.name)),
                    actionTitle: "Auswerten",
                    action: { queue.resume(appState) },
                    secondaryTitle: "Verwerfen",
                    secondaryAction: { queue.discardInterrupted(appState) }
                )
            }
            let open = queue.openReview(appState)
            if !open.isEmpty {
                NoticeRow(
                    icon: "person.fill.questionmark",
                    title: FileReview.title(files: open.count, openVoices: open.map(queue.jobs.openVoices).reduce(0, +)),
                    detail: FileReview.names(open.map(\.name)),
                    actionTitle: "Durchgehen",
                    action: { queue.reviewOpen(appState) },
                    secondaryTitle: "Erledigt",
                    secondaryAction: { queue.dismiss(open) }
                )
            }
        }
    }
}

/// Eine Mitteilung je Stapel statt einer je Datei.
@MainActor
enum FileReviewNotifier {
    static func finished(files: Int, openVoices: Int) {
        guard !AppState.isToolRun else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(FileReview.fileCount(files)) ausgewertet"
        content.body = FileReview.voices(openVoices) + ". Im Blitztext-Menü der Reihe nach."
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

/// Welche Dateien neben eine Aufnahme aus dem Finder kommen.
struct TextFilesSettingsSection: View {
    @Bindable private var settings = ForkSettings.shared

    var body: some View {
        SettingsSection(title: "Dateien aus dem Finder") {
            Text("Transkribierst du Aufnahmen über „Teilen“, „Öffnen mit“ oder den Finder-Dienst, legt Blitztext das Ergebnis neben das Original.")
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            row("Text (.txt)", isOn: $settings.textFiles.text, TextFileFormats.textHelp)
            row("Untertitel (.srt)", isOn: $settings.textFiles.subtitles, TextFileFormats.subtitlesHelp)
            if !settings.textFiles.text, !settings.textFiles.subtitles {
                Text(verbatim: TextFileFormats.noneHelp)
                    .font(.ui(12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ title: String, isOn: Binding<Bool>, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(isOn: isOn) { Text(verbatim: title) }
                .toggleStyle(.trailingSwitch)
            Text(verbatim: help)
                .font(.ui(12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
