import Foundation

// MARK: - Quellen

/// Welche Art Ergebnis an den Webhook gehen darf. Der Nutzer wählt pro Quelle —
/// eine Sprachnachricht gehört in die Wissensdatenbank, ein schnelles Diktat
/// in ein Chatfenster meist nicht.
enum WebhookSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case voiceMessage
    case dictation
    case rewrite

    var id: String { rawValue }

    init(workflow: WorkflowType) {
        switch workflow {
        case .tapTalk, .localTapTalk: self = .dictation
        case .textImprover, .dampfAblassen, .emojiText, .custom: self = .rewrite
        }
    }

    /// Einzahl, wie sie in der Nutzlast steht.
    var label: String {
        switch self {
        case .voiceMessage: return "Sprachnachricht"
        case .dictation: return "Diktat"
        case .rewrite: return "Umformung"
        }
    }

    /// Beschriftung des Schalters in den Einstellungen.
    var settingsTitle: String {
        switch self {
        case .voiceMessage: return "Sprachnachrichten"
        case .dictation: return "Diktate (Blitztext, Lokal)"
        case .rewrite: return "Umformungen (Blitztext+, $%&!, :))"
        }
    }
}

// MARK: - Einstellungen

/// Ob und wofür der Webhook benutzt wird. Ziel-URL und Token liegen nicht hier,
/// sondern im Keychain — eine n8n-Webhook-URL ist selbst ein Geheimnis.
struct WebhookSettings: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var sources: Set<WebhookSource>

    static let `default` = WebhookSettings(isEnabled: false, sources: [.voiceMessage])

    init(isEnabled: Bool, sources: Set<WebhookSource>) {
        self.isEnabled = isEnabled
        self.sources = sources
    }

    func sendsAutomatically(_ source: WebhookSource) -> Bool {
        isEnabled && sources.contains(source)
    }

    enum CodingKeys: String, CodingKey {
        case isEnabled
        case sources
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? Self.default.isEnabled
        // Als Strings lesen: eine Quelle aus einer neueren Version darf nicht crashen.
        if let raw = try container.decodeIfPresent([String].self, forKey: .sources) {
            sources = Set(raw.compactMap(WebhookSource.init(rawValue:)))
        } else {
            sources = Self.default.sources
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(isEnabled, forKey: .isEnabled)
        // Sortiert, damit die settings.json bei jedem Speichern gleich aussieht.
        try container.encode(sources.map(\.rawValue).sorted(), forKey: .sources)
    }
}

// MARK: - Ziel-URL

enum WebhookEndpoint {
    enum Problem: Error, Equatable, Sendable {
        case empty
        case malformed
        case insecure

        var message: String {
            switch self {
            case .empty: return "Keine Webhook-URL hinterlegt."
            case .malformed: return "Das ist keine gültige Webhook-URL (https://…)."
            case .insecure: return "Unverschlüsseltes http ist nur für diesen Mac (localhost) erlaubt. Bitte https verwenden."
            }
        }
    }

    private static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]

    /// Transkripte sind vertraulich: über das Netz nur verschlüsselt.
    static func validate(_ raw: String) -> Result<URL, Problem> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              let url = components.url else {
            return .failure(.malformed)
        }
        switch scheme {
        case "https":
            return .success(url)
        case "http":
            return loopbackHosts.contains(host) ? .success(url) : .failure(.insecure)
        default:
            return .failure(.malformed)
        }
    }

    /// n8n-Test-URLs nehmen nur Anfragen an, solange der Editor „Listen for test event“ zeigt.
    static func isN8nTestURL(_ url: URL) -> Bool {
        url.path.contains("/webhook-test/")
    }
}

// MARK: - Antwort

