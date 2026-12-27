import Foundation

/// Ein Untertitel-Eintrag: Zeitbereich + Text.
struct SubtitleCue: Equatable {
    let start: Double
    let end: Double
    let text: String

    init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// Erzeugt Untertitel-Dateien aus Timestamp-Segmenten. Reine, testbare Logik.
enum SubtitleFormatter {
    /// Entfernt WhisperKit-Spezial-Tokens wie `<|de|>` oder `<|3.68|>` aus dem Text.
    static func strippingTokens(_ text: String) -> String {
        text.replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Zeitstempel im SRT-Format `HH:MM:SS,mmm` (Millisekunden mit Komma).
    static func srtTimecode(_ seconds: Double) -> String {
        let totalMs = max(0, Int((seconds * 1000).rounded()))
        let ms = totalMs % 1000
        let s = (totalMs / 1000) % 60
        let m = (totalMs / 60_000) % 60
        let h = totalMs / 3_600_000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    /// Vollständiges SubRip-(.srt)-Dokument aus den Cues.
    static func srt(from cues: [SubtitleCue]) -> String {
        cues.enumerated().map { index, cue in
            "\(index + 1)\n\(srtTimecode(cue.start)) --> \(srtTimecode(cue.end))\n\(cue.text)\n"
        }
        .joined(separator: "\n")
    }
}

/// Bildet Untertitel aus Wörtern mit Zeitstempeln (Parakeet).
enum SubtitleCueBuilder {
    static let maxCharacters = 84
    static let maxDuration: Double = 6
    static let pause: Double = 0.8

    static func cues(from words: [TimedWord]) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        var current: [TimedWord] = []

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            cues.append(SubtitleCue(start: first.start, end: last.end, text: current.map(\.text).joined(separator: " ")))
            current = []
        }

        for word in words {
            if let first = current.first, let last = current.last {
                let length = current.reduce(0) { $0 + $1.text.count + 1 } + word.text.count
                if length > maxCharacters || word.end - first.start > maxDuration || word.start - last.end > pause {
                    flush()
                }
            }
            current.append(word)
            if let end = word.text.last, ".!?…".contains(end), current.count >= 3 { flush() }
        }
        flush()
        return cues
    }
}

/// Zielname für Text- und Untertiteldateien neben dem Original; überschreibt nie etwas.
enum TranscriptFileNaming {
    static func uniqueURL(
        forBase base: String,
        ext: String = "txt",
        in directory: URL,
        fileExists: (URL) -> Bool
    ) -> URL {
        var target = directory.appendingPathComponent("\(base).\(ext)")
        var index = 1
        while fileExists(target) {
            target = directory.appendingPathComponent("\(base)-\(index).\(ext)")
            index += 1
        }
        return target
    }
}
