import Foundation

/// Wie weit eine Datei oder ein Meeting ist. Parakeet und die Trennung der Stimmen melden
/// ihren echten Stand; Umwandeln und Zusammenfassen melden nichts und werden geschätzt.
enum EvaluationProgress {
    enum Stage: CaseIterable {
        case preparing, transcribing, separating, summarizing
    }

    /// Gewichtet die Schritte nach ihrer ungefähren Dauer, damit die Prozente gleichmäßig laufen.
    struct Plan: Equatable {
        private let seconds: [Stage: TimeInterval]

        /// - Parameter duration: Länge der Aufnahme, 0 solange unbekannt.
        init(duration: TimeInterval, separates: Bool = true, summarizes: Bool) {
            let length = duration.isFinite && duration > 0 ? duration : 600
            seconds = [
                .preparing: 1 + length * 0.001,
                .transcribing: 1 + length * 0.009,
                .separating: separates ? 1 + length * 0.012 : 0,
                .summarizing: summarizes ? 15 + length * 0.012 : 0,
            ]
        }

        func expected(_ stage: Stage) -> TimeInterval { seconds[stage] ?? 0 }

        /// Bleibt knapp unter 1: Fertig ist erst, wenn das Ergebnis da ist.
        func fraction(_ stage: Stage, inner: Double) -> Double {
            let total = seconds.values.reduce(0, +)
            guard total > 0 else { return 0 }
            let before = Stage.allCases.prefix { $0 != stage }.reduce(0) { $0 + expected($1) }
            let part = inner.isFinite ? min(max(inner, 0), 1) : 0
            return min(max((before + expected(stage) * part) / total, 0), 0.99)
        }
    }

    /// Für Schritte ohne eigene Meldung: läuft weiter, wird langsamer, kommt nie ganz an.
    static func estimate(elapsed: TimeInterval, expected: TimeInterval) -> Double {
        guard elapsed > 0, expected > 0 else { return 0 }
        return min(1 - exp(-1.5 * elapsed / expected), 0.98)
    }

    /// „42 %“ mit geschütztem Leerzeichen.
    static func percentText(_ fraction: Double?) -> String? {
        fraction.map { "\(Int(($0 * 100).rounded(.down)))\u{00A0}%" }
    }
}
