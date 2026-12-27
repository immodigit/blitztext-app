import Foundation

// Fork: Zeitachse, Hörproben und Redeanteil der Stimmprofile. Reine Logik, ohne CoreML
// testbar. `SpeakerTurn` und `TimedWord` kommen aus dem Original (BlitztextShared/Meeting).

/// Ein Zeitbereich in Sekunden.
struct TimeSpan: Equatable, Codable, Hashable, Sendable {
    let start: Double
    let end: Double

    init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    var duration: Double { end - start }
}

enum SpeakerTimeline {
    /// Abschnitte je Person, in denen niemand sonst spricht — nur daraus lassen
    /// sich saubere Stimm-Fingerabdrücke und Hörproben gewinnen.
    static func exclusiveSpans(_ spans: [SpeakerTurn], minimumDuration: Double) -> [Int: [TimeSpan]] {
        let speakers = Set(spans.map(\.speaker))
        var result: [Int: [TimeSpan]] = [:]
        for speaker in speakers {
            let own = union(spans.filter { $0.speaker == speaker }.map { TimeSpan(start: $0.start, end: $0.end) })
            let others = union(spans.filter { $0.speaker != speaker }.map { TimeSpan(start: $0.start, end: $0.end) })
            result[speaker] = subtract(others, from: own).filter { $0.duration >= minimumDuration }
        }
        return result
    }

    /// Gesamte Redezeit je Person (eigene Überlappungen zählen einfach).
    static func talkTime(_ spans: [SpeakerTurn]) -> [Int: Double] {
        var result: [Int: Double] = [:]
        for speaker in Set(spans.map(\.speaker)) {
            let own = union(spans.filter { $0.speaker == speaker }.map { TimeSpan(start: $0.start, end: $0.end) })
            result[speaker] = own.reduce(0) { $0 + $1.duration }
        }
        return result
    }

    static func union(_ spans: [TimeSpan]) -> [TimeSpan] {
        var merged: [TimeSpan] = []
        for span in spans.sorted(by: { $0.start < $1.start }) where span.duration > 0 {
            if let last = merged.last, span.start <= last.end {
                merged[merged.count - 1] = TimeSpan(start: last.start, end: max(last.end, span.end))
            } else {
                merged.append(span)
            }
        }
        return merged
    }

    /// `base` minus `cuts`; beide Listen sind sortiert und überlappungsfrei.
    static func subtract(_ cuts: [TimeSpan], from base: [TimeSpan]) -> [TimeSpan] {
        var result: [TimeSpan] = []
        for span in base {
            var cursor = span.start
            for cut in cuts where cut.end > cursor && cut.start < span.end {
                if cut.start > cursor {
                    result.append(TimeSpan(start: cursor, end: cut.start))
                }
                cursor = max(cursor, cut.end)
            }
            if cursor < span.end {
                result.append(TimeSpan(start: cursor, end: span.end))
            }
        }
        return result
    }
}

enum VoiceSamplePicker {
    /// Wählt Hörproben über die ganze Aufnahme verteilt: die Zeitachse wird in
    /// `count` Abschnitte geteilt, je Abschnitt gewinnt der längste Redeblock.
    /// Lange Blöcke werden mittig auf `maxDuration` gekürzt (die Ränder sind
    /// die Stellen, an denen die Diarisierung am ehesten danebenliegt).
    static func pick(from spans: [TimeSpan], count: Int, minDuration: Double, maxDuration: Double) -> [TimeSpan] {
        let candidates = spans.filter { $0.duration >= minDuration }.sorted { $0.start < $1.start }
        guard count > 0, let first = candidates.first, let last = candidates.last else { return [] }

        let timelineStart = first.start
        let bucketLength = max((last.end - timelineStart) / Double(count), .leastNonzeroMagnitude)
        var chosen: [TimeSpan] = []

        for bucket in 0..<count {
            let lower = timelineStart + Double(bucket) * bucketLength
            let upper = bucket == count - 1 ? .infinity : lower + bucketLength
            if let best = candidates
                .filter({ $0.start >= lower && $0.start < upper && !chosen.contains($0) })
                .max(by: { $0.duration < $1.duration }) {
                chosen.append(best)
            }
        }

        for span in candidates.sorted(by: { $0.duration > $1.duration }) where chosen.count < count && !chosen.contains(span) {
            chosen.append(span)
        }

        return chosen
            .map { span in
                guard span.duration > maxDuration else { return span }
                let start = span.start + (span.duration - maxDuration) / 2
                return TimeSpan(start: start, end: start + maxDuration)
            }
            .sorted { $0.start < $1.start }
    }
}

/// Was in einer Hörprobe gesagt wird, hilft beim Wiedererkennen der Stimme.
enum TranscriptQuote {
    static func text(in span: TimeSpan, from words: [TimedWord], maxLength: Int) -> String {
        let joined = words
            .filter { word in
                let middle = (word.start + word.end) / 2
                return middle >= span.start && middle <= span.end
            }
            .map(\.text)
            .joined(separator: " ")

        guard joined.count > maxLength else { return joined }
        let prefix = joined.prefix(maxLength)
        let cut = prefix.lastIndex(where: { $0.isWhitespace }).map { prefix[..<$0] } ?? prefix
        return cut.trimmingCharacters(in: .whitespaces) + " …"
    }
}

