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
