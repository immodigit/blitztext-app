import Foundation

/// Regeln für Audio- und Videodateien: Jede wird zuerst nach Personen getrennt.
enum FileEvaluation {
    enum Route: Equatable {
        /// Wie ein Meeting: Personen, Stimmprofile, Zusammenfassung.
        case separate
        /// Nur Text, wie im Original.
        case plain
    }

    /// - Parameter blocker: Warum gerade kein Meeting ausgewertet werden kann (Parakeet fehlt).
    static func route(blocker: String?, isRecordingMeeting: Bool) -> Route {
        blocker == nil && !isRecordingMeeting ? .separate : .plain
    }

    /// Warum eine Datei nur Text wurde, sonst nil.
    static func plainReason(blocker: String?, isRecordingMeeting: Bool) -> String? {
        if let blocker { return blocker }
        return isRecordingMeeting ? "Während ein Meeting aufgenommen wird, trennt Blitztext Dateien nicht nach Personen." : nil
    }

    /// FluidAudio meldet das auch bei Aufnahmen von ein, zwei Sekunden.
    static func reason(afterFailure message: String) -> String? {
        message.contains("No speech detected") ? nil : message
    }

    /// Ab zwei Personen bleibt die Datei als Meeting mit Namen erhalten. Eine einzelne Stimme
    /// ist eine Sprachnachricht: Text ohne Namen, Zwischenablage, Verlauf.
    static func isConversation(_ record: MeetingRecord) -> Bool { record.speakers.count > 1 }

    static func text(of record: MeetingRecord) -> String {
        isConversation(record) ? record.displayTranscriptText : record.turns.map(\.text).joined(separator: "\n\n")
    }

    /// Nach dem Benennen einer Stimme zieht die .txt nach, außer der Nutzer hat sie geändert.
    static func mayRewrite(onDisk: String?, written: String) -> Bool { onDisk == written }
}

/// Was neben eine Datei aus dem Finder gelegt wird. Anfangs beides, wie bisher.
struct TextFileFormats: Codable, Equatable {
    var text = true
    var subtitles = true

    static let textHelp = "Zum Lesen, Weiterschicken und für ChatGPT oder Claude. Bei Gesprächen steht der Name vor jedem Beitrag. Ohne Zeiten."
    static let subtitlesHelp = "Zum Einblenden im Video, etwa in YouTube, CapCut oder VLC, und zum Wiederfinden einer Stelle. Jede Zeile hat Anfang und Ende. Ohne Namen, nur mit Parakeet."
    static let noneHelp = "Beides aus: Das Ergebnis steht nur in Blitztext, neben der Aufnahme entsteht keine Datei."

    /// Die Endungen, die geschrieben werden.
    func extensions(hasTimes: Bool) -> [String] {
        (text ? ["txt"] : []) + (subtitles && hasTimes ? ["srt"] : [])
    }
}