/// Redeanteil einer Person (oder des Sammelsegments „Weitere“) fürs Diagramm.
struct TalkShare: Equatable, Sendable {
    let name: String
    let seconds: Double
    let percent: Int
    let colorSlot: Int?

    init(name: String, seconds: Double, percent: Int, colorSlot: Int?) {
        self.name = name
        self.seconds = seconds
        self.percent = percent
        self.colorSlot = colorSlot
    }
}

enum TalkShareCalculator {
    /// `entries` in der Reihenfolge des ersten Wortbeitrags. Gleiche Namen werden
    /// addiert (aufgespaltene Cluster derselben Person). Die `maxColored` Personen
    /// mit der meisten Redezeit bekommen eine Farbe — vergeben nach erstem
    /// Wortbeitrag, damit die Farbe an der Person hängt und nicht am Rang.
    /// Mehr als eine übrige Person wird zu „Weitere (n)“ zusammengefasst.
    static func shares(_ entries: [(name: String, seconds: Double)], maxColored: Int) -> [TalkShare] {
        var order: [String] = []
        var seconds: [String: Double] = [:]
        for entry in entries where entry.seconds > 0 {
            if seconds[entry.name] == nil { order.append(entry.name) }
            seconds[entry.name, default: 0] += entry.seconds
        }
        let total = seconds.values.reduce(0, +)
        guard total > 0 else { return [] }

        let ranked = order.sorted { (seconds[$0] ?? 0) > (seconds[$1] ?? 0) }
        let colored = Array(ranked.prefix(maxColored))
        let rest = Array(ranked.dropFirst(maxColored))
        let slots = order.filter(colored.contains).enumerated()
            .reduce(into: [String: Int]()) { $0[$1.element] = $1.offset }

        var slices: [(name: String, seconds: Double, slot: Int?)] = colored.map { ($0, seconds[$0] ?? 0, slots[$0]) }
        if rest.count == 1, let only = rest.first {
            slices.append((only, seconds[only] ?? 0, nil))
        } else if rest.count > 1 {
            slices.append(("Weitere (\(rest.count))", rest.reduce(0) { $0 + (seconds[$1] ?? 0) }, nil))
        }

        // Größter-Rest-Verfahren: gerundete Prozente ergeben zusammen genau 100.
        let exact = slices.map { $0.seconds / total * 100 }
        var percents = exact.map { Int($0.rounded(.down)) }
        let missing = 100 - percents.reduce(0, +)
        for index in exact.indices.sorted(by: { exact[$0] - Double(percents[$0]) > exact[$1] - Double(percents[$1]) }).prefix(missing) {
            percents[index] += 1
        }

        return slices.enumerated().map { index, slice in
            TalkShare(name: slice.name, seconds: slice.seconds, percent: percents[index], colorSlot: slice.slot)
        }
    }
}

extension MeetingRecord {
    /// Redeanteil je Person nach gesprochenen Wörtern. Das Meeting speichert nur den Beginn
    /// jedes Beitrags; Wörter stimmen auch nach einer Umordnung und für ältere Meetings.
    func talkShares(maxColored: Int) -> [TalkShare] {
        TalkShareCalculator.shares(
            turns.map { (name: name(for: $0.speaker), seconds: Double($0.text.split(whereSeparator: \.isWhitespace).count)) },
            maxColored: maxColored
        )
    }
}

/// Führt Stimmen zusammen, die laut Fingerabdruck dieselbe Person sind, und zählt die
/// Personen neu nach ihrem ersten Beitrag (1, 2, …), wie `SpeakerDiarizer`.
enum SpeakerUnifier {
    static func unified(_ turns: [SpeakerTurn], canonical: [Int: Int]) -> (turns: [SpeakerTurn], numbers: [Int: Int]) {
        var numbers: [Int: Int] = [:]
        var result: [SpeakerTurn] = []
        for turn in turns.sorted(by: { $0.start < $1.start }) {
            let target = canonical[turn.speaker] ?? turn.speaker
            let number = numbers[target] ?? numbers.count + 1
            numbers[target] = number
            if let last = result.last, last.speaker == number, turn.start - last.end < 1.0 {
                result[result.count - 1] = SpeakerTurn(speaker: number, start: last.start, end: max(last.end, turn.end))
            } else {
                result.append(SpeakerTurn(speaker: number, start: turn.start, end: turn.end))
            }
        }
        return (result, numbers)
    }
}

/// Virtuelle Zeitachse aus mehreren Abschnitten: welche echten Bereiche ergeben den
/// Ausschnitt `start..<end` der aneinandergehängten Sprache?
enum SpeechWindow {
    static func ranges(in spans: [TimeSpan], from start: Double, to end: Double) -> [TimeSpan] {
        var offset: Double = 0
        var result: [TimeSpan] = []
        for span in spans {
            let lower = max(start, offset), upper = min(end, offset + span.duration)
            if upper > lower {
                result.append(TimeSpan(start: span.start + lower - offset, end: span.start + upper - offset))
            }
            offset += span.duration
        }
        return result
    }
}