enum WebhookResponse {
    /// Verständliche Fehlermeldung zum HTTP-Status — `nil` bei Erfolg.
    static func problem(forStatus status: Int) -> String? {
        switch status {
        case 200..<300:
            return nil
        case 401, 403:
            return "Zugriff verweigert (HTTP \(status)). Token in Blitztext und im n8n-Webhook prüfen."
        case 404:
            return "Webhook nicht gefunden (HTTP 404). Ist der n8n-Workflow aktiv? Test-URLs funktionieren nur, solange der Editor lauscht."
        case 500..<600:
            return "Der Workflow ist mit einem Fehler abgebrochen (HTTP \(status))."
        default:
            return "Unerwartete Antwort vom Webhook (HTTP \(status))."
        }
    }
}

// MARK: - Nutzlast

enum WebhookTranscriptionEngine: String, Codable, Sendable {
    case local
    case openAI = "openai"
}

/// Was Blitztext an den Webhook schickt. Feldnamen sind ein Vertrag mit den
/// Workflows der Nutzer — nur ergänzen, nie umbenennen; sonst `schema` hochzählen.
struct WebhookPayload: Encodable, Sendable {
    static let schemaVersion = "blitztext.transcript.v1"

    struct Segment: Encodable, Equatable, Sendable {
        let start: Double
        let end: Double
        let text: String
    }

    struct AppInfo: Encodable, Equatable, Sendable {
        let name: String
        let version: String
    }

    let schema: String
    let id: String
    let source: WebhookSource
    let sourceLabel: String
    let workflow: String?
    let createdAt: Date
    let text: String
    let language: String
    let transcription: WebhookTranscriptionEngine
    let fileName: String?
    /// Aufnahmezeitpunkt aus den Audio-Metadaten — nie aus dem Dateisystem
    /// (das ist bei Exporten das Exportdatum).
    let recordedAt: Date?
    let durationSeconds: Double?
    let segments: [Segment]?
    let app: AppInfo
    let isTest: Bool

    init(
        id: UUID = UUID(),
        source: WebhookSource,
        workflow: WorkflowType?,
        createdAt: Date = Date(),
        text: String,
        language: String,
        transcription: WebhookTranscriptionEngine,
        fileName: String?,
        recordedAt: Date?,
        durationSeconds: Double?,
        segments: [SubtitleCue],
        appVersion: String,
        isTest: Bool = false
    ) {
        self.schema = Self.schemaVersion
        self.id = id.uuidString
        self.source = source
        self.sourceLabel = source.label
        self.workflow = workflow.map(Self.workflowName)
        self.createdAt = createdAt
        self.text = text
        self.language = language
        self.transcription = transcription
        self.fileName = fileName
        self.recordedAt = recordedAt
        self.durationSeconds = durationSeconds
        self.segments = segments.isEmpty ? nil : segments.map { Segment(start: $0.start, end: $0.end, text: $0.text) }
        self.app = AppInfo(name: "Blitztext", version: appVersion)
        self.isTest = isTest
    }

    /// Testnachricht aus den Einstellungen — der Workflow kann sie an `isTest` erkennen und verwerfen.
    static func test(appVersion: String) -> WebhookPayload {
        WebhookPayload(
            source: .voiceMessage,
            workflow: nil,
            text: "Testnachricht von Blitztext. Wenn du das in n8n siehst, kommt der Webhook an.",
            language: "de",
            transcription: .local,
            fileName: "blitztext-test.m4a",
            recordedAt: nil,
            durationSeconds: nil,
            segments: [],
            appVersion: appVersion,
            isTest: true
        )
    }

    /// Die Namen aus Fork 1.x. Das Original hat die Diktat-Modi umbenannt; für die Workflows
    /// der Nutzer bleiben die alten Namen gültig. Eigene Modi kommen als „custom-<UUID>“ dazu.
    private static func workflowName(_ type: WorkflowType) -> String {
        switch type {
        case .tapTalk: return "transcription"
        case .localTapTalk: return "localTranscription"
        default: return type.rawValue
        }
    }

    func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}
