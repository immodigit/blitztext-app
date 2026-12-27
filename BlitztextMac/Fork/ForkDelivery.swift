import AppKit
import Foundation

/// Was der Fork nach einem fertigen Text zusätzlich tut: an den Webhook schicken, Text- und
/// Untertiteldateien neben die Quelle legen.
@MainActor
enum ForkDelivery {
    /// Fertiges Diktat oder umgeformter Text. Läuft im Hintergrund, hält das Einfügen nie auf.
    static func sendDictation(_ text: String, type: WorkflowType, language: String) {
        let settings = ForkSettings.shared.webhook
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !AppState.isToolRun, settings.sendsAutomatically(WebhookSource(workflow: type)), !trimmed.isEmpty else { return }
        let payload = WebhookPayload(
            source: WebhookSource(workflow: type), workflow: type, text: trimmed, language: language,
            transcription: .local, fileName: nil, recordedAt: nil, durationSeconds: nil,
            segments: [], appVersion: WebhookService.appVersion
        )
        Task { await deliver(payload) }
    }

    /// Eine transkribierte Audio- oder Videodatei, solange ihre WAV-Kopie noch da ist.
    static func fileTranscribed(source: URL, wav: URL, text: String, language: String) async {
        let writesFiles = AudioFileQueue.shared.writesFiles(for: source)
        let sends = ForkSettings.shared.webhook.sendsAutomatically(.voiceMessage)
        guard writesFiles || sends else { return }

        // Zeitstempel je Wort liefert nur Parakeet; ohne gibt es Text ohne Untertitel.
        var cues: [SubtitleCue] = []
        if ParakeetTranscriber.isInstalled,
           let words = try? await ParakeetTranscriber.shared.transcribeWords(audioURL: wav, language: language) {
            cues = SubtitleCueBuilder.cues(from: words)
        }
        await fileFinished(source: source, text: text, cues: cues, language: language, meetingID: nil)
    }

    /// Legt Text und Untertitel neben die Quelle und schickt sie an den Webhook, je nach Einstellung.
    static func fileFinished(source: URL, text: String, cues: [SubtitleCue], language: String, meetingID: UUID?) async {
        if AudioFileQueue.shared.writesFiles(for: source) {
            let textFile = write(text, nextTo: source, ext: "txt")
            AudioFileQueue.shared.written(textFile)
            if let textFile, let meetingID { textFiles[meetingID] = (textFile, text) }
            if !cues.isEmpty { AudioFileQueue.shared.written(write(SubtitleFormatter.srt(from: cues), nextTo: source, ext: "srt")) }
        }
        if ForkSettings.shared.webhook.sendsAutomatically(.voiceMessage) {
            let metadata = await AudioMetadataReader.read(from: source)
            await deliver(WebhookPayload(
                source: .voiceMessage, workflow: nil, text: text, language: language, transcription: .local,
                fileName: source.lastPathComponent, recordedAt: metadata.recordedAt,
                durationSeconds: metadata.durationSeconds, segments: cues, appVersion: WebhookService.appVersion
            ))
        }
    }

    /// Die .txt je Gespräch aus dieser Sitzung und was darin steht.
    private static var textFiles: [UUID: (url: URL, content: String)] = [:]

    /// Eine Stimme hat einen Namen bekommen: Er steht dann auch in der .txt.
    static func namesChanged(in record: MeetingRecord) {
        guard let file = textFiles[record.id], FileEvaluation.isConversation(record) else { return }
        let text = FileEvaluation.text(of: record)
        guard text != file.content,
              FileEvaluation.mayRewrite(onDisk: try? String(contentsOf: file.url, encoding: .utf8), written: file.content),
              (try? text.write(to: file.url, atomically: true, encoding: .utf8)) != nil else { return }
        textFiles[record.id] = (file.url, text)
    }

    private static func deliver(_ payload: WebhookPayload) async {
        do {
            try await WebhookService.send(payload)
            ForkSettings.shared.lastWebhookFailure = nil
        } catch {
            ForkSettings.shared.lastWebhookFailure = error.localizedDescription
        }
    }

    /// Neben das Original, sonst in „Downloads“. Überschreibt nie etwas.
    private static func write(_ content: String, nextTo source: URL, ext: String) -> URL? {
        let folders = [source.deletingLastPathComponent()]
            + FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)
        for folder in folders {
            let target = TranscriptFileNaming.uniqueURL(
                forBase: source.deletingPathExtension().lastPathComponent, ext: ext, in: folder,
                fileExists: { FileManager.default.fileExists(atPath: $0.path) }
            )
            if (try? content.write(to: target, atomically: true, encoding: .utf8)) != nil { return target }
        }
        return nil
    }
}

/// Audio wie im Original, bei Videos vorher nur die Tonspur.
enum MediaConverter {
    static func convertToWAV(_ url: URL) async throws -> AudioFileConverter.Result {
        guard VideoAudioExtractor.isVideo(url) else { return try AudioFileConverter.convertToWAV(url) }
        let audio = try await VideoAudioExtractor.extractAudioToTemporaryFile(from: url)
        defer { try? FileManager.default.removeItem(at: audio) }
        return try AudioFileConverter.convertToWAV(audio)
    }
}
