import AppKit
import Foundation
import Observation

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
        if writesFiles {
            AudioFileQueue.shared.written(write(text, nextTo: source, ext: "txt"))
            if !cues.isEmpty { AudioFileQueue.shared.written(write(SubtitleFormatter.srt(from: cues), nextTo: source, ext: "srt")) }
        }
        if sends {
            let metadata = await AudioMetadataReader.read(from: source)
            await deliver(WebhookPayload(
                source: .voiceMessage, workflow: nil, text: text, language: language, transcription: .local,
                fileName: source.lastPathComponent, recordedAt: metadata.recordedAt,
                durationSeconds: metadata.durationSeconds, segments: cues, appVersion: WebhookService.appVersion
            ))
        }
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

/// Mehrere Dateien aus dem Finder nacheinander transkribieren. Zu jeder entsteht eine .txt
/// neben dem Original und, mit Parakeet, eine .srt.
@Observable
@MainActor
final class AudioFileQueue {
    static let shared = AudioFileQueue()

    private(set) var waiting: [URL] = []
    @ObservationIgnored private var fromFinder: Set<URL> = []
    @ObservationIgnored private var outputs: [URL] = []
    @ObservationIgnored private var failures: [String] = []
    @ObservationIgnored private var runner: Task<Void, Never>?

    func add(_ urls: [URL], appState: AppState) {
        waiting += urls
        fromFinder.formUnion(urls)
        guard runner == nil else { return }
        runner = Task {
            let count = { self.waiting.count }
            var total = 0
            while count() > 0 {
                let url = waiting.removeFirst()
                total += 1
                await appState.audioFile.transcribeAndWait(url, appState: appState)
                if case .failed(let message) = appState.audioFile.phase {
                    failures.append("\(url.lastPathComponent): \(message)")
                }
                fromFinder.remove(url)
            }
            // Fehler im Stapel nicht hinter der letzten Datei verstecken.
            if total > 1, !failures.isEmpty {
                appState.audioFile.showFailure(
                    "\(total - failures.count) erfolgreich, \(failures.count) fehlgeschlagen:\n" + failures.joined(separator: "\n"),
                    title: "Stapel"
                )
            }
            if !outputs.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(outputs) }
            outputs = []
            failures = []
            runner = nil
        }
    }

    func writesFiles(for url: URL) -> Bool { fromFinder.contains(url) }

    func written(_ url: URL?) {
        if let url { outputs.append(url) }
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
