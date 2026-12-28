import Foundation
import Observation

/// Die Einstellungen des Forks, getrennt von `AppSettings` des Originals: Neue Felder dort
/// führen so nie zu Merge-Konflikten, und eine Original-Version, die settings.json neu
/// schreibt, löscht hier nichts.
@Observable
@MainActor
final class ForkSettings {
    static let shared = ForkSettings()

    private struct Stored: Codable {
        var webhook: WebhookSettings
        var recognizesVoices: Bool
        var playsRecordingSounds: Bool
        /// Optional: Vor 2.2 gab es das Feld nicht, die übrigen Einstellungen müssen lesbar bleiben.
        var textFiles: TextFileFormats?
    }

    var webhook: WebhookSettings { didSet { save() } }
    var recognizesVoices: Bool { didSet { save() } }
    var playsRecordingSounds: Bool { didSet { save() } }
    var textFiles: TextFileFormats { didSet { save() } }

    /// Warum der letzte automatische Versand scheiterte, für die Einstellungen.
    var lastWebhookFailure: String?

    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "fork.settings"

    init(defaults: UserDefaults = .standard, legacySettings: URL? = AppSupportPaths.settingsURL) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
            ?? Self.imported(from: legacySettings)
        webhook = stored.webhook
        recognizesVoices = stored.recognizesVoices
        playsRecordingSounds = stored.playsRecordingSounds
        textFiles = stored.textFiles ?? TextFileFormats()
        save()
    }

    private func save() {
        guard !AppState.isToolRun else { return }
        let stored = Stored(
            webhook: webhook, recognizesVoices: recognizesVoices, playsRecordingSounds: playsRecordingSounds, textFiles: textFiles
        )
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: Self.key) }
    }

    /// Einmalig aus der settings.json von Fork 1.x, bevor das Original sie neu schreibt.
    private static func imported(from url: URL?) -> Stored {
        struct Legacy: Decodable {
            struct App: Decodable { var speakerRecognitionEnabled: Bool? }
            var app: App?
            var webhook: WebhookSettings?
        }
        let legacy = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Legacy.self, from: $0) }
        return Stored(
            webhook: legacy?.webhook ?? .default,
            recognizesVoices: legacy?.app?.speakerRecognitionEnabled ?? true,
            playsRecordingSounds: true
        )
    }
}
